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
$taskPath = [IO.Path]::GetFullPath((Join-Path $directory ([string]$experiment.taskPack)))
$task = Get-Content -Raw -LiteralPath $taskPath | ConvertFrom-Json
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
        runId = [string]$entry.run
        arm = [string]$planRow.arm
        tool = [string]$planRow.factors.tool
        candidate = [string]$entry.candidate
        scores = @($scores)
        meanScore = [math]::Round((($scores | Measure-Object -Average).Average), 1)
        wallSeconds = [double]$metric.wall_seconds
        tokens = [long]$metric.candidate_all_session_tokens
        toolCalls = [int]$metric.candidate_all_session_tool_calls
        credits = [double]$metric.candidate_estimated_cost
        files = [int]$metric.product_files_changed
        additions = [int]$metric.product_additions
        deletions = [int]$metric.product_deletions
        testsPassed = (@($metadata.focusedTests | Where-Object { [int]$_.exitCode -ne 0 }).Count -eq 0)
        operatorDecisions = [int]$metadata.operatorDecisionCount
    }
}

function Get-Mean($Items, [string]$Property, [int]$Digits = 2) {
    [math]::Round(((@($Items | ForEach-Object { [double]$_.$Property }) | Measure-Object -Average).Average), $Digits)
}

$groups = foreach ($arm in @('B','S','O','G','P')) {
    $items = @($rows | Where-Object arm -eq $arm)
    [ordered]@{
        arm = $arm
        tool = [string]$items[0].tool
        n = $items.Count
        meanScore = Get-Mean $items 'meanScore'
        meanWallSeconds = Get-Mean $items 'wallSeconds' 1
        meanTokens = Get-Mean $items 'tokens' 0
        meanToolCalls = Get-Mean $items 'toolCalls' 1
        meanCredits = Get-Mean $items 'credits'
        meanOperatorDecisions = Get-Mean $items 'operatorDecisions' 1
        meanFiles = Get-Mean $items 'files' 1
        meanAdditions = Get-Mean $items 'additions' 1
        meanDeletions = Get-Mean $items 'deletions' 1
        allTestsPassed = (@($items | Where-Object { -not $_.testsPassed }).Count -eq 0)
    }
}

$comparison = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    design = 'fresh-five-arm-no-matrixspec'
    task = [string]$task.id
    groups = @($groups)
    runs = @($rows)
}
$json = Join-Path $Root 'reports\five-arm-comparison.json'
[IO.File]::WriteAllText($json, (($comparison | ConvertTo-Json -Depth 10) + "`n"), [Text.UTF8Encoding]::new($false))

$lines = @(
    "# $($task.id): five-arm workflow comparison",
    '',
    'All five conditions are fresh, same-batch runs on the same sealed baseline. MatrixSpec is excluded by design.',
    '',
    '| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Questions | Files | Additions | Deletions | Tests |',
    '|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|'
)
foreach ($group in $groups) {
    $testLabel = if ($group.allTestsPassed) { 'pass' } else { 'fail' }
    $lines += "| $($group.arm) | $($group.tool) | $($group.n) | $($group.meanScore) | $($group.meanWallSeconds) | $($group.meanTokens) | $($group.meanToolCalls) | $($group.meanCredits) | $($group.meanOperatorDecisions) | $($group.meanFiles) | $($group.meanAdditions) | $($group.meanDeletions) | $testLabel |"
}
$lines += @('', '## Runs', '', '| Run | Arm | Blind label | Scores | Mean | Questions | Tests |', '|---|---|---|---:|---:|---:|---|')
foreach ($row in $rows | Sort-Object arm,runId) {
    $testLabel = if ($row.testsPassed) { 'pass' } else { 'fail' }
    $lines += "| $($row.runId) | $($row.arm) | $($row.candidate) | $($row.scores -join ', ') | $($row.meanScore) | $($row.operatorDecisions) | $testLabel |"
}
$lines | Set-Content -LiteralPath (Join-Path $Root 'reports\five-arm-comparison.md') -Encoding utf8NoBOM
"Wrote five-arm comparison for $($task.id)."
