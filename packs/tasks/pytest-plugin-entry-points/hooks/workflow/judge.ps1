[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath,
    [string]$InternalCandidate,
    [int]$JudgeReplicate,
    [switch]$PackageOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Json([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, (($Value | ConvertTo-Json -Depth 10) + "`n"), [Text.UTF8Encoding]::new($false))
}

function Get-Context {
    $resolvedExperiment = (Resolve-Path -LiteralPath $ExperimentPath).Path
    $directory = Split-Path -Parent $resolvedExperiment
    $experiment = Get-Content -Raw -LiteralPath $resolvedExperiment | ConvertFrom-Json
    $workspace = [IO.Path]::GetFullPath((Join-Path $directory ([string]$experiment.workspaceRoot)))
    $taskPath = [IO.Path]::GetFullPath((Join-Path $directory ([string]$experiment.taskPack)))
    [pscustomobject]@{experiment=$experiment;workspace=$workspace;task=(Get-Content -Raw -LiteralPath $taskPath|ConvertFrom-Json);plan=(Get-Content -Raw -LiteralPath $PlanPath|ConvertFrom-Json)}
}

function Assert-Result([string]$Path, [string]$Candidate) {
    $result = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    if ([string]$result.candidate -ne $Candidate) { throw "Judge returned the wrong candidate: $Candidate" }
    if (@($result.dimensions).Count -ne 6) { throw "Judge returned an invalid dimension count: $Candidate" }
    if ((@($result.dimensions) | Measure-Object maxScore -Sum).Sum -ne 100) { throw "Rubric maxima do not sum to 100: $Candidate" }
    if ((@($result.dimensions) | Measure-Object score -Sum).Sum -ne [int]$result.totalScore) { throw "Judge total is inconsistent: $Candidate" }
}

function Get-Usage([string]$Path) {
    $usage = [ordered]@{inputTokens=0L;cachedInputTokens=0L;outputTokens=0L;totalTokens=0L}
    foreach ($line in @(Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue)) {
        if ($line -notmatch '"type"\s*:\s*"turn\.completed"') { continue }
        try { $event = $line | ConvertFrom-Json } catch { continue }
        $usage.inputTokens += [long]$event.usage.input_tokens
        $usage.cachedInputTokens += [long]$event.usage.cached_input_tokens
        $usage.outputTokens += [long]$event.usage.output_tokens
    }
    $usage.totalTokens = $usage.inputTokens + $usage.outputTokens
    $usage
}

function Assert-PluginFree([string]$JudgeHome) {
    $previous = $env:CODEX_HOME
    try {
        $env:CODEX_HOME = $JudgeHome
        $plugins = (& codex plugin list --json 2>&1 | Out-String) | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or @($plugins.installed).Count) { throw "Judge home is not plugin-free: $JudgeHome" }
    } finally { $env:CODEX_HOME = $previous }
}

function New-BlindMap($Context) {
    $path = Join-Path $Root 'state\blind-map.json'
    if (Test-Path -LiteralPath $path) { return Get-Content -Raw -LiteralPath $path | ConvertFrom-Json }
    $runs = @($Context.plan.rows.runId | ForEach-Object { [string]$_ })
    $shuffled = @($runs)
    for ($index = $shuffled.Count - 1; $index -gt 0; $index--) {
        $swap = [Security.Cryptography.RandomNumberGenerator]::GetInt32($index + 1)
        $temporary = $shuffled[$index]; $shuffled[$index] = $shuffled[$swap]; $shuffled[$swap] = $temporary
    }
    $entries = for ($index = 0; $index -lt $shuffled.Count; $index++) {
        [ordered]@{candidate=('Candidate-' + [char]([int][char]'A' + $index));run=$shuffled[$index]}
    }
    $map = [ordered]@{schemaVersion=1;createdAtUtc=[DateTime]::UtcNow.ToString('o');candidates=@($entries)}
    Write-Json $path $map
    $map | ConvertTo-Json -Depth 5 | ConvertFrom-Json
}

function New-Packages($Context, $Map) {
    $candidateRoot = Join-Path $Root 'evaluation\candidates'
    [IO.Directory]::CreateDirectory($candidateRoot) | Out-Null
    $assetMap = [ordered]@{task='task.md';contract='contract.md';rubric='rubric.md'}
    foreach ($entry in @($Map.candidates)) {
        $package = Join-Path $candidateRoot ([string]$entry.candidate)
        if (Test-Path -LiteralPath $package) { Remove-Item -LiteralPath $package -Recurse -Force }
        [IO.Directory]::CreateDirectory($package) | Out-Null
        foreach ($asset in $assetMap.GetEnumerator()) {
            $source = Join-Path $Context.workspace ([string]$Context.task.assets.($asset.Key))
            Copy-Item -LiteralPath $source -Destination (Join-Path $package $asset.Value) -Force
        }
        Copy-Item -LiteralPath (Join-Path $Root "runs\$($entry.run)\product-code.diff") -Destination (Join-Path $package 'product.diff') -Force
        Copy-Item -LiteralPath (Join-Path $Root "runs\$($entry.run)\tests.log") -Destination (Join-Path $package 'tests.log') -Force
        Copy-Item -LiteralPath (Join-Path $Context.workspace ([string]$Context.task.assets.judgePrompt)) -Destination (Join-Path $package 'judge-prompt.md') -Force
        $baseline = Join-Path $Context.workspace ([string]$Context.task.baseline.checkout)
        foreach ($relative in @($Context.task.validation.judgeContextPaths)) {
            $source = Join-Path $baseline ([string]$relative)
            $target = Join-Path $package (Join-Path 'baseline' ([string]$relative))
            [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
            Copy-Item -LiteralPath $source -Destination $target -Force
        }
        $files = Get-ChildItem -LiteralPath $package -File -Recurse | Where-Object Name -ne 'manifest.json' | Sort-Object FullName
        Write-Json (Join-Path $package 'manifest.json') ([ordered]@{schemaVersion=1;candidate=$entry.candidate;files=@($files|ForEach-Object{[ordered]@{name=$_.FullName.Substring($package.Length).TrimStart('\','/').Replace('\','/');bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}})})
    }
}

function Assert-JudgeInputs($Context) {
    $schema = Join-Path $Context.workspace ([string]$Context.task.assets.judgeSchema)
    if (-not (Test-Path -LiteralPath $schema -PathType Leaf)) { throw "Missing Judge output schema: $schema" }
}

function Assert-Packages($Map) {
    foreach ($entry in @($Map.candidates)) {
        $package = Join-Path $Root "evaluation\candidates\$($entry.candidate)"
        $manifestPath = Join-Path $package 'manifest.json'
        if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw "Missing Judge package manifest: $($entry.candidate)" }
        $manifest = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
        if ([string]$manifest.candidate -ne [string]$entry.candidate) { throw "Judge package label mismatch: $($entry.candidate)" }
        foreach ($required in @('task.md','contract.md','rubric.md','product.diff','tests.log','judge-prompt.md')) {
            if (-not (Test-Path -LiteralPath (Join-Path $package $required) -PathType Leaf)) { throw "Missing Judge package input '$required': $($entry.candidate)" }
        }
        $declaredNames = @($manifest.files | ForEach-Object { [string]$_.name } | Sort-Object)
        if (@($declaredNames | Select-Object -Unique).Count -ne $declaredNames.Count) { throw "Duplicate Judge package manifest entry: $($entry.candidate)" }
        $diskNames = @(Get-ChildItem -LiteralPath $package -File -Recurse | Where-Object Name -ne 'manifest.json' | ForEach-Object {
            $_.FullName.Substring($package.Length).TrimStart('\','/').Replace('\','/')
        } | Sort-Object)
        if (($declaredNames -join "`n") -cne ($diskNames -join "`n")) { throw "Judge package file set does not match its manifest: $($entry.candidate)" }
        foreach ($file in @($manifest.files)) {
            $path = Join-Path $package ([string]$file.name)
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing declared Judge package file '$($file.name)': $($entry.candidate)" }
            if ((Get-Item -LiteralPath $path).Length -ne [long]$file.bytes) { throw "Judge package byte count mismatch for '$($file.name)': $($entry.candidate)" }
            if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$file.sha256) { throw "Judge package hash mismatch for '$($file.name)': $($entry.candidate)" }
        }
    }
}

function Invoke-Judge($Context, [string]$Candidate, [int]$Replicate) {
    $package = Join-Path $Root "evaluation\candidates\$Candidate"
    $resultRoot = Join-Path $Root ("evaluation\results\judge-{0:d2}\$Candidate" -f $Replicate)
    $judgeHome = Join-Path $Root ("evaluation\.judge-homes\judge-{0:d2}\$Candidate" -f $Replicate)
    $final = Join-Path $resultRoot 'judge.final.json'
    [IO.Directory]::CreateDirectory($resultRoot) | Out-Null
    [IO.Directory]::CreateDirectory($judgeHome) | Out-Null
    if (Test-Path -LiteralPath $final) { Assert-Result $final $Candidate; return }
        Copy-Item -LiteralPath (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex/auth.json') -Destination (Join-Path $judgeHome 'auth.json') -Force
    Assert-PluginFree $judgeHome
    $prompt = (Get-Content -Raw -LiteralPath (Join-Path $package 'judge-prompt.md')) + "`n`nAnonymous candidate label: $Candidate"
    $prompt | Set-Content -LiteralPath (Join-Path $resultRoot 'prompt.txt') -Encoding utf8NoBOM
    $stdout = Join-Path $resultRoot 'judge.jsonl'; $stderr = Join-Path $resultRoot 'judge.stderr.txt'
    $schema = Join-Path $Context.workspace ([string]$Context.task.assets.judgeSchema)
    $codex = (Get-Command $(if ($IsWindows) { 'codex.cmd' } else { 'codex' }) -ErrorAction Stop).Source
    $arguments = @('exec','--json','--ignore-user-config','-m','gpt-5.6-terra','-c','model_reasoning_effort="high"','-c','approval_policy="never"','-c','web_search="disabled"','-c','features.multi_agent=false','-c','sandbox_workspace_write.network_access=false','-s','read-only','-C',$package,'--output-schema',$schema,'-o',$final,'-')
    $info = [Diagnostics.ProcessStartInfo]::new(); $info.FileName=$codex; $info.WorkingDirectory=$package; $info.UseShellExecute=$false; $info.CreateNoWindow=$true; $info.RedirectStandardInput=$true; $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true; $info.Environment['CODEX_HOME']=$judgeHome
    foreach ($argument in $arguments) { $null = $info.ArgumentList.Add($argument) }
    $started=[DateTime]::UtcNow; $process=[Diagnostics.Process]::new(); $process.StartInfo=$info
    if (-not $process.Start()) { throw "Failed to start blind judge: $Candidate" }
    $process.StandardInput.Write($prompt); $process.StandardInput.Close(); $stdoutTask=$process.StandardOutput.ReadToEndAsync(); $stderrTask=$process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(3600000)) { $process.Kill($true); throw "Blind judge timed out: $Candidate" }
    $stdoutTask.Result | Set-Content -LiteralPath $stdout -Encoding utf8NoBOM; $stderrTask.Result | Set-Content -LiteralPath $stderr -Encoding utf8NoBOM
    if ($process.ExitCode -ne 0) { throw "Blind judge failed: $Candidate; see $stderr" }
    Assert-Result $final $Candidate
    Write-Json (Join-Path $resultRoot 'metadata.json') ([ordered]@{schemaVersion=1;candidate=$Candidate;replicate=$Replicate;model='gpt-5.6-terra';reasoningEffort='high';startedAtUtc=$started.ToString('o');endedAtUtc=[DateTime]::UtcNow.ToString('o');usage=(Get-Usage $stdout)})
}

$Root = [IO.Path]::GetFullPath($Root)
$context = Get-Context
$map = New-BlindMap $context
if ($InternalCandidate) { Invoke-Judge $context $InternalCandidate $JudgeReplicate; exit 0 }
Assert-JudgeInputs $context
New-Packages $context $map
Assert-Packages $map
if ($PackageOnly) { "Prepared and verified $(@($map.candidates).Count) anonymous Judge packages."; exit 0 }
$script=$MyInvocation.MyCommand.Path; $rootValue=$Root; $experimentValue=$ExperimentPath; $planValue=$PlanPath
foreach ($replicate in 1..([int]$context.experiment.driverConfig.blindJudgeReplicates)) {
    $results = @($map.candidates.candidate) | ForEach-Object -Parallel {
        $candidate = $_
        try { & $using:script -Root $using:rootValue -ExperimentPath $using:experimentValue -PlanPath $using:planValue -InternalCandidate $candidate -JudgeReplicate $using:replicate; [pscustomobject]@{candidate=$candidate;ok=$true;error=$null} }
        catch { [pscustomobject]@{candidate=$candidate;ok=$false;error=$_.Exception.Message} }
    } -ThrottleLimit 3
    $results | Format-Table -AutoSize
    $failures=@($results|Where-Object{-not $_.ok}); if($failures.Count){throw "Blind judge failures: $(($failures|ForEach-Object{"$($_.candidate): $($_.error)"})-join '; ')"}
}
