[CmdletBinding()]
param(
    [ValidateSet('Validate','Prepare','Run','Evaluate','Judge','Summarize','All')][string]$Action='Validate',
    [ValidateRange(1,4)][int]$MaxParallel=4,
    [string[]]$Arm,
    [string[]]$Task,
    [string]$ExperimentRoot,
    [switch]$Resume
)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$openCodeRoot=Split-Path $PSScriptRoot -Parent
$invoke=Join-Path $openCodeRoot 'engine\invoke.ps1'
$root=if($ExperimentRoot){(Resolve-Path -LiteralPath $ExperimentRoot).Path}else{Join-Path $openCodeRoot 'experiments\capability-arms'}
$files=@(Get-ChildItem -LiteralPath $root -Recurse -Filter '*.json' -File | Where-Object {
    ($null-eq$Arm-or$_.Directory.Name-in$Arm)-and($null-eq$Task-or$_.BaseName-in$Task)
} | Sort-Object BaseName,@{Expression={$_.Directory.Name}})
if(-not$files.Count){throw 'No capability-arm experiments matched.'}

$pending=[Collections.Generic.Queue[IO.FileInfo]]::new()
foreach($file in $files){$pending.Enqueue($file)}
$running=[Collections.Generic.List[object]]::new()
$failures=[Collections.Generic.List[object]]::new()
while($pending.Count-or$running.Count){
    while($pending.Count-and$running.Count-lt$MaxParallel){
        $file=$pending.Dequeue()
        $arguments=@('-NoLogo','-NoProfile','-File',$invoke,'-Experiment',$file.FullName,'-Action',$Action)
        if($Resume){$arguments+='-Resume'}
        $log=$file.FullName+'.'+$Action.ToLowerInvariant()+'.log'
        $errorLog=$file.FullName+'.'+$Action.ToLowerInvariant()+'.stderr.log'
        $process=Start-Process pwsh -ArgumentList $arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $errorLog
        $running.Add([pscustomobject]@{process=$process;file=$file;log=$log;errorLog=$errorLog})
    }
    foreach($entry in @($running)){
        if(-not$entry.process.HasExited){continue}
        if($entry.process.ExitCode-ne 0){$failures.Add([pscustomobject]@{experiment=$entry.file.FullName;exitCode=$entry.process.ExitCode;stderr=$entry.errorLog})}
        $running.Remove($entry)
    }
    if($running.Count){Start-Sleep -Milliseconds 500}
}
if($failures.Count){$failures|Format-Table -AutoSize|Out-String|Write-Error;exit 1}
[pscustomobject]@{action=$Action;completed=$files.Count;failed=0}
