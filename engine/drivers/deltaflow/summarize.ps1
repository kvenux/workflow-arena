[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-Cost($Usage, $Pricing) {
    $inputTokens = [double]$Usage.inputTokens
    $cachedTokens = [double]$Usage.cachedInputTokens
    $outputTokens = [double]$Usage.outputTokens
    ((($inputTokens - $cachedTokens) * [double]$Pricing.input) +
        ($cachedTokens * [double]$Pricing.cachedInput) +
        ($outputTokens * [double]$Pricing.output)) / 1000000
}

function Get-Mean($Items, [string]$Property, [int]$Digits = 2) {
    [math]::Round(((@($Items | ForEach-Object { [double]$_.$Property }) | Measure-Object -Average).Average), $Digits)
}

function Get-Ratio($Numerator, $Denominator) {
    if ($null -eq $Numerator -or $null -eq $Denominator -or [double]$Denominator -eq 0) { return $null }
    [math]::Round(([double]$Numerator / [double]$Denominator), 2)
}

function Format-Optional($Value, [int]$Digits = 2) {
    if ($null -eq $Value) { return '-' }
    [math]::Round([double]$Value, $Digits).ToString()
}

function Format-OptionalMillions($Value) {
    if ($null -eq $Value) { return '-' }
    "$([math]::Round(([double]$Value / 1000000), 2))M"
}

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

$runs = foreach ($entry in @($map.candidates)) {
    $metric = @($metrics.runs | Where-Object run_id -eq $entry.run)[0]
    $metadata = Get-Content -Raw -LiteralPath (Join-Path $Root "runs\$($entry.run)\metadata.json") | ConvertFrom-Json
    $scores = foreach ($replicate in 1..([int]$experiment.driverConfig.blindJudgeReplicates)) {
        $path = Join-Path $Root ("evaluation\results\judge-{0:d2}\$($entry.candidate)\judge.final.json" -f $replicate)
        [int](Get-Content -Raw -LiteralPath $path | ConvertFrom-Json).totalScore
    }
    $specCost = Get-Cost $metadata.specAgent.usage $pricing
    $operatorCost = Get-Cost $metadata.operator.usage $pricing
    [pscustomobject]@{
        runId = [string]$entry.run
        candidate = [string]$entry.candidate
        scores = @($scores)
        meanScore = [math]::Round((($scores | Measure-Object -Average).Average), 1)
        testsPassed = @($metadata.focusedTests | Where-Object { [int]$_.exitCode -ne 0 }).Count -eq 0
        implementationMinutes = [math]::Round(([double]$metadata.implementationActiveSeconds / 60), 2)
        specificationMinutes = [math]::Round(([double]$metadata.specificationActiveSeconds / 60), 2)
        operatorMinutes = [math]::Round(([double]$metadata.operatorActiveSeconds / 60), 2)
        grossMinutes = [math]::Round(([double]$metadata.endToEndWallClockSeconds / 60), 2)
        implementationTokens = [long]$metric.candidate_all_session_tokens
        implementationToolCalls = [int]$metric.candidate_all_session_tool_calls
        implementationCredits = [math]::Round([double]$metric.candidate_estimated_cost, 4)
        specificationTokens = [long]$metadata.specAgent.usage.totalTokens
        specificationToolCalls = [int]$metadata.specAgent.toolCalls
        specificationCredits = [math]::Round($specCost, 4)
        operatorTokens = [long]$metadata.operator.usage.totalTokens
        operatorToolCalls = [int]$metadata.operator.toolCalls
        operatorCredits = [math]::Round($operatorCost, 4)
        workflowAgentTokens = [long]$metric.candidate_all_session_tokens + [long]$metadata.specAgent.usage.totalTokens
        workflowAgentToolCalls = [int]$metric.candidate_all_session_tool_calls + [int]$metadata.specAgent.toolCalls
        workflowAgentCredits = [math]::Round(([double]$metric.candidate_estimated_cost + $specCost), 4)
        operatorDecisions = [int]$metadata.operatorDecisionCount
    }
}

$delta = [ordered]@{
    arm = 'DeltaFlow'
    provenance = 'fresh-current-run'
    n = $runs.Count
    meanScore = Get-Mean $runs 'meanScore'
    testsPassed = @($runs | Where-Object testsPassed).Count
    implementationMinutes = Get-Mean $runs 'implementationMinutes'
    specificationMinutes = Get-Mean $runs 'specificationMinutes'
    operatorMinutes = Get-Mean $runs 'operatorMinutes'
    grossMinutes = Get-Mean $runs 'grossMinutes'
    implementationTokens = Get-Mean $runs 'implementationTokens' 0
    specificationTokens = Get-Mean $runs 'specificationTokens' 0
    workflowAgentTokens = Get-Mean $runs 'workflowAgentTokens' 0
    implementationToolCalls = Get-Mean $runs 'implementationToolCalls' 1
    specificationToolCalls = Get-Mean $runs 'specificationToolCalls' 1
    workflowAgentToolCalls = Get-Mean $runs 'workflowAgentToolCalls' 1
    implementationCredits = Get-Mean $runs 'implementationCredits'
    specificationCredits = Get-Mean $runs 'specificationCredits'
    workflowAgentCredits = Get-Mean $runs 'workflowAgentCredits'
    operatorTokens = Get-Mean $runs 'operatorTokens' 0
    operatorToolCalls = Get-Mean $runs 'operatorToolCalls' 1
    operatorCredits = Get-Mean $runs 'operatorCredits'
    operatorDecisions = Get-Mean $runs 'operatorDecisions' 1
}

$hasDirectBare = $experiment.driverConfig.PSObject.Properties.Name -contains 'historicalBareReport'
$hasDirectL0 = $experiment.driverConfig.PSObject.Properties.Name -contains 'historicalL0Report'
if ($hasDirectBare) {
    $barePath = Join-Path $workspace ([string]$experiment.driverConfig.historicalBareReport)
    $bareReport = Get-Content -Raw -LiteralPath $barePath | ConvertFrom-Json
    $bareSource = @($bareReport.groups | Where-Object arm -eq 'B')[0]
    $bare = [ordered]@{
        arm = 'Bare'; provenance = 'historical-frozen-cross-batch'; n = [int]$bareSource.n
        meanScore = [double]$bareSource.meanScore; testsPassed = 0
        implementationMinutes = [math]::Round(([double]$bareSource.meanWallSeconds / 60), 2)
        workflowAgentTokens = [double]$bareSource.meanTokens
        workflowAgentToolCalls = [double]$bareSource.meanToolCalls
        workflowAgentCredits = [double]$bareSource.meanCredits
        operatorMinutes = 0; operatorTokens = 0; operatorCredits = 0
    }
}
else {
    $economicsPath = Join-Path $workspace ([string]$experiment.driverConfig.historicalEconomicsReport)
    $taskKey = ([string]$task.id).Replace('-', '_')
    $bareSource = @(Import-Csv -LiteralPath $economicsPath | Where-Object { $_.capability -eq 'bare' -and $_.task -eq $taskKey })
    if ($bareSource.Count -ne 1) { throw "Expected one historical Bare row for $($task.id), found $($bareSource.Count)." }
    $bareRow = $bareSource[0]
    $bare = [ordered]@{
        arm = 'Bare'; provenance = 'historical-frozen-cross-batch-aggregate'; n = [int]$bareRow.n
        meanScore = [double]$bareRow.score; testsPassed = $null
        implementationMinutes = [double]$bareRow.minutes_per_run
        workflowAgentTokens = [double]$bareRow.candidate_tokens_per_run
        workflowAgentToolCalls = $null; workflowAgentCredits = $null
        operatorMinutes = 0; operatorTokens = 0; operatorCredits = 0
    }
}

if ($hasDirectL0) {
    $l0Path = Join-Path $workspace ([string]$experiment.driverConfig.historicalL0Report)
    $l0Report = Get-Content -Raw -LiteralPath $l0Path | ConvertFrom-Json
    $l0Source = @($l0Report.matrixSpecArms | Where-Object arm -eq 'L0')[0]
}
else {
    $matrixPath = Join-Path $workspace ([string]$experiment.driverConfig.historicalMatrixReport)
    $matrixReport = Get-Content -Raw -LiteralPath $matrixPath | ConvertFrom-Json
    $taskSource = @($matrixReport.tasks | Where-Object task -eq ([string]$task.id))
    if ($taskSource.Count -ne 1) { throw "Expected one historical MatrixSpec task row for $($task.id), found $($taskSource.Count)." }
    $l0Source = @($taskSource[0].cells | Where-Object code -eq 'L0')[0]
}
$l0 = [ordered]@{
    arm = 'MatrixSpec L0'; provenance = 'historical-frozen-cross-batch'; n = [int]$l0Source.n
    meanScore = [double]$l0Source.blindScore; testsPassed = [int]$l0Source.focusedTestsPassed
    implementationMinutes = [double]$l0Source.activeMinutes
    workflowAgentTokens = [double]$l0Source.tokensPerRun
    workflowAgentToolCalls = [double]$l0Source.toolCallsPerRun
    workflowAgentCredits = [double]$l0Source.creditsPerRun
    operatorMinutes = if ($l0Source.PSObject.Properties.Name -contains 'operatorActiveMinutes') { [double]$l0Source.operatorActiveMinutes } else { $null }
    operatorTokens = if ($l0Source.PSObject.Properties.Name -contains 'operatorTokensPerRun') { [double]$l0Source.operatorTokensPerRun } else { $null }
    operatorCredits = if ($l0Source.PSObject.Properties.Name -contains 'operatorCreditsPerRun') { [double]$l0Source.operatorCreditsPerRun } else { $null }
}

$comparison = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    task = [string]$task.id
    design = 'fresh-deltaflow-vs-historical-frozen-bare-and-l0'
    accounting = [ordered]@{
        primary = 'all non-operator agent work'
        operator = 'reported separately and excluded from workflow token and credit totals'
        deltaflowImplementation = 'fresh Bare session after confirmed spec; specification session excluded from implementation-only column'
        warning = 'Bare and L0 were executed earlier, so comparisons are cross-batch, not a same-batch causal estimate'
    }
    groups = @($bare, $l0, $delta)
    effects = [ordered]@{
        deltaflowMinusBareScore = [math]::Round(([double]$delta.meanScore - [double]$bare.meanScore), 2)
        deltaflowMinusL0Score = [math]::Round(([double]$delta.meanScore - [double]$l0.meanScore), 2)
        deltaflowVsBareAgentTokenRatio = Get-Ratio $delta.workflowAgentTokens $bare.workflowAgentTokens
        deltaflowVsL0AgentTokenRatio = Get-Ratio $delta.workflowAgentTokens $l0.workflowAgentTokens
        deltaflowVsBareAgentToolRatio = Get-Ratio $delta.workflowAgentToolCalls $bare.workflowAgentToolCalls
        deltaflowVsL0AgentToolRatio = Get-Ratio $delta.workflowAgentToolCalls $l0.workflowAgentToolCalls
    }
    deltaflowRuns = @($runs)
}
$jsonPath = Join-Path $Root 'reports\deltaflow-comparison.json'
[IO.File]::WriteAllText($jsonPath, (($comparison | ConvertTo-Json -Depth 12) + "`n"), [Text.UTF8Encoding]::new($false))

$lines = [Collections.Generic.List[string]]::new()
$lines.Add("# DeltaFlow $($task.id) E2E comparison")
$lines.Add('')
$lines.Add('DeltaFlow is fresh. Bare and MatrixSpec L0 are frozen historical results on the same task, commit, model, effort, rubric, and two-judge protocol, but they were not run in the same batch.')
$lines.Add('')
$lines.Add('Primary workflow cost includes every non-operator agent: DeltaFlow spec agent plus implementation agent. GT operator usage is shown separately and excluded.')
$lines.Add('')
$lines.Add('| Arm | Provenance | n | Score | Agent active min/run | Agent tokens/run | Agent tools/run | Agent credits/run | Operator min/run | Operator tokens/run | Tests |')
$lines.Add('|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|')
$bareTests = if ($null -eq $bare.testsPassed) { '-' } else { "$($bare.testsPassed)/$($bare.n)" }
$lines.Add("| Bare | historical frozen | $($bare.n) | $($bare.meanScore) | $($bare.implementationMinutes) | $(Format-OptionalMillions $bare.workflowAgentTokens) | $(Format-Optional $bare.workflowAgentToolCalls 1) | $(Format-Optional $bare.workflowAgentCredits) | 0 | 0 | $bareTests |")
$lines.Add("| MatrixSpec L0 | historical frozen | $($l0.n) | $($l0.meanScore) | $($l0.implementationMinutes) | $(Format-OptionalMillions $l0.workflowAgentTokens) | $(Format-Optional $l0.workflowAgentToolCalls 1) | $(Format-Optional $l0.workflowAgentCredits) | $(Format-Optional $l0.operatorMinutes) | $(Format-OptionalMillions $l0.operatorTokens) | $($l0.testsPassed)/$($l0.n) |")
$lines.Add("| DeltaFlow | fresh | $($delta.n) | $($delta.meanScore) | $([math]::Round($delta.specificationMinutes+$delta.implementationMinutes,2)) | $([math]::Round($delta.workflowAgentTokens/1000000,2))M | $($delta.workflowAgentToolCalls) | $($delta.workflowAgentCredits) | $($delta.operatorMinutes) | $([math]::Round($delta.operatorTokens/1000000,2))M | $($delta.testsPassed)/$($delta.n) |")
$lines.Add('')
$lines.Add('## DeltaFlow stage split')
$lines.Add('')
$lines.Add('| Stage | Active min/run | Tokens/run | Tools/run | Credits/run |')
$lines.Add('|---|---:|---:|---:|---:|')
$lines.Add("| Specification agent | $($delta.specificationMinutes) | $([math]::Round($delta.specificationTokens/1000000,2))M | $($delta.specificationToolCalls) | $($delta.specificationCredits) |")
$lines.Add("| Bare implementation agent | $($delta.implementationMinutes) | $([math]::Round($delta.implementationTokens/1000000,2))M | $($delta.implementationToolCalls) | $($delta.implementationCredits) |")
$lines.Add("| GT operator, excluded | $($delta.operatorMinutes) | $([math]::Round($delta.operatorTokens/1000000,2))M | $($delta.operatorToolCalls) | $($delta.operatorCredits) |")
$lines.Add("| Gross serial wall clock | $($delta.grossMinutes) | - | - | - |")
$lines.Add('')
$lines.Add('## Effects')
$lines.Add('')
$lines.Add("- DeltaFlow minus Bare quality: $($comparison.effects.deltaflowMinusBareScore) points.")
$lines.Add("- DeltaFlow minus MatrixSpec L0 quality: $($comparison.effects.deltaflowMinusL0Score) points.")
$lines.Add("- DeltaFlow non-operator agent tokens: $($comparison.effects.deltaflowVsBareAgentTokenRatio)x Bare and $($comparison.effects.deltaflowVsL0AgentTokenRatio)x L0.")
$lines.Add("- DeltaFlow non-operator agent tool calls: $($comparison.effects.deltaflowVsBareAgentToolRatio)x Bare and $($comparison.effects.deltaflowVsL0AgentToolRatio)x L0.")
$lines.Add('')
$lines.Add('## Per-run evidence')
$lines.Add('')
$lines.Add('| Run | Blind label | Scores | Mean | Spec min | Impl min | Spec tokens | Impl tokens | Operator decisions | Tests |')
$lines.Add('|---|---|---:|---:|---:|---:|---:|---:|---:|---|')
foreach ($run in $runs | Sort-Object runId) {
    $lines.Add("| $($run.runId) | $($run.candidate) | $($run.scores -join ' / ') | $($run.meanScore) | $($run.specificationMinutes) | $($run.implementationMinutes) | $([math]::Round($run.specificationTokens/1000000,2))M | $([math]::Round($run.implementationTokens/1000000,2))M | $($run.operatorDecisions) | $(if($run.testsPassed){'pass'}else{'fail'}) |")
}
$lines.Add('')
$lines.Add('## Evidence boundary')
$lines.Add('')
$lines.Add('- The DeltaFlow spec agent could read only the frozen request, baseline checkout, and behavior-only operator replies. The GT/reference checkout was available only to the operator.')
$lines.Add('- The implementation agent started in a distinct plugin-free CODEX_HOME and clean checkout, received only the frozen delta specification, and had no operator access.')
$lines.Add('- Specification generation is part of DeltaFlow workflow cost. Operator model usage simulates a human product owner and is excluded from agent cost, but retained separately.')
$lines.Add('- Historical Bare and L0 are useful task-matched references, not a same-batch randomized comparison. Model/service drift remains a confounder.')
$markdownPath = Join-Path $Root 'reports\deltaflow-comparison.md'
[IO.File]::WriteAllText($markdownPath, (($lines -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))

[pscustomobject]@{report=(Join-Path $Root 'reports\deltaflow-comparison.md');runs=$runs.Count;status='complete'}
