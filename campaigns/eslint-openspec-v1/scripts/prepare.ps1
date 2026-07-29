[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string]$AuthSource = (Join-Path $env:USERPROFILE '.codex\auth.json')
)

. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\eslint-error-class-names-6arm-v1\scripts\harness-lib.ps1')))
$Root = [IO.Path]::GetFullPath($Root)
$workspace = [IO.Path]::GetFullPath((Join-Path $Root '..\..'))
$experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
$baseline = Join-Path $Root 'fixtures\eslint-baseline'
$baselineHead = Assert-FrozenGit $baseline ([string]$experiment.baselineRootCommit)
$dependencyRoot = Join-Path $baseline 'node_modules'
if (-not (Test-Path -LiteralPath $dependencyRoot -PathType Container)) { throw 'Frozen dependency directory is missing.' }
if (-not (Test-Path -LiteralPath $AuthSource -PathType Leaf)) { throw "Missing Codex auth: $AuthSource" }

$binRoot = Join-Path $Root 'state\bin'
New-Item -ItemType Directory -Force -Path $binRoot | Out-Null
$openSpecCli = Join-Path $workspace 'tools\openspec\bin\openspec.js'
if (-not (Test-Path -LiteralPath $openSpecCli -PathType Leaf)) { throw "Missing pinned OpenSpec CLI: $openSpecCli" }
$wrapper = "@echo off`r`nnode `"$openSpecCli`" %*`r`n"
[IO.File]::WriteAllText((Join-Path $binRoot 'openspec.cmd'), $wrapper, [Text.UTF8Encoding]::new($false))

$rows = foreach ($run in @($experiment.runIds)) {
    $worktree = Join-Path $Root "runs\worktrees\$run"
    $runRoot = Join-Path $Root "runs\$run"
    $homeRoot = Join-Path $Root "state\codex-homes\$run"
    New-Item -ItemType Directory -Force -Path $runRoot,(Split-Path -Parent $worktree) | Out-Null
    if (-not (Test-Path -LiteralPath $worktree)) {
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $worktree
        if ($LASTEXITCODE -ne 0) { throw "Could not clone isolated worktree for $run." }
        Invoke-Git $worktree remote remove origin | Out-Null
        Invoke-Git $worktree config core.autocrlf false | Out-Null
    }
    $nodeModules = Join-Path $worktree 'node_modules'
    if (-not (Test-Path -LiteralPath $nodeModules)) { New-Item -ItemType Junction -Path $nodeModules -Target $dependencyRoot | Out-Null }
    $exclude = ([string](Invoke-Git $worktree rev-parse --path-format=absolute --git-path info/exclude)).Trim()
    foreach ($entry in @('/.codex/skills/openspec-*/','/openspec/','/.openspec-runtime/','/.experiment-capability.json')) {
        if ($entry -notin @(Get-Content -LiteralPath $exclude -ErrorAction SilentlyContinue)) { Add-Content -LiteralPath $exclude -Value $entry -Encoding utf8NoBOM }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $worktree '.experiment-capability.json'))) {
        & (Join-Path $workspace 'packs\capabilities\openspec\install.ps1') -Worktree $worktree -Treatment core-propose-apply -WorkspaceRoot $workspace | Out-Null
    }
    Assert-FrozenGit $worktree $baselineHead | Out-Null
    if (@(Invoke-Git $worktree remote).Count) { throw "$run has a remote." }
    Initialize-CodexHome (Join-Path $homeRoot 'candidate') $AuthSource
    Initialize-CodexHome (Join-Path $homeRoot 'operator') $AuthSource
    $skills = @(Get-ChildItem -LiteralPath (Join-Path $worktree '.codex\skills') -Directory -Filter 'openspec-*' | Sort-Object Name | Select-Object -ExpandProperty Name)
    $expected = @('openspec-apply-change','openspec-archive-change','openspec-explore','openspec-propose','openspec-sync-specs','openspec-update-change')
    if (($skills -join ',') -ne ($expected -join ',')) { throw "$run exposes unexpected OpenSpec skills: $($skills -join ', ')" }
    [ordered]@{run=$run;worktree=$worktree;head=$baselineHead;commits=1;remotes=0;nodeModulesTarget=(Get-Item $nodeModules).Target;skills=$skills}
}
Write-JsonAtomic (Join-Path $Root 'state\preparation.json') ([ordered]@{
    schemaVersion=1;preparedAtUtc=[DateTime]::UtcNow.ToString('o');baselineRootCommit=$baselineHead
    baselineSourceCommit=$experiment.baselineCommit;openSpecCommit=$experiment.openSpec.commit
    openSpecVersion=$experiment.openSpec.version;runs=$rows
})
$rows | Format-Table -AutoSize
