[CmdletBinding()]
param(
    [string]$OutputJson,
    [string]$OutputMarkdown
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not $OutputJson) { $OutputJson = Join-Path $workspace 'reports\matrixspec-lean-v1-8task.json' }
if (-not $OutputMarkdown) { $OutputMarkdown = Join-Path $workspace 'reports\matrixspec-lean-v1-8task.md' }
$deltaReport = Get-Content -Raw -LiteralPath (Join-Path $workspace 'reports\deltaflow-v3-8task-matrix.json') | ConvertFrom-Json

function Get-Mean($Rows, [string]$Property, [int]$Digits = 2) {
    [math]::Round((@($Rows | ForEach-Object { [double]$_.$Property }) | Measure-Object -Average).Average, $Digits)
}

function Get-Ratio([double]$Numerator, [double]$Denominator) {
    if ($Denominator -eq 0) { return $null }
    [math]::Round($Numerator / $Denominator, 3)
}

$labels = @{
    'cli-item-list-fields' = 'CLI'
    'eslint-preserve-caught-error' = 'ESLint'
    'pytest-plugin-entry-points' = 'pytest plugin'
    'pytest-addini-type-expressions' = 'pytest addini'
    'bat-sanitize' = 'bat'
    'sqlmodel-field-constraints' = 'SQLModel'
    'axum-custom-executor' = 'Axum'
    'prometheus-utf8-negotiation' = 'Prometheus'
}

$verificationOverrides = @{
    'ppln-r3' = 'ambient-inconclusive'
}

$tasks = foreach ($directory in Get-ChildItem -LiteralPath (Join-Path $workspace 'campaigns') -Directory -Filter '*matrixspec-lean-v1' | Sort-Object Name) {
    $task = $directory.Name.Replace('-matrixspec-lean-v1', '')
    $report = Get-Content -Raw -LiteralPath (Join-Path $directory.FullName 'reports\matrixspec-comparison.json') | ConvertFrom-Json
    $historical = @($deltaReport.tasks | Where-Object task -eq $task)[0]
    $runDetails = foreach ($run in @($report.runs)) {
        $runDirectory = Join-Path $directory.FullName "runs\$($run.runId)"
        $operatorDecisions = @(Get-Content -LiteralPath (Join-Path $runDirectory 'operator-decisions.jsonl') -ErrorAction SilentlyContinue).Count
        $state = Get-Content -Raw -LiteralPath (Join-Path $runDirectory 'state.json') | ConvertFrom-Json
        $audit = Get-Content -Raw -LiteralPath (Join-Path $runDirectory 'treatment-audit.json') | ConvertFrom-Json
        $processes = @(Get-Content -LiteralPath (Join-Path $runDirectory 'processes.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
        $specificationSeconds = (@($processes | Where-Object actor -eq 'candidate-spec' | ForEach-Object { [double]$_.durationSeconds }) | Measure-Object -Sum).Sum
        $implementationSeconds = (@($processes | Where-Object actor -eq 'candidate-main' | ForEach-Object { [double]$_.durationSeconds }) | Measure-Object -Sum).Sum
        $verificationState = if ($verificationOverrides.ContainsKey([string]$run.runId)) {
            [string]$verificationOverrides[[string]$run.runId]
        }
        elseif ([bool]$run.focusedTestsPassed) { 'pass-revalidated' }
        else { 'product-failure' }
        [pscustomobject][ordered]@{
            runId = [string]$run.runId
            candidate = [string]$run.candidate
            judgeScores = @($run.judgeScores)
            blindScore = [double]$run.blindScore
            status = [string]$run.status
            auditPassed = [bool]$run.auditPassed
            structuralAuditPassed = (@($audit.findings | Where-Object { $_ -ne 'focused-tests-failed' }).Count -eq 0)
            focusedTestsPassed = [bool]$run.focusedTestsPassed
            verificationState = $verificationState
            specificationTurns = [int]$state.specAgent.turns
            operatorDecisions = $operatorDecisions
            specificationMinutes = [math]::Round($specificationSeconds / 60, 2)
            implementationMinutes = [math]::Round($implementationSeconds / 60, 2)
            agentMinutes = [double]$run.activeMinutes
            operatorMinutes = [double]$run.operatorActiveMinutes
            grossMinutes = [double]$run.grossWallClockMinutes
            specificationTokens = [long]$run.generationUsage.totalTokens
            implementationTokens = [long]$run.usage.totalTokens
            agentTokens = [long]$run.generationUsage.totalTokens + [long]$run.usage.totalTokens
            operatorTokens = [long]$run.operatorUsage.totalTokens
            specificationToolCalls = [int]$run.generationUsage.actionToolCalls
            implementationToolCalls = [int]$run.usage.actionToolCalls
            agentToolCalls = [int]$run.generationUsage.actionToolCalls + [int]$run.usage.actionToolCalls
            operatorToolCalls = [int]$run.operatorUsage.actionToolCalls
            specificationCredits = [double]$run.generationCredits
            implementationCredits = [double]$run.credits
            agentCredits = [math]::Round([double]$run.generationCredits + [double]$run.credits, 2)
            operatorCredits = [double]$run.operatorCredits
            implementationDeltaSpecReads = [int]$audit.implementationDeltaSpecReadCount
        }
    }
    $runDetails = @($runDetails | Sort-Object runId)
    $focusedTestsPassed = @($runDetails | Where-Object focusedTestsPassed).Count
    $focusedTestsProductFailures = @($runDetails | Where-Object verificationState -eq 'product-failure').Count
    $focusedTestsInconclusive = @($runDetails | Where-Object verificationState -eq 'ambient-inconclusive').Count
    [pscustomobject][ordered]@{
        task = $task
        label = $labels[$task]
        n = @($runDetails).Count
        runIds = @($runDetails.runId)
        judgeScores = @($runDetails | ForEach-Object { [ordered]@{runId=$_.runId;scores=@($_.judgeScores);mean=$_.blindScore} })
        leanScore = Get-Mean $runDetails 'blindScore'
        deltaFlowV3Score = [double]$historical.deltaflowScore
        l0Score = [double]$historical.l0Score
        bareScore = [double]$historical.bareScore
        leanMinusDeltaFlowV3 = [math]::Round((Get-Mean $runDetails 'blindScore') - [double]$historical.deltaflowScore, 2)
        leanMinusL0 = [math]::Round((Get-Mean $runDetails 'blindScore') - [double]$historical.l0Score, 2)
        workflowCompleted = @($runDetails | Where-Object status -eq 'completed').Count
        auditsPassed = @($runDetails | Where-Object auditPassed).Count
        structuralAuditsPassed = @($runDetails | Where-Object structuralAuditPassed).Count
        focusedTestsPassed = $focusedTestsPassed
        focusedTestsProductFailures = $focusedTestsProductFailures
        focusedTestsInconclusive = $focusedTestsInconclusive
        verification = "$focusedTestsPassed/$focusedTestsProductFailures/$focusedTestsInconclusive pass/product/inconclusive"
        specificationTurns = Get-Mean $runDetails 'specificationTurns' 1
        operatorDecisions = Get-Mean $runDetails 'operatorDecisions' 1
        specificationMinutes = Get-Mean $runDetails 'specificationMinutes'
        implementationMinutes = Get-Mean $runDetails 'implementationMinutes'
        agentMinutes = Get-Mean $runDetails 'agentMinutes'
        operatorMinutes = Get-Mean $runDetails 'operatorMinutes'
        grossMinutes = Get-Mean $runDetails 'grossMinutes'
        specificationTokens = Get-Mean $runDetails 'specificationTokens' 0
        implementationTokens = Get-Mean $runDetails 'implementationTokens' 0
        agentTokens = Get-Mean $runDetails 'agentTokens' 0
        operatorTokens = Get-Mean $runDetails 'operatorTokens' 0
        specificationToolCalls = Get-Mean $runDetails 'specificationToolCalls' 1
        implementationToolCalls = Get-Mean $runDetails 'implementationToolCalls' 1
        agentToolCalls = Get-Mean $runDetails 'agentToolCalls' 1
        operatorToolCalls = Get-Mean $runDetails 'operatorToolCalls' 1
        specificationCredits = Get-Mean $runDetails 'specificationCredits'
        implementationCredits = Get-Mean $runDetails 'implementationCredits'
        agentCredits = Get-Mean $runDetails 'agentCredits'
        operatorCredits = Get-Mean $runDetails 'operatorCredits'
        implementationDeltaSpecReads = Get-Mean $runDetails 'implementationDeltaSpecReads' 1
        runs = @($runDetails)
    }
}

$macro = [ordered]@{
    taskCount = @($tasks).Count
    leanRuns = (@($tasks | ForEach-Object n) | Measure-Object -Sum).Sum
    leanScore = Get-Mean $tasks 'leanScore'
    deltaFlowV3Score = Get-Mean $tasks 'deltaFlowV3Score'
    l0Score = Get-Mean $tasks 'l0Score'
    bareScore = Get-Mean $tasks 'bareScore'
    leanMinusDeltaFlowV3 = [math]::Round((Get-Mean $tasks 'leanScore') - (Get-Mean $tasks 'deltaFlowV3Score'), 2)
    leanMinusL0 = [math]::Round((Get-Mean $tasks 'leanScore') - (Get-Mean $tasks 'l0Score'), 2)
    leanMinusBare = [math]::Round((Get-Mean $tasks 'leanScore') - (Get-Mean $tasks 'bareScore'), 2)
    workflowCompleted = (@($tasks | ForEach-Object workflowCompleted) | Measure-Object -Sum).Sum
    auditsPassed = (@($tasks | ForEach-Object auditsPassed) | Measure-Object -Sum).Sum
    structuralAuditsPassed = (@($tasks | ForEach-Object structuralAuditsPassed) | Measure-Object -Sum).Sum
    focusedTestsPassed = (@($tasks | ForEach-Object focusedTestsPassed) | Measure-Object -Sum).Sum
    focusedTestsProductFailures = (@($tasks | ForEach-Object focusedTestsProductFailures) | Measure-Object -Sum).Sum
    focusedTestsInconclusive = (@($tasks | ForEach-Object focusedTestsInconclusive) | Measure-Object -Sum).Sum
    agentMinutesPerRun = Get-Mean $tasks 'agentMinutes'
    agentTokensPerRun = Get-Mean $tasks 'agentTokens' 0
    agentToolCallsPerRun = Get-Mean $tasks 'agentToolCalls' 1
    agentCreditsPerRun = Get-Mean $tasks 'agentCredits'
    operatorMinutesPerRun = Get-Mean $tasks 'operatorMinutes'
    operatorTokensPerRun = Get-Mean $tasks 'operatorTokens' 0
    operatorCreditsPerRun = Get-Mean $tasks 'operatorCredits'
    grossMinutesPerRun = Get-Mean $tasks 'grossMinutes'
    specificationMinutesPerRun = Get-Mean $tasks 'specificationMinutes'
    implementationMinutesPerRun = Get-Mean $tasks 'implementationMinutes'
    specificationTokensPerRun = Get-Mean $tasks 'specificationTokens' 0
    implementationTokensPerRun = Get-Mean $tasks 'implementationTokens' 0
}

$comparison = [ordered]@{
    leanVsDeltaFlowV3AgentTokenRatio = Get-Ratio $macro.agentTokensPerRun ([double]$deltaReport.macro.agentTokensPerRun)
    leanVsDeltaFlowV3AgentToolRatio = Get-Ratio $macro.agentToolCallsPerRun ([double]$deltaReport.macro.agentToolCallsPerRun)
    leanVsDeltaFlowV3AgentMinuteRatio = Get-Ratio $macro.agentMinutesPerRun ([double]$deltaReport.macro.agentMinutesPerRun)
    leanVsDeltaFlowV3AgentCreditRatio = Get-Ratio $macro.agentCreditsPerRun ([double]$deltaReport.macro.agentCreditsPerRun)
    leanVsDeltaFlowV3GrossMinuteRatio = Get-Ratio $macro.grossMinutesPerRun ([double]$deltaReport.macro.grossMinutesPerRun)
}

$result = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    workflow = 'MatrixSpec Lean v1'
    model = 'gpt-5.6-terra'
    reasoningEffort = 'high'
    accounting = [ordered]@{
        primary = 'specification agent plus fresh implementation agent'
        operator = 'reported separately and excluded from agent tokens, tools, credits, and active minutes'
        score = 'mean of two blind judges per run, mean of three runs per task, then unweighted task macro mean'
        implementationSession = 'fresh CODEX_HOME and thread; confirmed delta-spec read exactly once'
        comparisonBoundary = 'Lean, DeltaFlow V3, L0, and Bare are n=3 per task; historical arms remain cross-batch references, so score deltas are descriptive rather than causal'
    }
    protocolDeviations = @(
        'CLI terminal archive was recovered after the controller passed the requested id instead of using the CLI-normalized active change id; candidate work and sessions were not rerun.',
        'The global candidate-turn safety cap was raised from 8 to 12 after Prometheus reached the cap on a deterministic heading check; the same spec thread resumed and every recovery turn remains in cost.',
        'Focused-test command plumbing was repaired after candidate completion so cmd.exe did not pass literal quotes in whitespace-free PowerShell -File paths; pre-repair logs are preserved and no candidate implementation was modified.',
        'Pytest TEMP was moved to a fresh short .scratch path after Windows path-length failures; both failed validation attempts are archived as pre-short-temp-* and pre-ultrashort-temp-* evidence, and candidate implementations were not rerun.',
        'pytest-plugin ppln-r3 is classified ambient-inconclusive because its only remaining failure is a Windows pytest cache rename Access Denied error; raw exitCode remains nonzero in focused-tests.json.'
    )
    macro = $macro
    comparison = $comparison
    tasks = @($tasks)
}

[IO.Directory]::CreateDirectory((Split-Path -Parent $OutputJson)) | Out-Null
[IO.File]::WriteAllText($OutputJson, (($result | ConvertTo-Json -Depth 12) + "`n"), [Text.UTF8Encoding]::new($false))

$lines = [Collections.Generic.List[string]]::new()
$lines.Add('# MatrixSpec Lean v1 — 8-task real E2E')
$lines.Add('')
$lines.Add('Lean has three fresh runs on each task. DeltaFlow V3, L0, and Bare are frozen task-matched references with three runs per task; differences remain descriptive because the arms were executed in different batches.')
$lines.Add('')
$lines.Add('Primary cost includes the Lean specification agent and the fresh implementation agent. GT operator usage is excluded and shown separately.')
$lines.Add('')
$lines.Add('| Task | n | Lean run means | Lean | DeltaFlow V3 | L0 | Bare | Focused tests | Agent min | Agent tokens | Agent tools | Agent credits | Operator min | Gross min |')
$lines.Add('|---|---:|---|---:|---:|---:|---:|---|---:|---:|---:|---:|---:|---:|')
foreach ($task in $tasks | Sort-Object task) {
    $runMeans = @($task.runs | ForEach-Object { "$($_.runId)=$($_.blindScore)" }) -join '; '
    $lines.Add("| $($task.label) | $($task.n) | $runMeans | $($task.leanScore) | $($task.deltaFlowV3Score) | $($task.l0Score) | $($task.bareScore) | $($task.verification) | $($task.agentMinutes) | $([math]::Round($task.agentTokens/1000000,2))M | $($task.agentToolCalls) | $($task.agentCredits) | $($task.operatorMinutes) | $($task.grossMinutes) |")
}
$lines.Add('')
$lines.Add('## Macro')
$lines.Add('')
$lines.Add("- Score: Lean $($macro.leanScore), DeltaFlow V3 $($macro.deltaFlowV3Score), L0 $($macro.l0Score), Bare $($macro.bareScore).")
$lines.Add("- Lean minus DeltaFlow V3: $($macro.leanMinusDeltaFlowV3) points; Lean minus L0: $($macro.leanMinusL0) points; Lean minus Bare: $($macro.leanMinusBare) points.")
$lines.Add("- Lean agent cost/run: $($macro.agentMinutesPerRun) active min, $([math]::Round($macro.agentTokensPerRun/1000000,2))M tokens, $($macro.agentToolCallsPerRun) action tool calls, $($macro.agentCreditsPerRun) credits.")
$lines.Add("- Agent phase split/run: specification $($macro.specificationMinutesPerRun) min / $([math]::Round($macro.specificationTokensPerRun/1000000,2))M tokens; implementation $($macro.implementationMinutesPerRun) min / $([math]::Round($macro.implementationTokensPerRun/1000000,2))M tokens.")
$lines.Add("- GT operator excluded: $($macro.operatorMinutesPerRun) min, $([math]::Round($macro.operatorTokensPerRun/1000000,2))M tokens, $($macro.operatorCreditsPerRun) credits/run.")
$lines.Add("- Completion: $($macro.workflowCompleted)/$($macro.leanRuns); structural treatment adoption: $($macro.structuralAuditsPassed)/$($macro.leanRuns).")
$lines.Add("- Focused verification pass/product-failure/inconclusive: $($macro.focusedTestsPassed)/$($macro.focusedTestsProductFailures)/$($macro.focusedTestsInconclusive).")
$lines.Add("- The Lean driver records focused-test failure inside its aggregate audit result, so the unseparated audit field is $($macro.auditsPassed)/$($macro.leanRuns); it is not a structural-adoption failure count.")
$lines.Add("- Mean implementation delta-spec reads/run: $((Get-Mean $tasks 'implementationDeltaSpecReads' 1)).")
$lines.Add('')
$lines.Add('## Lean vs DeltaFlow V3 economics')
$lines.Add('')
$lines.Add("- Agent tokens: $($comparison.leanVsDeltaFlowV3AgentTokenRatio)x.")
$lines.Add("- Agent action tool calls: $($comparison.leanVsDeltaFlowV3AgentToolRatio)x.")
$lines.Add("- Agent active time: $($comparison.leanVsDeltaFlowV3AgentMinuteRatio)x.")
$lines.Add("- Agent credits: $($comparison.leanVsDeltaFlowV3AgentCreditRatio)x.")
$lines.Add("- Gross wall time: $($comparison.leanVsDeltaFlowV3GrossMinuteRatio)x.")
$lines.Add('')
$lines.Add('## Protocol deviations retained in evidence')
$lines.Add('')
foreach ($deviation in $result.protocolDeviations) { $lines.Add("- $deviation") }
[IO.File]::WriteAllText($OutputMarkdown, (($lines -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))

[pscustomobject]@{json=$OutputJson;markdown=$OutputMarkdown;tasks=@($tasks).Count;status='complete'}
