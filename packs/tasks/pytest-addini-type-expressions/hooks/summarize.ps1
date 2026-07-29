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
$plan = Get-Content -Raw -LiteralPath $PlanPath | ConvertFrom-Json
$workspace = [IO.Path]::GetFullPath((Join-Path $directory ([string]$experiment.workspaceRoot)))
$pricing = Get-Content -Raw -LiteralPath (Join-Path $workspace 'pricing.json') | ConvertFrom-Json
& (Join-Path $workspace 'scripts\summarize.ps1') -RunsPath (Join-Path $Root 'runs') -ReportsPath (Join-Path $Root 'reports') -InputRatePerMillion ([double]$pricing.input) -CachedInputRatePerMillion ([double]$pricing.cachedInput) -OutputRatePerMillion ([double]$pricing.output) | Out-Null

$metrics = Get-Content -Raw -LiteralPath (Join-Path $Root 'reports\metrics.json') | ConvertFrom-Json
$map = Get-Content -Raw -LiteralPath (Join-Path $Root 'state\blind-map.json') | ConvertFrom-Json
$rows = foreach ($entry in @($map.candidates)) {
    $metric = @($metrics.runs | Where-Object run_id -eq $entry.run)[0]
    $scores = foreach ($replicate in 1..([int]$experiment.driverConfig.blindJudgeReplicates)) {
        $path = Join-Path $Root ("evaluation\results\judge-{0:d2}\$($entry.candidate)\judge.final.json" -f $replicate)
        [int](Get-Content -Raw -LiteralPath $path | ConvertFrom-Json).totalScore
    }
    $metadata = Get-Content -Raw -LiteralPath (Join-Path $Root "runs\$($entry.run)\metadata.json") | ConvertFrom-Json
    [pscustomobject]@{
        runId=[string]$entry.run; candidate=[string]$entry.candidate; scores=@($scores)
        meanScore=[math]::Round((($scores | Measure-Object -Average).Average),1)
        wallSeconds=[double]$metric.wall_seconds; tokens=[long]$metric.candidate_all_session_tokens
        toolCalls=[int]$metric.candidate_all_session_tool_calls; credits=[double]$metric.candidate_estimated_cost
        files=[int]$metric.product_files_changed; additions=[int]$metric.product_additions; deletions=[int]$metric.product_deletions
        testsPassed=(@($metadata.focusedTests | Where-Object {[int]$_.exitCode -ne 0}).Count -eq 0)
    }
}
function Get-Mean($Items, [string]$Property, [int]$Digits = 2) {
    [math]::Round(((@($Items | ForEach-Object { [double]$_.$Property }) | Measure-Object -Average).Average), $Digits)
}
$summary = [ordered]@{
    arm='B'; tool='bare'; n=$rows.Count; meanScore=(Get-Mean $rows 'meanScore')
    meanWallSeconds=(Get-Mean $rows 'wallSeconds' 1); meanTokens=(Get-Mean $rows 'tokens' 0)
    meanToolCalls=(Get-Mean $rows 'toolCalls' 1); meanCredits=(Get-Mean $rows 'credits')
    meanFiles=(Get-Mean $rows 'files' 1); meanAdditions=(Get-Mean $rows 'additions' 1); meanDeletions=(Get-Mean $rows 'deletions' 1)
    allTestsPassed=(@($rows | Where-Object {-not $_.testsPassed}).Count -eq 0)
}
$comparison = [ordered]@{schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o');design='fresh-bare-only-three-replicates';task='pytest-addini-type-expressions';summary=$summary;runs=@($rows)}
$json = Join-Path $Root 'reports\bare-comparison.json'
[IO.File]::WriteAllText($json, (($comparison | ConvertTo-Json -Depth 10) + "`n"), [Text.UTF8Encoding]::new($false))
$lines = @('# pytest addini type-expressions: bare baseline','','Fresh bare-only runs on the same sealed pytest baseline.','', '| Arm | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Files | Additions | Deletions | Tests |','|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|',"| B | $($summary.n) | $($summary.meanScore) | $($summary.meanWallSeconds) | $($summary.meanTokens) | $($summary.meanToolCalls) | $($summary.meanCredits) | $($summary.meanFiles) | $($summary.meanAdditions) | $($summary.meanDeletions) | $(if($summary.allTestsPassed){'pass'}else{'fail'}) |",'','## Runs','','| Run | Blind label | Scores | Mean | Tests |','|---|---|---:|---:|---|')
foreach ($row in $rows | Sort-Object runId) {
    $lines += "| $($row.runId) | $($row.candidate) | $($row.scores -join ', ') | $($row.meanScore) | $(if($row.testsPassed){'pass'}else{'fail'}) |"
}
$lines | Set-Content -LiteralPath (Join-Path $Root 'reports\bare-comparison.md') -Encoding utf8NoBOM
"Wrote bare-only pytest comparison."
