[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Experiment,
    [ValidateRange(1, 5)][int]$Replicates = 2,
    [ValidatePattern('^[a-z0-9][a-z0-9-]*$')][string]$EvaluationVariant = 'evaluation',
    [switch]$FullProductDiff
)

. (Join-Path $PSScriptRoot 'lib.ps1')

function Assert-JudgeResult([string]$Path, [string]$Candidate) {
    $result = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    if ([string]$result.candidate -ne $Candidate) { throw "Judge returned the wrong candidate label: $Candidate" }
    if (@($result.dimensions).Count -ne 6) { throw "Judge returned the wrong dimension count: $Candidate" }
    if (($result.dimensions | Measure-Object maxScore -Sum).Sum -ne 100) { throw "Rubric maxima do not sum to 100: $Candidate" }
    if (($result.dimensions | Measure-Object score -Sum).Sum -ne [int]$result.totalScore) { throw "Dimension scores do not match total: $Candidate" }
}

function New-JudgePackage($Context, $Run, [string]$Candidate, [string]$EvaluationRoot, [bool]$UseFullProductDiff) {
    $paths = Get-RunPaths $Context ([string]$Run.id)
    $package = Join-Path $EvaluationRoot "candidates\$Candidate"
    [IO.Directory]::CreateDirectory($package) | Out-Null
    $copies = [ordered]@{
        'task.md' = Resolve-From $Context.workspace ([string]$Context.task.assets.task)
        'contract.md' = Resolve-From $Context.workspace ([string]$Context.task.assets.contract)
        'rubric.md' = Resolve-From $Context.workspace ([string]$Context.task.assets.rubric)
        'tests.log' = Join-Path $paths.evidence 'test-01.log'
        'judge-prompt.md' = Resolve-From $Context.workspace ([string]$Context.task.assets.judgePrompt)
    }
    foreach ($entry in $copies.GetEnumerator()) {
        if (-not (Test-Path -LiteralPath $entry.Value -PathType Leaf)) { throw "Missing judge input: $($entry.Value)" }
        Copy-Item -LiteralPath $entry.Value -Destination (Join-Path $package $entry.Key) -Force
    }
    $productDiff = Join-Path $package 'product.diff'
    if ($UseFullProductDiff) {
        $diffLines = @(Get-OpenCodeProductDiffLines $paths.worktree ([string]$Context.task.baseline.commit) (Get-OpenCodeDiffExclusions $Context))
        $diffLines | Set-Content -LiteralPath $productDiff -Encoding utf8NoBOM
    } else {
        $sourceDiff = Join-Path $paths.evidence 'product.diff'
        if (-not (Test-Path -LiteralPath $sourceDiff -PathType Leaf)) { throw "Missing judge input: $sourceDiff" }
        Copy-Item -LiteralPath $sourceDiff -Destination $productDiff -Force
    }
    $baseline = Resolve-From $Context.workspace ([string]$Context.task.baseline.checkout)
    foreach ($relative in @($Context.task.validation.judgeContextPaths)) {
        $source = Join-Path $baseline ([string]$relative)
        if (-not (Test-Path -LiteralPath $source)) { continue }
        $target = Join-Path $package ("baseline\$relative")
        [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
        if (Test-Path -LiteralPath $source -PathType Container) {
            Copy-Item -LiteralPath $source -Destination $target -Recurse -Force
        } else {
            Copy-Item -LiteralPath $source -Destination $target -Force
        }
    }
    $package
}

function Invoke-Judge($Context, [string]$Candidate, [string]$Package, [int]$Replicate, [string]$EvaluationRoot) {
    $resultRoot = Join-Path $EvaluationRoot ("results\judge-{0:d2}\$Candidate" -f $Replicate)
    $judgeHome = Join-Path $EvaluationRoot (".judge-homes\judge-{0:d2}\$Candidate" -f $Replicate)
    [IO.Directory]::CreateDirectory($resultRoot) | Out-Null
    [IO.Directory]::CreateDirectory($judgeHome) | Out-Null
    $auth = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex\auth.json'
    Copy-Item -LiteralPath $auth -Destination (Join-Path $judgeHome 'auth.json') -Force
    $schema = Resolve-From $Context.workspace ([string]$Context.task.assets.judgeSchema)
    $final = Join-Path $resultRoot 'judge.final.json'
    $jsonl = Join-Path $resultRoot 'judge.jsonl'
    $stderr = Join-Path $resultRoot 'judge.stderr.txt'
    $prompt = (Get-Content -Raw -LiteralPath (Join-Path $Package 'judge-prompt.md')) + "`n`nAnonymous candidate label: $Candidate"
    $codex = (Get-Command $(if ($IsWindows) { 'codex.cmd' } else { 'codex' }) -ErrorAction Stop).Source
    $arguments = @(
        'exec', '--json', '--ignore-user-config', '-m', 'gpt-5.6-terra',
        '-c', 'model_reasoning_effort="high"', '-c', 'approval_policy="never"',
        '-c', 'web_search="disabled"', '-c', 'features.multi_agent=false',
        '-c', 'sandbox_workspace_write.network_access=false', '-s', 'read-only',
        '-C', $Package, '--output-schema', $schema, '-o', $final, '-'
    )
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $codex
    $info.WorkingDirectory = $Package
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.Environment['CODEX_HOME'] = $judgeHome
    foreach ($argument in $arguments) { $null = $info.ArgumentList.Add($argument) }
    $started = [DateTime]::UtcNow
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $info
    if (-not $process.Start()) { throw "Could not start judge for $Candidate replicate $Replicate." }
    $process.StandardInput.Write($prompt)
    $process.StandardInput.Close()
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(60 * 60 * 1000)) {
        $process.Kill($true)
        throw "Judge timed out for $Candidate replicate $Replicate."
    }
    Write-Utf8 $jsonl $stdoutTask.Result
    Write-Utf8 $stderr $stderrTask.Result
    if ($process.ExitCode -ne 0) { throw "Judge failed for $Candidate replicate $Replicate; see $stderr" }
    Assert-JudgeResult $final $Candidate
    $result = Get-Content -Raw -LiteralPath $final | ConvertFrom-Json
    Write-Json (Join-Path $resultRoot 'metadata.json') ([ordered]@{
        model = 'gpt-5.6-terra'
        reasoningEffort = 'high'
        durationSeconds = [math]::Round(([DateTime]::UtcNow - $started).TotalSeconds, 3)
    })
    [pscustomobject]@{candidate=$Candidate;replicate=$Replicate;score=[int]$result.totalScore}
}

$context = Get-OpenCodeContext $Experiment
Test-OpenCodeExperiment $context | Out-Null
$evaluationRoot = Join-Path $context.campaign $EvaluationVariant
$completed = @($context.experiment.runs | Where-Object {
    $paths = Get-RunPaths $context ([string]$_.id)
    if (-not (Test-Path -LiteralPath $paths.state)) { return $false }
    (Get-Content -Raw -LiteralPath $paths.state | ConvertFrom-Json).status -eq 'completed'
})
if (-not $completed.Count) { throw 'No completed runs are available for judging.' }
$labels = @('Candidate-A', 'Candidate-B', 'Candidate-C', 'Candidate-D', 'Candidate-E')
$map = @()
$packages = @{}
for ($index = 0; $index -lt $completed.Count; $index++) {
    $candidate = $labels[$index]
    $run = $completed[$index]
    $map += [ordered]@{candidate=$candidate;runId=[string]$run.id;treatment=[string]$run.treatment}
    $packages[$candidate] = New-JudgePackage $context $run $candidate $evaluationRoot ([bool]$FullProductDiff)
}
Write-Json (Join-Path $evaluationRoot 'blind-map.private.json') ([ordered]@{candidates=$map})
$scores = @()
foreach ($replicate in 1..$Replicates) {
    foreach ($entry in $map) {
        $scores += Invoke-Judge $context ([string]$entry.candidate) $packages[[string]$entry.candidate] $replicate $evaluationRoot
    }
}
$decoded = foreach ($entry in $map) {
    $candidateScores = @($scores | Where-Object candidate -eq $entry.candidate | Select-Object -ExpandProperty score)
    [ordered]@{
        runId = [string]$entry.runId
        treatment = [string]$entry.treatment
        scores = $candidateScores
        meanScore = [math]::Round(($candidateScores | Measure-Object -Average).Average, 2)
    }
}
$result = [ordered]@{schemaVersion=2;replicates=$Replicates;evaluationVariant=$EvaluationVariant;fullProductDiff=[bool]$FullProductDiff;runs=$decoded}
$scoreName = if ($EvaluationVariant -eq 'evaluation') { 'judge-scores.json' } else { "judge-scores.$EvaluationVariant.json" }
Write-Json (Join-Path $context.campaign "reports\$scoreName") $result
$result
