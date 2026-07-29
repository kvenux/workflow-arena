[CmdletBinding()]
param(
    [string]$OutputPath = 'reports\matrixspec-profiled-8task-2x2-full-report.md'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-Mean($Values) {
    $items = @($Values | Where-Object { $null -ne $_ })
    if (-not $items.Count) { return $null }
    [double](($items | Measure-Object -Average).Average)
}

function Format-Number($Value, [int]$Digits = 2) {
    if ($null -eq $Value) { return '—' }
    ([double]$Value).ToString("F$Digits", [Globalization.CultureInfo]::InvariantCulture)
}

function Read-CampaignReport([string]$Workspace, [string]$Campaign) {
    $path = Join-Path $Workspace "campaigns\$Campaign\reports\matrixspec-comparison.json"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Missing MatrixSpec report: $path"
    }
    Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
}

$workspace = Split-Path -Parent $PSScriptRoot
$tasks = @(
    [pscustomobject]@{ key = 'cli-item-list-fields'; label = 'cli/cli'; campaigns = @('cli-fields-matrixspec-profiled-no-baseline-v1', 'cli-fields-matrixspec-profiled-v1') },
    [pscustomobject]@{ key = 'eslint-preserve-caught-error'; label = 'ESLint'; campaigns = @('eslint-matrixspec-profiled-no-baseline-v1', 'eslint-matrixspec-profiled-v1') },
    [pscustomobject]@{ key = 'pytest-plugin-entry-points'; label = 'pytest plugin'; campaigns = @('pytest-plugin-entry-points-matrixspec-profiled-no-baseline-v1', 'pytest-plugin-entry-points-matrixspec-profiled-v1') },
    [pscustomobject]@{ key = 'pytest-addini-type-expressions'; label = 'pytest addini'; campaigns = @('pytest-addini-type-expressions-matrixspec-profiled-no-baseline-v1', 'pytest-addini-type-expressions-matrixspec-profiled-v1') },
    [pscustomobject]@{ key = 'bat-sanitize'; label = 'bat sanitize'; campaigns = @('bat-sanitize-matrixspec-profiled-no-baseline-v1', 'bat-sanitize-matrixspec-profiled-v1') },
    [pscustomobject]@{ key = 'sqlmodel-field-constraints'; label = 'SQLModel'; campaigns = @('sqlmodel-matrixspec-profiled-2x2-v1') },
    [pscustomobject]@{ key = 'axum-custom-executor'; label = 'Axum'; campaigns = @('axum-matrixspec-profiled-2x2-v1') },
    [pscustomobject]@{ key = 'prometheus-utf8-negotiation'; label = 'Prom UTF-8'; campaigns = @('prometheus-matrixspec-profiled-2x2-v1') } # gitleaks:allow - public task identifier, not a credential
)
$arms = @(
    [pscustomobject]@{ treatment = 'light-no-baseline'; code = 'L0'; label = 'Lite / 无全量基线' },
    [pscustomobject]@{ treatment = 'light-full-baseline'; code = 'L1'; label = 'Lite / 全量基线' },
    [pscustomobject]@{ treatment = 'standard-no-baseline'; code = 'S0'; label = 'Standard / 无全量基线' },
    [pscustomobject]@{ treatment = 'standard-full-baseline'; code = 'S1'; label = 'Standard / 全量基线' }
)

$taskDatasets = @()
$allRuns = @()
foreach ($task in $tasks) {
    $runs = @(foreach ($campaign in $task.campaigns) {
        $report = Read-CampaignReport -Workspace $workspace -Campaign $campaign
        foreach ($run in @($report.runs)) {
            [pscustomobject]@{
                task = $task.key
                taskLabel = $task.label
                campaign = $campaign
                run = $run
            }
        }
    })

    $cells = @(foreach ($arm in $arms) {
        $selected = @($runs | Where-Object { $_.run.treatment -eq $arm.treatment })
        if ($selected.Count -ne 3) {
            throw "Expected n=3 for $($task.key) / $($arm.code), found $($selected.Count)."
        }
        foreach ($item in $selected) {
            if ($null -eq $item.run.blindScore) {
                throw "Missing blind score: $($item.campaign) / $($item.run.runId)"
            }
            if (@($item.run.judgeScores).Count -ne 2) {
                throw "Expected two judge scores: $($item.campaign) / $($item.run.runId)"
            }
        }
        [pscustomobject]@{
            treatment = $arm.treatment
            code = $arm.code
            label = $arm.label
            n = $selected.Count
            workflowCompleted = @($selected | Where-Object { $_.run.status -eq 'completed' }).Count
            focusedTestsPassed = @($selected | Where-Object { $_.run.focusedTestsPassed }).Count
            blindScore = Get-Mean ($selected | ForEach-Object { $_.run.blindScore })
            activeMinutes = Get-Mean ($selected | ForEach-Object { $_.run.activeMinutes })
            wallClockMinutes = Get-Mean ($selected | ForEach-Object { $_.run.wallClockMinutes })
            tokensPerRun = Get-Mean ($selected | ForEach-Object { $_.run.usage.totalTokens })
            toolCallsPerRun = Get-Mean ($selected | ForEach-Object { $_.run.usage.toolCalls })
            creditsPerRun = Get-Mean ($selected | ForEach-Object { $_.run.credits })
        }
    })
    $taskDatasets += [pscustomobject]@{
        task = $task.key
        label = $task.label
        campaigns = $task.campaigns
        cells = $cells
    }
    $allRuns += $runs
}

if ($allRuns.Count -ne 96) {
    throw "Expected 96 total runs (8 tasks x 4 arms x 3), found $($allRuns.Count)."
}

$aggregateArms = @(foreach ($arm in $arms) {
    $selected = @($allRuns | Where-Object { $_.run.treatment -eq $arm.treatment })
    if ($selected.Count -ne 24) {
        throw "Expected n=24 for aggregate arm $($arm.code), found $($selected.Count)."
    }
    [pscustomobject]@{
        treatment = $arm.treatment
        code = $arm.code
        label = $arm.label
        n = $selected.Count
        workflowCompleted = @($selected | Where-Object { $_.run.status -eq 'completed' }).Count
        focusedTestsPassed = @($selected | Where-Object { $_.run.focusedTestsPassed }).Count
        blindScore = Get-Mean ($selected | ForEach-Object { $_.run.blindScore })
        activeMinutes = Get-Mean ($selected | ForEach-Object { $_.run.activeMinutes })
        wallClockMinutes = Get-Mean ($selected | ForEach-Object { $_.run.wallClockMinutes })
        tokensPerRun = Get-Mean ($selected | ForEach-Object { $_.run.usage.totalTokens })
        toolCallsPerRun = Get-Mean ($selected | ForEach-Object { $_.run.usage.toolCalls })
        creditsPerRun = Get-Mean ($selected | ForEach-Object { $_.run.credits })
    }
})

function Find-Aggregate([string]$Code) {
    @($aggregateArms | Where-Object { $_.code -eq $Code })[0]
}

$l0 = Find-Aggregate 'L0'
$l1 = Find-Aggregate 'L1'
$s0 = Find-Aggregate 'S0'
$s1 = Find-Aggregate 'S1'
$effects = [ordered]@{
    lightBaseline = [math]::Round($l1.blindScore - $l0.blindScore, 2)
    standardBaseline = [math]::Round($s1.blindScore - $s0.blindScore, 2)
    noBaselineStandardMinusLite = [math]::Round($s0.blindScore - $l0.blindScore, 2)
    fullBaselineStandardMinusLite = [math]::Round($s1.blindScore - $l1.blindScore, 2)
}

$absoluteOutput = if ([IO.Path]::IsPathRooted($OutputPath)) { $OutputPath } else { Join-Path $workspace $OutputPath }
[IO.Directory]::CreateDirectory((Split-Path -Parent $absoluteOutput)) | Out-Null
$jsonPath = [IO.Path]::ChangeExtension($absoluteOutput, '.json')
$summary = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    provenance = [ordered]@{
        score = 'two-blind-judges-per-run'
        samplePolicy = 'n=3-per-cell-no-replacement'
        matrix = '8-tasks-x-4-arms'
    }
    taskCount = $tasks.Count
    cellCount = $tasks.Count * $arms.Count
    runCount = $allRuns.Count
    tasks = $taskDatasets
    aggregateArms = $aggregateArms
    effects = $effects
}
[IO.File]::WriteAllText($jsonPath, (($summary | ConvertTo-Json -Depth 20) + "`n"), [Text.UTF8Encoding]::new($false))

$lines = @(
    '# MatrixSpec profiled 8-task 2x2 full report',
    '',
    "Generated: $([DateTimeOffset]::Now.ToString('yyyy-MM-dd HH:mm zzz'))",
    '',
    'Each cell is `n=3`; scores are means of two blind judges per frozen product diff. Failed or timed-out workflow traces are retained and judged without replacement.',
    '',
    '## Score matrix',
    '',
    '| Task | L0 | L1 | S0 | S1 |',
    '|---|---:|---:|---:|---:|'
)
foreach ($task in $taskDatasets) {
    $scores = @{}
    foreach ($cell in $task.cells) { $scores[$cell.code] = Format-Number $cell.blindScore }
    $lines += "| $($task.label) | $($scores.L0) | $($scores.L1) | $($scores.S0) | $($scores.S1) |"
}
$lines += @(
    "| **8-task macro mean** | **$(Format-Number $l0.blindScore)** | **$(Format-Number $l1.blindScore)** | **$(Format-Number $s0.blindScore)** | **$(Format-Number $s1.blindScore)** |",
    '',
    '## Aggregate reliability and cost',
    '',
    '| Arm | n | Workflow completed | Focused tests passed | Score | Active min/run | Tokens/run |',
    '|---|---:|---:|---:|---:|---:|---:|'
)
foreach ($arm in $aggregateArms) {
    $lines += "| $($arm.code) $($arm.label) | $($arm.n) | $($arm.workflowCompleted)/$($arm.n) | $($arm.focusedTestsPassed)/$($arm.n) | $(Format-Number $arm.blindScore) | $(Format-Number $arm.activeMinutes) | $(Format-Number ($arm.tokensPerRun / 1000000))M |"
}
$lines += @(
    '',
    '## Factor effects on blind score',
    '',
    "- Lite baseline effect (L1-L0): $('{0:+0.00;-0.00;0.00}' -f $effects.lightBaseline)",
    "- Standard baseline effect (S1-S0): $('{0:+0.00;-0.00;0.00}' -f $effects.standardBaseline)",
    "- Without baseline, Standard-Lite (S0-L0): $('{0:+0.00;-0.00;0.00}' -f $effects.noBaselineStandardMinusLite)",
    "- With full baseline, Standard-Lite (S1-L1): $('{0:+0.00;-0.00;0.00}' -f $effects.fullBaselineStandardMinusLite)",
    '',
    '## Campaign provenance',
    ''
)
foreach ($task in $taskDatasets) {
    $lines += "- $($task.label): $($task.campaigns -join ', ')"
}
[IO.File]::WriteAllText($absoluteOutput, (($lines -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))

[pscustomobject]@{
    output = $absoluteOutput
    json = $jsonPath
    tasks = $tasks.Count
    cells = $tasks.Count * $arms.Count
    runs = $allRuns.Count
}
