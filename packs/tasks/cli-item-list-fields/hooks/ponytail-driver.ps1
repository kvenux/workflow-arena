[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare','Run','Freeze','Audit','Judge','Summarize')][string]$Action,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Git {
    param([string]$Repository, [Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
    $output = & git -C $Repository @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git failed in '$Repository': $($output -join [Environment]::NewLine)" }
    $output
}

function Assert-SealedRepository([string]$Repository, [string]$ExpectedCommit) {
    if (-not (Test-Path -LiteralPath $Repository -PathType Container)) { throw "Missing repository: $Repository" }
    $head = ([string](Invoke-Git $Repository rev-parse HEAD)).Trim()
    if ($head -ne $ExpectedCommit) { throw "Unexpected HEAD in '$Repository': $head" }
    if ([int](Invoke-Git $Repository rev-list --count HEAD) -ne 1) { throw "'$Repository' can see Git history." }
    if (@(Invoke-Git $Repository remote).Count) { throw "'$Repository' has a Git remote." }
    if (@(Invoke-Git $Repository status --porcelain).Count) { throw "'$Repository' is dirty." }
}

if (-not (Test-Path -LiteralPath $PlanPath -PathType Leaf)) { throw "Missing compiled plan: $PlanPath" }
$experimentPath = (Resolve-Path -LiteralPath $ExperimentPath).Path
$experimentDirectory = Split-Path -Parent $experimentPath
$experiment = Get-Content -Raw -LiteralPath $experimentPath | ConvertFrom-Json
$workspace = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.workspaceRoot)))
$taskPath = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.taskPack)))
$task = Get-Content -Raw -LiteralPath $taskPath | ConvertFrom-Json
$plan = Get-Content -Raw -LiteralPath $PlanPath | ConvertFrom-Json
if ([string]$plan.experimentId -ne [string]$experiment.id) { throw 'Compiled plan belongs to another experiment.' }
$campaign = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$experiment.driverConfig.campaignRoot)))
$baseline = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$task.baseline.checkout)))
$baselineCommit = [string]$task.baseline.commit

if ($Action -ne 'Prepare') {
    $script = Join-Path (Join-Path $PSScriptRoot 'ponytail') ($Action.ToLowerInvariant() + '.ps1')
    if (-not (Test-Path -LiteralPath $script -PathType Leaf)) { throw "Missing Ponytail lifecycle script: $script" }
    & $script -Root $campaign -ExperimentPath $experimentPath -PlanPath $PlanPath
    if ($LASTEXITCODE -ne 0) { throw "Ponytail lifecycle action failed: $Action" }
    return
}

Assert-SealedRepository $baseline $baselineCommit
$installer = Join-Path $workspace 'engine\install-capability.ps1'

$rows = foreach ($row in @($plan.rows)) {
    $worktree = Join-Path $campaign "runs\worktrees\$($row.runId)"
    [IO.Directory]::CreateDirectory((Split-Path -Parent $worktree)) | Out-Null
    if (-not (Test-Path -LiteralPath $worktree)) {
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $worktree
        if ($LASTEXITCODE -ne 0) { throw "Could not clone isolated worktree for $($row.runId)." }
        Invoke-Git $worktree remote remove origin | Out-Null
        Invoke-Git $worktree config core.autocrlf false | Out-Null
    }
    Assert-SealedRepository $worktree $baselineCommit
    $exclude = ([string](Invoke-Git $worktree rev-parse --path-format=absolute --git-path info/exclude)).Trim()
    foreach ($entry in @('/.experiment-skills/','/.experiment-capability.json')) {
        if ($entry -notin @(Get-Content -LiteralPath $exclude -ErrorAction SilentlyContinue)) {
            Add-Content -LiteralPath $exclude -Value $entry -Encoding utf8NoBOM
        }
    }
    $recordPath = Join-Path $worktree '.experiment-capability.json'
    if ([string]$row.capability) {
        if (-not (Test-Path -LiteralPath $recordPath)) {
            & $installer -Experiment $experimentPath -Arm ([string]$row.arm) -Worktree $worktree | Out-Null
        }
        $record = Get-Content -Raw -LiteralPath $recordPath | ConvertFrom-Json
        if ([string]$record.capability -ne 'ponytail-16f2980' -or [string]$record.treatment -ne 'full') {
            throw "Unexpected treatment record in $($row.runId)."
        }
        $skills = @(Get-ChildItem -LiteralPath (Join-Path $worktree '.experiment-skills') -Directory | Sort-Object Name | Select-Object -ExpandProperty Name)
        if (($skills -join ',') -ne 'ponytail') { throw "$($row.runId) exposes unexpected skills: $($skills -join ', ')" }
    }
    elseif ((Test-Path -LiteralPath $recordPath) -or (Test-Path -LiteralPath (Join-Path $worktree '.experiment-skills'))) {
        throw "Bare arm $($row.runId) exposes a treatment input."
    }
    Assert-SealedRepository $worktree $baselineCommit
    [ordered]@{
        runId = [string]$row.runId
        arm = [string]$row.arm
        worktree = $worktree
        capability = [string]$row.capability
        treatment = [string]$row.treatment
        head = $baselineCommit
        commits = 1
        remotes = 0
    }
}
$preparationPath = Join-Path $campaign 'state\preparation.json'
[IO.Directory]::CreateDirectory((Split-Path -Parent $preparationPath)) | Out-Null
$preparation = [ordered]@{
    schemaVersion = 1
    experiment = [string]$experiment.id
    preparedAtUtc = [DateTime]::UtcNow.ToString('o')
    baselineCommit = $baselineCommit
    capabilityCommit = '16f29800fd2681bdf24f3eb4ccffe38be3baec6b'
    rows = @($rows)
}
[IO.File]::WriteAllText($preparationPath, (($preparation | ConvertTo-Json -Depth 8) + "`n"), [Text.UTF8Encoding]::new($false))
[pscustomobject]@{ action='Prepare'; campaign=$campaign; runs=@($rows).Count; status='prepared' }
