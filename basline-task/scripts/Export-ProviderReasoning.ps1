[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$RawTracePath,

    [Parameter(Mandatory)]
    [string]$OutputDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$rawTrace = (Resolve-Path -LiteralPath $RawTracePath).Path
if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory | Out-Null
}
$outputRoot = (Resolve-Path -LiteralPath $OutputDirectory).Path
$httpTracePath = Join-Path $outputRoot "provider-http-trace.jsonl"
$reasoningJsonlPath = Join-Path $outputRoot "provider-reasoning.jsonl"
$reasoningTextPath = Join-Path $outputRoot "provider-reasoning.txt"
$summaryPath = Join-Path $outputRoot "provider-reasoning-summary.json"

$events = @(
    Get-Content -Encoding UTF8 -LiteralPath $rawTrace |
        ForEach-Object {
            if (-not [string]::IsNullOrWhiteSpace($_)) {
                $_ | ConvertFrom-Json
            }
        }
)
$requestStarts = @($events | Where-Object { $_.type -eq "provider_request_start" })
$reasoningEvents = @($events | Where-Object { $_.type -eq "provider_reasoning" })
$requestOrder = @(
    $requestStarts |
        Where-Object { $_.path -match '/chat/completions(?:\?|$)' } |
        Select-Object -ExpandProperty request_id
)

$reasoningLines = New-Object 'System.Collections.Generic.List[string]'
$textSections = New-Object 'System.Collections.Generic.List[string]'
$requestsWithReasoning = 0
$totalCharacters = 0
$requestNumber = 0

foreach ($requestId in $requestOrder) {
    $requestNumber++
    $start = $requestStarts | Where-Object { $_.request_id -eq $requestId } | Select-Object -First 1
    $chunks = @($reasoningEvents | Where-Object { $_.request_id -eq $requestId } | Sort-Object sequence)
    $text = ($chunks | ForEach-Object { [string]$_.text }) -join ""
    if ([string]::IsNullOrEmpty($text)) {
        continue
    }

    $requestsWithReasoning++
    $totalCharacters += $text.Length
    $record = [ordered]@{
        type = "provider_reasoning_message"
        request_number = $requestNumber
        request_id = $requestId
        model = $start.model
        think_injected = [bool]$start.think_injected
        chunk_count = $chunks.Count
        character_count = $text.Length
        started_at_utc = $start.timestamp_utc
        reasoning = $text
    }
    $reasoningLines.Add(($record | ConvertTo-Json -Depth 20 -Compress))
    $textSections.Add(
        "===== MODEL REQUEST $requestNumber =====" + [Environment]::NewLine +
        "request_id: $requestId" + [Environment]::NewLine +
        "model: $($start.model)" + [Environment]::NewLine +
        "chunks: $($chunks.Count); characters: $($text.Length)" +
        [Environment]::NewLine + [Environment]::NewLine + $text.Trim()
    )
}

[System.IO.File]::Copy($rawTrace, $httpTracePath, $true)
[System.IO.File]::WriteAllText(
    $reasoningJsonlPath,
    $(if ($reasoningLines.Count) {
        ($reasoningLines -join [Environment]::NewLine) + [Environment]::NewLine
    }
    else { "" }),
    $utf8NoBom
)
[System.IO.File]::WriteAllText(
    $reasoningTextPath,
    $(if ($textSections.Count) {
        ($textSections -join ([Environment]::NewLine + [Environment]::NewLine)) + [Environment]::NewLine
    }
    else {
        "No provider-emitted reasoning was captured." + [Environment]::NewLine
    }),
    $utf8NoBom
)

$summary = [ordered]@{
    capture_layer = "transparent Ollama HTTP proxy"
    capture_source_field = "choices[].delta.reasoning"
    hidden_chain_of_thought_recovered = $false
    provider_emitted_reasoning_captured = $reasoningEvents.Count -gt 0
    model_requests = $requestOrder.Count
    model_requests_with_reasoning = $requestsWithReasoning
    reasoning_chunks = $reasoningEvents.Count
    reasoning_characters = $totalCharacters
    raw_trace_sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $httpTracePath).Hash.ToLowerInvariant()
    generated_at_utc = [DateTimeOffset]::UtcNow.ToString("o")
}
[System.IO.File]::WriteAllText(
    $summaryPath,
    ($summary | ConvertTo-Json -Depth 20) + [Environment]::NewLine,
    $utf8NoBom
)

$summary | ConvertTo-Json -Depth 20
