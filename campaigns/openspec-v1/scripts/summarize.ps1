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
    condition = 'openspec-core'
    source = [ordered]@{repository='Fission-AI/OpenSpec';commit='19d41714c8b790488732687443713e406ef5aeef';version='1.6.0';skills=@('openspec-propose','openspec-apply-change')}
    repetitions = 3
    blindJudgeReplicates = 2
    meanScore = $mean
    runs = @($rows)
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Root 'reports\openspec-summary.json') -Encoding utf8NoBOM

$lines = @(
    '# OpenSpec evaluation summary',
    '',
    "- Mean blind-judge score: **$mean/100** (three runs, two blind judges per run).",
    '- Source: `Fission-AI/OpenSpec` v1.6.0, pinned commit `19d41714c8b790488732687443713e406ef5aeef`.',
    '- Treatment used the official Codex core path: `openspec-propose` then `openspec-apply-change`.',
    '',
    '| Run | Blind label | Judge scores | Mean | Wall time | Operator decisions | Candidate session tokens | Credits | Diff |',
    '|---|---|---:|---:|---:|---:|---:|---:|---:|'
)
foreach ($row in $rows) {
    $minutes = [math]::Round($row.wallSeconds / 60, 1)
    $lines += "| $($row.runId) | $($row.anonymousCandidate) | $($row.judgeScores -join ', ') | $($row.meanScore) | $minutes min | $($row.operatorQuestions) | $($row.candidateAllSessionTokens) | $($row.estimatedCredits) | +$($row.productAdditions)/-$($row.productDeletions) |"
}
$lines | Set-Content -LiteralPath (Join-Path $Root 'reports\openspec-summary.md') -Encoding utf8NoBOM
"Wrote OpenSpec summary with mean score $mean."
