[CmdletBinding()]
param(
    [string]$OutputRoot = (Join-Path (Split-Path $PSScriptRoot -Parent) 'reports')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$openCodeRoot = Split-Path $PSScriptRoot -Parent
. (Join-Path $openCodeRoot 'engine\lib.ps1')

$pricing = Get-Content -Raw -LiteralPath (Join-Path $openCodeRoot 'pricing-2026-07-30.json') | ConvertFrom-Json
$campaignSpecs = @(
    [ordered]@{ task = 'pytest-plugin'; campaign = 'glm52-pytest-plugin-entry-points-superpowers-official-plugin-v3'; corrected = $false },
    [ordered]@{ task = 'cli-fields'; campaign = 'glm52-cli-item-list-fields-superpowers-official-plugin-v2'; corrected = $false },
    [ordered]@{ task = 'sqlmodel'; campaign = 'glm52-sqlmodel-superpowers-official-plugin-v2'; corrected = $true },
    [ordered]@{ task = 'axum'; campaign = 'glm52-axum-superpowers-official-plugin-v3'; corrected = $false },
    [ordered]@{ task = 'bat'; campaign = 'glm52-bat-sanitize-superpowers-official-plugin-v1'; corrected = $true },
    [ordered]@{ task = 'prometheus'; campaign = 'glm52-prometheus-utf8-negotiation-superpowers-official-plugin-v1'; corrected = $true },
    [ordered]@{ task = 'pytest-addini'; campaign = 'glm52-pytest-addini-type-expressions-superpowers-official-plugin-v1'; corrected = $true },
    [ordered]@{ task = 'eslint'; campaign = 'glm52-eslint-preserve-caught-error-superpowers-official-plugin-v1'; corrected = $true }
)

function Get-CandidateUsd($Usage) {
    (([double]$Usage.inputTokens * [double]$pricing.candidate.input) +
        ([double]$Usage.cachedInputTokens * [double]$pricing.candidate.cachedInput) +
        (([double]$Usage.outputTokens + [double]$Usage.reasoningTokens) * [double]$pricing.candidate.output)) / 1e6
}

function Get-TerraUsd($Usage) {
    if ($null -eq $Usage) { return 0.0 }
    $input = [double](Get-Value $Usage 'inputTokens' (Get-Value $Usage 'input_tokens' 0))
    $cached = [double](Get-Value $Usage 'cachedInputTokens' (Get-Value $Usage 'cached_input_tokens' 0))
    $output = [double](Get-Value $Usage 'outputTokens' (Get-Value $Usage 'output_tokens' 0))
    $noncached = [math]::Max(0, $input - $cached)
    (($noncached * [double]$pricing.operatorAndJudge.input) +
        ($cached * [double]$pricing.operatorAndJudge.cachedInput) +
        ($output * [double]$pricing.operatorAndJudge.output)) / 1e6
}

function Get-DiffStats([string]$Path) {
    $lines = @(Get-Content -LiteralPath $Path)
    [pscustomobject]@{
        files = @($lines | Where-Object { $_ -like 'diff --git *' }).Count
        additions = @($lines | Where-Object { $_.StartsWith('+') -and -not $_.StartsWith('+++') }).Count
        deletions = @($lines | Where-Object { $_.StartsWith('-') -and -not $_.StartsWith('---') }).Count
    }
}

function Measure-JudgeFiles([IO.FileInfo[]]$Files) {
    $input = 0L
    $cached = 0L
    $output = 0L
    $seconds = 0.0
    foreach ($file in $Files) {
        $turn = @(Get-Content -LiteralPath $file.FullName | ForEach-Object {
            try { $_ | ConvertFrom-Json } catch { $null }
        } | Where-Object type -eq 'turn.completed') | Select-Object -Last 1
        if ($null -ne $turn) {
            $input += [long]$turn.usage.input_tokens
            $cached += [long]$turn.usage.cached_input_tokens
            $output += [long]$turn.usage.output_tokens
        }
        $metadataPath = Join-Path $file.Directory.FullName 'metadata.json'
        if (Test-Path -LiteralPath $metadataPath) {
            $seconds += [double](Get-Content -Raw -LiteralPath $metadataPath | ConvertFrom-Json).durationSeconds
        }
    }
    $usage = [pscustomobject]@{ input_tokens = $input; cached_input_tokens = $cached; output_tokens = $output }
    [ordered]@{
        calls = $Files.Count
        inputTokens = $input
        cachedInputTokens = $cached
        outputTokens = $output
        totalTokens = $input + $output
        aggregateSeconds = [math]::Round($seconds, 1)
        usdEquivalent = [math]::Round((Get-TerraUsd $usage), 4)
    }
}

$runs = @()
$selectedJudgeFiles = @()
$supersededJudgeFiles = @()
foreach ($spec in $campaignSpecs) {
    $campaign = Join-Path $openCodeRoot "campaigns\$($spec.campaign)"
    $scoreName = if ($spec.corrected) { 'judge-scores.evaluation-full-diff-v2.json' } else { 'judge-scores.json' }
    $scores = Get-Content -Raw -LiteralPath (Join-Path $campaign "reports\$scoreName") | ConvertFrom-Json
    $scoreByRun = @{}
    foreach ($entry in $scores.runs) { $scoreByRun[[string]$entry.runId] = $entry }

    $selectedEvaluation = if ($spec.corrected) { 'evaluation-full-diff-v2' } else { 'evaluation' }
    $selectedJudgeFiles += @(Get-ChildItem -LiteralPath (Join-Path $campaign "$selectedEvaluation\results") -Recurse -Filter judge.jsonl)
    if ($spec.corrected) {
        $supersededJudgeFiles += @(Get-ChildItem -LiteralPath (Join-Path $campaign 'evaluation\results') -Recurse -Filter judge.jsonl)
    }

    foreach ($runId in @('b-r1', 's-r1')) {
        $state = Get-Content -Raw -LiteralPath (Join-Path $campaign "runs\$runId\state.json") | ConvertFrom-Json
        $evaluation = Get-Content -Raw -LiteralPath (Join-Path $campaign "runs\$runId\evidence\evaluation.json") | ConvertFrom-Json
        $processes = @(Get-Content -LiteralPath (Join-Path $campaign "runs\$runId\evidence\processes.jsonl") | ForEach-Object { $_ | ConvertFrom-Json })
        $candidateMeasure = $processes | Where-Object actor -eq 'candidate' | Measure-Object durationSeconds -Sum
        $operatorMeasure = $processes | Where-Object actor -eq 'operator' | Measure-Object durationSeconds -Sum
        $candidateSeconds = [double](Get-Value $candidateMeasure 'Sum' 0)
        $operatorSeconds = [double](Get-Value $operatorMeasure 'Sum' 0)
        $operatorUsage = Get-Value (Get-Value $state 'operator') 'usage'
        $diffPath = if ($spec.corrected) {
            $candidate = if ($runId -eq 'b-r1') { 'Candidate-A' } else { 'Candidate-B' }
            Join-Path $campaign "evaluation-full-diff-v2\candidates\$candidate\product.diff"
        } else {
            Join-Path $campaign "runs\$runId\evidence\product.diff"
        }
        $diff = Get-DiffStats $diffPath
        $score = $scoreByRun[$runId]
        $candidateUsd = Get-CandidateUsd $state.usage
        $operatorUsd = Get-TerraUsd $operatorUsage
        $runs += [pscustomobject][ordered]@{
            task = [string]$spec.task
            campaign = [string]$spec.campaign
            runId = $runId
            treatment = if ($runId -eq 'b-r1') { 'bare' } else { 'superpowers' }
            status = [string]$state.status
            hiddenTestsPassed = [bool]$evaluation.testsPassed
            blindScores = @($score.scores | ForEach-Object { [int]$_ })
            blindMean = [double]$score.meanScore
            judgeScoreSource = $scoreName
            candidateSeconds = [math]::Round($candidateSeconds, 1)
            operatorSeconds = [math]::Round($operatorSeconds, 1)
            candidateTokens = [long]$state.usage.totalTokens
            candidateInputTokens = [long]$state.usage.inputTokens
            candidateCachedInputTokens = [long]$state.usage.cachedInputTokens
            candidateOutputTokens = [long]$state.usage.outputTokens
            candidateReasoningTokens = [long]$state.usage.reasoningTokens
            operatorTokens = if ($null -ne $operatorUsage) { [long]$operatorUsage.totalTokens } else { 0L }
            candidateUsdEquivalent = [math]::Round($candidateUsd, 4)
            operatorUsdEquivalent = [math]::Round($operatorUsd, 4)
            implementationUsdEquivalent = [math]::Round($candidateUsd + $operatorUsd, 4)
            toolCalls = [int]$state.usage.toolCalls
            questions = [int](Get-Value (Get-Value $state 'interaction') 'questionParts' 0)
            resumed = [bool](Get-Value (Get-Value $state 'resume') 'resumed' $false)
            interruptedUsageMayBeUnreported = [bool](Get-Value (Get-Value $state 'resume') 'interruptedUsageMayBeUnreported' $false)
            files = [int]$diff.files
            additions = [int]$diff.additions
            deletions = [int]$diff.deletions
        }
    }
}

$armSummary = foreach ($arm in @('bare', 'superpowers')) {
    $group = @($runs | Where-Object treatment -eq $arm)
    [ordered]@{
        treatment = $arm
        runs = $group.Count
        hiddenPasses = @($group | Where-Object hiddenTestsPassed).Count
        blindMean = [math]::Round(($group | Measure-Object blindMean -Average).Average, 2)
        candidateHours = [math]::Round((($group | Measure-Object candidateSeconds -Sum).Sum / 3600), 2)
        operatorMinutes = [math]::Round((($group | Measure-Object operatorSeconds -Sum).Sum / 60), 1)
        candidateTokens = [long](($group | Measure-Object candidateTokens -Sum).Sum)
        operatorTokens = [long](($group | Measure-Object operatorTokens -Sum).Sum)
        toolCalls = [int](($group | Measure-Object toolCalls -Sum).Sum)
        questions = [int](($group | Measure-Object questions -Sum).Sum)
        candidateUsdEquivalent = [math]::Round(($group | Measure-Object candidateUsdEquivalent -Sum).Sum, 2)
        operatorUsdEquivalent = [math]::Round(($group | Measure-Object operatorUsdEquivalent -Sum).Sum, 2)
        implementationUsdEquivalent = [math]::Round(($group | Measure-Object implementationUsdEquivalent -Sum).Sum, 2)
    }
}

$selectedJudge = Measure-JudgeFiles @($selectedJudgeFiles)
$supersededJudge = Measure-JudgeFiles @($supersededJudgeFiles)
$implementationUsd = [double](($runs | Measure-Object implementationUsdEquivalent -Sum).Sum)
$allJudgeUsd = [double]$selectedJudge.usdEquivalent + [double]$supersededJudge.usdEquivalent

$report = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    agent = [ordered]@{ runtime = 'opencode'; version = '1.18.9'; model = 'zai-coding-plan/glm-5.2' }
    design = [ordered]@{ tasks = 8; runsPerTreatment = 8; repetitionsPerTaskArm = 1; blindJudgeReplicates = 2 }
    pricing = $pricing
    runs = $runs
    arms = $armSummary
    judgeOverhead = [ordered]@{
        selected = $selectedJudge
        supersededDueToIncompleteDiffPackaging = $supersededJudge
        allExecutedUsdEquivalent = [math]::Round($allJudgeUsd, 2)
    }
    totalExecutedUsdEquivalent = [math]::Round($implementationUsd + $allJudgeUsd, 2)
    caveats = @(
        'Each task-arm has n=1; results are directional, not a variance estimate.',
        'Candidate active time sums actor=candidate process records and excludes operator time and scheduler gaps.',
        'Four resumed Superpowers runs disclose possible unreported usage from cancelled in-flight requests.',
        'Prometheus hidden checks require details not fully disclosed by the frozen public contract; interpret that task separately.',
        'Five task pairs use corrected full-diff blind judging because the original path allowlist omitted newly created source or test files.'
    )
}

[IO.Directory]::CreateDirectory($OutputRoot) | Out-Null
$jsonPath = Join-Path $OutputRoot 'glm52-superpowers-8task.json'
$mdPath = Join-Path $OutputRoot 'glm52-superpowers-8task.md'
Write-Json $jsonPath $report

$bare = @($armSummary | Where-Object treatment -eq 'bare')[0]
$super = @($armSummary | Where-Object treatment -eq 'superpowers')[0]
$lines = [Collections.Generic.List[string]]::new()
$lines.Add('# OpenCode GLM-5.2: Bare vs Superpowers')
$lines.Add('')
$lines.Add('Eight upstream tasks, one formal run per task-arm, two independent blind judges per run. Scores for five tasks use the preserved `evaluation-full-diff-v2` correction; original incomplete-diff scores remain on disk but are superseded.')
$lines.Add('')
$lines.Add('## Aggregate')
$lines.Add('')
$lines.Add('| Arm | Hidden pass | Blind mean | Candidate time | Candidate tokens | Operator tokens | Tools | Questions | Candidate USD-eq | Operator USD-eq |')
$lines.Add('| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |')
foreach ($arm in $armSummary) {
    $lines.Add("| $($arm.treatment) | $($arm.hiddenPasses)/$($arm.runs) | $($arm.blindMean) | $($arm.candidateHours) h | $([math]::Round($arm.candidateTokens / 1e6, 2))M | $([math]::Round($arm.operatorTokens / 1e6, 2))M | $($arm.toolCalls) | $($arm.questions) | `$$($arm.candidateUsdEquivalent) | `$$($arm.operatorUsdEquivalent) |")
}
$lines.Add('')
$lines.Add("Superpowers changes blind mean by **$([math]::Round($super.blindMean - $bare.blindMean, 2))**, candidate tokens by **$([math]::Round($super.candidateTokens / $bare.candidateTokens, 2))x**, and candidate active time by **$([math]::Round($super.candidateHours / $bare.candidateHours, 2))x**.")
$lines.Add('')
$lines.Add('## Per-task results')
$lines.Add('')
$lines.Add('| Task | Bare score / hidden | Superpowers score / hidden | Bare min / M tokens / USD-eq | Superpowers min / M tokens / USD-eq | Questions |')
$lines.Add('| --- | ---: | ---: | ---: | ---: | ---: |')
foreach ($spec in $campaignSpecs) {
    $b = @($runs | Where-Object { $_.task -eq $spec.task -and $_.treatment -eq 'bare' })[0]
    $s = @($runs | Where-Object { $_.task -eq $spec.task -and $_.treatment -eq 'superpowers' })[0]
    $bPass = if ($b.hiddenTestsPassed) { 'pass' } else { 'fail' }
    $sPass = if ($s.hiddenTestsPassed) { 'pass' } else { 'fail' }
    $lines.Add("| $($spec.task) | $($b.blindMean) / $bPass | $($s.blindMean) / $sPass | $([math]::Round($b.candidateSeconds / 60, 1)) / $([math]::Round($b.candidateTokens / 1e6, 2)) / `$$($b.implementationUsdEquivalent) | $([math]::Round($s.candidateSeconds / 60, 1)) / $([math]::Round($s.candidateTokens / 1e6, 2)) / `$$($s.implementationUsdEquivalent) | $($s.questions) |")
}
$lines.Add('')
$lines.Add('## Cost and validity boundaries')
$lines.Add('')
$lines.Add("Candidate plus operator implementation cost is **`$$([math]::Round($implementationUsd, 2)) API-equivalent**. The selected 32 judge calls add **`$$($selectedJudge.usdEquivalent)**. The superseded 20 judge calls caused by the packaging defect add **`$$($supersededJudge.usdEquivalent)**, so all executed model work is **`$$($report.totalExecutedUsdEquivalent) API-equivalent**. These are token-price estimates, not incremental subscription charges.")
$lines.Add('')
$lines.Add('- `candidateSeconds` excludes operator response time and the diagnosed Prometheus scheduler/launch gap.')
$lines.Add('- Resumed SQLModel, Axum, Bat, and Prometheus treatment runs may underreport cancelled in-flight usage.')
$lines.Add('- Prometheus is not a clean contract-validity comparison: some exact hidden expectations were not disclosed, and the operator declined one relevant encoding clarification.')
$lines.Add('- With one run per task-arm, do not interpret the aggregate as a confidence interval or stable estimate of variance.')
$lines.Add('')
$lines.Add('Pricing sources: [Z.AI GLM-5.2](https://docs.z.ai/guides/overview/pricing) and [OpenAI API pricing](https://developers.openai.com/api/docs/pricing).')
Write-Utf8 $mdPath (($lines -join "`n") + "`n")

[pscustomobject]@{ json = $jsonPath; markdown = $mdPath; runs = $runs.Count; totalExecutedUsdEquivalent = $report.totalExecutedUsdEquivalent }
