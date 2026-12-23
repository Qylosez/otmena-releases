#Requires -Version 3.0
# WinINet system proxy — Cursor/Electron on VM often ignores settings.json alone.

$ErrorActionPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'otmena-common.ps1')

$script:CursorRegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'

function Update-WinInetRefresh {
    $sig = @'
[DllImport("wininet.dll", SetLastError = true, CharSet = CharSet.Auto)]
public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);
'@
    try {
        $w = Add-Type -MemberDefinition $sig -Name 'WinInetOtmena' -Namespace 'Otmena' -PassThru -ErrorAction Stop
        $w::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
        $w::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
    } catch {}
}

function Enable-CursorSystemProxy {
    param([int]$Port = 10809)
    Enable-OtmenaBrowserProxy -Port $Port
    Update-WinInetRefresh
}

function Disable-CursorSystemProxy {
    Disable-OtmenaBrowserProxy
    Update-WinInetRefresh
}
