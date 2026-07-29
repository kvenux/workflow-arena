[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [int]$MaxParallel = 3,
    [int]$TimeoutMinutes = 60,
    [ValidateRange(1,99)][int]$Replicate = 1,
    [switch]$PrepareOnly,
    [switch]$SkipPrepare,
    [switch]$Resume,
    [switch]$SelfTest,
    [string]$InternalCandidate
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-JsonAtomic([string]$Path, $Value) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
    $temporary = "$Path.tmp"
    $Value | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $temporary -Encoding utf8NoBOM
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Get-BlindMap([string]$Path) {
    $map = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    $labels = @($map.candidates | ForEach-Object { [string]$_.candidate } | Sort-Object)
    $runs = @($map.candidates | ForEach-Object { [string]$_.run } | Sort-Object)
    if (($labels -join ',') -ne 'Candidate-S,Candidate-T,Candidate-U' -or ($runs -join ',') -ne 'eo-r1,eo-r2,eo-r3') { throw 'Invalid ESLint OpenSpec blind map.' }
    return $map
}

function New-AnonymousPackages([string]$ExperimentRoot, $BlindMap) {
    $candidateRoot = Join-Path $ExperimentRoot 'evaluation\candidates'
    $baselineRoot = Join-Path $ExperimentRoot 'fixtures\eslint-baseline'
    New-Item -ItemType Directory -Force -Path $candidateRoot | Out-Null
    foreach ($entry in @($BlindMap.candidates)) {
        $label = [string]$entry.candidate; $run = [string]$entry.run
        $package = Join-Path $candidateRoot $label
        New-Item -ItemType Directory -Force -Path $package | Out-Null
        $copies = [ordered]@{
            'task.md'=Join-Path $ExperimentRoot 'task.md'; 'contract.md'=Join-Path $ExperimentRoot 'ground-truth\contract.md'
            'rubric.md'=Join-Path $ExperimentRoot 'ground-truth\rubric.md'; 'product.diff'=Join-Path $ExperimentRoot "runs\$run\product-code.diff"
            'tests.log'=Join-Path $ExperimentRoot "runs\$run\tests.log"; 'judge-prompt.md'=Join-Path $ExperimentRoot 'evaluation\judge-prompt.md'
        }
        foreach ($copy in $copies.GetEnumerator()) {
            if (-not (Test-Path -LiteralPath $copy.Value -PathType Leaf)) { throw "Missing judge input: $($copy.Value)" }
            Copy-Item -LiteralPath $copy.Value -Destination (Join-Path $package $copy.Key) -Force
        }
        foreach ($relative in @('lib\rules\preserve-caught-error.js','lib\types\rules.d.ts','docs\src\rules\preserve-caught-error.md')) {
            $source = Join-Path $baselineRoot $relative; $target = Join-Path $package "baseline\$relative"
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
            Copy-Item -LiteralPath $source -Destination $target -Force
        }
        $files = @(Get-ChildItem -LiteralPath $package -File -Recurse | Where-Object Name -ne 'manifest.json' | Sort-Object FullName)
        Write-JsonAtomic (Join-Path $package 'manifest.json') ([ordered]@{schemaVersion=1;candidate=$label;files=@($files|ForEach-Object{[ordered]@{name=$_.FullName.Substring($package.Length).TrimStart('\','/').Replace('\','/');bytes=$_.Length;sha256=(Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}})})
    }
}

function Assert-JudgeResult([string]$Path, [string]$Candidate) {
    $result = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    if ([string]$result.candidate -ne $Candidate -or @($result.dimensions).Count -ne 6) { throw "Invalid judge structure for $Candidate." }
    if (($result.dimensions|Measure-Object maxScore -Sum).Sum -ne 100 -or ($result.dimensions|Measure-Object score -Sum).Sum -ne [int]$result.totalScore) { throw "Invalid score arithmetic for $Candidate." }
}

function Get-JudgeUsage([string]$Path) {
    $usage=[ordered]@{inputTokens=0L;cachedInputTokens=0L;outputTokens=0L;totalTokens=0L}
    if(Test-Path $Path){foreach($line in Get-Content $Path){try{$event=$line|ConvertFrom-Json}catch{continue};if($null -eq $event -or -not $event.PSObject.Properties['type'] -or $event.type -ne 'turn.completed' -or -not $event.PSObject.Properties['usage']){continue};$usage.inputTokens += [long]$event.usage.input_tokens;$usage.cachedInputTokens += [long]$event.usage.cached_input_tokens;$usage.outputTokens += [long]$event.usage.output_tokens}}
    $usage.totalTokens=$usage.inputTokens+$usage.outputTokens; return $usage
}

function Assert-PluginFreeHome([string]$JudgeHome) {
    $previous=$env:CODEX_HOME
    try{$env:CODEX_HOME=$JudgeHome;$plugins=(& codex plugin list --json 2>&1|Out-String)|ConvertFrom-Json;if($LASTEXITCODE-ne 0-or @($plugins.installed).Count-ne 0){throw "Judge home is not plugin-free: $JudgeHome"}}
    finally{$env:CODEX_HOME=$previous}
}

function Invoke-Judge([string]$ExperimentRoot,[string]$Candidate,[int]$JudgeReplicate,[int]$LimitMinutes,[bool]$Continue) {
    $replicateName='judge-{0:d2}' -f $JudgeReplicate
    $package=Join-Path $ExperimentRoot "evaluation\candidates\$Candidate"; $resultRoot=Join-Path $ExperimentRoot "evaluation\results\$replicateName\$Candidate"
    $judgeHome=Join-Path $ExperimentRoot "evaluation\.judge-homes\$replicateName\$Candidate"; $finalPath=Join-Path $resultRoot 'judge.final.json';$metadataPath=Join-Path $resultRoot 'metadata.json'
    $stdoutPath=Join-Path $resultRoot 'judge.jsonl';$stderrPath=Join-Path $resultRoot 'judge.stderr.txt'
    New-Item -ItemType Directory -Force -Path $resultRoot,$judgeHome|Out-Null
    if(Test-Path $finalPath){
        if(-not $Continue){throw "$replicateName/$Candidate exists."}
        Assert-JudgeResult $finalPath $Candidate
        if(-not(Test-Path $metadataPath)){
            $started=(Get-Item $stdoutPath).CreationTimeUtc;$ended=(Get-Item $finalPath).LastWriteTimeUtc
            Write-JsonAtomic $metadataPath ([ordered]@{schemaVersion=1;candidate=$Candidate;replicate=$JudgeReplicate;model='gpt-5.6-terra';reasoningEffort='high';sandbox='read-only';startedAtUtc=$started.ToString('o');endedAtUtc=$ended.ToString('o');durationSeconds=[math]::Round(($ended-$started).TotalSeconds,3);usage=Get-JudgeUsage $stdoutPath;recoveredAfterMetadataFailure=$true})
        }
        return
    }
    $auth=Join-Path $env:USERPROFILE '.codex\auth.json';Copy-Item -LiteralPath $auth -Destination (Join-Path $judgeHome 'auth.json') -Force;Assert-PluginFreeHome $judgeHome
    $prompt=(Get-Content -Raw (Join-Path $package 'judge-prompt.md'))+"`n`nAnonymous candidate label: $Candidate"
    $arguments=@('exec','--json','--ignore-user-config','-m','gpt-5.6-terra','-c','model_reasoning_effort="high"','-c','approval_policy="never"','-c','web_search="disabled"','-c','features.multi_agent=false','-c','sandbox_workspace_write.network_access=false','-s','read-only','-C',$package,'--output-schema',(Join-Path $ExperimentRoot 'evaluation\judge-output.schema.json'),'-o',$finalPath,'-')
    $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=(Get-Command codex.cmd -ErrorAction Stop).Source;$info.WorkingDirectory=$package;$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardInput=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true;$info.Environment['CODEX_HOME']=$judgeHome
    foreach($argument in $arguments){$null=$info.ArgumentList.Add($argument)}
    $started=[DateTime]::UtcNow;$process=[Diagnostics.Process]::new();$process.StartInfo=$info;if(-not $process.Start()){throw "Failed to start $replicateName/$Candidate."};$process.StandardInput.Write($prompt);$process.StandardInput.Close();$stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
    if(-not $process.WaitForExit($LimitMinutes*60000)){$process.Kill($true);throw "$replicateName/$Candidate timed out."}
    $stdout.Result|Set-Content $stdoutPath -Encoding utf8NoBOM;$stderr.Result|Set-Content $stderrPath -Encoding utf8NoBOM;if($process.ExitCode-ne 0){throw "$replicateName/$Candidate exited $($process.ExitCode)."};Assert-JudgeResult $finalPath $Candidate
    Write-JsonAtomic $metadataPath ([ordered]@{schemaVersion=1;candidate=$Candidate;replicate=$JudgeReplicate;model='gpt-5.6-terra';reasoningEffort='high';sandbox='read-only';startedAtUtc=$started.ToString('o');endedAtUtc=[DateTime]::UtcNow.ToString('o');durationSeconds=[math]::Round(([DateTime]::UtcNow-$started).TotalSeconds,3);usage=Get-JudgeUsage $stdoutPath})
}

$Root=[IO.Path]::GetFullPath($Root)
if($SelfTest){$map=Get-BlindMap (Join-Path $Root 'state\blind-map.json');if(@($map.candidates).Count-ne 3){throw 'Blind map self-test failed.'};'eslint openspec blind judge self-test passed';exit}
$blindMap=Get-BlindMap (Join-Path $Root 'state\blind-map.json')
if($InternalCandidate){Invoke-Judge $Root $InternalCandidate $Replicate $TimeoutMinutes $Resume.IsPresent;exit}
if(-not $SkipPrepare){New-AnonymousPackages $Root $blindMap}
if($PrepareOnly){'Prepared 3 anonymous packages.';exit}
$script=$MyInvocation.MyCommand.Path;$rootValue=$Root;$timeoutValue=$TimeoutMinutes;$resumeValue=$Resume.IsPresent;$replicateValue=$Replicate
$outcomes=@($blindMap.candidates|ForEach-Object{[string]$_.candidate})|ForEach-Object -Parallel {try{& $using:script -Root $using:rootValue -TimeoutMinutes $using:timeoutValue -Replicate $using:replicateValue -Resume:$using:resumeValue -InternalCandidate $_;[pscustomobject]@{candidate=$_;ok=$true;error=$null}}catch{[pscustomobject]@{candidate=$_;ok=$false;error=$_.Exception.Message}}} -ThrottleLimit $MaxParallel
$failures=@($outcomes|Where-Object{-not $_.ok});if($failures.Count){throw "Blind judge failures: $(($failures|ForEach-Object{"$($_.candidate): $($_.error)"})-join'; ')"};'Blind judging complete.'
