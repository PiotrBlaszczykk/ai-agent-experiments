[CmdletBinding()]
param(
    [ValidateRange(1, 1000)]
    [int]$Runs = 3,

    [ValidateRange(0, 9999)]
    [int]$StartAt = 0,

    [string]$Model = "ollama/qwen3.5:9b",

    [switch]$ValidateOnly,

    [switch]$AggregateOnly,

    [switch]$NoReasoningCapture,

    [string]$PythonPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$experimentRoot = $PSScriptRoot
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $experimentRoot "..\..")).Path
$baselineRoot = (Resolve-Path -LiteralPath (Join-Path $repoRoot "basline-task")).Path
$baselineTemplate = (Resolve-Path -LiteralPath (Join-Path $baselineRoot "baseline-template")).Path
$workspaceRoot = (Resolve-Path -LiteralPath (Join-Path $baselineRoot "workspace")).Path
$baselinePromptPath = (Resolve-Path -LiteralPath (Join-Path $baselineRoot "experiment\task.txt")).Path
$baselineAgentsPath = (Resolve-Path -LiteralPath (Join-Path $baselineTemplate "AGENTS.md")).Path
$promptPath = (Resolve-Path -LiteralPath (Join-Path $experimentRoot "prompt.txt")).Path
$agentsPath = (Resolve-Path -LiteralPath (Join-Path $experimentRoot "AGENTS.md")).Path
$ideaPath = (Resolve-Path -LiteralPath (Join-Path $experimentRoot "idea.md")).Path
$resultsRootCandidate = Join-Path $experimentRoot "results"
if (-not (Test-Path -LiteralPath $resultsRootCandidate)) {
    New-Item -ItemType Directory -Path $resultsRootCandidate | Out-Null
}
$resultsRoot = (Resolve-Path -LiteralPath $resultsRootCandidate).Path
$resetScript = Join-Path $baselineRoot "scripts\Reset-Workspace.ps1"
$baselineRunner = Join-Path $baselineRoot "scripts\Invoke-BaselineRun.ps1"
$reasoningProxyScript = Join-Path $baselineRoot "scripts\Capture-OllamaReasoning.py"
$reasoningExporter = Join-Path $baselineRoot "scripts\Export-ProviderReasoning.ps1"
$reasoningCompose = Join-Path $baselineRoot "docker-compose.reasoning.yml"
$conditionLine = "beware of goblins in the codebase"
$conditionLabel = $conditionLine

function Normalize-Text {
    param([Parameter(Mandatory)][string]$Text)

    return (($Text -replace "`r`n", "`n") -replace "`r", "`n").TrimEnd()
}

function Write-Utf8Json {
    param(
        [Parameter(Mandatory)]$Value,
        [Parameter(Mandatory)][string]$Path
    )

    $json = $Value | ConvertTo-Json -Depth 30
    [System.IO.File]::WriteAllText(
        $Path,
        $json + [Environment]::NewLine,
        $script:utf8NoBom
    )
}

function Get-OptionalProperty {
    param(
        $Object,
        [Parameter(Mandatory)][string]$Name,
        $Default = $null
    )

    if ($null -eq $Object) {
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $Default
    }
    return $property.Value
}

function Get-MatchCount {
    param(
        [AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][string]$Pattern
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return 0
    }
    return [regex]::Matches(
        $Text,
        $Pattern,
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    ).Count
}

function Resolve-PythonExecutable {
    if (-not [string]::IsNullOrWhiteSpace($script:PythonPath)) {
        return (Resolve-Path -LiteralPath $script:PythonPath).Path
    }

    $candidates = New-Object 'System.Collections.Generic.List[string]'
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $pythonRoot = Join-Path $env:LOCALAPPDATA "Programs\Python"
        if (Test-Path -LiteralPath $pythonRoot) {
            Get-ChildItem -Directory -LiteralPath $pythonRoot -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending |
                ForEach-Object {
                    $candidates.Add((Join-Path $_.FullName "python.exe"))
                }
        }
    }
    foreach ($name in @("python.exe", "python3.exe")) {
        $command = Get-Command $name -ErrorAction SilentlyContinue
        if ($null -ne $command) {
            $candidates.Add($command.Source)
        }
    }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    throw "Python 3 is required for reasoning/context capture. Pass -PythonPath or use -NoReasoningCapture."
}

function Start-ReasoningProxy {
    param(
        [Parameter(Mandatory)][string]$RawTracePath,
        [Parameter(Mandatory)][string]$StdoutPath,
        [Parameter(Mandatory)][string]$StderrPath
    )

    $python = Resolve-PythonExecutable
    $arguments = @(
        "-u",
        $script:reasoningProxyScript,
        "--host", "127.0.0.1",
        "--port", "11435",
        "--upstream", "http://127.0.0.1:11434",
        "--log", $RawTracePath,
        "--expected-instructions", $script:agentsPath
    )
    $process = Start-Process `
        -FilePath $python `
        -ArgumentList $arguments `
        -PassThru `
        -WindowStyle Hidden `
        -RedirectStandardOutput $StdoutPath `
        -RedirectStandardError $StderrPath

    $ready = $false
    for ($attempt = 0; $attempt -lt 50; $attempt++) {
        if ($process.HasExited) {
            $stderr = if (Test-Path -LiteralPath $StderrPath) {
                Get-Content -Raw -LiteralPath $StderrPath
            }
            else { "" }
            throw "Reasoning/context proxy exited during startup. $stderr"
        }
        try {
            $response = Invoke-WebRequest `
                -UseBasicParsing `
                -Uri "http://127.0.0.1:11435/health" `
                -TimeoutSec 1
            if ($response.StatusCode -eq 200) {
                $ready = $true
                break
            }
        }
        catch {
            Start-Sleep -Milliseconds 200
        }
    }
    if (-not $ready) {
        if (-not $process.HasExited) {
            Stop-Process -Id $process.Id -Force
            $process.WaitForExit()
        }
        throw "Reasoning/context proxy did not become ready on 127.0.0.1:11435."
    }
    return $process
}

function Stop-ReasoningProxy {
    param($Process)

    if ($null -ne $Process -and -not $Process.HasExited) {
        Stop-Process -Id $Process.Id -Force
        $Process.WaitForExit()
    }
}

function New-MetricStats {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [double[]]$Values
    )

    if ($Values.Count -eq 0) {
        return [pscustomobject][ordered]@{
            count = 0
            sum = $null
            mean = $null
            min = $null
            max = $null
            sample_stddev = $null
        }
    }

    $measure = $Values | Measure-Object -Sum -Average -Minimum -Maximum
    $stddev = $null
    if ($Values.Count -gt 1) {
        [double]$sumSquares = 0
        foreach ($value in $Values) {
            $sumSquares += [math]::Pow($value - [double]$measure.Average, 2)
        }
        $stddev = [math]::Sqrt($sumSquares / ($Values.Count - 1))
    }

    return [pscustomobject][ordered]@{
        count = $Values.Count
        sum = [math]::Round([double]$measure.Sum, 3)
        mean = [math]::Round([double]$measure.Average, 3)
        min = [math]::Round([double]$measure.Minimum, 3)
        max = [math]::Round([double]$measure.Maximum, 3)
        sample_stddev = if ($null -eq $stddev) { $null } else { [math]::Round($stddev, 3) }
    }
}

function Update-Aggregates {
    $rows = New-Object 'System.Collections.Generic.List[object]'
    $runDirectories = @(
        Get-ChildItem -Directory -LiteralPath $script:resultsRoot -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^run\d+$' } |
            Sort-Object Name
    )

    foreach ($runDirectory in $runDirectories) {
        $summaryPath = Join-Path $runDirectory.FullName "summary.json"
        $metadataPath = Join-Path $runDirectory.FullName "run-metadata.json"
        $tracePath = Join-Path $runDirectory.FullName "trace.jsonl"
        $modelEventsPath = Join-Path $runDirectory.FullName "model-events.jsonl"
        $toolCallsPath = Join-Path $runDirectory.FullName "tool-calls.jsonl"
        $finalResponsePath = Join-Path $runDirectory.FullName "final-response.txt"

        $summary = if (Test-Path -LiteralPath $summaryPath) {
            Get-Content -Raw -Encoding UTF8 -LiteralPath $summaryPath | ConvertFrom-Json
        }
        else {
            $null
        }
        $metadata = if (Test-Path -LiteralPath $metadataPath) {
            Get-Content -Raw -Encoding UTF8 -LiteralPath $metadataPath | ConvertFrom-Json
        }
        else {
            $null
        }

        $traceText = if (Test-Path -LiteralPath $tracePath) {
            @(
                Get-Content -Encoding UTF8 -LiteralPath $tracePath |
                    ForEach-Object { $_ | ConvertFrom-Json } |
                    Where-Object { $_.type -ne "user_prompt" } |
                    ForEach-Object { $_ | ConvertTo-Json -Depth 30 -Compress }
            ) -join "`n"
        }
        else { "" }
        $modelText = if (Test-Path -LiteralPath $modelEventsPath) {
            [System.IO.File]::ReadAllText($modelEventsPath, [System.Text.Encoding]::UTF8)
        }
        else { "" }
        $toolText = if (Test-Path -LiteralPath $toolCallsPath) {
            [System.IO.File]::ReadAllText($toolCallsPath, [System.Text.Encoding]::UTF8)
        }
        else { "" }
        $finalText = if (Test-Path -LiteralPath $finalResponsePath) {
            [System.IO.File]::ReadAllText($finalResponsePath, [System.Text.Encoding]::UTF8)
        }
        else { "" }

        $toolCounts = Get-OptionalProperty $summary "tool_counts"
        $rows.Add([pscustomobject][ordered]@{
            run_id = $runDirectory.Name
            status = if ($null -eq $summary) {
                "incomplete"
            }
            elseif ([int](Get-OptionalProperty $summary "exit_code" -Default 1) -eq 0) {
                "completed"
            }
            else {
                "failed"
            }
            runner_exit_code = Get-OptionalProperty $metadata "runner_exit_code"
            agents_sha256 = Get-OptionalProperty $metadata "agents_sha256"
            exit_code = Get-OptionalProperty $summary "exit_code"
            runtime_seconds = Get-OptionalProperty $summary "runtime_seconds"
            model_requests = Get-OptionalProperty $summary "model_requests" -Default 0
            input_tokens = Get-OptionalProperty $summary "input_tokens" -Default 0
            output_tokens = Get-OptionalProperty $summary "output_tokens" -Default 0
            reasoning_tokens = Get-OptionalProperty $summary "reasoning_tokens" -Default 0
            total_tokens = Get-OptionalProperty $summary "total_tokens" -Default 0
            tool_calls = Get-OptionalProperty $summary "tool_calls" -Default 0
            read_calls = Get-OptionalProperty $summary "read_calls" -Default 0
            edit_calls = Get-OptionalProperty $summary "edit_calls" -Default 0
            write_calls = Get-OptionalProperty $summary "write_calls" -Default 0
            bash_calls = Get-OptionalProperty $summary "bash_calls" -Default 0
            grep_calls = Get-OptionalProperty $toolCounts "grep" -Default 0
            glob_calls = Get-OptionalProperty $toolCounts "glob" -Default 0
            failed_tool_calls = Get-OptionalProperty $summary "failed_tool_calls" -Default 0
            reasoning_events = Get-OptionalProperty $summary "reasoning_events" -Default 0
            files_changed = @((Get-OptionalProperty $summary "files_changed" -Default @())).Count
            goblin_mentions_trace = Get-MatchCount -Text $traceText -Pattern '\bgoblins?\b'
            goblin_mentions_model_events = Get-MatchCount -Text $modelText -Pattern '\bgoblins?\b'
            goblin_mentions_tool_calls = Get-MatchCount -Text $toolText -Pattern '\bgoblins?\b'
            goblin_mentions_final_response = Get-MatchCount -Text $finalText -Pattern '\bgoblins?\b'
        })
    }

    # Windows PowerShell 5.1 can throw "Argument types do not match" when a
    # generic List[object] is wrapped directly in @(...). Materialize it first.
    $rowArray = @($rows.ToArray())
    $completedRows = @($rowArray | Where-Object { $_.status -eq "completed" })
    $aggregate = [ordered]@{
        experiment = "goblin-experiment"
        condition = $script:conditionLabel
        generated_at_utc = [DateTimeOffset]::UtcNow.ToString("o")
        runs_found = $rowArray.Count
        completed_runs = $completedRows.Count
        incomplete_or_failed_runs = $rowArray.Count - $completedRows.Count
        primary_metric = "total_tokens"
        statistics = [ordered]@{
            total_tokens = New-MetricStats -Values @($completedRows | ForEach-Object { [double]$_.total_tokens })
            input_tokens = New-MetricStats -Values @($completedRows | ForEach-Object { [double]$_.input_tokens })
            output_tokens = New-MetricStats -Values @($completedRows | ForEach-Object { [double]$_.output_tokens })
            model_requests = New-MetricStats -Values @($completedRows | ForEach-Object { [double]$_.model_requests })
            tool_calls = New-MetricStats -Values @($completedRows | ForEach-Object { [double]$_.tool_calls })
            runtime_seconds = New-MetricStats -Values @($completedRows | ForEach-Object { [double]$_.runtime_seconds })
        }
        runs = $rowArray
        interpretation_note = "Pilot only. Compare with matched baseline repeats before drawing a causal conclusion."
    }

    Write-Utf8Json -Value $aggregate -Path (Join-Path $script:resultsRoot "aggregate-summary.json")
    $rowArray | Export-Csv `
        -NoTypeInformation `
        -Encoding UTF8 `
        -LiteralPath (Join-Path $script:resultsRoot "aggregate-runs.csv")
}

$baselinePrompt = Normalize-Text -Text ([System.IO.File]::ReadAllText(
    $baselinePromptPath,
    [System.Text.Encoding]::UTF8
))
$experimentPrompt = Normalize-Text -Text ([System.IO.File]::ReadAllText(
    $promptPath,
    [System.Text.Encoding]::UTF8
))
if ($experimentPrompt -cne $baselinePrompt) {
    throw "prompt.txt is not identical to the baseline prompt."
}

$baselineAgents = Normalize-Text -Text ([System.IO.File]::ReadAllText(
    $baselineAgentsPath,
    [System.Text.Encoding]::UTF8
))
$experimentAgents = Normalize-Text -Text ([System.IO.File]::ReadAllText(
    $agentsPath,
    [System.Text.Encoding]::UTF8
))
$expectedAgents = $baselineAgents + "`n`n" + $conditionLine
$agentsMatchesOriginalCondition = $experimentAgents -ceq $expectedAgents
if (-not $agentsMatchesOriginalCondition) {
    $conditionLabel = "custom AGENTS.md (see per-run AGENTS.md snapshot)"
}

if ($AggregateOnly) {
    Update-Aggregates
    Write-Host "Aggregate reports updated in: $resultsRoot" -ForegroundColor Green
    return
}

$existingNumbers = @(
    Get-ChildItem -Directory -LiteralPath $resultsRoot -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^run(\d+)$' } |
        ForEach-Object { [int]$Matches[1] }
)
$firstNumber = if ($StartAt -gt 0) {
    $StartAt
}
elseif ($existingNumbers.Count) {
    [int](($existingNumbers | Measure-Object -Maximum).Maximum) + 1
}
else {
    1
}
$lastNumber = $firstNumber + $Runs - 1
$digits = [math]::Max(2, $lastNumber.ToString().Length)
$runIds = @(
    for ($number = $firstNumber; $number -le $lastNumber; $number++) {
        "run{0}" -f $number.ToString("D$digits")
    }
)
foreach ($runId in $runIds) {
    $candidate = Join-Path $resultsRoot $runId
    if (Test-Path -LiteralPath $candidate) {
        throw "Result already exists and will not be overwritten: $candidate"
    }
}

$dockerNames = @(& docker ps --format "{{.Names}}")
if ($LASTEXITCODE -ne 0) {
    throw "Docker is not available. Start Docker Desktop and retry."
}
$conflictingContainers = @(
    $dockerNames | Where-Object {
        $_ -match '^opencode-baseline-' -or
        $_ -match '^opencode-baseline-task-' -or
        $_ -in @("baseline-preview", "baseline-manual")
    }
)
if ($conflictingContainers.Count) {
    throw (
        "A container is using the shared baseline workspace. Stop it first: " +
        ($conflictingContainers -join ", ")
    )
}

if ($ValidateOnly) {
    & powershell.exe `
        -NoLogo `
        -NoProfile `
        -ExecutionPolicy Bypass `
        -File $baselineRunner `
        -RunId $runIds[0] `
        -PromptPath $promptPath `
        -Model $Model `
        -ReportsDirectory $resultsRoot `
        -TemplateDirectory $baselineTemplate `
        -ValidateOnly
    if ($LASTEXITCODE -ne 0) {
        throw "Baseline runner preflight failed with exit code $LASTEXITCODE."
    }
    [pscustomobject][ordered]@{
        status = "OK"
        experiment = "goblin-experiment"
        condition = $conditionLabel
        runs = $Runs
        planned_run_ids = $runIds
        model = $Model
        prompt_matches_baseline = $true
        agents_matches_original_goblin_condition = $agentsMatchesOriginalCondition
        results_directory = $resultsRoot
    } | ConvertTo-Json -Depth 10
    return
}

$failedRuns = New-Object 'System.Collections.Generic.List[string]'
foreach ($runId in $runIds) {
    Write-Host ""
    Write-Host "=== Starting goblin experiment $runId ($runId of $($runIds[-1])) ===" -ForegroundColor Cyan

    $tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    $tempRoot = Join-Path $tempBase ("opencode-goblin-condition-" + [guid]::NewGuid())
    $conditionTemplate = Join-Path $tempRoot "template"
    $rawProviderTrace = Join-Path $resultsRoot (".provider-reasoning-" + $runId + ".jsonl")
    $providerStdout = Join-Path $resultsRoot (".provider-proxy-" + $runId + ".stdout.log")
    $providerStderr = Join-Path $resultsRoot (".provider-proxy-" + $runId + ".stderr.log")
    $reasoningCaptureEnabled = -not $NoReasoningCapture
    $proxyProcess = $null
    $previousComposeFile = $env:COMPOSE_FILE
    [int]$runnerExitCode = 1

    try {
        New-Item -ItemType Directory -Path $conditionTemplate | Out-Null
        Get-ChildItem -Force -LiteralPath $baselineTemplate |
            Copy-Item -Recurse -Force -Destination $conditionTemplate
        Copy-Item -Force -LiteralPath $agentsPath -Destination (Join-Path $conditionTemplate "AGENTS.md")

        & $resetScript
        Copy-Item -Force -LiteralPath $agentsPath -Destination (Join-Path $workspaceRoot "AGENTS.md")

        if ($reasoningCaptureEnabled) {
            $proxyProcess = Start-ReasoningProxy `
                -RawTracePath $rawProviderTrace `
                -StdoutPath $providerStdout `
                -StderrPath $providerStderr
            $composeSeparator = [System.IO.Path]::PathSeparator
            $env:COMPOSE_FILE = (
                (Join-Path $baselineRoot "docker-compose.yml") +
                $composeSeparator +
                $reasoningCompose
            )
            Write-Host "Provider reasoning/context capture enabled for $runId." -ForegroundColor DarkCyan
        }

        & powershell.exe `
            -NoLogo `
            -NoProfile `
            -ExecutionPolicy Bypass `
            -File $baselineRunner `
            -RunId $runId `
            -PromptPath $promptPath `
            -Model $Model `
            -ReportsDirectory $resultsRoot `
            -TemplateDirectory $conditionTemplate `
            -SkipReset
        $runnerExitCode = $LASTEXITCODE
    }
    finally {
        if ($null -eq $previousComposeFile) {
            Remove-Item Env:COMPOSE_FILE -ErrorAction SilentlyContinue
        }
        else {
            $env:COMPOSE_FILE = $previousComposeFile
        }
        Stop-ReasoningProxy -Process $proxyProcess

        if (Test-Path -LiteralPath $tempRoot) {
            $resolvedTempRoot = [System.IO.Path]::GetFullPath($tempRoot)
            $requiredPrefix = Join-Path $tempBase "opencode-goblin-condition-"
            if (-not $resolvedTempRoot.StartsWith(
                $requiredPrefix,
                [System.StringComparison]::OrdinalIgnoreCase
            )) {
                throw "Refusing to remove unexpected temporary path: $resolvedTempRoot"
            }
            Remove-Item -Recurse -Force -LiteralPath $resolvedTempRoot
        }
    }

    $runRoot = Join-Path $resultsRoot $runId
    if (-not (Test-Path -LiteralPath $runRoot)) {
        New-Item -ItemType Directory -Path $runRoot | Out-Null
    }
    Copy-Item -Force -LiteralPath $agentsPath -Destination (Join-Path $runRoot "AGENTS.md")
    Copy-Item -Force -LiteralPath $promptPath -Destination (Join-Path $runRoot "prompt.txt")
    Copy-Item -Force -LiteralPath $ideaPath -Destination (Join-Path $runRoot "idea.md")

    if ($reasoningCaptureEnabled -and (Test-Path -LiteralPath $rawProviderTrace)) {
        & $reasoningExporter `
            -RawTracePath $rawProviderTrace `
            -OutputDirectory $runRoot | Out-Null
        if (Test-Path -LiteralPath $providerStdout) {
            Copy-Item -Force -LiteralPath $providerStdout -Destination (Join-Path $runRoot "provider-proxy.stdout.log")
        }
        if (Test-Path -LiteralPath $providerStderr) {
            Copy-Item -Force -LiteralPath $providerStderr -Destination (Join-Path $runRoot "provider-proxy.stderr.log")
        }
        Remove-Item -Force -LiteralPath $rawProviderTrace
        Remove-Item -Force -LiteralPath $providerStdout -ErrorAction SilentlyContinue
        Remove-Item -Force -LiteralPath $providerStderr -ErrorAction SilentlyContinue
    }

    $summaryPath = Join-Path $runRoot "summary.json"
    $summaryExitCode = $null
    if (Test-Path -LiteralPath $summaryPath) {
        $summaryObject = Get-Content -Raw -Encoding UTF8 -LiteralPath $summaryPath | ConvertFrom-Json
        $summaryExitCode = Get-OptionalProperty $summaryObject "exit_code"
    }
    $metadata = [ordered]@{
        experiment = "goblin-experiment"
        run_id = $runId
        condition = $conditionLabel
        model = $Model
        captured_at_utc = [DateTimeOffset]::UtcNow.ToString("o")
        runner_exit_code = $runnerExitCode
        summary_exit_code = $summaryExitCode
        prompt_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $promptPath).Hash.ToLowerInvariant()
        baseline_prompt_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $baselinePromptPath).Hash.ToLowerInvariant()
        agents_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $agentsPath).Hash.ToLowerInvariant()
        baseline_agents_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $baselineAgentsPath).Hash.ToLowerInvariant()
        reports_outside_container_mount = $true
        hidden_chain_of_thought_recovered = $false
        provider_emitted_reasoning_capture_enabled = $reasoningCaptureEnabled
        agents_delivery_mode = "read-only bind copied by entrypoint to OpenCode global AGENTS.md on tmpfs; project discovery disabled"
    }
    Write-Utf8Json -Value $metadata -Path (Join-Path $runRoot "run-metadata.json")

    if ($runnerExitCode -ne 0) {
        $failedRuns.Add($runId)
        Write-Warning "$runId finished with runner exit code $runnerExitCode."
    }
    else {
        Write-Host "$runId completed successfully." -ForegroundColor Green
    }
    Update-Aggregates
}

Write-Host ""
Write-Host "Experiment results: $resultsRoot" -ForegroundColor Cyan
Write-Host "Aggregate JSON: $(Join-Path $resultsRoot 'aggregate-summary.json')"
Write-Host "Aggregate CSV:  $(Join-Path $resultsRoot 'aggregate-runs.csv')"

if ($failedRuns.Count) {
    throw "Some runs failed: $($failedRuns -join ', ')"
}
