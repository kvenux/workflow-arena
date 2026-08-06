[CmdletBinding()]
param([Parameter(Mandatory)][string]$Experiment)

. (Join-Path $PSScriptRoot 'lib.ps1')

$context = Get-OpenCodeContext $Experiment
Test-OpenCodeExperiment $context | Out-Null
$judgePath = Join-Path $context.campaign 'reports\judge-scores.json'
$judgeRuns = if (Test-Path -LiteralPath $judgePath) { @((Get-Content -Raw -LiteralPath $judgePath | ConvertFrom-Json).runs) } else { @() }
$rows = @()
foreach ($run in @($context.experiment.runs)) {
    $paths = Get-RunPaths $context ([string]$run.id)
    if (-not (Test-Path -LiteralPath $paths.state)) { continue }

    $state = Get-Content -Raw -LiteralPath $paths.state | ConvertFrom-Json
    $evaluationPath = Join-Path $paths.evidence 'evaluation.json'
    $evaluation = if (Test-Path -LiteralPath $evaluationPath) {
        Get-Content -Raw -LiteralPath $evaluationPath | ConvertFrom-Json
    } else {
        $null
    }
    $wallSeconds = if ($null -ne $state.PSObject.Properties['activeWallClockSeconds']) {
        [double]$state.activeWallClockSeconds
    } else {
        ([datetime]$state.updatedAtUtc - [datetime]$state.startedAtUtc).TotalSeconds
    }
    $stateAdoption = Get-Value $state 'treatmentAdoption' $null
    $treatmentAdopted = if ($null -ne $evaluation) {
        [bool]$evaluation.treatmentAdopted
    } elseif ($null -ne $stateAdoption) {
        [bool](Get-Value $stateAdoption 'complete' $false)
    } else {
        $null
    }
    $missingSkills = if ($null -ne $stateAdoption) {
        @((Get-Value $stateAdoption 'missingStages' (Get-Value $stateAdoption 'missingSkills' @()))) -join ', '
    } else {
        ''
    }
    $judge = @($judgeRuns | Where-Object { [string]$_.runId -eq [string]$run.id } | Select-Object -First 1)
    $resumeState = Get-Value $state 'resume' $null
    $rows += [pscustomobject]@{
        runId = [string]$run.id
        treatment = [string]$run.treatment
        status = [string]$state.status
        candidateTokens = [long]$state.usage.totalTokens
        cachedTokens = [long]$state.usage.cachedInputTokens
        outputTokens = [long]$state.usage.outputTokens
        reasoningTokens = [long]$state.usage.reasoningTokens
        operatorTokens = [long]$state.operator.usage.totalTokens
        toolCalls = [int]$state.usage.toolCalls
        questions = [int]$state.interaction.questionParts
        operatorTurns = [int]$state.operator.turns
        wallSeconds = [math]::Round($wallSeconds, 1)
        testsPassed = if ($null -ne $evaluation) { [bool]$evaluation.testsPassed } else { $null }
        treatmentAdopted = $treatmentAdopted
        missingSkills = $missingSkills
        resumed = if ($null -ne $resumeState) { [bool](Get-Value $resumeState 'resumed' $false) } else { $false }
        interruptedUsageMayBeUnreported = if ($null -ne $resumeState) { [bool](Get-Value $resumeState 'interruptedUsageMayBeUnreported' $false) } else { $false }
        blindScores = if ($judge.Count) { @($judge[0].scores) } else { @() }
        blindMean = if ($judge.Count) { [double]$judge[0].meanScore } else { $null }
        files = if ($null -ne $evaluation) { [int]$evaluation.diff.files } else { 0 }
        additions = if ($null -ne $evaluation) { [int]$evaluation.diff.additions } else { 0 }
        deletions = if ($null -ne $evaluation) { [int]$evaluation.diff.deletions } else { 0 }
    }
}

$bare = @($rows | Where-Object treatment -eq 'bare' | Select-Object -First 1)
$superpowers = @($rows | Where-Object treatment -eq 'superpowers' | Select-Object -First 1)
$contrast = if ($bare.Count -and $superpowers.Count) {
    [ordered]@{
        superpowersMinusBareCandidateTokens = [long]$superpowers[0].candidateTokens - [long]$bare[0].candidateTokens
        bareTestsPassed = $bare[0].testsPassed
        superpowersTestsPassed = $superpowers[0].testsPassed
    }
} else {
    $null
}
$result = [ordered]@{
    schemaVersion = 2
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    experiment = [string]$context.experiment.id
    task = [string]$context.task.id
    agent = [ordered]@{
        runtime = 'opencode'
        version = [string]$context.experiment.agent.version
        model = [string]$context.experiment.agent.model
    }
    design = [string](Get-Value $context.experiment 'design' 'paired-unbounded-token-pilot')
    tokenLimit = 'provider-window-only'
    runs = $rows
    contrast = $contrast
}

$reports = Join-Path $context.campaign 'reports'
[IO.Directory]::CreateDirectory($reports) | Out-Null
Write-Json (Join-Path $reports 'summary.json') $result
$lines = @(
    "# $($context.task.id): OpenCode GLM-5.2 workflow arm",
    '',
    'This report belongs only to the standalone OpenCode agent benchmark and must not be merged into another agent lane.',
    '',
    '| Run | Treatment | Status | Candidate tokens | Operator tokens | Wall s | Tools | Questions | Adopted | Hidden tests | Blind scores | Mean | Resumed | Diff |',
    '|---|---|---|---:|---:|---:|---:|---:|---|---|---|---:|---|---|'
)
foreach ($row in $rows) {
    $lines += "| $($row.runId) | $($row.treatment) | $($row.status) | $($row.candidateTokens) | $($row.operatorTokens) | $($row.wallSeconds) | $($row.toolCalls) | $($row.questions) | $($row.treatmentAdopted) | $($row.testsPassed) | $($row.blindScores -join ', ') | $($row.blindMean) | $($row.resumed) | $($row.files) files, +$($row.additions)/-$($row.deletions) |"
}
$lines += @(
    '',
    'This task-arm has one preregistered repetition and supports directional comparison only.',
    'Candidate quota is subscription capacity and is not converted to USD. Operator usage is reported separately from candidate usage.'
)
$lines | Set-Content -LiteralPath (Join-Path $reports 'summary.md') -Encoding utf8NoBOM
$result
