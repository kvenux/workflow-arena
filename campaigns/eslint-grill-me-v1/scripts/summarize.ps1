[CmdletBinding()]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
$workspace = [IO.Path]::GetFullPath((Join-Path $Root '..\..'))
& (Join-Path $workspace 'scripts\summarize.ps1') -RunsPath (Join-Path $Root 'runs') -ReportsPath (Join-Path $Root 'reports')

$metrics = Get-Content -Raw -LiteralPath (Join-Path $Root 'reports\metrics.json') | ConvertFrom-Json
$map = Get-Content -Raw -LiteralPath (Join-Path $Root 'state\blind-map.json') | ConvertFrom-Json
$rows = foreach ($entry in $map.candidates) {
    $run = @($metrics.runs | Where-Object run_id -eq $entry.run)[0]
    if ($null -eq $run) { throw "Missing metrics for $($entry.run)." }
    $scores = 1..2 | ForEach-Object {
        $path = Join-Path $Root ("evaluation\results\judge-{0:d2}\{1}\judge.final.json" -f $_, $entry.candidate)
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing judge result: $path" }
        [int](Get-Content -Raw -LiteralPath $path | ConvertFrom-Json).totalScore
    }
    [ordered]@{
        runId = [string]$entry.run
        anonymousCandidate = [string]$entry.candidate
        judgeScores = @($scores)
        meanScore = [math]::Round((($scores | Measure-Object -Average).Average), 1)
        wallSeconds = [double]$run.wall_seconds
        candidateTurns = [int]$run.candidate_turns
        operatorTurns = [int]$run.operator_turns
        operatorQuestions = [int]$run.operator_questions
        candidateAllSessionTokens = [long]$run.candidate_all_session_tokens
        estimatedCredits = [double]$run.estimated_cost
        productFilesChanged = [int]$run.product_files_changed
        productAdditions = [int]$run.product_additions
        productDeletions = [int]$run.product_deletions
    }
}
$mean = [math]::Round((($rows.meanScore | Measure-Object -Average).Average), 1)
$result = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    condition = 'grill-me-eslint'
    source = [ordered]@{repository='mattpocock/skills';commit='ed37663cc5fbef691ddfecd080dff42f7e7e350d';skills=@('grill-me','grilling')}
    repetitions = 3
    blindJudgeReplicates = 2
    meanScore = $mean
    runs = @($rows)
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Root 'reports\grill-me-summary.json') -Encoding utf8NoBOM

$lines = @(
    '# Grill Me evaluation summary',
    '',
    "- Mean blind-judge score: **$mean/100** (three runs, two blind judges per run).",
    '- Source: `mattpocock/skills`, pinned commit `ed37663cc5fbef691ddfecd080dff42f7e7e350d`.',
    '- Treatment loaded only `grill-me` and its required `grilling` primitive.',
    '',
    '| Run | Blind label | Judge scores | Mean | Wall time | Operator decisions | Candidate session tokens | Credits | Diff |',
    '|---|---|---:|---:|---:|---:|---:|---:|---:|'
)
foreach ($row in $rows) {
    $minutes = [math]::Round($row.wallSeconds / 60, 1)
    $lines += "| $($row.runId) | $($row.anonymousCandidate) | $($row.judgeScores -join ', ') | $($row.meanScore) | $minutes min | $($row.operatorQuestions) | $($row.candidateAllSessionTokens) | $($row.estimatedCredits) | +$($row.productAdditions)/-$($row.productDeletions) |"
}
$lines | Set-Content -LiteralPath (Join-Path $Root 'reports\grill-me-summary.md') -Encoding utf8NoBOM
"Wrote Grill Me summary with mean score $mean."
