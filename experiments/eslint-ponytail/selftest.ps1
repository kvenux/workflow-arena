Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$experiment = Join-Path $PSScriptRoot 'experiment.json'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$invoke = Join-Path $root 'engine\invoke-experiment.ps1'
$validation = & $invoke -Experiment $experiment -Action Validate -PassThru
if (-not $validation.valid -or $validation.runs -ne 3) { throw 'Expected three valid Ponytail runs.' }
$plan = & $invoke -Experiment $experiment -Action Plan -PassThru
if (@($plan.rows | Where-Object treatment -ne 'full').Count) { throw 'Every run must use Ponytail full.' }
'eslint-ponytail selftest passed'
