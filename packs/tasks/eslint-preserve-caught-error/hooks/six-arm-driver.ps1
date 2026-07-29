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
$scripts = Join-Path $campaign 'scripts'
if (-not (Test-Path -LiteralPath $PlanPath -PathType Leaf)) { throw "Missing compiled plan: $PlanPath" }

switch ($Action) {
    'Prepare' {
        if (-not (Test-Path -LiteralPath (Join-Path $campaign 'state\preparation.json'))) { & (Join-Path $scripts 'prepare.ps1') -Root $campaign }
    }
    'Run' {
        & (Join-Path $scripts 'run-specs.ps1') -Root $campaign -Resume
        & (Join-Path $scripts 'run-paired.ps1') -Root $campaign -Resume
        & (Join-Path $scripts 'run-independent.ps1') -Root $campaign -Resume
    }
    'Freeze' { & (Join-Path $scripts 'freeze-product-states.ps1') -Root $campaign }
    'Audit' { & (Join-Path $scripts 'audit.ps1') -Root $campaign }
    'Judge' { & (Join-Path $scripts 'run-blind-judge.ps1') -Root $campaign -MaxParallel 6 -Resume }
    'Summarize' { & (Join-Path $scripts 'summarize.ps1') -Root $campaign }
}
[pscustomobject]@{ action=$Action; campaign=$campaign; status='complete' }

