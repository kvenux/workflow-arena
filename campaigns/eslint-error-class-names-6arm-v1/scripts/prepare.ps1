[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string]$AuthSource = (Join-Path $env:USERPROFILE '.codex\auth.json')
)

. (Join-Path $PSScriptRoot 'harness-lib.ps1')
$Root = [IO.Path]::GetFullPath($Root)
$workspace = [IO.Path]::GetFullPath((Join-Path $Root '..\..'))
$experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
$baseline = Join-Path $Root ([string]$experiment.baselineCheckout)
$baselineHead = Assert-FrozenGit $baseline ''
$dependencyRoot = Join-Path $baseline 'node_modules'
if (-not (Test-Path -LiteralPath $dependencyRoot -PathType Container)) { throw 'Frozen dependency directory is missing.' }
if (-not (Test-Path -LiteralPath $AuthSource -PathType Leaf)) { throw "Missing Codex auth: $AuthSource" }

$specSessions = 1..3 | ForEach-Object { "specgen-r$_" }
$paired = @($experiment.snapshotPairs | ForEach-Object { $_.pairId })
$independent = @($experiment.independentExecutionOrder)
$workspaces = @($specSessions + $paired + $independent)
if (($workspaces | Sort-Object -Unique).Count -ne 15) { throw 'Expected 15 isolated workspaces.' }

foreach ($name in $workspaces) {
    $base = Join-Path $Root "state\run-bases\$name"
    $worktree = Join-Path $Root "runs\worktrees\$name"
    $codexHomeRoot = Join-Path $Root "state\codex-homes\$name"
    [IO.Directory]::CreateDirectory((Split-Path -Parent $base)) | Out-Null
    [IO.Directory]::CreateDirectory((Split-Path -Parent $worktree)) | Out-Null
    if (-not (Test-Path -LiteralPath $base)) {
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $base
        if ($LASTEXITCODE -ne 0) { throw "Could not clone private base for $name." }
        Invoke-Git $base remote remove origin | Out-Null
        Invoke-Git $base config core.autocrlf false | Out-Null
    }
    if (-not (Test-Path -LiteralPath $worktree)) {
        & git -C $base worktree add -b $name $worktree $baselineHead | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not create worktree for $name." }
    }
    Assert-FrozenGit $worktree $baselineHead | Out-Null
    if (@(Invoke-Git $worktree remote).Count) { throw "$name has a remote." }
    $nodeModules = Join-Path $worktree 'node_modules'
    if (-not (Test-Path -LiteralPath $nodeModules)) { New-Item -ItemType Junction -Path $nodeModules -Target $dependencyRoot | Out-Null }

    $exclude = ([string](Invoke-Git $worktree rev-parse --path-format=absolute --git-path info/exclude)).Trim()
    foreach ($entry in @('/.experiment-skills/','/.experiment-review/','/.experiment-spec/','/.experiment-capability.json')) {
        if (-not (Test-Path -LiteralPath $exclude) -or $entry -notin @(Get-Content -LiteralPath $exclude)) { Add-Content -LiteralPath $exclude -Value $entry -Encoding utf8NoBOM }
    }
    $specRoot = Join-Path $worktree '.experiment-spec'
    [IO.Directory]::CreateDirectory($specRoot) | Out-Null
    Copy-Item -LiteralPath (Join-Path $Root 'task.md') -Destination (Join-Path $specRoot 'task.md') -Force
    Copy-Item -LiteralPath (Join-Path $Root 'detailed-task.md') -Destination (Join-Path $specRoot 'detailed-task.md') -Force

    if ($name -like 'specgen-*') {
        & (Join-Path $workspace 'packs\capabilities\superpowers-6.1.1\install.ps1') -Worktree $worktree -Treatment brainstorming -WorkspaceRoot $workspace | Out-Null
    }
    elseif ($name -like 'full-*') {
        & (Join-Path $workspace 'packs\capabilities\superpowers-6.1.1\install.ps1') -Worktree $worktree -Treatment full -WorkspaceRoot $workspace | Out-Null
    }
    Initialize-CodexHome (Join-Path $codexHomeRoot 'candidate') $AuthSource
    Initialize-CodexHome (Join-Path $codexHomeRoot 'operator') $AuthSource
}

$rows = foreach ($name in $workspaces) {
    $worktree = Join-Path $Root "runs\worktrees\$name"
    [ordered]@{
        workspace=$name; head=(& git -C $worktree rev-parse HEAD).Trim(); commits=[int](& git -C $worktree rev-list --count HEAD).Trim()
        remotes=@(& git -C $worktree remote).Count; nodeModulesTarget=(Get-Item -LiteralPath (Join-Path $worktree 'node_modules')).Target
        skills=@(Get-ChildItem -LiteralPath (Join-Path $worktree '.experiment-skills') -Directory -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
    }
}
Write-JsonAtomic (Join-Path $Root 'state\preparation.json') ([ordered]@{
    schemaVersion=1; preparedAtUtc=[DateTime]::UtcNow.ToString('o'); baselineRootCommit=$baselineHead
    baselineSourceCommit=$experiment.baselineCommit; dependencyRoot=$dependencyRoot; workspaces=$rows
})
$rows | Format-Table -AutoSize
