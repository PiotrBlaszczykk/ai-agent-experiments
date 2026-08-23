[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"

$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
$templateRoot = (Resolve-Path -LiteralPath (Join-Path $projectRoot "baseline-template")).Path
$workspaceRoot = (Resolve-Path -LiteralPath (Join-Path $projectRoot "workspace")).Path
$expectedWorkspace = [System.IO.Path]::GetFullPath((Join-Path $projectRoot "workspace"))

if ($workspaceRoot -ne $expectedWorkspace) {
    throw "Refusing to reset unexpected workspace path: $workspaceRoot"
}

if (-not $workspaceRoot.StartsWith($projectRoot + [System.IO.Path]::DirectorySeparatorChar)) {
    throw "Workspace is outside the baseline project: $workspaceRoot"
}

Get-ChildItem -Force -LiteralPath $workspaceRoot | Remove-Item -Recurse -Force
Copy-Item -Recurse -Force -Path (Join-Path $templateRoot "*") -Destination $workspaceRoot

Write-Host "Workspace restored from immutable baseline template:"
Write-Host "  $templateRoot"
Write-Host "  -> $workspaceRoot"
