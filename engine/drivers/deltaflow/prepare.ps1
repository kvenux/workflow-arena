[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\platform.ps1')))

function Invoke-Git {
    param([string]$Repository, [Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
    $output = & git -C $Repository @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git failed in '$Repository': $($output -join [Environment]::NewLine)" }
    $output
}

function Assert-SealedRepository([string]$Repository, [string]$ExpectedCommit, [switch]$AllowDeltaSpec) {
    $head = ([string](Invoke-Git $Repository rev-parse HEAD)).Trim()
    if ($head -ne $ExpectedCommit) { throw "Unexpected HEAD in '$Repository': $head" }
    if ([int](Invoke-Git $Repository rev-list --count HEAD) -ne 1) { throw "'$Repository' can see Git history." }
    if (@(Invoke-Git $Repository remote).Count) { throw "'$Repository' has a Git remote." }
    $status = @(Invoke-Git $Repository status --porcelain)
    if ($AllowDeltaSpec) { $status = @($status | Where-Object { $_ -notmatch '^\?\? delta-spec\.md$' }) }
    if ($status.Count) { throw "'$Repository' is dirty: $($status -join ', ')" }
}

function Initialize-RunCheckout(
    [string]$Baseline,
    [string]$Target,
    [string]$Commit,
    $Task,
    [string]$Workspace
) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Target)) | Out-Null
    if (-not (Test-Path -LiteralPath $Target -PathType Container)) {
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $Baseline $Target
        if ($LASTEXITCODE -ne 0) { throw "Could not clone checkout: $Target" }
        Invoke-Git $Target remote remove origin | Out-Null
        Invoke-Git $Target config core.autocrlf false | Out-Null
    }
    Assert-SealedRepository $Target $Commit

    $exclude = ([string](Invoke-Git $Target rev-parse --path-format=absolute --git-path info/exclude)).Trim()
    $exclusions = @('/.experiment-skills/','/.experiment-bin/','/.experiment-capability.json','/.codex/','/.agents/','/openspec/','/matspec/')
    if (($Task.PSObject.Properties.Name -contains 'runtime') -and
        ($Task.runtime.PSObject.Properties.Name -contains 'exclusions')) {
        $exclusions += @($Task.runtime.exclusions)
    }
    foreach ($entry in $exclusions) {
        if ($entry -notin @(Get-Content -LiteralPath $exclude -ErrorAction SilentlyContinue)) {
            Add-Content -LiteralPath $exclude -Value $entry -Encoding utf8NoBOM
        }
    }

    $runtimeLinks = [Collections.Generic.List[object]]::new()
    if ($Task.PSObject.Properties.Name -contains 'runtime') {
        if ($Task.runtime.PSObject.Properties.Name -contains 'links') {
            foreach ($link in @($Task.runtime.links)) { $runtimeLinks.Add($link) }
        }
        elseif ($Task.runtime.PSObject.Properties.Name -contains 'python') {
            if ($Task.runtime.python.PSObject.Properties.Name -contains 'target') {
                $runtimeLinks.Add([pscustomobject]@{path='.venv';target=[string]$Task.runtime.python.target})
            }
        }
        elseif ($Task.runtime.PSObject.Properties.Name -contains 'node') {
            $runtimeLinks.Add([pscustomobject]@{
                path = 'node_modules'
                target = Join-Path ([string]$Task.source.checkout) 'node_modules'
            })
        }
    }
    foreach ($link in $runtimeLinks) {
        $linkPath = Join-Path $Target ([string]$link.path)
        $targetPath = Join-Path $Workspace ([string]$link.target)
        if (-not (Test-Path -LiteralPath $targetPath -PathType Container)) { throw "Missing runtime target: $targetPath" }
        $linkExclude = '/' + ([string]$link.path).Trim('/')
        if ($linkExclude -notin @(Get-Content -LiteralPath $exclude -ErrorAction SilentlyContinue)) {
            Add-Content -LiteralPath $exclude -Value $linkExclude -Encoding utf8NoBOM
        }
        if (-not (Test-Path -LiteralPath $linkPath)) { New-ArenaDirectoryLink -Path $linkPath -Target $targetPath | Out-Null }
    }
    Assert-SealedRepository $Target $Commit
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
$installer = Join-Path $workspace 'engine\install-capability.ps1'
Assert-SealedRepository $baseline $baselineCommit

$rows = foreach ($row in @($plan.rows)) {
    $implementation = Join-Path $Root "runs\worktrees\$($row.runId)"
    $specification = Join-Path $Root "runs\spec-worktrees\$($row.runId)"
    Initialize-RunCheckout $baseline $implementation $baselineCommit $task $workspace
    Initialize-RunCheckout $baseline $specification $baselineCommit $task $workspace

    if (Test-Path -LiteralPath (Join-Path $implementation '.experiment-capability.json')) {
        throw "Implementation checkout exposes a workflow capability: $($row.runId)"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $specification '.experiment-capability.json'))) {
        & $installer -Experiment $experimentPath -Arm ([string]$row.arm) -Worktree $specification | Out-Null
    }
    Assert-SealedRepository $implementation $baselineCommit
    Assert-SealedRepository $specification $baselineCommit

    [ordered]@{
        runId = [string]$row.runId
        arm = [string]$row.arm
        capability = [string]$row.capability
        treatment = [string]$row.treatment
        implementationWorktree = $implementation
        specificationWorktree = $specification
        head = $baselineCommit
    }
}

$path = Join-Path $Root 'state\preparation.json'
[IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
$result = [ordered]@{
    schemaVersion = 1
    experiment = [string]$experiment.id
    preparedAtUtc = [DateTime]::UtcNow.ToString('o')
    baselineCommit = $baselineCommit
    rows = @($rows)
}
[IO.File]::WriteAllText($path, (($result | ConvertTo-Json -Depth 8) + "`n"), [Text.UTF8Encoding]::new($false))
$result
