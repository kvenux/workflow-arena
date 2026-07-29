[CmdletBinding()]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
$workspace = [IO.Path]::GetFullPath((Join-Path $Root '..\..'))
& (Join-Path $workspace 'scripts\summarize.ps1') -RunsPath (Join-Path $Root 'runs') -ReportsPath (Join-Path $Root 'reports')
$metrics = Get-Content -Raw -LiteralPath (Join-Path $Root 'reports\metrics.json') | ConvertFrom-Json
$map = Get-Content -Raw -LiteralPath (Join-Path $Root 'state\blind-map.json') | ConvertFrom-Json
$judgeResults = @()
$rows = foreach ($entry in $map.candidates) {
    $run = @($metrics.runs | Where-Object run_id -eq $entry.run)[0]
    if ($null -eq $run) { throw "Missing metrics for $($entry.run)." }
    $scores = 1..2 | ForEach-Object {
        $path = Join-Path $Root ("evaluation\results\judge-{0:d2}\{1}\judge.final.json" -f $_,$entry.candidate)
        $judge = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
        $judgeResults += $judge
        [int]$judge.totalScore
    }
    [ordered]@{
        runId=[string]$entry.run;anonymousCandidate=[string]$entry.candidate;judgeScores=@($scores)
        meanScore=[math]::Round((($scores|Measure-Object -Average).Average),1);wallSeconds=[double]$run.wall_seconds
        candidateTurns=[int]$run.candidate_turns;operatorQuestions=[int]$run.operator_questions
        candidateAllSessionTokens=[long]$run.candidate_all_session_tokens;candidateToolCalls=[int]$run.candidate_tool_calls
        estimatedCredits=[double]$run.estimated_cost;productFilesChanged=[int]$run.product_files_changed
        productAdditions=[int]$run.product_additions;productDeletions=[int]$run.product_deletions
    }
}
$mean=[math]::Round((($rows.meanScore|Measure-Object -Average).Average),2)
$dimensionMeans = foreach ($name in @($judgeResults.dimensions.name | Sort-Object -Unique)) {
    $values = @($judgeResults.dimensions | Where-Object name -eq $name)
    [ordered]@{
        name = $name
        meanScore = [math]::Round((($values.score | Measure-Object -Average).Average), 2)
        maxScore = [int]$values[0].maxScore
    }
}
$currentGroup = [ordered]@{
    n = 3
    meanScore = $mean
    meanWallSeconds = [math]::Round((($rows.wallSeconds | Measure-Object -Average).Average), 1)
    meanTokens = [math]::Round((($rows.candidateAllSessionTokens | Measure-Object -Average).Average))
    meanToolCalls = [math]::Round((($rows.candidateToolCalls | Measure-Object -Average).Average), 1)
    meanCredits = [math]::Round((($rows.estimatedCredits | Measure-Object -Average).Average), 2)
}
$historicalPath = Join-Path $workspace 'campaigns\eslint-ponytail-full-v1\reports\eslint-comparison.json'
$historical = Get-Content -Raw -LiteralPath $historicalPath | ConvertFrom-Json
$result=[ordered]@{
    schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o');condition='openspec-core';task='eslint-preserve-caught-error'
    source=[ordered]@{repository='Fission-AI/OpenSpec';commit='19d41714c8b790488732687443713e406ef5aeef';version='1.6.0';skills=@('openspec-propose','openspec-apply-change')}
    repetitions=3;blindJudgeReplicates=2;meanScore=$mean;runs=@($rows);dimensionMeans=@($dimensionMeans)
    comparison=[ordered]@{
        caveat='OpenSpec is a fresh campaign; bare and Ponytail are historical controls on the same frozen task, contract, rubric, and two-judge protocol.'
        historicalBare=$historical.groups.historicalBare
        historicalPonytail=$historical.groups.ponytailFull
        openspecCore=$currentGroup
    }
}
$result|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $Root 'reports\openspec-summary.json') -Encoding utf8NoBOM
$lines=@('# ESLint OpenSpec evaluation summary','',"- Mean blind-judge score: **$mean/100** (three runs, two judges per run).",'- Treatment: official OpenSpec v1.6.0 Codex core, `openspec-propose` then `openspec-apply-change`.','', '| Run | Blind label | Judge scores | Mean | Wall time | Operator questions | Candidate tokens | Credits | Diff |','|---|---|---:|---:|---:|---:|---:|---:|---:|')
foreach($row in $rows){$minutes=[math]::Round($row.wallSeconds/60,1);$lines+="| $($row.runId) | $($row.anonymousCandidate) | $($row.judgeScores -join ', ') | $($row.meanScore) | $minutes min | $($row.operatorQuestions) | $($row.candidateAllSessionTokens) | $($row.estimatedCredits) | +$($row.productAdditions)/-$($row.productDeletions) |"}
$lines += @(
    '',
    '## Historical comparison',
    '',
    'Scores use the same frozen task, hidden contract, rubric, and two-judge protocol. OpenSpec is a fresh campaign; bare and Ponytail are historical controls, so process metrics are not a same-batch causal estimate.',
    '',
    '| Condition | Score | Wall seconds | Session tokens | Tool calls | Credits |',
    '|---|---:|---:|---:|---:|---:|',
    "| Historical bare | $($historical.groups.historicalBare.meanScore) | $($historical.groups.historicalBare.meanWallSeconds) | $($historical.groups.historicalBare.meanTokens) | $($historical.groups.historicalBare.meanToolCalls) | $($historical.groups.historicalBare.meanCredits) |",
    "| Historical Ponytail full | $($historical.groups.ponytailFull.meanScore) | $($historical.groups.ponytailFull.meanWallSeconds) | $($historical.groups.ponytailFull.meanTokens) | $($historical.groups.ponytailFull.meanToolCalls) | $($historical.groups.ponytailFull.meanCredits) |",
    "| OpenSpec core | $($currentGroup.meanScore) | $($currentGroup.meanWallSeconds) | $($currentGroup.meanTokens) | $($currentGroup.meanToolCalls) | $($currentGroup.meanCredits) |",
    '',
    '## Dimension means',
    '',
    '| Dimension | Score | Maximum |',
    '|---|---:|---:|'
)
foreach ($dimension in $dimensionMeans) { $lines += "| $($dimension.name) | $($dimension.meanScore) | $($dimension.maxScore) |" }
$lines += @(
    '',
    '## Stable failure pattern',
    '',
    'All three proposal runs asked zero operator questions and independently specified a string-only `errorClassNames` array for direct identifiers using the second argument. That interpretation passed OpenSpec strict validation and the focused repository tests (108 passing), but omitted the hidden contract''s structured `{ name, argumentPosition }` entries, later-wins duplicate handling, non-computed member calls, configurable cause positions, and custom/shadowed `AggregateError` distinction.'
)
$lines|Set-Content -LiteralPath (Join-Path $Root 'reports\openspec-summary.md') -Encoding utf8NoBOM
"Wrote ESLint OpenSpec summary with mean score $mean."
