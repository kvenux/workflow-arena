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
    $planRow = @($plan.rows | Where-Object runId -eq $entry.run)[0]
    $metric = @($metrics.runs | Where-Object run_id -eq $entry.run)[0]
    $scores = foreach ($replicate in 1..([int]$experiment.driverConfig.blindJudgeReplicates)) {
        $path = Join-Path $Root ("evaluation\results\judge-{0:d2}\$($entry.candidate)\judge.final.json" -f $replicate)
        [int](Get-Content -Raw -LiteralPath $path | ConvertFrom-Json).totalScore
    }
    $metadata = Get-Content -Raw -LiteralPath (Join-Path $Root "runs\$($entry.run)\metadata.json") | ConvertFrom-Json
    [pscustomobject]@{
        runId=[string]$entry.run; arm=[string]$planRow.arm; tool=[string]$planRow.factors.tool; candidate=[string]$entry.candidate
        scores=@($scores); meanScore=[math]::Round((($scores | Measure-Object -Average).Average),1)
        wallSeconds=[double]$metric.wall_seconds; tokens=[long]$metric.candidate_all_session_tokens
        toolCalls=[int]$metric.candidate_all_session_tool_calls; credits=[double]$metric.candidate_estimated_cost
        files=[int]$metric.product_files_changed; additions=[int]$metric.product_additions; deletions=[int]$metric.product_deletions
        testsPassed=(@($metadata.focusedTests | Where-Object {[int]$_.exitCode -ne 0}).Count -eq 0)
    }
}

function Get-Mean($Items, [string]$Property, [int]$Digits = 2) {
    [math]::Round(((@($Items | ForEach-Object { [double]$_.$Property }) | Measure-Object -Average).Average), $Digits)
}

$armOrder = @('B','S','O','G','P','M0','M1')
$groups = foreach ($arm in $armOrder) {
    $items = @($rows | Where-Object arm -eq $arm)
    [ordered]@{
        arm=$arm; tool=[string]$items[0].tool; n=$items.Count; meanScore=(Get-Mean $items 'meanScore')
        meanWallSeconds=(Get-Mean $items 'wallSeconds' 1); meanTokens=(Get-Mean $items 'tokens' 0)
        meanToolCalls=(Get-Mean $items 'toolCalls' 1); meanCredits=(Get-Mean $items 'credits')
        meanFiles=(Get-Mean $items 'files' 1); meanAdditions=(Get-Mean $items 'additions' 1); meanDeletions=(Get-Mean $items 'deletions' 1)
        allTestsPassed=(@($items | Where-Object {-not $_.testsPassed}).Count -eq 0)
    }
}
$comparison = [ordered]@{schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o');design='fresh-seven-arm-same-batch';task='pytest-plugin-entry-points';groups=@($groups);runs=@($rows)}
$json = Join-Path $Root 'reports\matrix-comparison.json'
[IO.File]::WriteAllText($json, (($comparison | ConvertTo-Json -Depth 10) + "`n"), [Text.UTF8Encoding]::new($false))

$lines = @('# pytest plugin entry-point workflow matrix','','All seven conditions are fresh, same-batch runs on the same sealed pytest baseline.','','Token boundary: session-token and credit metrics cover the recorded Codex candidate sessions. MatrixSpec full-baseline runs also invoked nested `matspec generate` / `opencode` processes whose model usage was not emitted into those Codex JSONL logs, so M1 token and credit figures are lower bounds. Wall time includes recorded retry and recovery intervals.','', '| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Files | Additions | Deletions | Tests |','|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|')
foreach ($group in $groups) {
    $lines += "| $($group.arm) | $($group.tool) | $($group.n) | $($group.meanScore) | $($group.meanWallSeconds) | $($group.meanTokens) | $($group.meanToolCalls) | $($group.meanCredits) | $($group.meanFiles) | $($group.meanAdditions) | $($group.meanDeletions) | $(if($group.allTestsPassed){'pass'}else{'fail'}) |"
}
$lines += @('','## Runs','','| Run | Arm | Blind label | Scores | Mean | Tests |','|---|---|---|---:|---:|---|')
foreach ($row in $rows | Sort-Object arm,runId) {
    $lines += "| $($row.runId) | $($row.arm) | $($row.candidate) | $($row.scores -join ', ') | $($row.meanScore) | $(if($row.testsPassed){'pass'}else{'fail'}) |"
}
$lines | Set-Content -LiteralPath (Join-Path $Root 'reports\matrix-comparison.md') -Encoding utf8NoBOM
"Wrote seven-arm pytest matrix comparison."
