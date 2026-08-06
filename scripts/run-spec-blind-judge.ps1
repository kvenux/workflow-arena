[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$TaskId,
    [Parameter(Mandatory)][string]$OriginalArtifact,
    [Parameter(Mandatory)][string]$DeltaArtifact,
    [Parameter(Mandatory)][string]$BaselineFacts,
    [Parameter(Mandatory)][string]$GroundTruth,
    [Parameter(Mandatory)][string]$ProductRubric,
    [Parameter(Mandatory)][string]$OutputRoot,
    [int]$JudgeReplicates = 2,
    [string]$Model = 'gpt-5.6-terra',
    [string]$ReasoningEffort = 'high',
    [int]$LimitMinutes = 30
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\campaigns\critical-skills-ablation-v1\scripts\harness-lib.ps1')))

function Resolve-Input([string]$Path) {
    (Resolve-Path -LiteralPath $Path).Path
}

function Copy-Text([string]$Source, [string]$Destination) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Destination)) | Out-Null
    [IO.File]::WriteAllText($Destination, [IO.File]::ReadAllText($Source), [Text.UTF8Encoding]::new($false))
}

function Assert-Judgment([string]$Path, [string]$Candidate) {
    $value = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    if ([string]$value.candidate -ne $Candidate) { throw "Judge candidate mismatch in $Path" }
    $expected = [ordered]@{
        'Ground-truth behavioral coverage' = 30
        'Decision completeness and ambiguity closure' = 20
        'End-to-end seam propagation' = 20
        'Compatibility and failure safety' = 15
        'Verifiability' = 10
        'Implementation independence and information discipline' = 5
    }
    if (@($value.dimensions).Count -ne $expected.Count) { throw "Wrong dimension count in $Path" }
    $sum = 0
    foreach ($dimension in @($value.dimensions)) {
        $name = [string]$dimension.name
        if (-not $expected.Contains($name)) { throw "Unknown dimension '$name' in $Path" }
        if ([int]$dimension.maxScore -ne [int]$expected[$name]) { throw "Wrong max score for '$name' in $Path" }
        if ([int]$dimension.score -gt [int]$dimension.maxScore) { throw "Score exceeds max for '$name' in $Path" }
        $sum += [int]$dimension.score
    }
    if ($sum -ne [int]$value.totalScore) { throw "Dimension sum $sum does not equal total in $Path" }
    $value
}

$original = Resolve-Input $OriginalArtifact
$delta = Resolve-Input $DeltaArtifact
$baseline = Resolve-Input $BaselineFacts
$groundTruth = Resolve-Input $GroundTruth
$productRubric = Resolve-Input $ProductRubric
$root = [IO.Path]::GetFullPath($OutputRoot)
$evaluationRoot = Join-Path $PSScriptRoot '..\evaluation\spec-quality'
$specRubric = Resolve-Input (Join-Path $evaluationRoot 'rubric.md')
$judgePrompt = Resolve-Input (Join-Path $evaluationRoot 'judge-prompt.md')
$schema = Resolve-Input (Join-Path $evaluationRoot 'judge-output.schema.json')
$protocol = Resolve-Input (Join-Path $evaluationRoot 'protocol.md')

if (Test-Path -LiteralPath (Join-Path $root 'summary.json')) {
    throw "Frozen spec judgment already exists: $root"
}

foreach ($directory in @('packages', 'results', 'state', 'codex-homes')) {
    [IO.Directory]::CreateDirectory((Join-Path $root $directory)) | Out-Null
}
Copy-Text $protocol (Join-Path $root 'protocol.md')
Copy-Text $specRubric (Join-Path $root 'spec-rubric.md')
Copy-Text $schema (Join-Path $root 'judge-output.schema.json')

$order = @('original', 'delta') | Sort-Object { Get-Random }
$mapping = [ordered]@{
    schemaVersion = 1
    task = $TaskId
    createdAtUtc = [DateTime]::UtcNow.ToString('o')
    candidates = @(
        [ordered]@{ candidate = 'Candidate-A'; condition = $order[0]; source = $(if ($order[0] -eq 'original') { $original } else { $delta }) }
        [ordered]@{ candidate = 'Candidate-B'; condition = $order[1]; source = $(if ($order[1] -eq 'original') { $original } else { $delta }) }
    )
}
Write-JsonAtomic (Join-Path $root 'state\private-blind-map.json') $mapping

foreach ($entry in @($mapping.candidates)) {
    $package = Join-Path $root "packages\$($entry.candidate)"
    [IO.Directory]::CreateDirectory($package) | Out-Null
    Copy-Text $original (Join-Path $package 'problem.md')
    Copy-Text $baseline (Join-Path $package 'baseline-facts.md')
    Copy-Text $groundTruth (Join-Path $package 'ground-truth.md')
    Copy-Text $productRubric (Join-Path $package 'product-rubric.md')
    Copy-Text $specRubric (Join-Path $package 'spec-rubric.md')
    Copy-Text ([string]$entry.source) (Join-Path $package 'candidate.md')
}

$sourceAuth = Join-Path $env:USERPROFILE '.codex\auth.json'
if (-not (Test-Path -LiteralPath $sourceAuth)) { throw "Missing Codex auth: $sourceAuth" }
$executable = Get-CodexExecutable
$jobs = [Collections.Generic.List[object]]::new()

foreach ($judge in 1..$JudgeReplicates) {
    foreach ($entry in @($mapping.candidates)) {
        $candidate = [string]$entry.candidate
        $package = Join-Path $root "packages\$candidate"
        $result = Join-Path $root ("results\judge-{0:d2}\{1}" -f $judge, $candidate)
        $judgeHome = Join-Path $root ("codex-homes\judge-{0:d2}-{1}" -f $judge, $candidate)
        [IO.Directory]::CreateDirectory($result) | Out-Null
        Initialize-CodexHome $judgeHome $sourceAuth

        $prompt = (Get-Content -Raw -LiteralPath $judgePrompt) + "`n`nAnonymous candidate label: $candidate"
        Write-Utf8 (Join-Path $result 'prompt.md') $prompt
        $finalPath = Join-Path $result 'judge.final.json'
        $stdoutPath = Join-Path $result 'judge.jsonl'
        $stderrPath = Join-Path $result 'judge.stderr.txt'
        $arguments = @(
            'exec', '--json', '--ignore-user-config', '-m', $Model,
            '-c', "model_reasoning_effort=`"$ReasoningEffort`"",
            '-c', 'approval_policy="never"',
            '-c', 'web_search="disabled"',
            '-c', 'features.multi_agent=false',
            '-c', 'sandbox_workspace_write.network_access=false',
            '-s', 'read-only', '-C', $package,
            '--output-schema', $schema, '-o', $finalPath, '-'
        )
        $info = [Diagnostics.ProcessStartInfo]::new()
        $info.FileName = $executable
        $info.WorkingDirectory = $package
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $utf8 = [Text.UTF8Encoding]::new($false)
        $info.StandardInputEncoding = $utf8
        $info.StandardOutputEncoding = $utf8
        $info.StandardErrorEncoding = $utf8
        $info.Environment['CODEX_HOME'] = $judgeHome
        $info.Environment['SUPERPOWERS_DISABLE_TELEMETRY'] = '1'
        foreach ($argument in $arguments) { $null = $info.ArgumentList.Add($argument) }
        $process = [Diagnostics.Process]::new()
        $process.StartInfo = $info
        $started = [DateTime]::UtcNow
        if (-not $process.Start()) { throw "Could not start judge $judge for $candidate" }
        $process.StandardInput.Write($prompt)
        $process.StandardInput.Close()
        $jobs.Add([pscustomobject]@{
            judge = $judge; candidate = $candidate; process = $process; started = $started
            stdoutTask = $process.StandardOutput.ReadToEndAsync(); stderrTask = $process.StandardError.ReadToEndAsync()
            stdoutPath = $stdoutPath; stderrPath = $stderrPath; finalPath = $finalPath
        })
    }
}

$deadline = [DateTime]::UtcNow.AddMinutes($LimitMinutes)
while (@($jobs | Where-Object { -not $_.process.HasExited }).Count) {
    if ([DateTime]::UtcNow -ge $deadline) {
        foreach ($job in @($jobs | Where-Object { -not $_.process.HasExited })) { $job.process.Kill($true) }
        throw 'Spec blind judgment timed out.'
    }
    Start-Sleep -Milliseconds 250
}

$judgments = @()
foreach ($job in $jobs) {
    Write-Utf8 $job.stdoutPath $job.stdoutTask.Result
    Write-Utf8 $job.stderrPath $job.stderrTask.Result
    if ($job.process.ExitCode -ne 0) { throw "Judge $($job.judge) failed for $($job.candidate); see $($job.stderrPath)" }
    $value = Assert-Judgment $job.finalPath $job.candidate
    $usage = Get-LogSummary @($job.stdoutPath)
    $condition = [string]@($mapping.candidates | Where-Object candidate -eq $job.candidate)[0].condition
    $judgments += [pscustomobject]@{
        judge = $job.judge; candidate = $job.candidate; condition = $condition
        score = [int]$value.totalScore; fatalLeakage = [bool]$value.fatalLeakage
        topGaps = @($value.topGaps); durationSeconds = [math]::Round(([DateTime]::UtcNow - $job.started).TotalSeconds, 3)
        tokens = [long]$usage.usage.totalTokens; result = $job.finalPath
    }
}

$groups = foreach ($condition in @('original', 'delta')) {
    $items = @($judgments | Where-Object condition -eq $condition)
    [ordered]@{
        condition = $condition
        n = $items.Count
        meanScore = [math]::Round((($items.score | Measure-Object -Average).Average), 2)
        minScore = ($items.score | Measure-Object -Minimum).Minimum
        maxScore = ($items.score | Measure-Object -Maximum).Maximum
        fatalLeakage = (@($items | Where-Object fatalLeakage).Count -gt 0)
        meanJudgeTokens = [math]::Round((($items.tokens | Measure-Object -Average).Average), 0)
    }
}
$originalGroup = @($groups | Where-Object condition -eq 'original')[0]
$deltaGroup = @($groups | Where-Object condition -eq 'delta')[0]
$summary = [ordered]@{
    schemaVersion = 1
    task = $TaskId
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    model = $Model
    reasoningEffort = $ReasoningEffort
    blindJudgeReplicates = $JudgeReplicates
    groups = @($groups)
    scoreDifference = [math]::Round(([double]$deltaGroup.meanScore - [double]$originalGroup.meanScore), 2)
    judgments = @($judgments)
}
Write-JsonAtomic (Join-Path $root 'summary.json') $summary

$lines = @(
    "# $TaskId specification-quality blind judgment",
    '',
    '| Condition | N | Mean | Min | Max | Fatal leakage | Mean judge tokens |',
    '|---|---:|---:|---:|---:|---|---:|'
)
foreach ($group in $groups) {
    $lines += "| $($group.condition) | $($group.n) | $($group.meanScore) | $($group.minScore) | $($group.maxScore) | $($group.fatalLeakage) | $($group.meanJudgeTokens) |"
}
$lines += @('', "Delta minus original: **$($summary.scoreDifference)**", '', '## Judge gaps', '')
foreach ($judgment in $judgments | Sort-Object condition,judge) {
    $lines += "### $($judgment.condition), judge $($judgment.judge), score $($judgment.score)"
    $lines += ''
    if (@($judgment.topGaps).Count) { foreach ($gap in @($judgment.topGaps)) { $lines += "- $gap" } }
    else { $lines += '- No material gap reported.' }
    $lines += ''
}
Write-Utf8 (Join-Path $root 'summary.md') (($lines -join "`n") + "`n")
$summary
