[CmdletBinding()]
param(
    [string]$SourceRuntimeRoot = '',
    [switch]$AllowNetworkFetch,
    [switch]$ValidateOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $workspace 'engine/platform.ps1')
$runtimeRoot = Join-Path $workspace '.scratch/matrixspec-rust-runtime'
$cargoHome = Join-Path $runtimeRoot 'cargo-home'
$rustupHome = Join-Path $runtimeRoot 'rustup-home'
$receiptPath = Join-Path $runtimeRoot 'runtime-receipt.json'
$version = '1.88.0'
$taskPaths = @(
    'packs/tasks/bat-sanitize/task-dense-spec-v1.json',
    'packs/tasks/axum-custom-executor/task-dense-spec-v1.json'
)

function Get-Sha256([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-Captured {
    param([string]$Executable,[string[]]$Arguments,[string]$WorkingDirectory,[hashtable]$Environment)
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $Executable
    $info.WorkingDirectory = $WorkingDirectory
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($argument in $Arguments) { $null = $info.ArgumentList.Add($argument) }
    foreach ($entry in $Environment.GetEnumerator()) { $info.Environment[[string]$entry.Key] = [string]$entry.Value }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $info
    if (-not $process.Start()) { throw "Could not start prepared Rust command: $Executable" }
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    [pscustomobject]@{exitCode=$process.ExitCode;stdout=$stdout;stderr=$stderr}
}

if (-not (Test-Path -LiteralPath $runtimeRoot -PathType Container)) {
    if ($ValidateOnly -or [string]::IsNullOrWhiteSpace($SourceRuntimeRoot)) {
        throw "Prepared Rust runtime is absent at $runtimeRoot. Run this script with -SourceRuntimeRoot <approved-local-runtime>."
    }
    $sourceRoot = [IO.Path]::GetFullPath($SourceRuntimeRoot)
    foreach ($name in @('cargo-home','rustup-home')) {
        $source = Join-Path $sourceRoot $name
        if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw "Approved local Rust runtime is missing $name`: $source" }
    }
    [IO.Directory]::CreateDirectory($runtimeRoot) | Out-Null
    New-ArenaDirectoryLink -Path $cargoHome -Target (Join-Path $sourceRoot 'cargo-home') | Out-Null
    New-ArenaDirectoryLink -Path $rustupHome -Target (Join-Path $sourceRoot 'rustup-home') | Out-Null
}

$toolchains = @(Get-ChildItem -LiteralPath (Join-Path $rustupHome 'toolchains') -Directory -Filter "$version-*")
if ($toolchains.Count -ne 1) { throw "Prepared Rust runtime must contain exactly one $version host toolchain." }
$suffix = if ($IsWindows) { '.exe' } else { '' }
$cargo = Join-Path $toolchains[0].FullName "bin/cargo$suffix"
$rustc = Join-Path $toolchains[0].FullName "bin/rustc$suffix"
if (-not (Test-Path -LiteralPath $cargo -PathType Leaf) -or -not (Test-Path -LiteralPath $rustc -PathType Leaf)) {
    throw 'Prepared Rust runtime is missing cargo or rustc.'
}
$environment = @{
    PATH = (Join-Path $cargoHome 'bin') + [IO.Path]::PathSeparator + $env:PATH
    CARGO_HOME = $cargoHome
    RUSTUP_HOME = $rustupHome
    RUSTUP_TOOLCHAIN = $version
    CARGO_TERM_COLOR = 'never'
}
if (-not $AllowNetworkFetch) {
    $environment.CARGO_NET_OFFLINE = 'true'
    $environment.HTTP_PROXY = 'http://127.0.0.1:9'
    $environment.HTTPS_PROXY = 'http://127.0.0.1:9'
    $environment.ALL_PROXY = 'http://127.0.0.1:9'
    $environment.NO_PROXY = ''
}

$cargoVersion = Invoke-Captured $cargo @('--version') $workspace $environment
$rustcVersion = Invoke-Captured $rustc @('--version') $workspace $environment
if ($cargoVersion.exitCode -ne 0 -or $cargoVersion.stdout.Trim() -notmatch '^cargo 1\.88\.0\b' -or
    $rustcVersion.exitCode -ne 0 -or $rustcVersion.stdout.Trim() -notmatch '^rustc 1\.88\.0\b') {
    throw 'Prepared Rust runtime version check failed; expected cargo/rustc 1.88.0.'
}

$logRoot = Join-Path $runtimeRoot 'preparation'
[IO.Directory]::CreateDirectory($logRoot) | Out-Null
$taskReceipts = foreach ($relativeTaskPath in $taskPaths) {
    $task = Get-Content -Raw -LiteralPath (Join-Path $workspace $relativeTaskPath) | ConvertFrom-Json
    $baseline = Join-Path $workspace ([string]$task.baseline.checkout)
    $lockPath = Join-Path $baseline 'Cargo.lock'
    $expectedLock = [string]$task.runtime.rust.cargoLockSha256
    $head = (& git -C $baseline rev-parse HEAD | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $head -ne [string]$task.baseline.commit) { throw "Sealed baseline HEAD mismatch for $($task.id)." }
    if (@(& git -C $baseline status --porcelain 2>$null).Count) { throw "Sealed baseline is dirty for $($task.id)." }
    if (@(& git -C $baseline remote 2>$null).Count) { throw "Sealed baseline exposes a remote for $($task.id)." }
    if (-not (Test-Path -LiteralPath $lockPath -PathType Leaf) -or (Get-Sha256 $lockPath) -ne $expectedLock) {
        throw "Cargo.lock binding failed for $($task.id)."
    }
    $arguments = @('fetch','--locked','--manifest-path',(Join-Path $baseline 'Cargo.toml'))
    if (-not $AllowNetworkFetch) { $arguments = @('fetch','--locked','--offline','--manifest-path',(Join-Path $baseline 'Cargo.toml')) }
    $result = Invoke-Captured $cargo $arguments $baseline $environment
    $stdoutPath = Join-Path $logRoot "$($task.id).stdout.txt"
    $stderrPath = Join-Path $logRoot "$($task.id).stderr.txt"
    [IO.File]::WriteAllText($stdoutPath,$result.stdout,[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($stderrPath,$result.stderr,[Text.UTF8Encoding]::new($false))
    if ($result.exitCode -ne 0) {
        throw "Prepared Cargo cache cannot satisfy the locked dependencies for $($task.id); see $stderrPath"
    }
    if (@(& git -C $baseline status --porcelain 2>$null).Count) { throw "Rust preparation dirtied the sealed baseline for $($task.id)." }
    [ordered]@{
        taskId=[string]$task.id;cargoLockSha256=$expectedLock;lockedDependenciesReady=$true
        command=($cargo + ' ' + ($arguments -join ' '));networkUsed=[bool]$AllowNetworkFetch
    }
}

$sourceReceipt = if ($SourceRuntimeRoot) { Join-Path ([IO.Path]::GetFullPath($SourceRuntimeRoot)) 'runtime-receipt.json' } else { '' }
$receipt = [ordered]@{
    schemaVersion=1
    runtime=[ordered]@{
        version=$version;target='.scratch/matrixspec-rust-runtime'
        cargoSha256=(Get-Sha256 $cargo);rustcSha256=(Get-Sha256 $rustc)
        cargoVersion=$cargoVersion.stdout.Trim();rustcVersion=$rustcVersion.stdout.Trim()
    }
    preparation=[ordered]@{
        mode=$(if($SourceRuntimeRoot){'approved-local-runtime'}else{'existing-prepared-runtime'})
        sourceReceiptSha256=$(if($sourceReceipt -and (Test-Path -LiteralPath $sourceReceipt -PathType Leaf)){Get-Sha256 $sourceReceipt}else{''})
        networkUsed=[bool]$AllowNetworkFetch;preparedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    tasks=@($taskReceipts)
}
[IO.File]::WriteAllText($receiptPath,(($receipt | ConvertTo-Json -Depth 20) + "`n"),[Text.UTF8Encoding]::new($false))

[pscustomobject]@{
    valid=$true;runtime=$runtimeRoot;version=$version;networkUsed=[bool]$AllowNetworkFetch
    tasks=@($taskReceipts).Count;receipt=$receiptPath
}
