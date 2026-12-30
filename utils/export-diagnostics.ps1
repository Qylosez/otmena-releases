#Requires -Version 3.0
$ErrorActionPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'otmena-common.ps1')

$rootDir = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('=== Otmena Diagnostics ===')
[void]$sb.AppendLine(("Date: {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')))
[void]$sb.AppendLine(("Folder: {0}" -f $rootDir))
[void]$sb.AppendLine(("AppVersion: {0}" -f (Get-OtmenaAppVersion)))
[void]$sb.AppendLine(("PowerShell: {0}" -f (Test-PowerShellOk).Message))
[void]$sb.AppendLine('')

$healthFile = Join-Path $PSScriptRoot 'last-health-check.txt'
& (Join-Path $PSScriptRoot 'run-health-check.ps1') -Quiet 2>$null | Out-Null
if (Test-Path $healthFile) {
    [void]$sb.AppendLine((Get-Content $healthFile -Raw -ErrorAction SilentlyContinue).Trim())
    [void]$sb.AppendLine('')
}

[void]$sb.AppendLine('--- Environment ---')
$envLines = & (Join-Path $PSScriptRoot 'detect-environment.ps1')
foreach ($line in $envLines) { [void]$sb.AppendLine($line) }

[void]$sb.AppendLine('')
[void]$sb.AppendLine('--- Status ---')
$statusLines = & (Join-Path $PSScriptRoot 'get-status.ps1')
foreach ($line in $statusLines) { [void]$sb.AppendLine($line) }

$xrayPath = Join-Path $rootDir 'telegram-vless\bin\xray.exe'
if (Test-OtmenaPath $xrayPath) {
    $xrayVer = (& $xrayPath version 2>$null | Select-Object -First 1)
    if ($xrayVer) { [void]$sb.AppendLine(("XRAY_VERSION={0}" -f $xrayVer)) }
}
$xrayZip = Join-Path $rootDir 'telegram-vless\bin\xray-windows-64.zip'
if (Test-OtmenaPath $xrayPath) {
    [void]$sb.AppendLine('XRAY_PATH=present')
} elseif (Test-OtmenaPath $xrayZip) {
    [void]$sb.AppendLine('XRAY_PATH=zip ready (restart Otmena to unpack)')
} else {
    [void]$sb.AppendLine('XRAY_PATH=missing (need xray-windows-64.zip on GitHub Releases or internet)')
}

$subFile = Join-Path $rootDir 'telegram-vless\subscription.json'
if (Test-OtmenaPath $subFile) {
    [void]$sb.AppendLine('VLESS_SUB=present (vpn.dance)')
} else {
    [void]$sb.AppendLine('VLESS_SUB=missing')
}
$metaFile = Join-Path $rootDir 'telegram-vless\subscription.meta.json'
if (Test-OtmenaPath $metaFile) {
    [void]$sb.AppendLine(('VLESS_META={0}' -f ((Get-Content $metaFile -Raw).Trim())))
}

. (Join-Path $PSScriptRoot 'cursor-tunnel.ps1')
$cursorDiag = Get-CursorTunnelDiagnostics
foreach ($p in $cursorDiag.Keys) {
    [void]$sb.AppendLine(("CURSOR_{0}={1}" -f $p, $cursorDiag[$p]))
}
if ($cursorDiag.SETTINGS_PROXY -and $cursorDiag.PROXY_URL -and ($cursorDiag.SETTINGS_PROXY -ne $cursorDiag.PROXY_URL)) {
    [void]$sb.AppendLine('CURSOR_MISMATCH=1 (zapusti CURSOR-WORK.bat)')
}

function Get-OtmenaHttpCode([string]$Url, [string]$Proxy) {
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if (-not $curl) { return 'nocurl' }
    $args = @('-sS', '-o', 'NUL', '-w', '%{http_code}', '--connect-timeout', '6', '--max-time', '10', '-L', '--max-redirs', '2', $Url)
    if ($Proxy) { $args = @('-x', $Proxy) + $args }
    $code = & curl.exe @args 2>$null
    if (-not $code) { return '000' }
    return ([string]$code).Trim()
}
$googleProxy = ''
if (Test-PortListen 10809) { $googleProxy = 'http://127.0.0.1:10809' }
if ($googleProxy) {
    [void]$sb.AppendLine(('GOOGLE_COM_PROXY={0}' -f (Get-OtmenaHttpCode 'https://www.google.com' $googleProxy)))
    [void]$sb.AppendLine(('GOOGLE_RU_PROXY={0}' -f (Get-OtmenaHttpCode 'https://www.google.ru' $googleProxy)))
} else {
    [void]$sb.AppendLine('GOOGLE_COM_PROXY=skip')
    [void]$sb.AppendLine('GOOGLE_RU_PROXY=skip')
}
[void]$sb.AppendLine(('GOOGLE_RU_DIRECT={0}' -f (Get-OtmenaHttpCode 'https://www.google.ru' '')))

$regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$reg = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
function Get-OtmenaRegValue($obj, [string]$name) {
    if (-not $obj) { return '' }
    $v = $obj.$name
    if ($null -eq $v) { return '' }
    return [string]$v
}
[void]$sb.AppendLine(('BROWSER_PROXY_ENABLE={0}' -f (Get-OtmenaRegValue $reg 'ProxyEnable')))
[void]$sb.AppendLine(('BROWSER_PROXY_SERVER={0}' -f (Get-OtmenaRegValue $reg 'ProxyServer')))
$override = Get-OtmenaRegValue $reg 'ProxyOverride'
if ($override.Length -gt 240) { $override = $override.Substring(0, 240) + '...' }
[void]$sb.AppendLine(('BROWSER_PROXY_OVERRIDE={0}' -f $override))
[void]$sb.AppendLine(('BROWSER_AUTOCONFIG={0}' -f (Get-OtmenaRegValue $reg 'AutoConfigURL')))
[void]$sb.AppendLine(('BROWSER_AUTODETECT={0}' -f (Get-OtmenaRegValue $reg 'AutoDetect')))
$pacPath = Get-OtmenaProxyPacPath
$pacExists = Test-Path -LiteralPath $pacPath
[void]$sb.AppendLine(('PAC_FILE={0}' -f $pacPath))
[void]$sb.AppendLine(('PAC_EXISTS={0}' -f [int]$pacExists))
$pacUrl = Get-OtmenaRegValue $reg 'AutoConfigURL'
$pacMatch = 0
if ($pacExists -and $pacUrl -and ($pacUrl -like '*ProgramData/Otmena/proxy.pac*' -or $pacUrl -like '*ProgramData\Otmena\proxy.pac*')) { $pacMatch = 1 }
[void]$sb.AppendLine(('PAC_SHARED={0}' -f $pacMatch))
$winhttp = (& netsh.exe winhttp show proxy 2>$null | Out-String)
$winhttp = ($winhttp -replace '\s+', ' ').Trim()
if ($winhttp.Length -gt 240) { $winhttp = $winhttp.Substring(0, 240) + '...' }
[void]$sb.AppendLine(('WINHTTP_PROXY={0}' -f $winhttp))

function Get-OtmenaSystemHttpCode([string]$Url) {
    try {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = 'GET'
        $req.AllowAutoRedirect = $true
        $req.Timeout = 10000
        $req.ReadWriteTimeout = 10000
        $req.UserAgent = 'Otmena-Diagnostics'
        $resp = $req.GetResponse()
        $code = [int]$resp.StatusCode
        $resp.Close()
        return [string]$code
    } catch [System.Net.WebException] {
        if ($_.Exception.Response) {
            try { return [string][int]$_.Exception.Response.StatusCode } catch {}
        }
        return '000'
    } catch {
        return '000'
    }
}
[void]$sb.AppendLine(('GOOGLE_COM_SYSTEM={0}' -f (Get-OtmenaSystemHttpCode 'https://www.google.com')))
[void]$sb.AppendLine(('GOOGLE_RU_SYSTEM={0}' -f (Get-OtmenaSystemHttpCode 'https://www.google.ru')))

$watchLog = Join-Path $PSScriptRoot 'cursor-watch.log'
if (Test-OtmenaPath $watchLog) {
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('--- cursor-watch.log (last 15 lines) ---')
    Get-Content $watchLog -Tail 15 -ErrorAction SilentlyContinue | ForEach-Object { [void]$sb.AppendLine($_) }
}

$mtprotoScript = Join-Path $PSScriptRoot 'set-telegram-mtproto.ps1'
if (Test-OtmenaPath $mtprotoScript) {
    $c = Get-Content $mtprotoScript -Raw -ErrorAction SilentlyContinue
    if ($c -match 'Start-Process\s+-LiteralPath') {
        [void]$sb.AppendLine('MTProto_SCRIPT=OUTDATED (update utils from release 1.0.8+)')
    } else {
        [void]$sb.AppendLine('MTProto_SCRIPT=ok')
    }
}

$agentLog = Join-Path $PSScriptRoot 'cursor-agent.log'
[void]$sb.AppendLine('')
[void]$sb.AppendLine('--- cursor-agent.log (last 20 lines) ---')
if (Test-OtmenaPath $agentLog) {
    Get-Content $agentLog -Tail 20 -ErrorAction SilentlyContinue | ForEach-Object { [void]$sb.AppendLine($_) }
} else {
    [void]$sb.AppendLine('(no cursor-agent.log)')
}

foreach ($extraName in @('vless-probe.log', 'xray-start.log', 'xray-test.log', 'winws-start.log')) {
    $extraLog = Join-Path $PSScriptRoot $extraName
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(("--- {0} (last 20 lines) ---" -f $extraName))
    if (Test-OtmenaPath $extraLog) {
        Get-Content $extraLog -Tail 20 -ErrorAction SilentlyContinue | ForEach-Object { [void]$sb.AppendLine($_) }
    } else {
        [void]$sb.AppendLine('(no log)')
    }
}

$tgLog = Join-Path $PSScriptRoot 'telegram-insert.log'
[void]$sb.AppendLine('')
[void]$sb.AppendLine('--- telegram-insert.log (last 20 lines) ---')
if (Test-OtmenaPath $tgLog) {
    Get-Content $tgLog -Tail 20 -ErrorAction SilentlyContinue | ForEach-Object { [void]$sb.AppendLine($_) }
} else {
    [void]$sb.AppendLine('(no telegram-insert.log)')
}

[void]$sb.AppendLine('')
[void]$sb.AppendLine('--- launcher.log (last 40 lines) ---')
$logFile = Join-Path $PSScriptRoot 'launcher.log'
if (Test-OtmenaPath $logFile) {
    Get-Content $logFile -Tail 40 -ErrorAction SilentlyContinue | ForEach-Object { [void]$sb.AppendLine($_) }
} else {
    [void]$sb.AppendLine('(no log file)')
}

Write-Output $sb.ToString()
