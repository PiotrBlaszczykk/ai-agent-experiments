[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$')]
    [string]$RunId,

    [string]$PromptPath = "experiment/task.txt",

    [string]$Model = "ollama/qwen3.5:9b",

    [string]$ReportsDirectory,

    [string]$TemplateDirectory,

    [switch]$SkipReset,

    [switch]$ValidateOnly,

    [ValidateRange(5, 3600)]
    [int]$HeartbeatSeconds = 15,

    [ValidateRange(30, 3600)]
    [int]$StartupTimeoutSeconds = 300,

    [ValidateRange(60, 7200)]
    [int]$InactivityTimeoutSeconds = 900
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
$workspaceRoot = (Resolve-Path -LiteralPath (Join-Path $projectRoot "workspace")).Path
$candidateReportsRoot = if ([string]::IsNullOrWhiteSpace($ReportsDirectory)) {
    Join-Path $projectRoot "reports"
}
elseif ([System.IO.Path]::IsPathRooted($ReportsDirectory)) {
    $ReportsDirectory
}
else {
    Join-Path $projectRoot $ReportsDirectory
}
if (-not (Test-Path -LiteralPath $candidateReportsRoot)) {
    New-Item -ItemType Directory -Path $candidateReportsRoot | Out-Null
}
$reportsRoot = (Resolve-Path -LiteralPath $candidateReportsRoot).Path
$candidateTemplateRoot = if ([string]::IsNullOrWhiteSpace($TemplateDirectory)) {
    Join-Path $projectRoot "baseline-template"
}
elseif ([System.IO.Path]::IsPathRooted($TemplateDirectory)) {
    $TemplateDirectory
}
else {
    Join-Path $projectRoot $TemplateDirectory
}
$templateRoot = (Resolve-Path -LiteralPath $candidateTemplateRoot).Path

function Write-JsonLine {
    param(
        [Parameter(Mandatory)]$Value,
        [Parameter(Mandatory)][string]$Path
    )

    $line = $Value | ConvertTo-Json -Depth 10 -Compress
    [System.IO.File]::AppendAllText(
        $Path,
        $line + [Environment]::NewLine,
        $script:utf8NoBom
    )
}

function Get-PortableRelativePath {
    param(
        [Parameter(Mandatory)][string]$BasePath,
        [Parameter(Mandatory)][string]$TargetPath
    )

    $baseFull = [System.IO.Path]::GetFullPath($BasePath)
    $targetFull = [System.IO.Path]::GetFullPath($TargetPath)
    $prefix = $baseFull
    if (-not $prefix.EndsWith([string][System.IO.Path]::DirectorySeparatorChar)) {
        $prefix += [System.IO.Path]::DirectorySeparatorChar
    }

    if ($targetFull.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $targetFull.Substring($prefix.Length).Replace("\", "/")
    }
    return $targetFull.Replace("\", "/")
}

# ProcessStartInfo.ArgumentList is unavailable in Windows PowerShell 5.1.
# Build a Windows command line using CommandLineToArgvW-compatible escaping.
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

if (-not (Test-Path -LiteralPath $reportsRoot)) {
    New-Item -ItemType Directory -Path $reportsRoot | Out-Null
}

if ([string]::IsNullOrWhiteSpace($RunId)) {
    $numbers = @(
        Get-ChildItem -Directory -LiteralPath $reportsRoot -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^run-(\d+)$' } |
            ForEach-Object { [int]$Matches[1] }
    )
    $nextNumber = if ($numbers.Count) {
        [int](($numbers | Measure-Object -Maximum).Maximum) + 1
    }
    else {
        [int]1
    }
    $RunId = "run-{0:D3}" -f ([int]$nextNumber)
}

$reportRoot = Join-Path $reportsRoot $RunId
if (Test-Path -LiteralPath $reportRoot) {
    throw "Report already exists and will not be overwritten: $reportRoot"
}

$candidatePromptPath = if ([System.IO.Path]::IsPathRooted($PromptPath)) {
    $PromptPath
}
else {
    Join-Path $projectRoot $PromptPath
}
$resolvedPromptPath = (Resolve-Path -LiteralPath $candidatePromptPath).Path
$relativePromptPath = Get-PortableRelativePath `
    -BasePath $projectRoot `
    -TargetPath $resolvedPromptPath
# Windows PowerShell 5.1 attaches PSPath and other ETS metadata to strings
# returned by Get-Content. A fresh string cast prevents ConvertTo-Json from
# recursively serializing that metadata instead of the prompt text.
$prompt = [string](Get-Content -Raw -Encoding UTF8 -LiteralPath $resolvedPromptPath)

if ($ValidateOnly) {
    $probeContainerName = "opencode-baseline-$RunId"
    $probeArguments = @(
        "compose", "run", "--rm", "-T", "--name", $probeContainerName,
        "opencode", "run", "--print-logs", "--log-level", "INFO",
        "--format", "json",
        "--model", $Model, $prompt
    )
    $promptEventProbe = [pscustomobject][ordered]@{
        type = "user_prompt"
        timestamp = [long]1
        run_id = $RunId
        model = $Model
        prompt_path = $relativePromptPath
        prompt = $prompt
    }
    $promptJsonProbe = ConvertTo-Json -InputObject $promptEventProbe -Depth 10 -Compress
    [pscustomobject]@{
        status = "OK"
        run_id = $RunId
        model = $Model
        prompt_path = $relativePromptPath
        prompt_json_length = $promptJsonProbe.Length
        native_argument_length = (Join-NativeArguments -Arguments $probeArguments).Length
        reports_directory = $reportsRoot
        template_directory = $templateRoot
    } | ConvertTo-Json
    return
}

if (-not $SkipReset) {
    & (Join-Path $PSScriptRoot "Reset-Workspace.ps1")
}

New-Item -ItemType Directory -Path $reportRoot | Out-Null
$tracePath = Join-Path $reportRoot "trace.jsonl"
$opencodeLogPath = Join-Path $reportRoot "opencode.log"
[System.IO.File]::WriteAllText($tracePath, "", $utf8NoBom)
[System.IO.File]::WriteAllText($opencodeLogPath, "", $utf8NoBom)

$startedAt = [DateTimeOffset]::UtcNow
Write-JsonLine -Path $tracePath -Value ([ordered]@{
    type = "user_prompt"
    timestamp = $startedAt.ToUnixTimeMilliseconds()
    run_id = $RunId
    model = $Model
    prompt_path = $relativePromptPath
    prompt = $prompt
})

$startInfo = [System.Diagnostics.ProcessStartInfo]::new()
$startInfo.FileName = "docker"
$startInfo.WorkingDirectory = $projectRoot
$startInfo.UseShellExecute = $false
$startInfo.RedirectStandardOutput = $true
$startInfo.RedirectStandardError = $true
$startInfo.StandardOutputEncoding = $utf8NoBom
$startInfo.StandardErrorEncoding = $utf8NoBom
$containerName = "opencode-baseline-$RunId"
$dockerArguments = @(
    "compose", "run", "--rm", "-T", "--name", $containerName,
    "opencode", "run", "--print-logs", "--log-level", "INFO",
    "--format", "json",
    "--model", $Model, $prompt
)
$startInfo.Arguments = Join-NativeArguments -Arguments $dockerArguments

Write-Host "Starting OpenCode run $RunId with $Model..."
Write-Host "Live trace: $tracePath"

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$process = [System.Diagnostics.Process]::new()
$process.StartInfo = $startInfo
if (-not $process.Start()) {
    throw "Failed to start Docker/OpenCode."
}
[int]$modelRequestNumber = 0
$providerStreamStarted = $false
$stdoutTask = $process.StandardOutput.ReadLineAsync()
$stderrTask = $process.StandardError.ReadLineAsync()
$stdoutClosed = $false
$stderrClosed = $false
$stderrLines = New-Object 'System.Collections.Generic.List[string]'
$lastActivityAt = [DateTimeOffset]::UtcNow
$nextHeartbeatAt = $lastActivityAt.AddSeconds($HeartbeatSeconds)
$timedOut = $false

try {
    while (-not ($stdoutClosed -and $stderrClosed)) {
        $receivedOutput = $false

        if (-not $stdoutClosed -and $stdoutTask.IsCompleted) {
            $line = $stdoutTask.GetAwaiter().GetResult()
            if ($null -eq $line) {
                $stdoutClosed = $true
            }
            else {
                $receivedOutput = $true
                $lastActivityAt = [DateTimeOffset]::UtcNow
                if (-not [string]::IsNullOrWhiteSpace($line)) {
                    try {
                        $event = $line | ConvertFrom-Json -ErrorAction Stop
                        [System.IO.File]::AppendAllText(
                            $tracePath,
                            $line + [Environment]::NewLine,
                            $utf8NoBom
                        )

                        switch ([string]$event.type) {
                            "step_start" {
                                $modelRequestNumber++
                                Write-Host "[model request $modelRequestNumber] started"
                            }
                            "tool_use" {
                                Write-Host (
                                    "[tool] {0} -> {1}" -f
                                    [string]$event.part.tool,
                                    [string]$event.part.state.status
                                )
                            }
                            "text" {
                                Write-Host "[model] emitted a text response"
                            }
                            "step_finish" {
                                Write-Host ("[model] finish reason: " + [string]$event.part.reason)
                            }
                        }
                    }
                    catch {
                        Write-JsonLine -Path $tracePath -Value ([ordered]@{
                            type = "runner_stdout"
                            timestamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
                            text = $line
                        })
                    }
                }
                $stdoutTask = $process.StandardOutput.ReadLineAsync()
            }
        }

        if (-not $stderrClosed -and $stderrTask.IsCompleted) {
            $stderrLine = $stderrTask.GetAwaiter().GetResult()
            if ($null -eq $stderrLine) {
                $stderrClosed = $true
            }
            else {
                $receivedOutput = $true
                $lastActivityAt = [DateTimeOffset]::UtcNow
                $stderrLines.Add($stderrLine)
                [System.IO.File]::AppendAllText(
                    $opencodeLogPath,
                    $stderrLine + [Environment]::NewLine,
                    $utf8NoBom
                )
                if (-not [string]::IsNullOrWhiteSpace($stderrLine)) {
                    Write-Host "[opencode] $stderrLine" -ForegroundColor DarkYellow
                    if ($stderrLine -match 'message=stream\s+providerID=.+\s+modelID=') {
                        if (-not $providerStreamStarted) {
                            Write-Host "[model] provider stream started; Qwen is now processing the request"
                        }
                        $providerStreamStarted = $true
                    }
                }
                $stderrTask = $process.StandardError.ReadLineAsync()
            }
        }

        $now = [DateTimeOffset]::UtcNow
        $silenceSeconds = ($now - $lastActivityAt).TotalSeconds
        $waitingForOpenCodeStartup = (
            $modelRequestNumber -eq 0 -and -not $providerStreamStarted
        )
        $timeoutSeconds = if ($waitingForOpenCodeStartup) {
            $StartupTimeoutSeconds
        }
        else {
            $InactivityTimeoutSeconds
        }

        if (-not $process.HasExited -and $silenceSeconds -ge $timeoutSeconds) {
            $phase = if ($waitingForOpenCodeStartup) { "startup" } else { "agent activity" }
            Write-Warning (
                "OpenCode $phase timeout after {0:N0}s without output. Stopping $containerName." -f
                $silenceSeconds
            )
            Write-JsonLine -Path $tracePath -Value ([ordered]@{
                type = "runner_timeout"
                timestamp = $now.ToUnixTimeMilliseconds()
                phase = $phase
                silence_seconds = [math]::Round($silenceSeconds, 3)
                container = $containerName
            })
            $timedOut = $true
            & docker stop --time 5 $containerName 2>$null | Out-Null
            break
        }

        if (-not $process.HasExited -and $now -ge $nextHeartbeatAt) {
            $phase = if ($waitingForOpenCodeStartup) {
                "waiting for the first OpenCode/model event"
            }
            elseif ($providerStreamStarted -and $modelRequestNumber -eq 0) {
                "Qwen is processing the first model request"
            }
            else {
                "waiting for more agent output"
            }
            Write-Host (
                "[heartbeat] elapsed {0}; {1}; last output {2:N0}s ago" -f
                $stopwatch.Elapsed.ToString('hh\:mm\:ss'),
                $phase,
                $silenceSeconds
            )
            $nextHeartbeatAt = $now.AddSeconds($HeartbeatSeconds)
        }

        if (-not $receivedOutput) {
            Start-Sleep -Milliseconds 100
        }
    }

    $process.WaitForExit()
}
finally {
    if (-not $process.HasExited) {
        Write-Warning "Stopping unfinished OpenCode container $containerName."
        & docker stop --time 5 $containerName 2>$null | Out-Null
        if (-not $process.WaitForExit(10000)) {
            $process.Kill()
            $process.WaitForExit()
        }
    }
}

$stopwatch.Stop()
$stderrText = $stderrLines -join [Environment]::NewLine
$finishedAt = [DateTimeOffset]::UtcNow
$exitCode = $process.ExitCode

if ($timedOut -and $exitCode -eq 0) {
    $exitCode = 124
}

Write-JsonLine -Path $tracePath -Value ([ordered]@{
    type = "run_finished"
    timestamp = $finishedAt.ToUnixTimeMilliseconds()
    run_id = $RunId
    exit_code = $exitCode
    runtime_seconds = [math]::Round($stopwatch.Elapsed.TotalSeconds, 3)
    runner_stderr = $stderrText.Trim()
})

& (Join-Path $PSScriptRoot "Finalize-RunReport.ps1") `
    -RunId $RunId `
    -ReportsDirectory $reportsRoot `
    -TemplateDirectory $templateRoot `
    -WorkspaceDirectory $workspaceRoot

Write-Host "Run report written outside the OpenCode mount:"
Write-Host "  $reportRoot"
Write-Host "OpenCode exit code: $exitCode"

if ($exitCode -ne 0) {
    exit $exitCode
}
