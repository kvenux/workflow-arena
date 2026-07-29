[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$resolvedExperiment = (Resolve-Path -LiteralPath $ExperimentPath).Path
$directory = Split-Path -Parent $resolvedExperiment
$experiment = Get-Content -Raw -LiteralPath $resolvedExperiment | ConvertFrom-Json
$workspace = [IO.Path]::GetFullPath((Join-Path $directory ([string]$experiment.workspaceRoot)))
$pricing = Get-Content -Raw -LiteralPath (Join-Path $workspace 'pricing.json') | ConvertFrom-Json
& (Join-Path $workspace 'scripts\summarize.ps1') -RunsPath (Join-Path $Root 'runs') -ReportsPath (Join-Path $Root 'reports') -InputRatePerMillion ([double]$pricing.input) -CachedInputRatePerMillion ([double]$pricing.cachedInput) -OutputRatePerMillion ([double]$pricing.output) | Out-Null

$metrics = Get-Content -Raw -LiteralPath (Join-Path $Root 'reports\metrics.json') | ConvertFrom-Json
$map = Get-Content -Raw -LiteralPath (Join-Path $Root 'state\blind-map.json') | ConvertFrom-Json
$treatmentRows = foreach ($entry in @($map.candidates)) {
    $metric = @($metrics.runs | Where-Object run_id -eq $entry.run)[0]
    $scores = foreach ($replicate in 1..([int]$experiment.driverConfig.blindJudgeReplicates)) {
        $path = Join-Path $Root ("evaluation\results\judge-{0:d2}\$($entry.candidate)\judge.final.json" -f $replicate)
        [int](Get-Content -Raw -LiteralPath $path | ConvertFrom-Json).totalScore
    }
    $metadata = Get-Content -Raw -LiteralPath (Join-Path $Root "runs\$($entry.run)\metadata.json") | ConvertFrom-Json
    [pscustomobject]@{runId=[string]$entry.run;candidate=[string]$entry.candidate;scores=@($scores);meanScore=[math]::Round((($scores|Measure-Object -Average).Average),1);wallSeconds=[double]$metric.wall_seconds;tokens=[long]$metric.candidate_all_session_tokens;toolCalls=[int]$metric.candidate_all_session_tool_calls;credits=[double]$metric.candidate_estimated_cost;files=[int]$metric.product_files_changed;additions=[int]$metric.product_additions;deletions=[int]$metric.product_deletions;testsPassed=(@($metadata.focusedTests|Where-Object{[int]$_.exitCode -ne 0}).Count -eq 0)}
}

$controlRoot = Join-Path $workspace ([string]$experiment.driverConfig.historicalControl)
$controlMetrics = Get-Content -Raw -LiteralPath (Join-Path $controlRoot 'reports\metrics.json') | ConvertFrom-Json
$controlScores = Get-Content -Raw -LiteralPath (Join-Path $controlRoot 'evaluation\deblinded-summary.json') | ConvertFrom-Json
$controlRows = foreach ($score in @($controlScores.mapping | Where-Object condition -eq 'without')) {
    $metric = @($controlMetrics.runs | Where-Object run_id -eq $score.run)[0]
    [pscustomobject]@{runId=[string]$score.run;meanScore=[double]$score.meanScore;wallSeconds=[double]$metric.wall_seconds;tokens=[long]$metric.candidate_all_session_tokens;toolCalls=[int]$metric.candidate_all_session_tool_calls;credits=[double]$metric.candidate_estimated_cost;files=[int]$metric.product_files_changed;additions=[int]$metric.product_additions;deletions=[int]$metric.product_deletions;testsPassed=$true}
}

function Get-Mean($Rows, [string]$Property, [int]$Digits = 2) {
    [math]::Round(((@($Rows | ForEach-Object { [double]$_.$Property }) | Measure-Object -Average).Average), $Digits)
}

$groups = [ordered]@{
    historicalBare = [ordered]@{n=$controlRows.Count;meanScore=(Get-Mean $controlRows 'meanScore' 2);meanWallSeconds=(Get-Mean $controlRows 'wallSeconds' 1);meanTokens=(Get-Mean $controlRows 'tokens' 0);meanToolCalls=(Get-Mean $controlRows 'toolCalls' 1);meanCredits=(Get-Mean $controlRows 'credits' 2);meanFiles=(Get-Mean $controlRows 'files' 1);meanAdditions=(Get-Mean $controlRows 'additions' 1);meanDeletions=(Get-Mean $controlRows 'deletions' 1)}
    ponytailFull = [ordered]@{n=$treatmentRows.Count;meanScore=(Get-Mean $treatmentRows 'meanScore' 2);meanWallSeconds=(Get-Mean $treatmentRows 'wallSeconds' 1);meanTokens=(Get-Mean $treatmentRows 'tokens' 0);meanToolCalls=(Get-Mean $treatmentRows 'toolCalls' 1);meanCredits=(Get-Mean $treatmentRows 'credits' 2);meanFiles=(Get-Mean $treatmentRows 'files' 1);meanAdditions=(Get-Mean $treatmentRows 'additions' 1);meanDeletions=(Get-Mean $treatmentRows 'deletions' 1)}
}
$comparison = [ordered]@{schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o');design='fresh-ponytail-vs-historical-bare';task='cli-item-list-fields';source=[ordered]@{repository='DietrichGebert/ponytail';commit='16f29800fd2681bdf24f3eb4ccffe38be3baec6b';treatment='full'};historicalControl=[ordered]@{campaign='forced-bootstrap-v9';runs=@($controlRows.runId);boundary='Historical control: product evidence is directly comparable; time, token, tool-call, and cost differences are not a same-batch causal estimate.'};groups=$groups;scoreDifference=[math]::Round(([double]$groups.ponytailFull.meanScore-[double]$groups.historicalBare.meanScore),2);controlRuns=@($controlRows);treatmentRuns=@($treatmentRows)}
$json = Join-Path $Root 'reports\ponytail-comparison.json'
[IO.File]::WriteAllText($json, (($comparison|ConvertTo-Json -Depth 10)+"`n"), [Text.UTF8Encoding]::new($false))

$lines = @('# Ponytail full evaluation','','Fresh Ponytail-full runs are compared with the valid historical Without runs from `forced-bootstrap-v9`. Product scores share the same frozen task, baseline, model, prompt, tests, and blind-judge contract. Process metrics are historical-control comparisons, not same-batch causal estimates.','',"- Historical bare mean blind score: **$($groups.historicalBare.meanScore)/100**","- Ponytail full mean blind score: **$($groups.ponytailFull.meanScore)/100**","- Score difference: **$($comparison.scoreDifference)**",'', '| Condition | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Files | Additions | Deletions |','|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|',"| Historical bare | $($groups.historicalBare.n) | $($groups.historicalBare.meanScore) | $($groups.historicalBare.meanWallSeconds) | $($groups.historicalBare.meanTokens) | $($groups.historicalBare.meanToolCalls) | $($groups.historicalBare.meanCredits) | $($groups.historicalBare.meanFiles) | $($groups.historicalBare.meanAdditions) | $($groups.historicalBare.meanDeletions) |","| Ponytail full | $($groups.ponytailFull.n) | $($groups.ponytailFull.meanScore) | $($groups.ponytailFull.meanWallSeconds) | $($groups.ponytailFull.meanTokens) | $($groups.ponytailFull.meanToolCalls) | $($groups.ponytailFull.meanCredits) | $($groups.ponytailFull.meanFiles) | $($groups.ponytailFull.meanAdditions) | $($groups.ponytailFull.meanDeletions) |",'','## Ponytail runs','','| Run | Blind label | Scores | Mean | Tests |','|---|---|---:|---:|---|')
foreach($row in $treatmentRows){$lines += "| $($row.runId) | $($row.candidate) | $($row.scores -join ', ') | $($row.meanScore) | $(if($row.testsPassed){'pass'}else{'fail'}) |"}
$lines | Set-Content -LiteralPath (Join-Path $Root 'reports\ponytail-comparison.md') -Encoding utf8NoBOM
"Wrote Ponytail comparison: score difference $($comparison.scoreDifference)."
