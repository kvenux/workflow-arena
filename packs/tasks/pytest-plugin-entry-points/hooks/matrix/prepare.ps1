[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..\..\engine\platform.ps1')))

function Invoke-Git {
    param([string]$Repository, [Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
    $output = & git -C $Repository @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git failed in '$Repository': $($output -join [Environment]::NewLine)" }
    $output
}

function Assert-SealedRepository([string]$Repository, [string]$ExpectedCommit) {
    $head = ([string](Invoke-Git $Repository rev-parse HEAD)).Trim()
    if ($head -ne $ExpectedCommit) { throw "Unexpected HEAD in '$Repository': $head" }
    if ([int](Invoke-Git $Repository rev-list --count HEAD) -ne 1) { throw "'$Repository' can see Git history." }
    if (@(Invoke-Git $Repository remote).Count) { throw "'$Repository' has a Git remote." }
    if (@(Invoke-Git $Repository status --porcelain).Count) { throw "'$Repository' is dirty." }
}

$experimentPath = (Resolve-Path -LiteralPath $ExperimentPath).Path
$experimentDirectory = Split-Path -Parent $experimentPath
$experiment = Get-Content -Raw -LiteralPath $experimentPath | ConvertFrom-Json
$workspace = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.workspaceRoot)))
$taskPath = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.taskPack)))
$task = Get-Content -Raw -LiteralPath $taskPath | ConvertFrom-Json
$plan = Get-Content -Raw -LiteralPath $PlanPath | ConvertFrom-Json
$baseline = Join-Path $workspace ([string]$task.baseline.checkout)
$baselineCommit = [string]$task.baseline.commit
$runtime = Join-Path $workspace '.scratch\pytest-runtime'
$runtimeVersionAsset = $task.assets.PSObject.Properties['runtimeVersion']
$versionFile = if ($null -ne $runtimeVersionAsset -and [string]$runtimeVersionAsset.Value) {
    Join-Path $workspace ([string]$runtimeVersionAsset.Value)
}
else {
    @(
        (Join-Path $baseline 'src\_pytest\_version.py'),
        (Join-Path (Join-Path $workspace ([string]$task.source.checkout)) 'src\_pytest\_version.py')
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
}
$installer = Join-Path $workspace 'engine\install-capability.ps1'
if (-not (Test-Path -LiteralPath $runtime -PathType Container)) { throw "Missing shared pytest runtime: $runtime" }
if (-not $versionFile -or -not (Test-Path -LiteralPath $versionFile -PathType Leaf)) { throw 'Missing pinned or generated pytest runtime version file.' }
Assert-SealedRepository $baseline $baselineCommit

$rows = foreach ($row in @($plan.rows)) {
    $worktree = Join-Path $Root "runs\worktrees\$($row.runId)"
    [IO.Directory]::CreateDirectory((Split-Path -Parent $worktree)) | Out-Null
    if (-not (Test-Path -LiteralPath $worktree)) {
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $worktree
        if ($LASTEXITCODE -ne 0) { throw "Could not clone worktree for $($row.runId)." }
        Invoke-Git $worktree remote remove origin | Out-Null
        Invoke-Git $worktree config core.autocrlf false | Out-Null
    }
    Assert-SealedRepository $worktree $baselineCommit
    $exclude = ([string](Invoke-Git $worktree rev-parse --path-format=absolute --git-path info/exclude)).Trim()
    foreach ($entry in @('/.venv','/.experiment-skills/','/.experiment-bin/','/.experiment-capability.json','/.codex/','/.agents/','/openspec/','/matspec/')) {
        if ($entry -notin @(Get-Content -LiteralPath $exclude -ErrorAction SilentlyContinue)) {
            Add-Content -LiteralPath $exclude -Value $entry -Encoding utf8NoBOM
        }
    }
    $venv = Join-Path $worktree '.venv'
    if (-not (Test-Path -LiteralPath $venv)) { New-ArenaDirectoryLink -Path $venv -Target $runtime | Out-Null }
    $targetVersion = Join-Path $worktree 'src\_pytest\_version.py'
    if (-not (Test-Path -LiteralPath $targetVersion)) { Copy-Item -LiteralPath $versionFile -Destination $targetVersion }
    if ([string]$row.capability -and -not (Test-Path -LiteralPath (Join-Path $worktree '.experiment-capability.json'))) {
        & $installer -Experiment $experimentPath -Arm ([string]$row.arm) -Worktree $worktree | Out-Null
    }
    if (-not [string]$row.capability -and (Test-Path -LiteralPath (Join-Path $worktree '.experiment-capability.json'))) {
        throw "Bare arm $($row.runId) exposes a capability."
    }
    Assert-SealedRepository $worktree $baselineCommit
    [ordered]@{runId=[string]$row.runId;arm=[string]$row.arm;capability=[string]$row.capability;treatment=[string]$row.treatment;worktree=$worktree;head=$baselineCommit}
}

$path = Join-Path $Root 'state\preparation.json'
[IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
$result = [ordered]@{schemaVersion=1;experiment=[string]$experiment.id;preparedAtUtc=[DateTime]::UtcNow.ToString('o');baselineCommit=$baselineCommit;rows=@($rows)}
[IO.File]::WriteAllText($path, (($result | ConvertTo-Json -Depth 8) + "`n"), [Text.UTF8Encoding]::new($false))
$result
