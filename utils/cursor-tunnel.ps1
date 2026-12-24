#Requires -Version 3.0
# Shared Cursor tunnel helpers for Otmena.

$ErrorActionPreference = 'SilentlyContinue'

$script:TelegramSocksPort = 10808
$script:CursorSocksPort = 10810
$script:CursorHttpPort = 10809

function Test-WorkModeEnabled {
    return Test-Path (Join-Path $PSScriptRoot 'work_mode.enabled')
}

function Test-TgPortLive {
    return Test-PortListen $script:TelegramSocksPort
}

function Test-PortListen([int]$port) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $iar = $c.BeginConnect('127.0.0.1', $port, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne(800, $false) -and $c.Connected) {
            $c.Close()
            return $true
        }
        $c.Close()
    } catch {}
    return $false
}

function Test-XrayRunning {
    return [bool](Get-Process -Name xray -ErrorAction SilentlyContinue)
}

function Get-OtmenaProfileHomes {
    $homes = New-Object System.Collections.Generic.List[string]
    $raw = New-Object System.Collections.Generic.List[string]
    if ($PSScriptRoot -match '(?i)^([A-Z]:\\Users\\[^\\]+)\\') { [void]$raw.Add($Matches[1]) }
    if ($env:USERPROFILE) { [void]$raw.Add($env:USERPROFILE) }
    if (Test-Path -LiteralPath 'C:\Users') {
        Get-ChildItem -LiteralPath 'C:\Users' -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Name -match '^(?i)(Public|Default|Default User|All Users|defaultuser0)$') { return }
            [void]$raw.Add($_.FullName)
        }
    }
    foreach ($home in $raw) {
        if ([string]::IsNullOrWhiteSpace($home)) { continue }
        $home = $home.TrimEnd('\')
        $dup = $false
        foreach ($e in $homes) { if ($e -ieq $home) { $dup = $true } }
        if ($dup) { continue }
        try {
            if (Test-Path -LiteralPath $home) { [void]$homes.Add($home) }
        } catch {}
    }
    return @($homes)
}

function Get-CursorSettingsPaths {
    $paths = New-Object System.Collections.Generic.List[string]
    foreach ($home in (Get-OtmenaProfileHomes)) {
        foreach ($name in @('Cursor', 'Cursor Nightly')) {
            $settings = Join-Path $home "AppData\Roaming\$name\User\settings.json"
            $userDir = Split-Path $settings -Parent
            $installed = (Test-Path -LiteralPath $userDir) -or (Test-Path -LiteralPath (Join-Path $home 'AppData\Local\Programs\cursor\Cursor.exe')) -or (Test-Path -LiteralPath (Join-Path $home 'AppData\Local\Programs\Cursor\Cursor.exe'))
            if ($installed) { [void]$paths.Add($settings) }
        }
    }
    if ($paths.Count -eq 0 -and $env:APPDATA) {
        [void]$paths.Add((Join-Path $env:APPDATA 'Cursor\User\settings.json'))
    }
    return @($paths)
}

function ConvertFrom-Jsonc([string]$raw) {
    if (-not $raw -or -not $raw.Trim()) { return $null }
    $noBlock = [System.Text.RegularExpressions.Regex]::Replace($raw, '/\*.*?\*/', '', 'Singleline')
    $noLine = [System.Text.RegularExpressions.Regex]::Replace($noBlock, '(^|\s)//.*$', '$1', 'Multiline')
    try { return $noLine | ConvertFrom-Json -ErrorAction Stop } catch { return $null }
}

function Get-CursorSettingsProxyUrl {
    foreach ($path in (Get-CursorSettingsPaths)) {
        if (-not (Test-Path $path)) { continue }
        $raw = Get-Content $path -Raw -ErrorAction SilentlyContinue
        $obj = ConvertFrom-Jsonc $raw
        if ($obj -and $obj.'http.proxy') { return [string]$obj.'http.proxy' }
    }
    return $null
}

function Test-CursorProxyEnabled {
    foreach ($path in (Get-CursorSettingsPaths)) {
        if (-not (Test-Path $path)) { continue }
        $raw = Get-Content $path -Raw -ErrorAction SilentlyContinue
        if (-not $raw) { continue }
        if ($raw -match '127\.0\.0\.1:108(08|09|10)') { return $true }
        if ($raw -match '"http\.proxy"\s*:') { return $true }
    }
    return $false
}

function Invoke-CurlCode {
    param(
        [string]$Url,
        [string[]]$ProxyArg,
        [int]$TimeoutSec = 8
    )
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if (-not $curl) { return $null }
    try {
        return (& curl.exe -s -o NUL -w '%{http_code}' @ProxyArg $Url --connect-timeout $TimeoutSec --max-time ($TimeoutSec + 3) 2>$null)
    } catch {
        return $null
    }
}

function Test-EndpointLive {
    param(
        [ValidateSet('socks', 'http')]
        [string]$Mode,
        [int]$Port
    )

    if (-not (Test-PortListen $Port)) {
        if ($Mode -eq 'http') { $script:CursorProbeHttp = 'closed' } else { $script:CursorProbeSocks = 'closed' }
        return $false
    }

    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if (-not $curl) {
        return ($Port -eq $script:TelegramSocksPort -and (Test-XrayRunning))
    }

    $proxyArg = if ($Mode -eq 'socks') {
        @('--socks5-hostname', "127.0.0.1:$Port")
    } else {
        @('-x', "http://127.0.0.1:$Port")
    }

    # A blocked or empty answer must not paint the Cursor tile green.
    $code = Invoke-CurlCode -Url 'https://api2.cursor.sh' -ProxyArg $proxyArg -TimeoutSec 4
    if ($Mode -eq 'http') { $script:CursorProbeHttp = [string]$code } else { $script:CursorProbeSocks = [string]$code }
    if ($code -match '^(200|204|301|302|307|308)$') { return $true }
    return $false
}

function Get-CursorTunnelEndpoint {
    $metaFile = Join-Path (Split-Path $PSScriptRoot -Parent) 'telegram-vless\subscription.meta.json'
    if (Test-Path $metaFile) {
        try {
            $meta = Get-Content $metaFile -Raw | ConvertFrom-Json
            if ($meta.cursorMode -eq 'http' -and (Test-PortListen $script:CursorHttpPort)) {
                if (Test-EndpointLive -Mode http -Port $script:CursorHttpPort) {
                    return [PSCustomObject]@{ Mode = 'http'; Port = $script:CursorHttpPort; Label = 'meta-http' }
                }
            }
        } catch {}
    }

    if (Test-WorkModeEnabled) {
        $workCandidates = @(
            [PSCustomObject]@{ Mode = 'http';  Port = $script:CursorHttpPort;  Label = 'cursor-http' },
            [PSCustomObject]@{ Mode = 'socks'; Port = $script:TelegramSocksPort; Label = 'tg-socks' },
            [PSCustomObject]@{ Mode = 'socks'; Port = $script:CursorSocksPort; Label = 'cursor-socks' }
        )
        foreach ($c in $workCandidates) {
            if (Test-EndpointLive -Mode $c.Mode -Port $c.Port) { return $c }
        }
        return $null
    }

    $candidates = @(
        [PSCustomObject]@{ Mode = 'socks'; Port = $script:TelegramSocksPort; Label = 'tg-socks' },
        [PSCustomObject]@{ Mode = 'http';  Port = $script:CursorHttpPort;  Label = 'cursor-http' },
        [PSCustomObject]@{ Mode = 'socks'; Port = $script:CursorSocksPort; Label = 'cursor-socks' }
    )

    foreach ($c in $candidates) {
        if (Test-EndpointLive -Mode $c.Mode -Port $c.Port) { return $c }
    }

    return $null
}

function Get-CursorTunnelMode {
    $ep = Get-CursorTunnelEndpoint
    if (-not $ep) { return 'none' }
    if ($ep.Port -eq $script:TelegramSocksPort) { return 'socks-tg' }
    if ($ep.Mode -eq 'http') { return 'http' }
    return 'socks'
}

function Get-CursorProxyStateFile {
    return Join-Path $PSScriptRoot 'cursor-proxy.state.json'
}

function Get-CursorProxyState {
    $file = Get-CursorProxyStateFile
    if (-not (Test-Path $file)) {
        return [PSCustomObject]@{
            enabledByOtmena = $false
            mode            = 'none'
            port            = 0
            label           = 'none'
            lastOk          = $null
        }
    }
    try {
        return Get-Content $file -Raw | ConvertFrom-Json
    } catch {
        return [PSCustomObject]@{
            enabledByOtmena = $false
            mode            = 'none'
            port            = 0
            label           = 'none'
            lastOk          = $null
        }
    }
}

function Set-CursorProxyState {
    param(
        [bool]$enabledByOtmena,
        [string]$Mode = 'none',
        [int]$Port = 0,
        [string]$Label = 'none',
        [switch]$MarkOk
    )
    $prev = Get-CursorProxyState
    $state = [ordered]@{
        enabledByOtmena = $enabledByOtmena
        mode            = $Mode
        port            = $Port
        label           = $Label
        lastOk          = if ($MarkOk) { (Get-Date).ToString('s') } else { $prev.lastOk }
    }
    ($state | ConvertTo-Json -Compress) | Out-File -FilePath (Get-CursorProxyStateFile) -Encoding ASCII -Force
}

function Clear-StaleCursorProxy {
    param([switch]$Quiet)

    $ep = Get-CursorTunnelEndpoint
    if ($ep) {
        Set-CursorProxyState -enabledByOtmena:(Get-CursorProxyState).enabledByOtmena -Mode $ep.Mode -Port $ep.Port -Label $ep.Label -MarkOk
        return $ep.Label
    }

    if (Test-CursorProxyEnabled) {
        Disable-CursorTunnelProxy -Quiet:$Quiet
        if (-not $Quiet) {
            Write-Host 'Cursor: ubral zaliпshij proksi (tunnel ne otvechaet).' -ForegroundColor Yellow
        }
        return 'cleared'
    }

    return 'idle'
}

function Enable-CursorTunnelProxy {
    param(
        [switch]$Quiet,
        [switch]$RestartCursor
    )

    $ep = Get-CursorTunnelEndpoint
    if (-not $ep) {
        # Google in the browser still needs the system proxy when 10809 is up.
        # A failed Cursor probe must not send google.ru back to the provider.
        if ((Test-WorkModeEnabled) -and (Test-PortListen $script:CursorHttpPort)) {
            . (Join-Path $PSScriptRoot 'cursor-system-proxy.ps1')
            Enable-CursorSystemProxy -Port $script:CursorHttpPort
        } else {
            Clear-StaleCursorProxy -Quiet:$Quiet | Out-Null
        }
        return $false
    }

    $proxyScript = Join-Path $PSScriptRoot 'cursor-proxy.ps1'
    & $proxyScript -Mode $ep.Mode -Port $ep.Port -Label $ep.Label -Quiet:$Quiet -RestartCursor:$RestartCursor 2>$null | Out-Null
    $cursorProxyOk = ($LASTEXITCODE -eq 0)

    if (Test-WorkModeEnabled) {
        . (Join-Path $PSScriptRoot 'cursor-system-proxy.ps1')
        $sysPort = if ($ep.Mode -eq 'http') { $ep.Port } else { $script:CursorHttpPort }
        if (Test-PortListen $sysPort) {
            Enable-CursorSystemProxy -Port $sysPort
        }
    }

    if (-not $cursorProxyOk) { return $false }

    Set-CursorProxyState -enabledByOtmena:$true -Mode $ep.Mode -Port $ep.Port -Label $ep.Label -MarkOk
    Start-CursorWatch | Out-Null
    return $true
}

function Get-CursorProxyUrl {
    $ep = Get-CursorTunnelEndpoint
    if (-not $ep) { return $null }
    if ($ep.Mode -eq 'socks') { return "socks5://127.0.0.1:$($ep.Port)" }
    return "http://127.0.0.1:$($ep.Port)"
}

function Disable-CursorTunnelProxy {
    param([switch]$Quiet)

    & (Join-Path $PSScriptRoot 'cursor-proxy.ps1') -Disable -Quiet:$Quiet 2>$null | Out-Null
    if (Test-WorkModeEnabled) {
        . (Join-Path $PSScriptRoot 'cursor-system-proxy.ps1')
        Disable-CursorSystemProxy
    }
    & (Join-Path $PSScriptRoot 'disable-system-proxy.ps1') 2>$null | Out-Null
    Set-CursorProxyState -enabledByOtmena:$false -Mode 'none' -Port 0 -Label 'none'
}

function Start-CursorWatch {
    $watchScript = Join-Path $PSScriptRoot 'cursor-watch.ps1'
    $pidFile = Join-Path $PSScriptRoot 'cursor-watch.pid'
    if (-not (Test-Path $watchScript)) { return $false }

    if (Test-Path $pidFile) {
        $old = Get-Content $pidFile -ErrorAction SilentlyContinue
        if ($old -match '^\d+$') {
            $p = Get-Process -Id ([int]$old) -ErrorAction SilentlyContinue
            if ($p) { return $true }
        }
    }

    $proc = Start-Process -FilePath (Get-Command powershell.exe).Source `
        -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$watchScript`"" `
        -WindowStyle Hidden -PassThru
    if ($proc -and $proc.Id) {
        $proc.Id | Out-File -FilePath $pidFile -Encoding ASCII -Force
        return $true
    }
    return $false
}

function Stop-CursorWatch {
    $pidFile = Join-Path $PSScriptRoot 'cursor-watch.pid'
    if (-not (Test-Path $pidFile)) { return }
    $old = Get-Content $pidFile -ErrorAction SilentlyContinue
    if ($old -match '^\d+$') {
        Stop-Process -Id ([int]$old) -Force -ErrorAction SilentlyContinue
    }
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
}

function Get-CursorTunnelDiagnostics {
    $ep = Get-CursorTunnelEndpoint
    return [ordered]@{
        TG_PORT        = $script:TelegramSocksPort
        SOCKS_PORT     = $script:CursorSocksPort
        HTTP_PORT      = $script:CursorHttpPort
        TG_LISTEN      = [int](Test-PortListen $script:TelegramSocksPort)
        SOCKS_LISTEN   = [int](Test-PortListen $script:CursorSocksPort)
        HTTP_LISTEN    = [int](Test-PortListen $script:CursorHttpPort)
        XRAY           = [int](Test-XrayRunning)
        CURL           = [int]([bool](Get-Command curl.exe -ErrorAction SilentlyContinue))
        SOCKS_LIVE     = [int](Test-EndpointLive -Mode socks -Port $script:TelegramSocksPort)
        HTTP_LIVE      = [int](Test-EndpointLive -Mode http -Port $script:CursorHttpPort)
        HTTP_CODE      = [string]$script:CursorProbeHttp
        SOCKS_CODE     = [string]$script:CursorProbeSocks
        TUNNEL_UP      = [int]([bool]$ep)
        ENDPOINT       = if ($ep) { "$($ep.Label):$($ep.Port)" } else { 'none' }
        MODE           = (Get-CursorTunnelMode)
        PROXY_SET      = [int](Test-CursorProxyEnabled)
        PROXY_URL      = (Get-CursorProxyUrl)
        SETTINGS_PROXY = (Get-CursorSettingsProxyUrl)
        STATE          = ((Get-CursorProxyState | ConvertTo-Json -Compress))
    }
}

function Test-CursorTunnelLive {
    return [bool](Get-CursorTunnelEndpoint)
}
