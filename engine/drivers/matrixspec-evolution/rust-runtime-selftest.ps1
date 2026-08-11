[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'harness.ps1')

function Assert-True([bool]$Condition,[string]$Message) {
    if (-not $Condition) { throw "RUST-RUNTIME-SELFTEST: $Message" }
}

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..'))
$temporary = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-rust-runtime-selftest-" + [guid]::NewGuid().ToString('N'))
$taskPaths = @(
    'packs/tasks/bat-sanitize/task-dense-spec-v1.json',
    'packs/tasks/axum-custom-executor/task-dense-spec-v1.json'
)
$targets = [Collections.Generic.List[string]]::new()
$originalTarget = [string]$env:CARGO_TARGET_DIR
try {
    foreach ($relativeTaskPath in $taskPaths) {
        $task = Read-EvolutionJson (Join-Path $workspace $relativeTaskPath)
        $baseline = Resolve-EvolutionPath $workspace ([string]$task.baseline.checkout)
        $statusBefore = @((Invoke-MatrixGit $baseline status --porcelain) | ForEach-Object { [string]$_ }) -join "`n"
        $context = [pscustomobject]@{
            workspace=$workspace;task=$task;campaign=(Join-Path $temporary ([string]$task.id))
        }
        $runFixture = Join-Path $temporary "run-$($task.id)"
        $runtimeEnvironment = Get-MatrixTaskRuntimeEnvironment $context $runFixture
        Assert-True ([string]$runtimeEnvironment.CARGO_TARGET_DIR -eq (Join-Path $runFixture 'target') -and
            [string]$runtimeEnvironment.CARGO_NET_OFFLINE -eq 'true' -and
            [string]$runtimeEnvironment.RUSTUP_TOOLCHAIN -eq '1.88.0') "$($task.id) run environment did not bind offline Rust 1.88 with a checkout-local target."
        $receipt = Invoke-EvolutionRustReadinessPreflight $context
        $targets.Add([string]$receipt.cargoTargetDir)
        Assert-True ([bool]$receipt.passed -and [bool]$receipt.cargoNetOffline -and [bool]$receipt.targetWithinCheckout) "$($task.id) exact locked/offline Prepare did not pass in an isolated checkout."
        Assert-True ((@($receipt.commands) -join "`n") -eq (@($task.validation.prepareChecks) -join "`n")) "$($task.id) readiness did not execute its manifest-declared exact Prepare command."
        $statusAfter = @((Invoke-MatrixGit $baseline status --porcelain) | ForEach-Object { [string]$_ }) -join "`n"
        Assert-True ($statusAfter -eq $statusBefore) "$($task.id) readiness dirtied the sealed baseline."
    }
    Assert-True ($targets.Count -eq 2 -and $targets[0] -ne $targets[1]) 'D5 and D7 readiness must use different checkout-local Cargo targets.'
    Assert-True ([string]$env:CARGO_TARGET_DIR -eq $originalTarget) 'Rust readiness must not export a shared CARGO_TARGET_DIR into the controller process.'
}
finally {
    if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Recurse -Force }
}

[pscustomobject]@{status='passed';tests=3;modelCalls=0;tasks=@('bat-sanitize','axum-custom-executor')}
