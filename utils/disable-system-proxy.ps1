#Requires -Version 3.0
# Keep system/browser traffic direct. Telegram uses its own SOCKS in app settings only.
$ErrorActionPreference = 'SilentlyContinue'

. (Join-Path $PSScriptRoot 'otmena-common.ps1')
Disable-OtmenaBrowserProxy
$regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
Remove-ItemProperty -Path $regPath -Name AutoDetect -ErrorAction SilentlyContinue

# WinHTTP is used by some apps/browsers (incl. Yandex in some modes)
netsh winhttp reset proxy | Out-Null
netsh winhttp set proxy proxy-server="direct" | Out-Null
