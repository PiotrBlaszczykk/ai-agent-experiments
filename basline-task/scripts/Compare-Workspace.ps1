[CmdletBinding()]
param(
    [string]$TemplateDirectory,

    [string]$WorkspaceDirectory
)

$ErrorActionPreference = "Stop"

$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
$templateCandidate = if ([string]::IsNullOrWhiteSpace($TemplateDirectory)) {
    Join-Path $projectRoot "baseline-template"
}
else {
    $TemplateDirectory
}
$workspaceCandidate = if ([string]::IsNullOrWhiteSpace($WorkspaceDirectory)) {
    Join-Path $projectRoot "workspace"
}
else {
    $WorkspaceDirectory
}
$templateRoot = (Resolve-Path -LiteralPath $templateCandidate).Path
$workspaceRoot = (Resolve-Path -LiteralPath $workspaceCandidate).Path

function Get-TreeState([string]$Root) {
    $state = @{}
    $rootFull = [System.IO.Path]::GetFullPath($Root)
    $prefix = $rootFull
    if (-not $prefix.EndsWith([string][System.IO.Path]::DirectorySeparatorChar)) {
        $prefix += [System.IO.Path]::DirectorySeparatorChar
    }

    Get-ChildItem -Recurse -Force -File -LiteralPath $Root | ForEach-Object {
        $fileFull = [System.IO.Path]::GetFullPath($_.FullName)
        if (-not $fileFull.StartsWith(
            $prefix,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            throw "File is outside the compared tree: $fileFull"
        }
        $relative = $fileFull.Substring($prefix.Length).Replace("\", "/")
        if (
            $relative -match '(^|/)(node_modules|__pycache__|\.pytest_cache)(/|$)' -or
            $relative -match '\.pyc$|\.sqlite3$'
        ) {
            return
        }
        $state[$relative] = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash
    }
    return $state
}

$baseline = Get-TreeState $templateRoot
$current = Get-TreeState $workspaceRoot
$paths = @($baseline.Keys + $current.Keys | Sort-Object -Unique)

$changes = foreach ($path in $paths) {
    if (-not $baseline.ContainsKey($path)) {
        [pscustomobject]@{ status = "added"; path = $path }
    }
    elseif (-not $current.ContainsKey($path)) {
        [pscustomobject]@{ status = "deleted"; path = $path }
    }
    elseif ($baseline[$path] -ne $current[$path]) {
        [pscustomobject]@{ status = "modified"; path = $path }
    }
}

$changeArray = @($changes)
if ($changeArray.Count -eq 0) {
    Write-Output "[]"
}
else {
    ConvertTo-Json -InputObject $changeArray
}
