[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Experiment,
    [ValidateSet('Validate','Plan','Prepare','Run','Freeze','Audit','Judge','Summarize','All')][string]$Action = 'Plan',
    [switch]$DryRun,
    [switch]$Resume,
    [switch]$PassThru
)

. (Join-Path $PSScriptRoot 'lib.ps1')

$context = Get-ExperimentContext $Experiment
$validation = Test-Experiment $context
$plan = New-RunPlan $context

if ($Action -eq 'Validate') {
    if ([bool](Get-Property $context.experiment.driverConfig 'validateWithDriver' $false)) {
        $driver = Resolve-PathFrom $context.experimentDirectory ([string]$context.experiment.driver)
        $driverValidation = & $driver -Action Validate -ExperimentPath $context.experimentPath
        if ($null -eq $driverValidation -or -not [bool](Get-Property $driverValidation 'valid' $false)) {
            throw "Driver validation did not return a valid result: $driver"
        }
        $validation | Add-Member -NotePropertyName driverValidation -NotePropertyValue $driverValidation
    }
    $result = $validation
}
elseif ($Action -eq 'Plan') { $result = $plan }
else {
    $actions = if ($Action -eq 'All') { @('Prepare','Run','Freeze','Audit','Judge','Summarize') } else { @($Action) }
    $driver = Resolve-PathFrom $context.experimentDirectory ([string]$context.experiment.driver)
    if ($DryRun) {
        $result = [pscustomobject][ordered]@{
            valid = $true
            dryRun = $true
            experiment = $context.experiment.id
            driver = $driver
            actions = $actions
            runCount = @($plan.rows).Count
            runs = $plan.rows
        }
    }
    else {
        $stateRoot = Resolve-PathFrom $context.workspace ([string](Get-Property $context.experiment 'stateRoot' "state/framework/$($context.experiment.id)"))
        $lifecycleLease = Enter-ExperimentLifecycleLease $stateRoot ([string]$context.experiment.id)
        try {
            $planPath = Join-Path $stateRoot 'plan.json'
            Write-Json $planPath $plan
            $executed = @()
            foreach ($step in $actions) {
                $driverParameters = @{Action=$step;ExperimentPath=$context.experimentPath;PlanPath=$planPath}
                if ($Resume) { $driverParameters.Resume = $true }
                & $driver @driverParameters
                if ($LASTEXITCODE -ne 0) { throw "Driver action failed: $step" }
                $executed += $step
            }
            $result = [pscustomobject][ordered]@{ valid = $true; dryRun = $false; experiment = $context.experiment.id; actions = $executed; plan = $planPath }
        }
        finally {
            $lifecycleLease.Dispose()
        }
    }
}

if ($PassThru) { return $result }
$result | ConvertTo-Json -Depth 20
