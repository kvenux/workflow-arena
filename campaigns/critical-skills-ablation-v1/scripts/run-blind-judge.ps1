[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [int]$MaxParallel = 2,
    [int]$TimeoutMinutes = 60,
    [ValidateRange(0, 99)][int]$Replicate = 0,
    [switch]$PrepareOnly,
    [switch]$SkipPrepare,
    [switch]$Resume,
    [switch]$SelfTest,
    [string]$InternalCandidate
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-Value($Object, [string[]]$Names, $Default = $null) {
    foreach ($name in $Names) {
        $property = $Object.PSObject.Properties[$name]
        if ($null -ne $property -and $null -ne $property.Value -and [string]$property.Value -ne '') { return $property.Value }
    }
    return $Default
}

function Write-JsonAtomic([string]$Path, $Value) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
    $temporary = "$Path.tmp"
    $Value | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $temporary -Encoding utf8NoBOM
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Get-ConditionForStage($Pair, [string]$Which) {
    $explicit = Get-Value $Pair @("${Which}Condition", "${Which}ConditionId")
    if ($explicit) { return ([string]$explicit).ToUpperInvariant() }
    $id = [string](Get-Value $Pair @('pairId', 'baseTrajectory', 'id', 'trajectory', 'trajectoryId'))
    if ($id -match '^terse-') { return $(if ($Which -eq 'pre') { 'C00' } else { 'C01' }) }
    if ($id -match '^spec-') { return $(if ($Which -eq 'pre') { 'C10' } else { 'C11' }) }
    throw "snapshotPairs entry '$id' must name pre/post conditions."
}

function Get-CandidateStates($Experiment) {
    $states = @()
    if ($Experiment.PSObject.Properties['candidateStates']) {
        foreach ($state in @($Experiment.candidateStates)) {
            $states += [pscustomobject]@{
                condition = ([string](Get-Value $state @('condition', 'conditionId'))).ToUpperInvariant()
                replicate = [int](Get-Value $state @('replicate', 'replicateNumber'))
                trajectory = [string](Get-Value $state @('trajectory', 'trajectoryId', 'pairId'))
                stage = ([string](Get-Value $state @('stage', 'snapshot'))).Replace('_', '-')
                relativePath = [string](Get-Value $state @('path', 'relativePath'))
            }
        }
    }
    else {
        foreach ($pair in @($Experiment.snapshotPairs)) {
            $id = [string](Get-Value $pair @('pairId', 'baseTrajectory', 'id', 'trajectory', 'trajectoryId'))
            $replicate = [int](Get-Value $pair @('replicate', 'replicateNumber') (($id -replace '^.*-r', '') -as [int]))
            foreach ($which in @('pre', 'post')) {
                $stage = if ($which -eq 'pre') { 'pre-review' } else { 'post-review' }
                $runId = Get-Value $pair @("${which}Run", "${which}RunId")
                $path = Get-Value $pair @("${which}Path", "${which}StatePath") $(if ($runId) { "runs/$runId" } else { "runs/{0}/{1}" -f $id, $stage })
                $states += [pscustomobject]@{ condition = Get-ConditionForStage $pair $which; replicate = $replicate; trajectory = $id; stage = $stage; relativePath = ([string]$path).Replace('\', '/') }
            }
        }
    }
    if ($states.Count -ne 12) { throw "Expected 12 states, found $($states.Count)." }
    return $states
}

function New-OrReadBlindMap($Experiment, [string]$Path) {
    $states = @(Get-CandidateStates $Experiment)
    if (Test-Path -LiteralPath $Path) {
        $map = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    }
    else {
        $shuffled = @($states | Sort-Object { [guid]::NewGuid() })
        $entries = for ($index = 0; $index -lt $shuffled.Count; $index++) {
            [ordered]@{
                candidate = 'Candidate-' + [char]([int][char]'A' + $index)
                condition = $shuffled[$index].condition
                replicate = $shuffled[$index].replicate
                trajectory = $shuffled[$index].trajectory
                stage = $shuffled[$index].stage
                statePath = $shuffled[$index].relativePath
            }
        }
        $map = [ordered]@{ schemaVersion = 1; generatedAtUtc = [DateTime]::UtcNow.ToString('o'); candidates = @($entries) }
        Write-JsonAtomic $Path $map
        $map = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    }
    $expectedLabels = 0..11 | ForEach-Object { 'Candidate-' + [char]([int][char]'A' + $_) }
    $labels = @($map.candidates | ForEach-Object { [string]$_.candidate })
    $stateKeys = @($map.candidates | ForEach-Object { "$($_.condition)-r$($_.replicate)" })
    if ((Compare-Object ($expectedLabels | Sort-Object) ($labels | Sort-Object)) -or ($stateKeys | Select-Object -Unique).Count -ne 12) {
        throw 'blind-map.json must bijectively map Candidate-A..L to the 12 frozen states.'
    }
    $expectedStates = @($states | ForEach-Object { "$($_.condition)-r$($_.replicate)|$($_.relativePath.Replace('\','/'))" } | Sort-Object)
    $actualStates = @($map.candidates | ForEach-Object { "$($_.condition)-r$($_.replicate)|$(([string]$_.statePath).Replace('\','/'))" } | Sort-Object)
    if (Compare-Object $expectedStates $actualStates) { throw 'blind-map.json does not match the current experiment snapshot map.' }
    return $map
}

function Resolve-BaselineRoot([string]$ExperimentRoot) {
    foreach ($path in @((Join-Path $ExperimentRoot 'fixtures\cli-baseline'), (Join-Path $ExperimentRoot '..\..\fixtures\cli-baseline'))) {
        if (Test-Path -LiteralPath $path -PathType Container) { return (Resolve-Path $path).Path }
    }
    throw 'Missing frozen fixtures/cli-baseline judge context.'
}

function New-AnonymousPackages([string]$ExperimentRoot, $BlindMap) {
    $candidateRoot = Join-Path $ExperimentRoot 'evaluation\candidates'
    $baselineRoot = Resolve-BaselineRoot $ExperimentRoot
    New-Item -ItemType Directory -Force -Path $candidateRoot | Out-Null
    foreach ($entry in @($BlindMap.candidates)) {
        $label = [string]$entry.candidate
        $stateRoot = Join-Path $ExperimentRoot ([string]$entry.statePath)
        $package = Join-Path $candidateRoot $label
        New-Item -ItemType Directory -Force -Path $package | Out-Null
        $copies = [ordered]@{
            'task.md' = Join-Path $ExperimentRoot 'task.md'
            'contract.md' = Join-Path $ExperimentRoot 'ground-truth\contract.md'
            'rubric.md' = Join-Path $ExperimentRoot 'ground-truth\rubric.md'
            'product.diff' = Join-Path $stateRoot 'product-code.diff'
            'tests.log' = Join-Path $stateRoot 'tests.log'
            'judge-prompt.md' = Join-Path $ExperimentRoot 'evaluation\judge-prompt.md'
        }
        foreach ($copy in $copies.GetEnumerator()) {
            if (-not (Test-Path -LiteralPath $copy.Value -PathType Leaf)) { throw "Missing judge input: $($copy.Value)" }
            Copy-Item -LiteralPath $copy.Value -Destination (Join-Path $package $copy.Key) -Force
        }
        foreach ($relativePath in @('pkg\cmd\project\item-list\item_list.go', 'pkg\cmd\project\shared\queries\resolve_fields.go', 'pkg\cmd\project\shared\queries\queries.go')) {
            $source = Join-Path $baselineRoot $relativePath
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing baseline context: $source" }
            $target = Join-Path $package "baseline\$relativePath"
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
            Copy-Item -LiteralPath $source -Destination $target -Force
        }
        $files = @(Get-ChildItem -LiteralPath $package -File -Recurse | Where-Object Name -ne 'manifest.json' | Sort-Object FullName)
        $manifest = [ordered]@{
            schemaVersion = 1
            candidate = $label
            files = @($files | ForEach-Object { [ordered]@{ name = $_.FullName.Substring($package.Length).TrimStart('\', '/').Replace('\', '/'); bytes = $_.Length; sha256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() } })
        }
        Write-JsonAtomic (Join-Path $package 'manifest.json') $manifest
        $allNames = @($files | ForEach-Object { $_.FullName.Substring($package.Length) }) -join "`n"
        if ($allNames -match '(?i)(C00|C01|C10|C11|terse-r|spec-r|pre-review|post-review)') { throw "Identity leak in anonymous package $label." }
    }
}

function Assert-JudgeResult([string]$Path, [string]$Candidate) {
    $result = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    if ([string]$result.candidate -ne $Candidate) { throw "Judge returned wrong label for $Candidate." }
    if (@($result.dimensions).Count -ne 6) { throw "Judge must return six dimensions for $Candidate." }
    $max = ($result.dimensions | Measure-Object maxScore -Sum).Sum
    $score = ($result.dimensions | Measure-Object score -Sum).Sum
    if ([int]$max -ne 100 -or [int]$score -ne [int]$result.totalScore) { throw "Invalid score arithmetic for $Candidate." }
}

function Get-JudgeUsage([string]$Path) {
    $usage = [ordered]@{ inputTokens = 0L; cachedInputTokens = 0L; outputTokens = 0L; totalTokens = 0L }
    if (-not (Test-Path -LiteralPath $Path)) { return $usage }
    foreach ($line in Get-Content -LiteralPath $Path) {
        try { $event = $line | ConvertFrom-Json } catch { continue }
        if ($null -eq $event -or -not $event.PSObject.Properties['type'] -or $event.type -ne 'turn.completed' -or -not $event.PSObject.Properties['usage']) { continue }
        $usage.inputTokens += [long]$event.usage.input_tokens
        $usage.cachedInputTokens += [long]$event.usage.cached_input_tokens
        $usage.outputTokens += [long]$event.usage.output_tokens
    }
    $usage.totalTokens = $usage.inputTokens + $usage.outputTokens
    return $usage
}

function Assert-PluginFreeHome([string]$JudgeHome) {
    $previous = $env:CODEX_HOME
    try {
        $env:CODEX_HOME = $JudgeHome
        $plugins = (& codex plugin list --json 2>&1 | Out-String) | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or @($plugins.installed).Count -ne 0) { throw "Judge home is not plugin-free: $JudgeHome" }
    }
    finally { $env:CODEX_HOME = $previous }
}

function Invoke-Judge([string]$ExperimentRoot, [string]$Candidate, [int]$JudgeReplicate, [int]$LimitMinutes, [bool]$Continue) {
    $replicateName = 'judge-{0:d2}' -f $JudgeReplicate
    $package = Join-Path $ExperimentRoot "evaluation\candidates\$Candidate"
    $resultRoot = Join-Path $ExperimentRoot "evaluation\results\$replicateName\$Candidate"
    $judgeHome = Join-Path $ExperimentRoot "evaluation\.judge-homes\$replicateName\$Candidate"
    $finalPath = Join-Path $resultRoot 'judge.final.json'
    $metadataPath = Join-Path $resultRoot 'metadata.json'
    $stdoutPath = Join-Path $resultRoot 'judge.jsonl'
    $stderrPath = Join-Path $resultRoot 'judge.stderr.txt'
    New-Item -ItemType Directory -Force -Path $resultRoot, $judgeHome | Out-Null
    if (Test-Path -LiteralPath $finalPath) {
        if (-not $Continue) { throw "$replicateName/$Candidate already exists; pass -Resume." }
        Assert-JudgeResult $finalPath $Candidate
        if(-not(Test-Path $metadataPath)){
            $sessionFiles=@(Get-ChildItem (Join-Path $judgeHome 'sessions') -Recurse -Filter '*.jsonl' -File -ErrorAction SilentlyContinue)
            $started=if($sessionFiles.Count){($sessionFiles|Measure-Object CreationTimeUtc -Minimum).Minimum}else{(Get-Item $finalPath).CreationTimeUtc}
            $ended=(Get-Item $finalPath).LastWriteTimeUtc
            Write-JsonAtomic $metadataPath ([ordered]@{ schemaVersion = 1; candidate = $Candidate; replicate = $JudgeReplicate; model = 'gpt-5.6-terra'; reasoningEffort = 'high'; sandbox = 'read-only'; startedAtUtc = $started.ToString('o'); endedAtUtc = $ended.ToString('o'); durationSeconds = [math]::Round(($ended-$started).TotalSeconds, 3); usage = Get-JudgeUsage $stdoutPath; recoveredFromCompletedOutput = $true })
        }
        return
    }
    $auth = Join-Path $env:USERPROFILE '.codex\auth.json'
    if (-not (Test-Path -LiteralPath $auth)) { throw "Codex auth is missing: $auth" }
    Copy-Item -LiteralPath $auth -Destination (Join-Path $judgeHome 'auth.json') -Force
    Assert-PluginFreeHome $judgeHome
    $prompt = (Get-Content -Raw -LiteralPath (Join-Path $package 'judge-prompt.md')) + "`n`nAnonymous candidate label: $Candidate"
    $schema = Join-Path $ExperimentRoot 'evaluation\judge-output.schema.json'
    $arguments = @('exec', '--json', '--ignore-user-config', '-m', 'gpt-5.6-terra', '-c', 'model_reasoning_effort="high"', '-c', 'approval_policy="never"', '-c', 'web_search="disabled"', '-c', 'features.multi_agent=false', '-c', 'sandbox_workspace_write.network_access=false', '-s', 'read-only', '-C', $package, '--output-schema', $schema, '-o', $finalPath, '-')
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = (Get-Command codex.cmd -ErrorAction Stop).Source
    $info.WorkingDirectory = $package
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $info.Environment['CODEX_HOME'] = $judgeHome
    foreach ($argument in $arguments) { $null = $info.ArgumentList.Add($argument) }
    $started = [DateTime]::UtcNow
    $process = [Diagnostics.Process]::new(); $process.StartInfo = $info
    if (-not $process.Start()) { throw "Failed to start $replicateName/$Candidate." }
    $process.StandardInput.Write($prompt); $process.StandardInput.Close()
    $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit($LimitMinutes * 60000)) { $process.Kill($true); throw "$replicateName/$Candidate timed out." }
    $stdout.Result | Set-Content -LiteralPath $stdoutPath -Encoding utf8NoBOM
    $stderr.Result | Set-Content -LiteralPath $stderrPath -Encoding utf8NoBOM
    if ($process.ExitCode -ne 0) { throw "$replicateName/$Candidate exited $($process.ExitCode); see $stderrPath" }
    Assert-JudgeResult $finalPath $Candidate
    Write-JsonAtomic $metadataPath ([ordered]@{ schemaVersion = 1; candidate = $Candidate; replicate = $JudgeReplicate; model = 'gpt-5.6-terra'; reasoningEffort = 'high'; sandbox = 'read-only'; startedAtUtc = $started.ToString('o'); endedAtUtc = [DateTime]::UtcNow.ToString('o'); durationSeconds = [math]::Round(([DateTime]::UtcNow - $started).TotalSeconds, 3); usage = Get-JudgeUsage $stdoutPath })
}

function Invoke-SelfTest {
    $fake = [pscustomobject]@{ snapshotPairs = @(1..3 | ForEach-Object { [pscustomobject]@{ id = "terse-r$_"; replicate = $_ }; [pscustomobject]@{ id = "spec-r$_"; replicate = $_ } }) }
    if (@(Get-CandidateStates $fake).Count -ne 12) { throw 'Candidate expansion self-test failed.' }
    $realExperimentPath = Join-Path $Root 'experiment.json'
    if (Test-Path -LiteralPath $realExperimentPath) {
        $realStates = @(Get-CandidateStates (Get-Content -Raw -LiteralPath $realExperimentPath | ConvertFrom-Json))
        if (($realStates | Where-Object relativePath -eq 'runs/c00-r1').Count -ne 1) { throw 'preRun/postRun interface self-test failed.' }
    }
    'run-blind-judge self-test passed'
}

if ($SelfTest) { Invoke-SelfTest; exit 0 }
$experiment = Get-Content -Raw -LiteralPath (Join-Path $Root 'experiment.json') | ConvertFrom-Json
$blindMap = New-OrReadBlindMap $experiment (Join-Path $Root 'state\blind-map.json')
if ($InternalCandidate) {
    if ($Replicate -lt 1) { throw '-InternalCandidate requires a positive -Replicate.' }
    Invoke-Judge $Root $InternalCandidate $Replicate $TimeoutMinutes $Resume.IsPresent
    exit
}
if (-not $SkipPrepare) { New-AnonymousPackages $Root $blindMap }
if ($PrepareOnly) { "Prepared $(@($blindMap.candidates).Count) anonymous packages."; exit }
if ($MaxParallel -lt 1) { throw '-MaxParallel must be positive.' }
$judgeReplicates = if ($Replicate -eq 0) { @(1, 2) } else { @($Replicate) }
$jobs = foreach ($judgeReplicate in $judgeReplicates) { foreach ($entry in @($blindMap.candidates)) { [pscustomobject]@{ candidate = [string]$entry.candidate; replicate = $judgeReplicate } } }
$scriptPath = $MyInvocation.MyCommand.Path; $rootValue = $Root; $timeoutValue = $TimeoutMinutes; $resumeValue = $Resume.IsPresent
$outcomes = @($jobs | ForEach-Object -Parallel {
    try { & $using:scriptPath -Root $using:rootValue -TimeoutMinutes $using:timeoutValue -Replicate $_.replicate -Resume:$using:resumeValue -InternalCandidate $_.candidate; [pscustomobject]@{ candidate = $_.candidate; replicate = $_.replicate; ok = $true; error = $null } }
    catch { [pscustomobject]@{ candidate = $_.candidate; replicate = $_.replicate; ok = $false; error = $_.Exception.Message } }
} -ThrottleLimit $MaxParallel)
$failures = @($outcomes | Where-Object { -not $_.ok })
if ($failures.Count) { throw "Blind judge failures: $(($failures | ForEach-Object { "judge-$($_.replicate)/$($_.candidate): $($_.error)" }) -join '; ')" }
'Blind judging complete.'
