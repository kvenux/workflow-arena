[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..'))
$scripts = @(
    Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -File
    Get-Item -LiteralPath (Join-Path $workspace 'packs\capabilities\deltaflow-v1\install.ps1')
)
foreach ($script in $scripts) {
    $tokens = $null
    $errors = $null
    [void][Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$tokens, [ref]$errors)
    if ($errors.Count) {
        $messages = @($errors | ForEach-Object { $_.Message }) -join '; '
        throw "PowerShell parser errors in $($script.FullName): $messages"
    }
}

$skill = Join-Path $workspace 'tools\deltaflow-v3\skills\delta-contract\SKILL.md'
$skillText = Get-Content -Raw -LiteralPath $skill
Assert-True ($skillText -match '(?m)^name: delta-contract\r?$') 'Delta Contract skill name is missing.'
Assert-True ($skillText -match 'OPERATOR_QUESTION:') 'Delta Contract operator marker is missing.'
Assert-True ($skillText -match 'DELTA_SPEC_READY') 'Delta Contract completion marker is missing.'
Assert-True ($skillText -match 'Create only `delta-spec\.md`') 'Delta Contract single-artifact rule is missing.'

$heads = [ordered]@{}
foreach ($version in 1..3) {
    $capabilityPath = Join-Path $workspace "packs\capabilities\deltaflow-v$version\capability.json"
    $capability = Get-Content -Raw -LiteralPath $capabilityPath | ConvertFrom-Json
    $source = Join-Path $workspace ([string]$capability.source.checkout)
    $head = (& git -C $source rev-parse HEAD 2>$null | Out-String).Trim()
    Assert-True ($head -eq [string]$capability.source.commit) "DeltaFlow V$version capability commit is not pinned to the source checkout."
    Assert-True (@(& git -C $source status --porcelain 2>$null).Count -eq 0) "DeltaFlow V$version source checkout is dirty."
    $heads["v$version"] = $head
}

$experiment = Join-Path $workspace 'experiments\prometheus-deltaflow-v3\experiment.json'
$validation = & (Join-Path $workspace 'engine\invoke-experiment.ps1') -Experiment $experiment -Action Validate -PassThru
Assert-True ([bool]$validation.valid) 'DeltaFlow experiment validation failed.'
$plan = & (Join-Path $workspace 'engine\invoke-experiment.ps1') -Experiment $experiment -Action All -DryRun -PassThru
Assert-True (@($plan.runs).Count -eq 3) 'DeltaFlow experiment did not compile three runs.'
Assert-True (@($plan.runs | Where-Object { [string]$_.factors.groundTruthAccess -ne 'operator-only' }).Count -eq 0) 'DeltaFlow plan violates the GT access boundary.'

[pscustomobject]@{
    valid = $true
    scriptsParsed = $scripts.Count
    skill = 'delta-contract'
    sourceCommits = $heads
    plannedRuns = @($plan.runs).Count
}
