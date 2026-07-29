[CmdletBinding()]
param(
    [string]$Experiment = (Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))) 'experiments\cli-fields-matrixspec-fair-v2\experiment.json')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'matrixspec-harness.ps1')

$workspace = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path
$engine = Join-Path $workspace 'engine\invoke-experiment.ps1'
$plan = & $engine -Experiment $Experiment -Action Plan -PassThru
if (@($plan.rows).Count -ne 3) { throw 'MatrixSpec fair experiment must expand to three fresh runs.' }
if (@($plan.rows | Where-Object { $_.factors.fullBaseline }).Count -ne 3) { throw 'Full-baseline arm expansion failed.' }
$planPath = Join-Path $workspace '.scratch\matrixspec-selftest-plan.json'
Write-MatrixJson $planPath $plan
$context = Get-MatrixContext $Experiment $planPath
$bare = @(Get-MatrixBareReferences $context)
if ($bare.Count -ne 2 -or $bare[0].blindScore -ne 79.67 -or $bare[1].blindScore -ne 99.67) { throw 'Frozen bare reference parsing failed.' }
$prompt = New-MatrixStagePrompt 'test request' 'proposal' $false $true
if ($prompt -notmatch 'no-full-baseline' -or $prompt -notmatch 'OPERATOR_QUESTION') { throw 'No-baseline prompt invariant failed.' }
if ($prompt -match 'rather than requesting Ground Truth|explicitly authorizes generation') { throw 'MatrixSpec clarification was suppressed by the harness.' }
$operator = ConvertFrom-MatrixOperatorResponse "OPERATOR_ANSWER: Generate the proposal.`nOPERATOR_DECISION: CONTINUE"
if ($operator.decision -ne 'CONTINUE' -or $operator.answer -notmatch 'Generate') { throw 'Operator response parsing failed.' }
$harnessSource = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'matrixspec-harness.ps1')
if ($harnessSource -notmatch 'pass -Resume for stage-aware recovery' -or $harnessSource -notmatch 'rotate at stage boundaries' -or $harnessSource -notmatch 'FULL_DOCS_NOT_UPDATED') { throw 'Stage recovery/thread rotation/finalization invariant failed.' }
$installer = Join-Path $workspace 'engine\install-capability.ps1'
$validation = & $installer -Experiment $Experiment -Arm M1 -Worktree (Join-Path $workspace '.scratch\matrixspec-validate-only') -ValidateOnly -PassThru
if (-not $validation.valid -or -not $validation.fullBaseline) { throw 'MatrixSpec capability validate-only dispatch failed.' }
'matrixspec harness self-test passed'
