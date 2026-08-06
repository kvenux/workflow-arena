[CmdletBinding()]param([ValidateSet('Prepare','Axum','SqlModel','Pilot')][string]$Stage='Prepare',[string]$RunId)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path;$invoke=Join-Path $root 'engine\invoke.ps1';$experiments=[ordered]@{Axum=Join-Path $root 'experiments\axum-superpowers-official-plugin-v2.json';SqlModel=Join-Path $root 'experiments\sqlmodel-superpowers-official-plugin-v2.json'}
$selected=switch($Stage){'Axum'{@('Axum')};'SqlModel'{@('SqlModel')};default{@($experiments.Keys)}}
foreach($name in $selected){$action=if($Stage-eq 'Prepare'){'Prepare'}else{'All'};& $invoke -Experiment $experiments[$name] -Action $action -RunId $RunId}
