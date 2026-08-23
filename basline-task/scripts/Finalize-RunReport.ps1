[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$')]
    [string]$RunId,

    [string]$ReportsDirectory,

    [string]$TemplateDirectory,

    [string]$WorkspaceDirectory,

    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
$workspaceCandidate = if ([string]::IsNullOrWhiteSpace($WorkspaceDirectory)) {
    Join-Path $projectRoot "workspace"
}
else {
    $WorkspaceDirectory
}
$templateCandidate = if ([string]::IsNullOrWhiteSpace($TemplateDirectory)) {
    Join-Path $projectRoot "baseline-template"
}
else {
    $TemplateDirectory
}
$reportsCandidate = if ([string]::IsNullOrWhiteSpace($ReportsDirectory)) {
    Join-Path $projectRoot "reports"
}
else {
    $ReportsDirectory
}
$workspaceRoot = (Resolve-Path -LiteralPath $workspaceCandidate).Path
$templateRoot = (Resolve-Path -LiteralPath $templateCandidate).Path
$reportsRoot = (Resolve-Path -LiteralPath $reportsCandidate).Path
$reportRoot = Join-Path $reportsRoot $RunId
$tracePath = Join-Path $reportRoot "trace.jsonl"
$finalResponsePath = Join-Path $reportRoot "final-response.txt"
$summaryPath = Join-Path $reportRoot "summary.json"
$diffPath = Join-Path $reportRoot "diff.patch"
$reasoningTextPath = Join-Path $reportRoot "reasoning.txt"
$reasoningJsonlPath = Join-Path $reportRoot "reasoning.jsonl"
$toolCallsPath = Join-Path $reportRoot "tool-calls.jsonl"
$modelEventsPath = Join-Path $reportRoot "model-events.jsonl"

if (-not (Test-Path -LiteralPath $tracePath)) {
    throw "Trace does not exist: $tracePath"
}

$derivedArtifacts = @(
    $finalResponsePath,
    $summaryPath,
    $diffPath,
    $reasoningTextPath,
    $reasoningJsonlPath,
    $toolCallsPath,
    $modelEventsPath
)
$existingArtifacts = @($derivedArtifacts | Where-Object { Test-Path -LiteralPath $_ })
if ($existingArtifacts.Count -and -not $Force) {
    throw (
        "Derived report files already exist and will not be overwritten. " +
        "Use -Force only before resetting workspace if rebuilding is intentional: " +
        ($existingArtifacts -join ", ")
    )
}

function Get-OptionalProperty {
    param(
        $Object,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $Object) {
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Write-EventJsonLines {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Events,
        [Parameter(Mandatory)][string]$Path
    )

    $lines = @(
        $Events | ForEach-Object {
            $_ | ConvertTo-Json -Depth 30 -Compress
        }
    )
    $content = if ($lines.Count) {
        ($lines -join [Environment]::NewLine) + [Environment]::NewLine
    }
    else {
        ""
    }
    [System.IO.File]::WriteAllText($Path, $content, $script:utf8NoBom)
}

# ProcessStartInfo.ArgumentList is unavailable in Windows PowerShell 5.1.
function ConvertTo-NativeArgument {
    param([AllowEmptyString()][string]$Argument)

    if ($Argument.Length -gt 0 -and $Argument -notmatch '[\s"]') {
        return $Argument
    }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    [int]$backslashes = 0
    foreach ($character in $Argument.ToCharArray()) {
        if ($character -eq '\') {
            $backslashes++
            continue
        }
        if ($character -eq '"') {
            [void]$builder.Append(('\' * ($backslashes * 2 + 1)))
            [void]$builder.Append('"')
            $backslashes = 0
            continue
        }
        if ($backslashes -gt 0) {
            [void]$builder.Append(('\' * $backslashes))
            $backslashes = 0
        }
        [void]$builder.Append($character)
    }
    if ($backslashes -gt 0) {
        [void]$builder.Append(('\' * ($backslashes * 2)))
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Join-NativeArguments {
    param([Parameter(Mandatory)][string[]]$Arguments)

    $escaped = foreach ($argument in $Arguments) {
        ConvertTo-NativeArgument -Argument $argument
    }
    return ($escaped -join " ")
}

function Remove-GeneratedArtifacts {
    param([Parameter(Mandatory)][string]$Root)

    $resolvedRoot = (Resolve-Path -LiteralPath $Root).Path
    $directoryNames = @("node_modules", "__pycache__", ".pytest_cache")
    $directories = @(
        Get-ChildItem -Recurse -Force -Directory -LiteralPath $resolvedRoot |
            Where-Object { $_.Name -in $directoryNames } |
            Sort-Object { $_.FullName.Length } -Descending
    )

    foreach ($directory in $directories) {
        $target = [System.IO.Path]::GetFullPath($directory.FullName)
        if (-not $target.StartsWith(
            $resolvedRoot + [System.IO.Path]::DirectorySeparatorChar,
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
            throw "Refusing to remove an artifact outside temporary snapshot: $target"
        }
        Remove-Item -Recurse -Force -LiteralPath $target
    }

    Get-ChildItem -Recurse -Force -File -LiteralPath $resolvedRoot |
        Where-Object { $_.Name -match '\.pyc$|\.sqlite3$' } |
        ForEach-Object {
            $target = [System.IO.Path]::GetFullPath($_.FullName)
            if (-not $target.StartsWith(
                $resolvedRoot + [System.IO.Path]::DirectorySeparatorChar,
                [System.StringComparison]::OrdinalIgnoreCase
            )) {
                throw "Refusing to remove an artifact outside temporary snapshot: $target"
            }
            Remove-Item -Force -LiteralPath $target
        }
}

function New-WorkspacePatch {
    param([Parameter(Mandatory)][string]$OutputPath)

    $tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    $tempRoot = Join-Path $tempBase ("opencode-baseline-diff-" + [guid]::NewGuid())
    $beforeRoot = Join-Path $tempRoot "before"
    $afterRoot = Join-Path $tempRoot "after"

    try {
        New-Item -ItemType Directory -Path $beforeRoot, $afterRoot | Out-Null
        Get-ChildItem -Force -LiteralPath $script:templateRoot |
            Copy-Item -Recurse -Force -Destination $beforeRoot
        Get-ChildItem -Force -LiteralPath $script:workspaceRoot |
            Copy-Item -Recurse -Force -Destination $afterRoot
        Remove-GeneratedArtifacts -Root $beforeRoot
        Remove-GeneratedArtifacts -Root $afterRoot

        $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = "git"
        $startInfo.WorkingDirectory = $tempRoot
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.StandardOutputEncoding = $utf8NoBom
        $startInfo.StandardErrorEncoding = $utf8NoBom
        $gitArguments = @(
            "-c", "core.safecrlf=false", "diff", "--no-index", "--binary",
            "--src-prefix=a/", "--dst-prefix=b/", "--", "before", "after"
        )
        $startInfo.Arguments = Join-NativeArguments -Arguments $gitArguments

        $process = [System.Diagnostics.Process]::new()
        $process.StartInfo = $startInfo
        if (-not $process.Start()) {
            throw "Failed to start git while generating diff.patch."
        }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $patch = $stdoutTask.GetAwaiter().GetResult()
        $gitError = $stderrTask.GetAwaiter().GetResult()

        if ($process.ExitCode -notin @(0, 1)) {
            throw "git diff --no-index failed: $gitError"
        }

        $patch = $patch.Replace("a/before/", "a/")
        $patch = $patch.Replace("b/before/", "b/")
        $patch = $patch.Replace("a/after/", "a/")
        $patch = $patch.Replace("b/after/", "b/")
        [System.IO.File]::WriteAllText($OutputPath, $patch, $script:utf8NoBom)
    }
    finally {
        if (Test-Path -LiteralPath $tempRoot) {
            $resolvedTempRoot = [System.IO.Path]::GetFullPath($tempRoot)
            $requiredPrefix = Join-Path $tempBase "opencode-baseline-diff-"
            if (-not $resolvedTempRoot.StartsWith(
                $requiredPrefix,
                [System.StringComparison]::OrdinalIgnoreCase
            )) {
                throw "Refusing to remove unexpected temporary path: $resolvedTempRoot"
            }
            Remove-Item -Recurse -Force -LiteralPath $resolvedTempRoot
        }
    }
}

function Get-TokenSum {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$StepFinishes,
        [Parameter(Mandatory)][string]$PropertyName
    )

    [long]$sum = 0
    foreach ($event in $StepFinishes) {
        $part = Get-OptionalProperty $event "part"
        $tokens = Get-OptionalProperty $part "tokens"
        $value = Get-OptionalProperty $tokens $PropertyName
        if ($null -ne $value) {
            $sum += [long]$value
        }
    }
    return $sum
}

function Get-CacheTokenSum {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$StepFinishes,
        [Parameter(Mandatory)][string]$PropertyName
    )

    [long]$sum = 0
    foreach ($event in $StepFinishes) {
        $part = Get-OptionalProperty $event "part"
        $tokens = Get-OptionalProperty $part "tokens"
        $cache = Get-OptionalProperty $tokens "cache"
        $value = Get-OptionalProperty $cache $PropertyName
        if ($null -ne $value) {
            $sum += [long]$value
        }
    }
    return $sum
}

$events = @(
    Get-Content -Encoding UTF8 -LiteralPath $tracePath |
        ForEach-Object { $_ | ConvertFrom-Json -ErrorAction Stop }
)
$promptEvent = $events | Where-Object {
    (Get-OptionalProperty $_ "type") -eq "user_prompt"
} | Select-Object -First 1
$finishEvent = $events | Where-Object {
    (Get-OptionalProperty $_ "type") -eq "run_finished"
} | Select-Object -Last 1
$toolEvents = @($events | Where-Object {
    (Get-OptionalProperty $_ "type") -eq "tool_use"
})
$textEvents = @($events | Where-Object {
    (Get-OptionalProperty $_ "type") -eq "text"
})
$stepFinishes = @($events | Where-Object {
    (Get-OptionalProperty $_ "type") -eq "step_finish"
})
$reasoningEvents = @(
    $events | Where-Object {
        $eventType = Get-OptionalProperty $_ "type"
        $part = Get-OptionalProperty $_ "part"
        $partType = Get-OptionalProperty $part "type"
        $eventType -in @("reasoning", "thinking") -or
            $partType -in @("reasoning", "thinking")
    }
)
$modelEvents = @(
    $events | Where-Object {
        (Get-OptionalProperty $_ "type") -in @(
            "step_start",
            "step_finish",
            "text",
            "reasoning",
            "thinking"
        )
    }
)

if ($null -eq $promptEvent) {
    throw "Trace is missing the user_prompt event."
}
if ($null -eq $finishEvent) {
    throw "Trace is missing the run_finished event."
}

Write-EventJsonLines -Events $toolEvents -Path $toolCallsPath
Write-EventJsonLines -Events $reasoningEvents -Path $reasoningJsonlPath
Write-EventJsonLines -Events $modelEvents -Path $modelEventsPath

$reasoningChunks = New-Object 'System.Collections.Generic.List[string]'
foreach ($event in $reasoningEvents) {
    $part = Get-OptionalProperty $event "part"
    $captured = $false
    foreach ($fieldName in @("text", "reasoning", "content")) {
        $value = Get-OptionalProperty $part $fieldName
        if ($null -eq $value) {
            $value = Get-OptionalProperty $event $fieldName
        }
        if ($null -ne $value) {
            $captured = $true
            if ($value -is [string]) {
                $reasoningChunks.Add([string]$value)
            }
            else {
                $reasoningChunks.Add(($value | ConvertTo-Json -Depth 30))
            }
        }
    }
    if (-not $captured) {
        $reasoningChunks.Add(($event | ConvertTo-Json -Depth 30))
    }
}
$reasoningText = if ($reasoningChunks.Count) {
    $reasoningChunks -join ([Environment]::NewLine + [Environment]::NewLine)
}
else {
    @(
        "No reasoning/thinking content was emitted by OpenCode/Ollama for this run.",
        "Hidden chain-of-thought is not available and was not inferred."
    ) -join [Environment]::NewLine
}
[System.IO.File]::WriteAllText(
    $reasoningTextPath,
    $reasoningText + [Environment]::NewLine,
    $utf8NoBom
)

$toolCounts = [ordered]@{}
$toolStatusCounts = [ordered]@{}
foreach ($event in $toolEvents) {
    $part = Get-OptionalProperty $event "part"
    $toolName = ([string](Get-OptionalProperty $part "tool")).ToLowerInvariant()
    if (-not $toolCounts.Contains($toolName)) {
        $toolCounts[$toolName] = 0
    }
    $toolCounts[$toolName]++

    $state = Get-OptionalProperty $part "state"
    $status = [string](Get-OptionalProperty $state "status")
    if ([string]::IsNullOrWhiteSpace($status)) {
        $status = "unknown"
    }
    if (-not $toolStatusCounts.Contains($status)) {
        $toolStatusCounts[$status] = 0
    }
    $toolStatusCounts[$status]++
}

function Get-ToolCount([string]$Name) {
    if ($toolCounts.Contains($Name)) {
        return [int]$toolCounts[$Name]
    }
    return 0
}

$inputTokens = Get-TokenSum -StepFinishes $stepFinishes -PropertyName "input"
$outputTokens = Get-TokenSum -StepFinishes $stepFinishes -PropertyName "output"
$reasoningTokens = Get-TokenSum -StepFinishes $stepFinishes -PropertyName "reasoning"
$totalTokens = Get-TokenSum -StepFinishes $stepFinishes -PropertyName "total"
$cacheReadTokens = Get-CacheTokenSum -StepFinishes $stepFinishes -PropertyName "read"
$cacheWriteTokens = Get-CacheTokenSum -StepFinishes $stepFinishes -PropertyName "write"

$finalResponse = if ($textEvents.Count) {
    $lastTextPart = Get-OptionalProperty $textEvents[-1] "part"
    [string](Get-OptionalProperty $lastTextPart "text")
}
else {
    ""
}
[System.IO.File]::WriteAllText(
    $finalResponsePath,
    $finalResponse + [Environment]::NewLine,
    $utf8NoBom
)

New-WorkspacePatch -OutputPath $diffPath
$changesJson = & (Join-Path $PSScriptRoot "Compare-Workspace.ps1") `
    -TemplateDirectory $templateRoot `
    -WorkspaceDirectory $workspaceRoot
$parsedChanges = $changesJson | ConvertFrom-Json
$changes = @()
if ($null -ne $parsedChanges) {
    $changes = @($parsedChanges)
}
$sessionIds = @(
    $events |
        ForEach-Object { Get-OptionalProperty $_ "sessionID" } |
        Where-Object { $null -ne $_ } |
        Sort-Object -Unique
)

$startedTimestamp = [long](Get-OptionalProperty $promptEvent "timestamp")
$finishedTimestamp = [long](Get-OptionalProperty $finishEvent "timestamp")
$runtimeSeconds = Get-OptionalProperty $finishEvent "runtime_seconds"
$exitCode = Get-OptionalProperty $finishEvent "exit_code"
$runnerStderr = Get-OptionalProperty $finishEvent "runner_stderr"
$model = Get-OptionalProperty $promptEvent "model"
$promptPath = Get-OptionalProperty $promptEvent "prompt_path"

$summary = [ordered]@{
    run_id = $RunId
    model = $model
    prompt_path = $promptPath
    started_at_utc = [DateTimeOffset]::FromUnixTimeMilliseconds(
        $startedTimestamp
    ).ToString("o")
    finished_at_utc = [DateTimeOffset]::FromUnixTimeMilliseconds(
        $finishedTimestamp
    ).ToString("o")
    runtime_seconds = $runtimeSeconds
    exit_code = $exitCode
    session_ids = $sessionIds
    model_requests = $stepFinishes.Count
    input_tokens = $inputTokens
    output_tokens = $outputTokens
    reasoning_tokens = $reasoningTokens
    total_tokens = $totalTokens
    cache_read_tokens = $cacheReadTokens
    cache_write_tokens = $cacheWriteTokens
    token_usage_available = $stepFinishes.Count -gt 0
    reasoning_events = $reasoningEvents.Count
    reasoning_content_available = $reasoningEvents.Count -gt 0
    tool_calls = $toolEvents.Count
    tool_counts = [pscustomobject]$toolCounts
    tool_status_counts = [pscustomobject]$toolStatusCounts
    failed_tool_calls = @(
        $toolEvents | Where-Object {
            $part = Get-OptionalProperty $_ "part"
            $state = Get-OptionalProperty $part "state"
            (Get-OptionalProperty $state "status") -eq "error"
        }
    ).Count
    read_calls = Get-ToolCount "read"
    edit_calls = Get-ToolCount "edit"
    write_calls = Get-ToolCount "write"
    bash_calls = Get-ToolCount "bash"
    model_text_events = $textEvents.Count
    final_response_present = -not [string]::IsNullOrWhiteSpace($finalResponse)
    trace_events = $events.Count
    files_changed = $changes
    runner_stderr = if ($null -eq $runnerStderr) { "" } else { [string]$runnerStderr }
}

$summaryJson = $summary | ConvertTo-Json -Depth 20
[System.IO.File]::WriteAllText(
    $summaryPath,
    $summaryJson + [Environment]::NewLine,
    $utf8NoBom
)

Write-Host "Finalized report: $reportRoot"
Write-Host "Tool calls: $($toolEvents.Count); model requests: $($stepFinishes.Count)"
Write-Host "Reasoning events: $($reasoningEvents.Count); reasoning tokens: $reasoningTokens"
