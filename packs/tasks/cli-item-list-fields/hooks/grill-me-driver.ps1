[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare','Run','Freeze','Audit','Judge','Summarize')][string]$Action,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$experiment = Get-Content -Raw -LiteralPath $ExperimentPath | ConvertFrom-Json
$experimentDirectory = Split-Path -Parent (Resolve-Path -LiteralPath $ExperimentPath)
$workspace = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.workspaceRoot)))
$campaign = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$experiment.driverConfig.campaignRoot)))
if (-not (Test-Path -LiteralPath $PlanPath -PathType Leaf)) { throw "Missing compiled plan: $PlanPath" }

switch ($Action) {
    'Prepare' { & (Join-Path $campaign 'scripts\prepare.ps1') -Root $campaign }
    'Run' { & (Join-Path $campaign 'scripts\run.ps1') -Root $campaign -Resume }
    'Freeze' { & (Join-Path $workspace 'campaigns\detailed-bare-v1\scripts\freeze-product-code-diffs.ps1') -Root $campaign }
    'Audit' { & (Join-Path $campaign 'scripts\audit.ps1') -Root $campaign }
    'Judge' {
        & (Join-Path $campaign 'scripts\run-blind-judge.ps1') -Root $campaign -Replicate 1 -MaxParallel 3 -Resume
        & (Join-Path $campaign 'scripts\run-blind-judge.ps1') -Root $campaign -Replicate 2 -MaxParallel 3 -Resume -SkipPrepare
    }
    'Summarize' { & (Join-Path $campaign 'scripts\summarize.ps1') -Root $campaign }
}
[pscustomobject]@{ action=$Action; campaign=$campaign; status='complete' }
