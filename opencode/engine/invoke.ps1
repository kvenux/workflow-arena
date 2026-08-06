[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Experiment,
    [ValidateSet('Validate','Prepare','Run','Evaluate','Judge','Summarize','All')][string]$Action='Validate',
    [string]$RunId,
    [switch]$Resume
)
. (Join-Path $PSScriptRoot 'lib.ps1')
$context=Get-OpenCodeContext $Experiment
if($Action-eq 'Validate'){Test-OpenCodeExperiment $context|ConvertTo-Json -Depth 10;exit 0}
$steps=if($Action-eq 'All'){@('Prepare','Run','Evaluate','Summarize')}else{@($Action)}
foreach($step in $steps){switch($step){'Prepare'{& (Join-Path $PSScriptRoot 'prepare.ps1') -Experiment $Experiment -RunId $RunId};'Run'{& (Join-Path $PSScriptRoot 'run.ps1') -Experiment $Experiment -RunId $RunId -Resume:$Resume};'Evaluate'{& (Join-Path $PSScriptRoot 'evaluate.ps1') -Experiment $Experiment -RunId $RunId};'Judge'{& (Join-Path $PSScriptRoot 'judge.ps1') -Experiment $Experiment};'Summarize'{& (Join-Path $PSScriptRoot 'summarize.ps1') -Experiment $Experiment}}}
