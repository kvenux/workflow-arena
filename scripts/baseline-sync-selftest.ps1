[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
. (Join-Path $PSScriptRoot 'baseline-sync.ps1')

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$scratchRoot = Join-Path $workspace '.scratch'
[IO.Directory]::CreateDirectory($scratchRoot) | Out-Null
$testRoot = Join-Path $scratchRoot ("baseline-sync-selftest-{0}" -f [guid]::NewGuid().ToString('N'))
$resolvedScratch = [IO.Path]::GetFullPath($scratchRoot).TrimEnd('\') + '\'
$resolvedTest = [IO.Path]::GetFullPath($testRoot)
if (-not $resolvedTest.StartsWith($resolvedScratch, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe self-test path: $resolvedTest"
}

try {
    $source = Join-Path $testRoot 'source'
    $baseline = Join-Path $testRoot 'baseline'
    [IO.Directory]::CreateDirectory($source) | Out-Null
    Invoke-BaselineGit @('-C', $source, 'init', '--quiet') | Out-Null
    Invoke-BaselineGit @('-C', $source, 'config', 'user.name', 'Baseline Sync Selftest') | Out-Null
    Invoke-BaselineGit @('-C', $source, 'config', 'user.email', 'baseline-sync@example.invalid') | Out-Null
    [IO.File]::WriteAllText(
        (Join-Path $source 'fixture.txt'),
        "local baseline fixture`n",
        [Text.UTF8Encoding]::new($false)
    )
    Invoke-BaselineGit @('-C', $source, 'add', '--all') | Out-Null
    Invoke-BaselineGit @('-C', $source, 'commit', '--quiet', '-m', 'fixture') | Out-Null
    $commit = Get-BaselineGitValue $source @('rev-parse', 'HEAD')

    $first = Sync-IsolatedBaselineFromLocalSource -Source $source -Baseline $baseline -Commit $commit
    Assert-True ($first.transport -eq 'local') 'Baseline sync did not report local transport.'
    Assert-True ((Get-BaselineGitValue $baseline @('rev-parse', 'HEAD')) -eq $commit) 'Baseline commit differs from source.'
    Assert-True ([int](Get-BaselineGitValue $baseline @('rev-list', '--count', 'HEAD')) -eq 1) 'Baseline exposes history.'
    Assert-True (@(Invoke-BaselineGit @('-C', $baseline, 'remote')).Count -eq 0) 'Baseline exposes a remote.'

    $second = Sync-IsolatedBaselineFromLocalSource -Source $source -Baseline $baseline -Commit $commit
    Assert-True ($second.tree -eq $first.tree) 'Idempotent sync changed the baseline tree.'

    [IO.File]::AppendAllText((Join-Path $source 'fixture.txt'), "dirty`n", [Text.UTF8Encoding]::new($false))
    $dirtyRejected = $false
    try {
        Sync-IsolatedBaselineFromLocalSource -Source $source -Baseline $baseline -Commit $commit | Out-Null
    }
    catch {
        $dirtyRejected = $_.Exception.Message -like 'Pinned source checkout is dirty:*'
    }
    Assert-True $dirtyRejected 'Dirty pinned source was not rejected.'

    $helperText = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'baseline-sync.ps1')
    Assert-True ($helperText -notmatch 'https?://') 'Baseline helper contains a public network URL.'

    $bootstrapText = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'bootstrap-inputs.ps1')
    $baselineFunction = [regex]::Match(
        $bootstrapText,
        '(?s)function Set-IsolatedBaseline.*?(?=function Set-PinnedReference)'
    ).Value
    Assert-True ($baselineFunction -match 'Sync-IsolatedBaselineFromLocalSource') 'Main bootstrap bypasses the local baseline helper.'
    Assert-True ($baselineFunction -notmatch 'https?://') 'Main bootstrap baseline path contains a public network URL.'

    $openCodeBootstrap = Get-Content -Raw -LiteralPath (Join-Path $workspace 'opencode\scripts\bootstrap.ps1')
    Assert-True ($openCodeBootstrap -match 'Sync-IsolatedBaselineFromLocalSource') 'OpenCode bootstrap bypasses the local baseline helper.'

    [pscustomobject]@{
        valid = $true
        transport = 'local'
        commit = $commit
        baselineDirectRemoteFetches = 0
    }
}
finally {
    if (Test-Path -LiteralPath $resolvedTest) {
        Remove-Item -LiteralPath $resolvedTest -Recurse -Force
    }
}
