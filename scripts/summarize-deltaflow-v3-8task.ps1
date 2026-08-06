[CmdletBinding()]
param(
    [string]$Workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Read-Json([string]$Path) {
    Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function Get-Mean($Items, [scriptblock]$Expression, [int]$Digits = 2) {
    $values = @($Items | ForEach-Object { & $Expression $_ })
    [math]::Round((($values | Measure-Object -Average).Average), $Digits)
}

function Write-Utf8([string]$Path, [string]$Content) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}

$definitions = @(
    [pscustomobject]@{task='cli-item-list-fields';label='CLI';campaign='cli-item-list-fields-deltaflow-v3'}
    [pscustomobject]@{task='eslint-preserve-caught-error';label='ESLint';campaign='eslint-preserve-caught-error-deltaflow-v3'}
    [pscustomobject]@{task='pytest-plugin-entry-points';label='pytest plugin';campaign='pytest-plugin-entry-points-deltaflow-v3'}
    [pscustomobject]@{task='pytest-addini-type-expressions';label='pytest addini';campaign='pytest-addini-type-expressions-deltaflow-v3'}
    [pscustomobject]@{task='bat-sanitize';label='bat';campaign='bat-sanitize-deltaflow-v3'}
    [pscustomobject]@{task='sqlmodel-field-constraints';label='SQLModel';campaign='sqlmodel-field-constraints-deltaflow-v3'}
    [pscustomobject]@{task='axum-custom-executor';label='Axum';campaign='axum-custom-executor-deltaflow-v3'}
    [pscustomobject]@{task='prometheus-utf8-negotiation';label='Prometheus';campaign='prometheus-deltaflow-v3'}
)

$verificationOverrides = @{
    'edf3-r1' = 'pass-revalidated'
    'edf3-r2' = 'pass-revalidated'
    'edf3-r3' = 'product-failure'
    'ppdf3-r1' = 'pass-revalidated'
    'ppdf3-r2' = 'product-failure'
    'ppdf3-retry-r1' = 'ambient-inconclusive'
    'padf3-r1' = 'pass-revalidated'
    'padf3-r2' = 'ambient-inconclusive'
    'padf3-r3' = 'ambient-inconclusive'
    'bdf3-r2' = 'pass-revalidated'
}

$tasks = foreach ($definition in $definitions) {
    $reportPath = Join-Path $Workspace "campaigns\$($definition.campaign)\reports\deltaflow-comparison.json"
    if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) { throw "Missing report: $reportPath" }
    $report = Read-Json $reportPath
    $bare = @($report.groups | Where-Object { $_.arm -eq 'Bare' })[0]
    $l0 = @($report.groups | Where-Object { $_.arm -eq 'MatrixSpec L0' })[0]

    if ($definition.task -eq 'pytest-plugin-entry-points') {
        $audit = Read-Json (Join-Path $Workspace 'campaigns\pytest-plugin-entry-points-deltaflow-v3\reports\treatment-audit.json')
        $adoptedIds = @($audit.rows | Where-Object adopted | ForEach-Object { [string]$_.runId })
        $originalRuns = @($report.deltaflowRuns | Where-Object { $_.runId -in $adoptedIds })
        $retryReport = Read-Json (Join-Path $Workspace 'campaigns\pytest-plugin-entry-points-deltaflow-v3-adoption-retry\reports\deltaflow-comparison.json')
        $retryAudit = Read-Json (Join-Path $Workspace 'campaigns\pytest-plugin-entry-points-deltaflow-v3-adoption-retry\reports\treatment-audit.json')
        if (-not $retryAudit.allAdopted) { throw 'The pytest-plugin replacement run was not adopted.' }
        $selectedRuns = @($originalRuns) + @($retryReport.deltaflowRuns)
    }
    else {
        $selectedRuns = @($report.deltaflowRuns)
        $audit = Read-Json (Join-Path $Workspace "campaigns\$($definition.campaign)\reports\treatment-audit.json")
        if (-not $audit.allAdopted) { throw "Treatment audit failed for $($definition.task)." }
    }

    if ($selectedRuns.Count -ne 3) { throw "Expected three valid DeltaFlow runs for $($definition.task), found $($selectedRuns.Count)." }
    $score = Get-Mean $selectedRuns { param($run) [double]$run.meanScore }
    $agentMinutes = Get-Mean $selectedRuns { param($run) [double]$run.specificationMinutes + [double]$run.implementationMinutes }
    $tokens = Get-Mean $selectedRuns { param($run) [double]$run.workflowAgentTokens } 0
    $tools = Get-Mean $selectedRuns { param($run) [double]$run.workflowAgentToolCalls } 1
    $credits = Get-Mean $selectedRuns { param($run) [double]$run.workflowAgentCredits }
    $operatorMinutes = Get-Mean $selectedRuns { param($run) [double]$run.operatorMinutes }
    $operatorTokens = Get-Mean $selectedRuns { param($run) [double]$run.operatorTokens } 0
    $grossMinutes = Get-Mean $selectedRuns { param($run) [double]$run.grossMinutes }
    $verification = @($selectedRuns | ForEach-Object {
        $runId = [string]$_.runId
        $state = if ($verificationOverrides.ContainsKey($runId)) {
            [string]$verificationOverrides[$runId]
        }
        elseif ([bool]$_.testsPassed) {
            'pass-original'
        }
        else {
            'product-failure'
        }
        [pscustomobject]@{runId=$runId;state=$state}
    })

    [pscustomobject]@{
        task = $definition.task
        label = $definition.label
        n = 3
        bareScore = [math]::Round([double]$bare.meanScore, 2)
        l0Score = [math]::Round([double]$l0.meanScore, 2)
        deltaflowScore = $score
        deltaflowMinusBare = [math]::Round($score - [double]$bare.meanScore, 2)
        deltaflowMinusL0 = [math]::Round($score - [double]$l0.meanScore, 2)
        focusedTestsPassed = @($verification | Where-Object { $_.state -like 'pass-*' }).Count
        focusedTestsProductFailures = @($verification | Where-Object state -eq 'product-failure').Count
        focusedTestsInconclusive = @($verification | Where-Object state -eq 'ambient-inconclusive').Count
        verification = $verification
        agentMinutesPerRun = $agentMinutes
        agentTokensPerRun = [long]$tokens
        agentToolCallsPerRun = $tools
        agentCreditsPerRun = $credits
        operatorMinutesPerRun = $operatorMinutes
        operatorTokensPerRun = [long]$operatorTokens
        grossMinutesPerRun = $grossMinutes
        validRunIds = @($selectedRuns | ForEach-Object { [string]$_.runId })
    }
}

$aggregate = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    workflow = 'DeltaFlow V3'
    taskCount = 8
    validRuns = 24
    includedBlindJudgments = 48
    accounting = [ordered]@{
        primary = 'specification agent plus bare implementation agent'
        operator = 'reported separately and excluded from agent tokens, tools, credits, and active minutes'
        score = 'mean of two blind judges per run, then mean of three valid runs per task, then unweighted task macro mean'
        invalidExclusions = @(
            'pytest-plugin-entry-points ppdf3-r3: zero clarification rounds, treatment non-adoption'
            'eslint judge-02 Candidate-A first attempt: rubric maxima summed to 95, invalid judgment replaced'
        )
        verification = 'pass means the exact focused command completed successfully, either originally or on the frozen diff; product-failure means a candidate-specific reproducible failure; ambient-inconclusive means the full command failed only in categories also reproduced on the clean baseline'
    }
    macro = [ordered]@{
        bareScore = Get-Mean $tasks { param($task) [double]$task.bareScore }
        l0Score = Get-Mean $tasks { param($task) [double]$task.l0Score }
        deltaflowScore = Get-Mean $tasks { param($task) [double]$task.deltaflowScore }
        deltaflowMinusBare = Get-Mean $tasks { param($task) [double]$task.deltaflowMinusBare }
        deltaflowMinusL0 = Get-Mean $tasks { param($task) [double]$task.deltaflowMinusL0 }
        focusedTestsPassed = (@($tasks | ForEach-Object focusedTestsPassed) | Measure-Object -Sum).Sum
        focusedTestsProductFailures = (@($tasks | ForEach-Object focusedTestsProductFailures) | Measure-Object -Sum).Sum
        focusedTestsInconclusive = (@($tasks | ForEach-Object focusedTestsInconclusive) | Measure-Object -Sum).Sum
        agentMinutesPerRun = Get-Mean $tasks { param($task) [double]$task.agentMinutesPerRun }
        agentTokensPerRun = Get-Mean $tasks { param($task) [double]$task.agentTokensPerRun } 0
        agentToolCallsPerRun = Get-Mean $tasks { param($task) [double]$task.agentToolCallsPerRun } 1
        agentCreditsPerRun = Get-Mean $tasks { param($task) [double]$task.agentCreditsPerRun }
        operatorMinutesPerRun = Get-Mean $tasks { param($task) [double]$task.operatorMinutesPerRun }
        operatorTokensPerRun = Get-Mean $tasks { param($task) [double]$task.operatorTokensPerRun } 0
        grossMinutesPerRun = Get-Mean $tasks { param($task) [double]$task.grossMinutesPerRun }
    }
    tasks = @($tasks)
}

$jsonPath = Join-Path $Workspace 'reports\deltaflow-v3-8task-matrix.json'
Write-Utf8 $jsonPath (($aggregate | ConvertTo-Json -Depth 12) + "`n")

$lines = [Collections.Generic.List[string]]::new()
$lines.Add('# DeltaFlow V3 eight-task matrix')
$lines.Add('')
$lines.Add('All cells use three valid candidate trajectories and two anonymous judges per trajectory. The GT operator is excluded from primary agent cost and reported separately.')
$lines.Add('')
$lines.Add('## Quality')
$lines.Add('')
$lines.Add('| Task | Bare | MatrixSpec L0 | DeltaFlow V3 | V3 - Bare | V3 - L0 | Focused P/F/? |')
$lines.Add('|---|---:|---:|---:|---:|---:|---:|')
foreach ($task in $tasks) {
    $lines.Add("| $($task.label) | $($task.bareScore) | $($task.l0Score) | $($task.deltaflowScore) | $($task.deltaflowMinusBare) | $($task.deltaflowMinusL0) | $($task.focusedTestsPassed)/$($task.focusedTestsProductFailures)/$($task.focusedTestsInconclusive) |")
}
$lines.Add("| **Macro / total** | **$($aggregate.macro.bareScore)** | **$($aggregate.macro.l0Score)** | **$($aggregate.macro.deltaflowScore)** | **$($aggregate.macro.deltaflowMinusBare)** | **$($aggregate.macro.deltaflowMinusL0)** | **$($aggregate.macro.focusedTestsPassed)/$($aggregate.macro.focusedTestsProductFailures)/$($aggregate.macro.focusedTestsInconclusive)** |")
$lines.Add('')
$lines.Add('## DeltaFlow economics')
$lines.Add('')
$lines.Add('| Task | Agent min/run | Agent tokens/run | Agent tools/run | Agent credits/run | Operator min/run | Operator tokens/run | Gross min/run |')
$lines.Add('|---|---:|---:|---:|---:|---:|---:|---:|')
foreach ($task in $tasks) {
    $lines.Add("| $($task.label) | $($task.agentMinutesPerRun) | $([math]::Round($task.agentTokensPerRun/1000000,2))M | $($task.agentToolCallsPerRun) | $($task.agentCreditsPerRun) | $($task.operatorMinutesPerRun) | $([math]::Round($task.operatorTokensPerRun/1000000,2))M | $($task.grossMinutesPerRun) |")
}
$lines.Add("| **Macro** | **$($aggregate.macro.agentMinutesPerRun)** | **$([math]::Round($aggregate.macro.agentTokensPerRun/1000000,2))M** | **$($aggregate.macro.agentToolCallsPerRun)** | **$($aggregate.macro.agentCreditsPerRun)** | **$($aggregate.macro.operatorMinutesPerRun)** | **$([math]::Round($aggregate.macro.operatorTokensPerRun/1000000,2))M** | **$($aggregate.macro.grossMinutesPerRun)** |")
$lines.Add('')
$lines.Add('## Evidence boundary')
$lines.Add('')
$lines.Add('- Primary cost includes the specification agent and fresh Bare implementation agent. GT operator usage is excluded.')
$lines.Add('- Scores compare fresh DeltaFlow runs with frozen historical task-matched Bare and MatrixSpec L0 results; this is cross-batch, not a same-batch causal estimate.')
$lines.Add('- pytest-plugin `ppdf3-r3` is preserved but excluded because it skipped the required clarification batch. `ppdf3-retry-r1` is the pre-declared replacement.')
$lines.Add('- One malformed ESLint judgment is preserved under `evaluation/invalidated/` and replaced; no product trajectory was rerun for that judge-format failure.')
$lines.Add('- Focused verification is reported as pass / candidate-specific failure / ambient-inconclusive. Runtime-gap revalidation reapplied frozen diffs; pytest baseline controls separate Windows/Python 3.14 noise from product regressions.')
$lines.Add('- bat `bdf3-r2` originally stopped at disk-space error 112 before tests; its frozen diff passed the same offline hidden test after disk recovery.')
$lines.Add('')
$lines.Add('## Valid run IDs')
$lines.Add('')
foreach ($task in $tasks) { $lines.Add("- $($task.label): $($task.validRunIds -join ', ')") }
$markdownPath = Join-Path $Workspace 'reports\deltaflow-v3-8task-matrix.md'
Write-Utf8 $markdownPath (($lines -join "`n") + "`n")

$qualityRows = ($tasks | ForEach-Object {
    "<tr><td>$([Net.WebUtility]::HtmlEncode($_.label))</td><td>$($_.bareScore)</td><td>$($_.l0Score)</td><td><strong>$($_.deltaflowScore)</strong></td><td>$($_.deltaflowMinusBare)</td><td>$($_.deltaflowMinusL0)</td><td>$($_.focusedTestsPassed)/$($_.focusedTestsProductFailures)/$($_.focusedTestsInconclusive)</td></tr>"
}) -join "`n"
$economicsRows = ($tasks | ForEach-Object {
    "<tr><td>$([Net.WebUtility]::HtmlEncode($_.label))</td><td>$($_.agentMinutesPerRun)</td><td>$([math]::Round($_.agentTokensPerRun/1000000,2))M</td><td>$($_.agentToolCallsPerRun)</td><td>$($_.agentCreditsPerRun)</td><td>$($_.operatorMinutesPerRun)</td><td>$([math]::Round($_.operatorTokensPerRun/1000000,2))M</td><td>$($_.grossMinutesPerRun)</td></tr>"
}) -join "`n"
$html = @"
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>DeltaFlow V3 eight-task matrix</title>
<style>body{font:15px/1.5 system-ui,sans-serif;max-width:1200px;margin:40px auto;padding:0 24px;color:#17202a}h1,h2{line-height:1.2}table{border-collapse:collapse;width:100%;margin:16px 0 32px}th,td{border:1px solid #d8dee4;padding:8px 10px;text-align:right}th:first-child,td:first-child{text-align:left}th{background:#f6f8fa}.note{background:#fff8c5;border-left:4px solid #d4a72c;padding:12px 16px}.good{color:#1a7f37}.bad{color:#cf222e}code{background:#f6f8fa;padding:2px 5px}</style></head><body>
<h1>DeltaFlow V3 eight-task matrix</h1><p>24 valid candidate trajectories, 48 included blind judgments. Operator model usage is reported separately and excluded from primary agent cost.</p>
<h2>Quality</h2><table><thead><tr><th>Task</th><th>Bare</th><th>MatrixSpec L0</th><th>DeltaFlow V3</th><th>V3 - Bare</th><th>V3 - L0</th><th>Focused P/F/?</th></tr></thead><tbody>$qualityRows
<tr><th>Macro / total</th><th>$($aggregate.macro.bareScore)</th><th>$($aggregate.macro.l0Score)</th><th>$($aggregate.macro.deltaflowScore)</th><th>$($aggregate.macro.deltaflowMinusBare)</th><th>$($aggregate.macro.deltaflowMinusL0)</th><th>$($aggregate.macro.focusedTestsPassed)/$($aggregate.macro.focusedTestsProductFailures)/$($aggregate.macro.focusedTestsInconclusive)</th></tr></tbody></table>
<h2>DeltaFlow economics</h2><table><thead><tr><th>Task</th><th>Agent min/run</th><th>Agent tokens/run</th><th>Agent tools/run</th><th>Agent credits/run</th><th>Operator min/run</th><th>Operator tokens/run</th><th>Gross min/run</th></tr></thead><tbody>$economicsRows
<tr><th>Macro</th><th>$($aggregate.macro.agentMinutesPerRun)</th><th>$([math]::Round($aggregate.macro.agentTokensPerRun/1000000,2))M</th><th>$($aggregate.macro.agentToolCallsPerRun)</th><th>$($aggregate.macro.agentCreditsPerRun)</th><th>$($aggregate.macro.operatorMinutesPerRun)</th><th>$([math]::Round($aggregate.macro.operatorTokensPerRun/1000000,2))M</th><th>$($aggregate.macro.grossMinutesPerRun)</th></tr></tbody></table>
<div class="note"><strong>Evidence boundary.</strong> DeltaFlow is fresh; Bare and MatrixSpec L0 are frozen historical task-matched references. Cross-batch differences can include model-service drift. Focused verification is pass / candidate-specific failure / ambient-inconclusive. Runtime-gap reruns apply frozen diffs and do not regenerate candidate products.</div>
</body></html>
"@
$htmlPath = Join-Path $Workspace 'reports\deltaflow-v3-8task-matrix.html'
Write-Utf8 $htmlPath $html

[pscustomobject]@{json=$jsonPath;markdown=$markdownPath;html=$htmlPath;tasks=$tasks.Count;validRuns=24;judgments=48;score=$aggregate.macro.deltaflowScore}
