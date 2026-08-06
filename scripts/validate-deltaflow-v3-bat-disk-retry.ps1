[CmdletBinding()]
param(
    [string]$Workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$worktree = Join-Path $Workspace 'campaigns\bat-sanitize-deltaflow-v3\runs\worktrees\bdf3-r2'
$hook = Join-Path $Workspace 'packs\tasks\bat-sanitize\hooks\verify-sanitize.ps1'
$reportRoot = Join-Path $Workspace 'reports\deltaflow-v3-bat-disk-revalidation'
[IO.Directory]::CreateDirectory($reportRoot) | Out-Null
$oldTarget = $env:CARGO_TARGET_DIR
try {
    $env:CARGO_TARGET_DIR = Join-Path $Workspace '.scratch\deltaflow-v3-bat-r2-target'
    $output = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $hook -Repository $worktree 2>&1)
    $exitCode = $LASTEXITCODE
}
finally {
    $env:CARGO_TARGET_DIR = $oldTarget
}
$logPath = Join-Path $reportRoot 'bdf3-r2.log'
$content = (@(
    'REASON: Original run failed during compilation with disk-space error 112 before hidden tests executed.'
    'METHOD: Restored frozen product.diff, offline locked Cargo invocation, separate clean target directory.'
) + @($output | ForEach-Object { [string]$_ }) + @("EXIT_CODE: $exitCode")) -join "`n"
[IO.File]::WriteAllText($logPath, $content + "`n", [Text.UTF8Encoding]::new($false))
[pscustomobject]@{runId='bdf3-r2';exitCode=$exitCode;passed=$exitCode -eq 0;log=$logPath}
