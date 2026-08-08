[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare','Run','Freeze','Audit','Judge','Summarize')][string]$Action,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..\engine\platform.ps1')))

$genericDriver = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\cli-item-list-fields\hooks\ponytail-driver.ps1'))
& $genericDriver -Action $Action -ExperimentPath $ExperimentPath -PlanPath $PlanPath

if ($Action -eq 'Prepare') {
    $experiment = Get-Content -Raw -LiteralPath $ExperimentPath | ConvertFrom-Json
    $experimentDirectory = Split-Path -Parent (Resolve-Path -LiteralPath $ExperimentPath)
    $workspace = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.workspaceRoot)))
    $campaign = Join-Path $workspace ([string]$experiment.driverConfig.campaignRoot)
    $taskPath = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.taskPack)))
    $task = Get-Content -Raw -LiteralPath $taskPath | ConvertFrom-Json
    $baseline = Join-Path $workspace ([string]$task.baseline.checkout)
    $sourceModules = Join-Path $baseline 'node_modules'
    if (-not (Test-Path -LiteralPath $sourceModules -PathType Container)) {
        throw "Missing pinned baseline dependencies: $sourceModules"
    }
    $plan = Get-Content -Raw -LiteralPath $PlanPath | ConvertFrom-Json
    foreach ($row in @($plan.rows)) {
        $target = Join-Path $campaign "runs\worktrees\$($row.runId)\node_modules"
        if (-not (Test-Path -LiteralPath $target)) {
            New-ArenaDirectoryLink -Path $target -Target $sourceModules | Out-Null
        }
    }
}
