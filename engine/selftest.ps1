[CmdletBinding()]
param([string]$Experiment = (Join-Path (Split-Path -Parent $PSScriptRoot) 'experiments\cli-fields-superpowers\experiment.json'))

. (Join-Path $PSScriptRoot 'lib.ps1')

$invoke = Join-Path $PSScriptRoot 'invoke-experiment.ps1'
$leaseRoot = Join-Path ([IO.Path]::GetTempPath()) ("workflow-arena-lifecycle-lease-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $leaseProbe = Join-Path $leaseRoot 'lease-probe.ps1'
    [IO.Directory]::CreateDirectory($leaseRoot) | Out-Null
    [IO.File]::WriteAllText($leaseProbe, @'
param([string]$Library,[string]$StateRoot)
. $Library
$lease = Enter-ExperimentLifecycleLease $StateRoot 'lease-selftest'
$lease.Dispose()
'@, [Text.UTF8Encoding]::new($false))
    $firstLease = Enter-ExperimentLifecycleLease $leaseRoot 'lease-selftest'
    try {
        $blockedOutput = @(& (Get-Command pwsh -ErrorAction Stop).Source -NoProfile -File $leaseProbe -Library (Join-Path $PSScriptRoot 'lib.ps1') -StateRoot $leaseRoot 2>&1)
        if ($LASTEXITCODE -eq 0 -or ($blockedOutput -join "`n") -notmatch 'already active') {
            throw 'Lifecycle lease self-test expected a second process to fail closed.'
        }
    }
    finally {
        $firstLease.Dispose()
    }
    $releasedOutput = @(& (Get-Command pwsh -ErrorAction Stop).Source -NoProfile -File $leaseProbe -Library (Join-Path $PSScriptRoot 'lib.ps1') -StateRoot $leaseRoot 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "Lifecycle lease was not reacquired after release: $($releasedOutput -join "`n")" }
    if (-not (Test-Path -LiteralPath (Join-Path $leaseRoot 'lifecycle.lock') -PathType Leaf)) {
        throw 'Lifecycle lease lock file must remain persistent after release.'
    }
}
finally {
    if (Test-Path -LiteralPath $leaseRoot) { Remove-Item -LiteralPath $leaseRoot -Recurse -Force }
}
$validation = & $invoke -Experiment $Experiment -Action Validate -PassThru
if (-not $validation.valid -or $validation.runs -ne 12 -or $validation.arms -ne 4) { throw 'Manifest validation self-test failed.' }
$plan = & $invoke -Experiment $Experiment -Action Plan -PassThru
if (@($plan.rows).Count -ne 12) { throw 'Plan size self-test failed.' }
if (@($plan.rows.runId | Sort-Object -Unique).Count -ne 12) { throw 'Run ID uniqueness self-test failed.' }
if (@($plan.rows | Where-Object { $_.capability -eq 'superpowers' }).Count -ne 9) { throw 'Capability arm expansion self-test failed.' }
$dry = & $invoke -Experiment $Experiment -Action All -DryRun -PassThru
if (($dry.actions -join ',') -ne 'Prepare,Run,Freeze,Audit,Judge,Summarize') { throw 'Lifecycle ordering self-test failed.' }
$installer = Join-Path $PSScriptRoot 'install-capability.ps1'
$installed = & $installer -Experiment $Experiment -Arm C10 -Worktree (Join-Path $PSScriptRoot '..\.scratch\validate-only') -ValidateOnly -PassThru
if (-not $installed.valid -or $installed.treatment -ne 'brainstorming') { throw 'Capability dispatch self-test failed.' }
$bare = & $installer -Experiment $Experiment -Arm C00 -Worktree (Join-Path $PSScriptRoot '..\.scratch\validate-only') -ValidateOnly -PassThru
if (-not $bare.skipped) { throw 'Bare-arm capability self-test failed.' }
'engine self-test passed'
