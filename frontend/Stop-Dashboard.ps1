[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$frontendRoot = $PSScriptRoot
$pidPath = Join-Path $frontendRoot ".dashboard.pid"
$expectedBackendPath = [System.IO.Path]::GetFullPath(
    (Join-Path $frontendRoot "code\backend\app.py")
)

if (-not (Test-Path -LiteralPath $pidPath)) {
    Write-Host "Dashboard is not running (PID file not found)." -ForegroundColor Yellow
    return
}

$pidText = (Get-Content -Raw -LiteralPath $pidPath).Trim()
[int]$dashboardPid = 0
if (-not [int]::TryParse($pidText, [ref]$dashboardPid) -or $dashboardPid -le 0) {
    throw "Invalid dashboard PID file: $pidPath"
}

$processInfo = Get-CimInstance Win32_Process `
    -Filter "ProcessId = $dashboardPid" `
    -ErrorAction SilentlyContinue

if ($null -eq $processInfo) {
    Remove-Item -Force -LiteralPath $pidPath
    Write-Host "Dashboard was already stopped; removed a stale PID file." -ForegroundColor Yellow
    return
}

$commandLine = [string]$processInfo.CommandLine
if ($commandLine -notlike "*$expectedBackendPath*") {
    throw "PID $dashboardPid does not belong to the dashboard backend. Refusing to stop it."
}

Stop-Process -Id $dashboardPid -Force
Remove-Item -Force -LiteralPath $pidPath
Write-Host "Dashboard backend stopped." -ForegroundColor Green
