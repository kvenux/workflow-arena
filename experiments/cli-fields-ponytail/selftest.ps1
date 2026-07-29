[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$experiment = Join-Path $PSScriptRoot 'experiment.json'
$invoke = Join-Path $workspace 'engine\invoke-experiment.ps1'
$installer = Join-Path $workspace 'engine\install-capability.ps1'
$validation = & $invoke -Experiment $experiment -Action Validate -PassThru
if (-not $validation.valid -or $validation.arms -ne 1 -or $validation.runs -ne 3) { throw 'Ponytail manifest validation failed.' }
$plan = & $invoke -Experiment $experiment -Action Plan -PassThru
if (@($plan.rows | Where-Object capability -eq 'ponytail').Count -ne 3) { throw 'Ponytail treatment expansion failed.' }
$treated = & $installer -Experiment $experiment -Arm P1 -Worktree (Join-Path $workspace '.scratch\ponytail-validate-only') -ValidateOnly -PassThru
if (-not $treated.valid -or $treated.treatment -ne 'full') { throw 'Ponytail capability dispatch failed.' }
'ponytail experiment self-test passed'
