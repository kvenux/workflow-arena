[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare','Run','Freeze','Audit','Judge','Summarize')][string]$Action,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$experimentPath = (Resolve-Path -LiteralPath $ExperimentPath).Path
$experimentDirectory = Split-Path -Parent $experimentPath
$experiment = Get-Content -Raw -LiteralPath $experimentPath | ConvertFrom-Json
$workspace = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.workspaceRoot)))
$campaign = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$experiment.driverConfig.campaignRoot)))
$script = Join-Path (Join-Path $PSScriptRoot 'workflow') ($Action.ToLowerInvariant() + '.ps1')
if (-not (Test-Path -LiteralPath $PlanPath -PathType Leaf)) { throw "Missing compiled plan: $PlanPath" }
if (-not (Test-Path -LiteralPath $script -PathType Leaf)) { throw "Missing workflow lifecycle script: $script" }

if ($Action -eq 'Run') {
    & $script -Root $campaign -ExperimentPath $experimentPath -PlanPath $PlanPath -Resume
}
else {
    & $script -Root $campaign -ExperimentPath $experimentPath -PlanPath $PlanPath
}
if ($LASTEXITCODE -ne 0) { throw "Workflow lifecycle action failed: $Action" }
