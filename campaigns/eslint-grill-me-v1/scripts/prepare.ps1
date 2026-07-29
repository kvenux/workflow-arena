[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string]$AuthSource = (Join-Path $env:USERPROFILE '.codex\auth.json')
)

. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\critical-skills-ablation-v1\scripts\harness-lib.ps1')))
$Root = [IO.Path]::GetFullPath($Root)
$workspace = [IO.Path]::GetFullPath((Join-Path $Root '..\..'))
$experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
$baseline = Join-Path $Root 'fixtures\eslint-baseline'
$baselineHead = Assert-FrozenGit $baseline ([string]$experiment.baselineRootCommit)
if (-not (Test-Path -LiteralPath $AuthSource -PathType Leaf)) { throw "Missing Codex auth: $AuthSource" }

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
    $exclude = ([string](Invoke-Git $worktree rev-parse --path-format=absolute --git-path info/exclude)).Trim()
    foreach ($entry in @('/.experiment-skills/','/.experiment-capability.json')) {
        if ($entry -notin @(Get-Content -LiteralPath $exclude -ErrorAction SilentlyContinue)) { Add-Content -LiteralPath $exclude -Value $entry -Encoding utf8NoBOM }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $worktree '.experiment-capability.json'))) {
        & (Join-Path $workspace 'packs\capabilities\mattpocock-grill-me\install.ps1') -Worktree $worktree -Treatment grill-me -WorkspaceRoot $workspace | Out-Null
    }
    $baselineModules = Join-Path $baseline 'node_modules'
    $worktreeModules = Join-Path $worktree 'node_modules'
    if ((Test-Path -LiteralPath $baselineModules -PathType Container) -and -not (Test-Path -LiteralPath $worktreeModules)) {
        New-Item -ItemType Junction -Path $worktreeModules -Target $baselineModules | Out-Null
    }
    Assert-FrozenGit $worktree $baselineHead | Out-Null
    Initialize-CodexHome (Join-Path $homeRoot 'candidate') $AuthSource
    Initialize-CodexHome (Join-Path $homeRoot 'operator') $AuthSource
    $skills = @(Get-ChildItem -LiteralPath (Join-Path $worktree '.experiment-skills') -Directory | Sort-Object Name | Select-Object -ExpandProperty Name)
    if (($skills -join ',') -ne 'grill-me,grilling') { throw "$run exposes unexpected skills: $($skills -join ', ')" }
    [ordered]@{ run=$run; worktree=$worktree; head=$baselineHead; commits=1; remotes=0; skills=$skills }
}
Write-JsonAtomic (Join-Path $Root 'state\preparation.json') ([ordered]@{
    schemaVersion=1; preparedAtUtc=[DateTime]::UtcNow.ToString('o'); baselineRootCommit=$baselineHead
    grillMeCommit=$experiment.grillMe.commit; runs=$rows
})
$rows | Format-Table -AutoSize
