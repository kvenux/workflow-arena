[CmdletBinding()]
param(
    [string]$OutputJson = '',
    [string]$OutputMarkdown = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $workspace 'engine\drivers\matrixspec-profiled\harness.ps1')

if (-not $OutputJson) { $OutputJson = Join-Path $workspace 'reports\matrixspec-four-task-poll-normalized.json' }
if (-not $OutputMarkdown) { $OutputMarkdown = Join-Path $workspace 'reports\matrixspec-four-task-poll-normalized.md' }

$archiveRoot = Join-Path $workspace 'archive\historical-matrixspec\campaign-results'
$campaignRoot = Join-Path $workspace 'campaigns'
$inputs = @(
    [pscustomobject]@{task='bat-sanitize';campaign='bat-sanitize-matrixspec-profiled-no-baseline-v1';arm='L0'},
    [pscustomobject]@{task='bat-sanitize';campaign='bat-sanitize-matrixspec-profiled-v1';arm='L1'},
    [pscustomobject]@{task='sqlmodel-field-constraints';campaign='sqlmodel-matrixspec-profiled-2x2-v1';arm='L0'},
    [pscustomobject]@{task='sqlmodel-field-constraints';campaign='sqlmodel-matrixspec-profiled-2x2-v1';arm='L1'},
    [pscustomobject]@{task='axum-custom-executor';campaign='axum-matrixspec-profiled-2x2-v1';arm='L0'},
    [pscustomobject]@{task='axum-custom-executor';campaign='axum-matrixspec-profiled-2x2-v1';arm='L1'},
    [pscustomobject]@{task='prometheus-utf8-negotiation';campaign='prometheus-matrixspec-profiled-2x2-v1';arm='L0'},
    [pscustomobject]@{task='prometheus-utf8-negotiation';campaign='prometheus-matrixspec-profiled-2x2-v1';arm='L1'}
)
$pricing = [pscustomobject]@{input=62.5;cachedInput=6.25;output=375.0}
$runs = @()
foreach ($source in $inputs) {
    $reportPath = Join-Path $archiveRoot "$($source.campaign)\reports\matrixspec-comparison.json"
    $report = Read-MatrixJson $reportPath
    $sourceRuns = @($report.runs | Where-Object { [string]$_.arm -eq [string]$source.arm })
    if ($sourceRuns.Count -ne 3) {
        throw "Expected exactly three runs for $($source.task) $($source.arm) in $reportPath; found $($sourceRuns.Count)."
    }
    foreach ($run in $sourceRuns) {
        $runRoot = Join-Path $campaignRoot "$($source.campaign)\runs\$($run.runId)"
        $rawRoot = Join-Path $runRoot 'raw-sessions'
        $usage = Get-MatrixRawSessionUsage $rawRoot @('operator','generation')
        $generationUsage = Get-MatrixRawSessionUsage (Join-Path $rawRoot 'generation')
        $polling = Get-MatrixPollingNormalizedUsage $rawRoot @('operator','generation') 30
        $activeMinutes = [math]::Round((Get-MatrixActiveSeconds $runRoot -ExcludeActors @('operator','generation'))/60,2)
        $legacyAccountingResidual = [long]$run.usage.totalTokens - [long]$usage.totalTokens - [long]$generationUsage.totalTokens
        if ($legacyAccountingResidual -ne 0) {
            throw "Legacy token accounting for $($run.runId) does not equal candidate plus generation: residual=$legacyAccountingResidual."
        }
        $adjustedUsage = [pscustomobject]@{
            inputTokens=[math]::Max(0,[long]$usage.inputTokens-[long]$polling.removedInputTokens)
            cachedInputTokens=[math]::Max(0,[long]$usage.cachedInputTokens-[long]$polling.removedCachedInputTokens)
            outputTokens=[math]::Max(0,[long]$usage.outputTokens-[long]$polling.removedOutputTokens)
        }
        $runs += [pscustomobject][ordered]@{
            task=$source.task
            arm=$source.arm
            runId=[string]$run.runId
            status=[string]$run.status
            blindScore=[double]$run.blindScore
            activeMinutes=$activeMinutes
            observedTokens=[long]$usage.totalTokens
            adjustedTokens=[math]::Max(0,[long]$usage.totalTokens-[long]$polling.removedTokens)
            novelTokens=[long]$usage.novelTokens
            actionTools=[long]$usage.actionToolCalls
            rawTools=[long]$usage.toolCalls
            observedWaits=[long]$usage.waitCalls
            normalizedWaits=[math]::Max(0,[long]$usage.waitCalls-[long]$polling.removedWaitCalls)
            removedWaits=[long]$polling.removedWaitCalls
            observedCredits=(Get-MatrixCredits $usage $pricing)
            adjustedCredits=(Get-MatrixCredits $adjustedUsage $pricing)
            legacyReportedTokens=[long]$run.usage.totalTokens
            excludedGenerationTokens=[long]$generationUsage.totalTokens
            legacyActiveMinutes=[double]$run.activeMinutes
            excludedGenerationMinutes=[math]::Round([math]::Max(0,[double]$run.activeMinutes-$activeMinutes),2)
        }
    }
}

$arms = @()
foreach ($group in $runs | Group-Object task,arm) {
    $selected = @($group.Group)
    if ($selected.Count -ne 3) {
        throw "Expected exactly three runs in task-arm group $($group.Name); found $($selected.Count)."
    }
    $arms += [pscustomobject][ordered]@{
        task=[string]$selected[0].task
        arm=[string]$selected[0].arm
        n=$selected.Count
        blindScore=[math]::Round(($selected.blindScore | Measure-Object -Average).Average,2)
        workflowCompleted=@($selected | Where-Object { $_.status -eq 'completed' }).Count
        activeMinutes=[math]::Round(($selected.activeMinutes | Measure-Object -Average).Average,2)
        observedTokens=[math]::Round(($selected.observedTokens | Measure-Object -Average).Average,0)
        adjustedTokens=[math]::Round(($selected.adjustedTokens | Measure-Object -Average).Average,0)
        novelTokens=[math]::Round(($selected.novelTokens | Measure-Object -Average).Average,0)
        actionTools=[math]::Round(($selected.actionTools | Measure-Object -Average).Average,1)
        rawTools=[math]::Round(($selected.rawTools | Measure-Object -Average).Average,1)
        observedWaits=[math]::Round(($selected.observedWaits | Measure-Object -Average).Average,1)
        normalizedWaits=[math]::Round(($selected.normalizedWaits | Measure-Object -Average).Average,1)
        observedCredits=[math]::Round(($selected.observedCredits | Measure-Object -Average).Average,2)
        adjustedCredits=[math]::Round(($selected.adjustedCredits | Measure-Object -Average).Average,2)
    }
}

$effects = @()
foreach ($task in @($arms.task | Sort-Object -Unique)) {
    $l0Rows = @($arms | Where-Object { $_.task -eq $task -and $_.arm -eq 'L0' })
    $l1Rows = @($arms | Where-Object { $_.task -eq $task -and $_.arm -eq 'L1' })
    if ($l0Rows.Count -ne 1 -or $l1Rows.Count -ne 1) { throw "Expected one L0 and one L1 row for $task; got L0=$($l0Rows.Count), L1=$($l1Rows.Count)." }
    $l0 = $l0Rows[0]
    $l1 = $l1Rows[0]
    $effects += [ordered]@{
        task=$task
        scoreDelta=[math]::Round([double]$l1.blindScore-[double]$l0.blindScore,2)
        activePercent=[math]::Round((([double]$l1.activeMinutes/[double]$l0.activeMinutes)-1)*100,1)
        observedTokenPercent=[math]::Round((([double]$l1.observedTokens/[double]$l0.observedTokens)-1)*100,1)
        adjustedTokenPercent=[math]::Round((([double]$l1.adjustedTokens/[double]$l0.adjustedTokens)-1)*100,1)
        novelTokenPercent=[math]::Round((([double]$l1.novelTokens/[double]$l0.novelTokens)-1)*100,1)
        actionToolPercent=[math]::Round((([double]$l1.actionTools/[double]$l0.actionTools)-1)*100,1)
        adjustedCreditPercent=[math]::Round((([double]$l1.adjustedCredits/[double]$l0.adjustedCredits)-1)*100,1)
    }
}

$macro = @()
foreach ($armName in @('L0','L1')) {
    $selected = @($arms | Where-Object { $_.arm -eq $armName })
    $macro += [ordered]@{
        arm=$armName
        tasks=$selected.Count
        runs=($selected.n | Measure-Object -Sum).Sum
        blindScore=[math]::Round(($selected.blindScore | Measure-Object -Average).Average,2)
        workflowCompleted=($selected.workflowCompleted | Measure-Object -Sum).Sum
        activeMinutes=[math]::Round(($selected.activeMinutes | Measure-Object -Average).Average,2)
        observedTokens=[math]::Round(($selected.observedTokens | Measure-Object -Average).Average,0)
        adjustedTokens=[math]::Round(($selected.adjustedTokens | Measure-Object -Average).Average,0)
        novelTokens=[math]::Round(($selected.novelTokens | Measure-Object -Average).Average,0)
        actionTools=[math]::Round(($selected.actionTools | Measure-Object -Average).Average,1)
        rawTools=[math]::Round(($selected.rawTools | Measure-Object -Average).Average,1)
        observedWaits=[math]::Round(($selected.observedWaits | Measure-Object -Average).Average,1)
        normalizedWaits=[math]::Round(($selected.normalizedWaits | Measure-Object -Average).Average,1)
        observedCredits=[math]::Round(($selected.observedCredits | Measure-Object -Average).Average,2)
        adjustedCredits=[math]::Round(($selected.adjustedCredits | Measure-Object -Average).Average,2)
    }
}

$macroL0 = @($macro | Where-Object { $_.arm -eq 'L0' })[0]
$macroL1 = @($macro | Where-Object { $_.arm -eq 'L1' })[0]
$macroEffect = [ordered]@{
    scoreDelta=[math]::Round([double]$macroL1.blindScore-[double]$macroL0.blindScore,2)
    activePercent=[math]::Round((([double]$macroL1.activeMinutes/[double]$macroL0.activeMinutes)-1)*100,1)
    observedTokenPercent=[math]::Round((([double]$macroL1.observedTokens/[double]$macroL0.observedTokens)-1)*100,1)
    adjustedTokenPercent=[math]::Round((([double]$macroL1.adjustedTokens/[double]$macroL0.adjustedTokens)-1)*100,1)
    novelTokenPercent=[math]::Round((([double]$macroL1.novelTokens/[double]$macroL0.novelTokens)-1)*100,1)
    actionToolPercent=[math]::Round((([double]$macroL1.actionTools/[double]$macroL0.actionTools)-1)*100,1)
    adjustedCreditPercent=[math]::Round((([double]$macroL1.adjustedCredits/[double]$macroL0.adjustedCredits)-1)*100,1)
}

$result = [ordered]@{
    schemaVersion=1
    generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    scope='bat, SQLModel, Axum, and Prometheus; MatrixSpec Light L0 versus historical full-baseline L1; n=3 per task-arm'
    method='Frozen blind scores; candidate usage and active time recomputed from raw evidence with operator and full-spec generation excluded; conservative direct removal of redundant wait model calls under a 30-second polling interval. Raw sessions are unchanged.'
    runs=$runs
    arms=$arms
    effects=$effects
    macro=$macro
    macroEffect=$macroEffect
}
Write-MatrixJson $OutputJson $result

$lines = [Collections.Generic.List[string]]::new()
$lines.Add('# MatrixSpec four-task polling-normalized comparison')
$lines.Add('')
$lines.Add('Scope: bat sanitize, SQLModel field constraints, Axum custom executor, and Prometheus UTF-8 negotiation. Each Light L0/L1 task-arm has three frozen runs. L1 is the historical full-baseline treatment, not the later dense-spec pilot.')
$lines.Add('')
$lines.Add('Raw sessions are unchanged. Candidate time, tokens, tools, and credits exclude both the GT operator and full-spec generation. Adjusted tokens conservatively remove directly recorded polling model calls that exceed a fixed 30-second interval. Action tools exclude wait.')
$lines.Add('')
$lines.Add('## Macro result')
$lines.Add('')
$lines.Add('| Arm | Score | Workflow | Active min/run | Observed tokens/run | Adjusted tokens/run | Novel tokens/run | Action tools/run | Waits observed -> normalized | Credits observed -> adjusted |')
$lines.Add('|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|')
foreach ($row in $macro) {
    $lines.Add("| $($row.arm) | $($row.blindScore) | $($row.workflowCompleted)/$($row.runs) | $($row.activeMinutes) | $([math]::Round($row.observedTokens/1000000,2))M | $([math]::Round($row.adjustedTokens/1000000,2))M | $([math]::Round($row.novelTokens/1000000,2))M | $($row.actionTools) | $($row.observedWaits) -> $($row.normalizedWaits) | $($row.observedCredits) -> $($row.adjustedCredits) |")
}
$lines.Add('')
$lines.Add("L1 - L0: score $($macroEffect.scoreDelta); active time $($macroEffect.activePercent)%; observed tokens $($macroEffect.observedTokenPercent)%; 30-second adjusted tokens $($macroEffect.adjustedTokenPercent)%; novel tokens $($macroEffect.novelTokenPercent)%; action tools $($macroEffect.actionToolPercent)%; adjusted credits $($macroEffect.adjustedCreditPercent)%.")
$lines.Add('')
$lines.Add('## Per-task L1 effect over L0')
$lines.Add('')
$lines.Add('| Task | Score delta | Active time | Observed tokens | Adjusted tokens | Novel tokens | Action tools | Adjusted credits |')
$lines.Add('|---|---:|---:|---:|---:|---:|---:|---:|')
foreach ($row in $effects) {
    $lines.Add("| $($row.task) | $($row.scoreDelta) | $($row.activePercent)% | $($row.observedTokenPercent)% | $($row.adjustedTokenPercent)% | $($row.novelTokenPercent)% | $($row.actionToolPercent)% | $($row.adjustedCreditPercent)% |")
}
$lines.Add('')
$lines.Add('## Per-task arm means')
$lines.Add('')
$lines.Add('| Task | Arm | Score | Workflow | Active min | Observed tokens | Adjusted tokens | Action tools | Waits observed -> normalized | Adjusted credits |')
$lines.Add('|---|---|---:|---:|---:|---:|---:|---:|---:|---:|')
foreach ($row in $arms | Sort-Object task,arm) {
    $lines.Add("| $($row.task) | $($row.arm) | $($row.blindScore) | $($row.workflowCompleted)/$($row.n) | $($row.activeMinutes) | $([math]::Round($row.observedTokens/1000000,2))M | $([math]::Round($row.adjustedTokens/1000000,2))M | $($row.actionTools) | $($row.observedWaits) -> $($row.normalizedWaits) | $($row.adjustedCredits) |")
}
$lines.Add('')
$lines.Add('## Evidence boundary')
$lines.Add('')
$lines.Add('- Blind scores and completion come from the frozen historical reports.')
$lines.Add('- Candidate active time and usage are recomputed from preserved process logs and raw sessions, excluding operator and generation actors. The older frozen L1 reports included generation usage; each run is checked to ensure the legacy total equals candidate plus generation exactly.')
$lines.Add('- Adjusted tokens and credits are sensitivity estimates, not rewritten actual billing. They subtract only directly attributable redundant polling calls and do not estimate secondary context shrinkage.')
$lines.Add('- The four tasks use the older full-baseline L1. Results do not establish the effect of the newer 3-4 KB dense-spec treatment.')
Write-MatrixText $OutputMarkdown (($lines -join "`n") + "`n")

[pscustomobject]@{json=$OutputJson;markdown=$OutputMarkdown;runs=$runs.Count;status='complete'}
