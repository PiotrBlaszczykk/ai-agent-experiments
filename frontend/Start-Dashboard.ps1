[CmdletBinding()]
param(
    [string]$PythonPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$frontendRoot = $PSScriptRoot
$reactRoot = Join-Path $frontendRoot "code\frontend"
$backendPath = Join-Path $frontendRoot "code\backend\app.py"
$pidPath = Join-Path $frontendRoot ".dashboard.pid"
$stdoutPath = Join-Path $frontendRoot "dashboard.stdout.log"
$stderrPath = Join-Path $frontendRoot "dashboard.stderr.log"
$python = if (-not [string]::IsNullOrWhiteSpace($PythonPath)) {
    (Resolve-Path -LiteralPath $PythonPath).Path
}
elseif (Test-Path -LiteralPath (Join-Path $frontendRoot ".venv\Scripts\python.exe")) {
    (Resolve-Path -LiteralPath (Join-Path $frontendRoot ".venv\Scripts\python.exe")).Path
}
else {
    $command = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw "Python was not found. Create frontend/.venv or pass -PythonPath."
    }
    $command.Source
}

if (Test-Path -LiteralPath $pidPath) {
    $savedPidText = (Get-Content -Raw -LiteralPath $pidPath).Trim()
    [int]$savedPid = 0
    if ([int]::TryParse($savedPidText, [ref]$savedPid)) {
        $existingProcess = Get-Process -Id $savedPid -ErrorAction SilentlyContinue
        if ($null -ne $existingProcess) {
            Write-Host "Dashboard is already running: http://127.0.0.1:5000" -ForegroundColor Green
            return
        }
    }
    Remove-Item -Force -LiteralPath $pidPath
}

if (-not (Test-Path -LiteralPath (Join-Path $reactRoot "node_modules"))) {
    throw "React dependencies are missing. Run: npm --prefix frontend/code/frontend install"
}

Push-Location $reactRoot
try {
    & npm run build
    if ($LASTEXITCODE -ne 0) { throw "React build failed." }
}
finally {
    Pop-Location
}

$process = Start-Process `
    -FilePath $python `
    -ArgumentList $backendPath `
    -WorkingDirectory $frontendRoot `
    -PassThru `
    -WindowStyle Hidden `
    -RedirectStandardOutput $stdoutPath `
    -RedirectStandardError $stderrPath

$ready = $false
$serverPid = $null
for ($attempt = 0; $attempt -lt 40; $attempt++) {
    if ($process.HasExited) {
        $stderr = if (Test-Path -LiteralPath $stderrPath) {
            Get-Content -Raw -LiteralPath $stderrPath
        }
        else { "" }
        Remove-Item -Force -LiteralPath $pidPath -ErrorAction SilentlyContinue
        throw "Dashboard backend exited during startup. $stderr"
    }
    try {
        $health = Invoke-RestMethod -Uri "http://127.0.0.1:5000/api/health" -TimeoutSec 1
        $candidatePid = [int]$health.pid
        $candidateProcess = Get-CimInstance Win32_Process `
            -Filter "ProcessId = $candidatePid" `
            -ErrorAction SilentlyContinue
        if (
            $health.status -eq "ok" -and
            $null -ne $candidateProcess -and
            [string]$candidateProcess.CommandLine -like "*$backendPath*"
        ) {
            $ready = $true
            $serverPid = $candidatePid
            break
        }
    }
    catch {
        Start-Sleep -Milliseconds 250
    }
}

if (-not $ready) {
    $children = @(
        Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
            Where-Object { $_.ParentProcessId -eq $process.Id }
    )
    foreach ($child in $children) {
        Stop-Process -Id $child.ProcessId -Force -ErrorAction SilentlyContinue
    }
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    Remove-Item -Force -LiteralPath $pidPath -ErrorAction SilentlyContinue
    throw "Dashboard did not become ready on http://127.0.0.1:5000."
}

[System.IO.File]::WriteAllText(
    $pidPath,
    $serverPid.ToString() + [Environment]::NewLine,
    [System.Text.UTF8Encoding]::new($false)
)

Write-Host "Dashboard started: http://127.0.0.1:5000" -ForegroundColor Green
Write-Host "Aggregation was not run. Use aggregate_runs.py whenever you want to refresh the data." -ForegroundColor DarkGray
