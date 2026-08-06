[CmdletBinding()]
param(
    [string]$OutputJson = '',
    [string]$OutputMarkdown = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $workspace 'engine\drivers\matrixspec-profiled\harness.ps1')

if (-not $OutputJson) { $OutputJson = Join-Path $workspace 'reports\matrixspec-dense-spec-8task-v3.json' }
if (-not $OutputMarkdown) { $OutputMarkdown = Join-Path $workspace 'reports\matrixspec-dense-spec-8task-v3.md' }

$experimentRoot = Join-Path $workspace 'experiments\matrixspec-dense-spec-8task-v3'
$manifests = @(Get-ChildItem -LiteralPath $experimentRoot -Filter '*.json' -File | Sort-Object Name)
if ($manifests.Count -ne 8) { throw "Expected eight manifests; found $($manifests.Count)." }

$pricing = [pscustomobject]@{input=62.5;cachedInput=6.25;output=375.0}
$runs = @()
$orders = @()
$dimensionScores = @()
foreach ($manifestFile in $manifests) {
    $task = $manifestFile.BaseName
    $selectedManifestPath = switch ($task) {
        'bat-sanitize' { Join-Path $workspace 'experiments\matrixspec-dense-spec-bat-retry-v4\experiment.json' }
        'cli-item-list-fields' { Join-Path $workspace 'experiments\matrixspec-dense-spec-cli-retry-v4\experiment.json' }
        'eslint-preserve-caught-error' { Join-Path $workspace 'experiments\matrixspec-dense-spec-eslint-retry-v4\experiment.json' }
        'pytest-plugin-entry-points' { Join-Path $workspace 'experiments\matrixspec-dense-spec-pytest-plugin-retry-v5\experiment.json' }
        default { $manifestFile.FullName }
    }
    $manifest = Read-MatrixJson $selectedManifestPath
    $campaign = Join-Path $workspace ([string]$manifest.driverConfig.campaignRoot)
    $reportPath = Join-Path $campaign 'reports\matrixspec-comparison.json'
    $auditPath = Join-Path $campaign 'reports\treatment-audit.json'
    $orderPath = Join-Path $campaign 'state\run-order.json'
    foreach ($required in @($reportPath,$auditPath,$orderPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Missing completed-campaign evidence: $required" }
    }
    $report = Read-MatrixJson $reportPath
    $audit = Read-MatrixJson $auditPath
    $order = Read-MatrixJson $orderPath
    if (@($report.runs).Count -ne 6) { throw "Expected six report runs for $task; found $(@($report.runs).Count)." }
    if (@($audit.runs).Count -ne 6) { throw "Expected six audit runs for $task; found $(@($audit.runs).Count)." }
    $blindMap = Read-MatrixJson (Join-Path $campaign 'state\blind-map.json')
    $armByRun = @{}
    foreach ($reportRun in @($report.runs)) { $armByRun[[string]$reportRun.runId] = [string]$reportRun.arm }
    $armByCandidate = @{}
    foreach ($entry in @($blindMap.candidates)) { $armByCandidate[[string]$entry.candidate] = $armByRun[[string]$entry.runId] }
    $judgeFiles = @(Get-ChildItem -LiteralPath (Join-Path $campaign 'evaluation\results') -Filter 'judge.final.json' -File -Recurse)
    if ($judgeFiles.Count -ne 12) { throw "Expected twelve judge results for $task; found $($judgeFiles.Count)." }
    foreach ($judgeFile in $judgeFiles) {
        $judgment = Read-MatrixJson $judgeFile.FullName
        foreach ($dimension in @($judgment.dimensions)) {
            $dimensionScores += [pscustomobject]@{
                task=$task
                arm=$armByCandidate[[string]$judgment.candidate]
                dimension=[string]$dimension.name
                score=[double]$dimension.score
                maxScore=[double]$dimension.maxScore
            }
        }
    }
    # A failed treatment audit is an experimental outcome, not missing evidence.
    # Preserve it in the run-level and arm-level adoption counts.
    $orders += [pscustomobject][ordered]@{
        task=$task
        seed=[int]$order.seed
        armOrder=(@($order.order.arm) -join ',')
        runOrder=(@($order.order.runId) -join ',')
    }
    foreach ($run in @($report.runs)) {
        $runRoot = Join-Path $campaign "runs\$($run.runId)"
        $rawRoot = Join-Path $runRoot 'raw-sessions'
        $state = Read-MatrixJson (Join-Path $runRoot 'state.json')
        $processEvents = @()
        $processPath = Join-Path $runRoot 'processes.jsonl'
        if (Test-Path -LiteralPath $processPath -PathType Leaf) {
            $processEvents = @([IO.File]::ReadLines($processPath) | ForEach-Object {
                try { $_ | ConvertFrom-Json } catch { }
            })
        }
        $mainEvents = @($processEvents | Where-Object actor -eq 'candidate-main')
        $reviewEvents = @($processEvents | Where-Object actor -eq 'candidate-review')
        $mainDurationSeconds = if ($mainEvents.Count -gt 0) {
            [double](($mainEvents | Measure-Object durationSeconds -Sum).Sum)
        } else {
            0.0
        }
        $reviewDurationSeconds = if ($reviewEvents.Count -gt 0) {
            [double](($reviewEvents | Measure-Object durationSeconds -Sum).Sum)
        } else {
            0.0
        }
        $usage = Get-MatrixRawSessionUsage $rawRoot @('operator','generation')
        $polling = Get-MatrixPollingNormalizedUsage $rawRoot @('operator','generation') 30
        if ([long]$usage.totalTokens -ne [long]$run.usage.totalTokens) {
            throw "Fresh report/raw-session token mismatch for $($run.runId)."
        }
        $adjustedUsage = [pscustomobject]@{
            inputTokens=[math]::Max(0,[long]$usage.inputTokens-[long]$polling.removedInputTokens)
            cachedInputTokens=[math]::Max(0,[long]$usage.cachedInputTokens-[long]$polling.removedCachedInputTokens)
            outputTokens=[math]::Max(0,[long]$usage.outputTokens-[long]$polling.removedOutputTokens)
        }
        $runs += [pscustomobject][ordered]@{
            task=$task
            arm=[string]$run.arm
            runId=[string]$run.runId
            status=[string]$run.status
            blindScore=[double]$run.blindScore
            auditPassed=[bool]$run.auditPassed
            focusedTestsPassed=[bool]$run.focusedTestsPassed
            activeMinutes=[double]$run.activeMinutes
            candidateTurns=[int]$state.candidate.turns
            reviewAttempts=$reviewEvents.Count
            mainActiveMinutes=[math]::Round(($mainDurationSeconds / 60),2)
            reviewActiveMinutes=[math]::Round(($reviewDurationSeconds / 60),2)
            observedTokens=[long]$usage.totalTokens
            adjustedTokens=[math]::Max(0,[long]$usage.totalTokens-[long]$polling.removedTokens)
            novelTokens=[long]$usage.novelTokens
            actionTools=[long]$usage.actionToolCalls
            rawTools=[long]$usage.toolCalls
            observedWaits=[long]$usage.waitCalls
            normalizedWaits=[math]::Max(0,[long]$usage.waitCalls-[long]$polling.removedWaitCalls)
            observedCredits=(Get-MatrixCredits $usage $pricing)
            adjustedCredits=(Get-MatrixCredits $adjustedUsage $pricing)
        }
    }
}
if ($runs.Count -ne 48) { throw "Expected 48 runs; found $($runs.Count)." }

function Get-Mean($Values, [int]$Digits) {
    [math]::Round((@($Values) | Measure-Object -Average).Average,$Digits)
}

function Get-PercentDelta([double]$Baseline, [double]$Treatment) {
    if ($Baseline -eq 0) { return $null }
    [math]::Round((($Treatment / $Baseline) - 1) * 100,1)
}

$arms = @()
foreach ($group in $runs | Group-Object task,arm) {
    $selected = @($group.Group)
    if ($selected.Count -ne 3) { throw "Expected n=3 for $($group.Name); found $($selected.Count)." }
    $arms += [pscustomobject][ordered]@{
        task=[string]$selected[0].task
        arm=[string]$selected[0].arm
        n=$selected.Count
        blindScore=(Get-Mean $selected.blindScore 2)
        workflowCompleted=@($selected | Where-Object status -eq 'completed').Count
        auditsPassed=@($selected | Where-Object auditPassed).Count
        focusedTestsPassed=@($selected | Where-Object focusedTestsPassed).Count
        activeMinutes=(Get-Mean $selected.activeMinutes 2)
        candidateTurns=(Get-Mean $selected.candidateTurns 1)
        reviewAttempts=(Get-Mean $selected.reviewAttempts 1)
        mainActiveMinutes=(Get-Mean $selected.mainActiveMinutes 2)
        reviewActiveMinutes=(Get-Mean $selected.reviewActiveMinutes 2)
        observedTokens=(Get-Mean $selected.observedTokens 0)
        adjustedTokens=(Get-Mean $selected.adjustedTokens 0)
        novelTokens=(Get-Mean $selected.novelTokens 0)
        actionTools=(Get-Mean $selected.actionTools 1)
        rawTools=(Get-Mean $selected.rawTools 1)
        observedWaits=(Get-Mean $selected.observedWaits 1)
        normalizedWaits=(Get-Mean $selected.normalizedWaits 1)
        observedCredits=(Get-Mean $selected.observedCredits 2)
        adjustedCredits=(Get-Mean $selected.adjustedCredits 2)
    }
}

$effects = @()
foreach ($task in @($arms.task | Sort-Object -Unique)) {
    $l0 = @($arms | Where-Object { $_.task -eq $task -and $_.arm -eq 'L0' })[0]
    $l1 = @($arms | Where-Object { $_.task -eq $task -and $_.arm -eq 'L1' })[0]
    $effects += [pscustomobject][ordered]@{
        task=$task
        scoreDelta=[math]::Round($l1.blindScore-$l0.blindScore,2)
        activePercent=(Get-PercentDelta $l0.activeMinutes $l1.activeMinutes)
        turnPercent=(Get-PercentDelta $l0.candidateTurns $l1.candidateTurns)
        reviewAttemptDelta=[math]::Round($l1.reviewAttempts-$l0.reviewAttempts,1)
        observedTokenPercent=(Get-PercentDelta $l0.observedTokens $l1.observedTokens)
        adjustedTokenPercent=(Get-PercentDelta $l0.adjustedTokens $l1.adjustedTokens)
        novelTokenPercent=(Get-PercentDelta $l0.novelTokens $l1.novelTokens)
        actionToolPercent=(Get-PercentDelta $l0.actionTools $l1.actionTools)
        adjustedCreditPercent=(Get-PercentDelta $l0.adjustedCredits $l1.adjustedCredits)
    }
}

$dimensionEffects = @()
foreach ($group in $dimensionScores | Group-Object task,dimension) {
    $selected = @($group.Group)
    $l0Scores = @($selected | Where-Object arm -eq 'L0' | Select-Object -ExpandProperty score)
    $l1Scores = @($selected | Where-Object arm -eq 'L1' | Select-Object -ExpandProperty score)
    if ($l0Scores.Count -ne 6 -or $l1Scores.Count -ne 6) { throw "Expected six judgments per arm/dimension for $($group.Name)." }
    $l0Mean = Get-Mean $l0Scores 2
    $l1Mean = Get-Mean $l1Scores 2
    $dimensionEffects += [pscustomobject][ordered]@{
        task=[string]$selected[0].task
        dimension=[string]$selected[0].dimension
        maxScore=[double]$selected[0].maxScore
        l0=$l0Mean
        l1=$l1Mean
        delta=[math]::Round($l1Mean-$l0Mean,2)
    }
}

$macro = @()
foreach ($armName in @('L0','L1')) {
    $selected = @($runs | Where-Object arm -eq $armName)
    $macro += [pscustomobject][ordered]@{
        arm=$armName
        tasks=8
        runs=$selected.Count
        blindScore=(Get-Mean $selected.blindScore 2)
        workflowCompleted=@($selected | Where-Object status -eq 'completed').Count
        auditsPassed=@($selected | Where-Object auditPassed).Count
        focusedTestsPassed=@($selected | Where-Object focusedTestsPassed).Count
        activeMinutes=(Get-Mean $selected.activeMinutes 2)
        candidateTurns=(Get-Mean $selected.candidateTurns 1)
        reviewAttempts=(Get-Mean $selected.reviewAttempts 1)
        mainActiveMinutes=(Get-Mean $selected.mainActiveMinutes 2)
        reviewActiveMinutes=(Get-Mean $selected.reviewActiveMinutes 2)
        observedTokens=(Get-Mean $selected.observedTokens 0)
        adjustedTokens=(Get-Mean $selected.adjustedTokens 0)
        novelTokens=(Get-Mean $selected.novelTokens 0)
        actionTools=(Get-Mean $selected.actionTools 1)
        rawTools=(Get-Mean $selected.rawTools 1)
        observedWaits=(Get-Mean $selected.observedWaits 1)
        normalizedWaits=(Get-Mean $selected.normalizedWaits 1)
        observedCredits=(Get-Mean $selected.observedCredits 2)
        adjustedCredits=(Get-Mean $selected.adjustedCredits 2)
    }
}
$macroL0 = @($macro | Where-Object arm -eq 'L0')[0]
$macroL1 = @($macro | Where-Object arm -eq 'L1')[0]
$macroEffect = [ordered]@{
    scoreDelta=[math]::Round($macroL1.blindScore-$macroL0.blindScore,2)
    activePercent=(Get-PercentDelta $macroL0.activeMinutes $macroL1.activeMinutes)
    turnPercent=(Get-PercentDelta $macroL0.candidateTurns $macroL1.candidateTurns)
    reviewAttemptDelta=[math]::Round($macroL1.reviewAttempts-$macroL0.reviewAttempts,1)
    observedTokenPercent=(Get-PercentDelta $macroL0.observedTokens $macroL1.observedTokens)
    adjustedTokenPercent=(Get-PercentDelta $macroL0.adjustedTokens $macroL1.adjustedTokens)
    novelTokenPercent=(Get-PercentDelta $macroL0.novelTokens $macroL1.novelTokens)
    actionToolPercent=(Get-PercentDelta $macroL0.actionTools $macroL1.actionTools)
    adjustedCreditPercent=(Get-PercentDelta $macroL0.adjustedCredits $macroL1.adjustedCredits)
}

$result = [ordered]@{
    schemaVersion=1
    generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    protocol='Four fresh v3 task campaigns plus pre-registered full Bat, CLI, and ESLint v4 and pytest-plugin v5 infrastructure replacements; L0 no baseline versus L1 task-conditioned dense existing-behavior spec; n=3 per task-arm; gpt-5.6-terra high; fixed 30-second polling.'
    costBoundary='Candidate workflow including validator/reviewer; GT operator and baseline generation excluded.'
    abortedEvidenceExcluded=@('matrixspec-dense-spec-8task-v2','bat-sanitize-matrixspec-dense-spec-v3','cli-item-list-fields-matrixspec-dense-spec-v3','eslint-preserve-caught-error-matrixspec-dense-spec-v3','pytest-plugin-entry-points-matrixspec-dense-spec-v3','pytest-plugin-entry-points-matrixspec-dense-spec-v4')
    exclusionDetails=@(
        [ordered]@{campaign='matrixspec-dense-spec-8task-v2';reason='Aborted preflight; no run from this campaign enters the formal sample.'}
        [ordered]@{campaign='bat-sanitize-matrixspec-dense-spec-v3';reason='Superseded by a pre-registered full six-run infrastructure replacement.'}
        [ordered]@{campaign='cli-item-list-fields-matrixspec-dense-spec-v3';reason='Superseded by a pre-registered full six-run infrastructure replacement.'}
        [ordered]@{campaign='eslint-preserve-caught-error-matrixspec-dense-spec-v3';reason='Superseded by a pre-registered full six-run infrastructure replacement.'}
        [ordered]@{campaign='pytest-plugin-entry-points-matrixspec-dense-spec-v3';reason='Superseded by a pre-registered full six-run infrastructure replacement.'}
        [ordered]@{campaign='pytest-plugin-entry-points-matrixspec-dense-spec-v4';reason='Excluded whole-campaign after a successful candidate process wrote its stage sentinel but an orphan Sphinx child retained inherited output streams; replaced by v5 after a worktree-scoped cleanup fix.'}
    )
    runOrders=$orders
    runs=$runs
    arms=$arms
    effects=$effects
    dimensionEffects=$dimensionEffects
    macro=$macro
    macroEffect=$macroEffect
}
Write-MatrixJson $OutputJson $result

$lines = [Collections.Generic.List[string]]::new()
$lines.Add('# MatrixSpec dense-spec eight-task v3')
$lines.Add('')
$lines.Add('Fresh randomized evidence only: four valid v3 task campaigns plus Bat, CLI, and ESLint v4 and pytest-plugin v5 pre-registered full six-run infrastructure replacements, L0 versus L1, three runs per task-arm (48 included candidate trajectories). GT operator and baseline generation are excluded from time/token/tool/credit costs. The aborted v2 preflight and superseded v3/v4 campaigns listed below are excluded.')
$lines.Add('')
$lines.Add('## Macro result')
$lines.Add('')
$lines.Add('| Arm | Score | Workflow | Tests | Turns/run | Reviews/run | Active min/run | Observed tokens/run | 30s-adjusted tokens/run | Novel tokens/run | Action tools/run | Waits observed -> normalized | Credits observed -> adjusted |')
$lines.Add('|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|')
foreach ($row in $macro) {
    $lines.Add("| $($row.arm) | $($row.blindScore) | $($row.workflowCompleted)/$($row.runs) | $($row.focusedTestsPassed)/$($row.runs) | $($row.candidateTurns) | $($row.reviewAttempts) | $($row.activeMinutes) | $([math]::Round($row.observedTokens/1000000,2))M | $([math]::Round($row.adjustedTokens/1000000,2))M | $([math]::Round($row.novelTokens/1000000,2))M | $($row.actionTools) | $($row.observedWaits) -> $($row.normalizedWaits) | $($row.observedCredits) -> $($row.adjustedCredits) |")
}
$lines.Add('')
$lines.Add("L1 - L0: score $($macroEffect.scoreDelta); turns $($macroEffect.turnPercent)%; review attempts $($macroEffect.reviewAttemptDelta); active time $($macroEffect.activePercent)%; observed tokens $($macroEffect.observedTokenPercent)%; 30-second adjusted tokens $($macroEffect.adjustedTokenPercent)%; novel tokens $($macroEffect.novelTokenPercent)%; action tools $($macroEffect.actionToolPercent)%; adjusted credits $($macroEffect.adjustedCreditPercent)%.")
$lines.Add('')
$lines.Add('## Per-task L1 effect over L0')
$lines.Add('')
$lines.Add('| Task | Score delta | Turns | Review delta | Active time | Observed tokens | Adjusted tokens | Novel tokens | Action tools | Adjusted credits |')
$lines.Add('|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|')
foreach ($row in $effects) {
    $lines.Add("| $($row.task) | $($row.scoreDelta) | $($row.turnPercent)% | $($row.reviewAttemptDelta) | $($row.activePercent)% | $($row.observedTokenPercent)% | $($row.adjustedTokenPercent)% | $($row.novelTokenPercent)% | $($row.actionToolPercent)% | $($row.adjustedCreditPercent)% |")
}
$lines.Add('')
$lines.Add('Observed billing evidence is unchanged. Adjusted metrics remove only directly attributable polling calls beyond the fixed 30-second interval and are a sensitivity analysis, not rewritten billing.')
$lines.Add('')
$lines.Add('## Blind-judge dimension decomposition')
$lines.Add('')
$lines.Add('| Task | Dimension | Max | L0 | L1 | Delta |')
$lines.Add('|---|---|---:|---:|---:|---:|')
foreach ($row in $dimensionEffects | Sort-Object task,dimension) {
    $lines.Add("| $($row.task) | $($row.dimension) | $($row.maxScore) | $($row.l0) | $($row.l1) | $($row.delta) |")
}
Write-MatrixText $OutputMarkdown (($lines -join "`n") + "`n")

[pscustomobject]@{json=$OutputJson;markdown=$OutputMarkdown;runs=$runs.Count;status='complete'}
