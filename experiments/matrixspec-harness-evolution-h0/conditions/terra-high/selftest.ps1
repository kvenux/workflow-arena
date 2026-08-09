[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$conditionRoot = [IO.Path]::GetFullPath($PSScriptRoot)
$h0Root = [IO.Path]::GetFullPath((Join-Path $conditionRoot '..\..'))
$workspace = [IO.Path]::GetFullPath((Join-Path $conditionRoot '..\..\..\..'))
$manifestPath = Join-Path $conditionRoot 'generation.json'
$generationScript = Join-Path $h0Root 'generation.ps1'
$engineScript = Join-Path $workspace 'engine\invoke-experiment.ps1'

function Assert-Condition([bool]$Value, [string]$Message) {
    if (-not $Value) { throw $Message }
}

function Read-ConditionJson([string]$Path) {
    Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function Resolve-ConditionPath([string]$Base, [string]$Value) {
    if ([IO.Path]::IsPathRooted($Value)) { return [IO.Path]::GetFullPath($Value) }
    [IO.Path]::GetFullPath((Join-Path $Base $Value))
}

function Test-ConditionOverlap([string]$First, [string]$Second) {
    $a = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($First))
    $b = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Second))
    if ($a -eq $b) { return $true }
    $separator = [IO.Path]::DirectorySeparatorChar
    $a.StartsWith("$b$separator", [StringComparison]::Ordinal) -or
        $b.StartsWith("$a$separator", [StringComparison]::Ordinal)
}

$manifest = Read-ConditionJson $manifestPath
Assert-Condition ([string]$manifest.generationId -eq 'H0') 'Protocol generation must remain H0.'
Assert-Condition ([string]$manifest.generationBundleId -eq 'H0-TERRA-HIGH-20260809') 'Terra/high bundle identity drifted.'
Assert-Condition ([string]$manifest.roles.candidateHarness.model -eq 'gpt-5.6-terra' -and [string]$manifest.roles.candidateHarness.reasoningEffort -eq 'high') 'Candidate/Harness role drifted.'
Assert-Condition ([string]$manifest.roles.operator.model -eq 'gpt-5.6-terra' -and [string]$manifest.roles.operator.reasoningEffort -eq 'xhigh') 'Operator role drifted.'
Assert-Condition ([string]$manifest.roles.blindJudge.model -eq 'gpt-5.6-terra' -and [string]$manifest.roles.blindJudge.reasoningEffort -eq 'xhigh' -and [int]$manifest.roles.blindJudge.replicates -eq 2) 'Judge role drifted.'

$waveTasks = @($manifest.waves | ForEach-Object { @($_.taskIds) })
Assert-Condition (@($manifest.waves).Count -eq 2 -and @($manifest.waves | Where-Object { @($_.taskIds).Count -ne 4 }).Count -eq 0) 'Condition must have two four-task waves.'
Assert-Condition ($waveTasks.Count -eq 8 -and @($waveTasks | Sort-Object -Unique).Count -eq 8) 'Each task must appear in exactly one wave.'
Assert-Condition ((@($manifest.waves[0].taskIds) -join ',') -eq 'cli-item-list-fields,eslint-preserve-caught-error,pytest-plugin-entry-points,pytest-addini-type-expressions') 'Wave 1 must be D1-D4.'
Assert-Condition ((@($manifest.waves[1].taskIds) -join ',') -eq 'bat-sanitize,sqlmodel-field-constraints,axum-custom-executor,prometheus-utf8-negotiation') 'Wave 2 must be D5-D8.'

$oldDefinition = & $generationScript -Action Validate -GenerationManifest (Join-Path $h0Root 'generation.json')
$newDefinition = & $generationScript -Action Validate -GenerationManifest $manifestPath
Assert-Condition ([bool]$oldDefinition.valid -and [int]$oldDefinition.cells -eq 24) 'Existing Luna condition no longer validates from its own role declaration.'
Assert-Condition ([bool]$newDefinition.valid -and [int]$newDefinition.cells -eq 24) 'Terra/high condition did not validate 24 cells.'

. (Join-Path $workspace 'engine\drivers\matrixspec-evolution\harness.ps1')
$newInfos = [Collections.Generic.List[object]]::new()
$dryRunCells = 0
foreach ($task in @($manifest.tasks)) {
    $experimentPath = Resolve-ConditionPath $conditionRoot ([string]$task.experiment)
    $context = Get-EvolutionContext $experimentPath
    Assert-EvolutionRoleConfiguration $context
    $dryRun = & $engineScript -Experiment $experimentPath -Action All -DryRun -PassThru
    Assert-Condition ([bool]$dryRun.dryRun -and [int]$dryRun.runCount -eq 3 -and @($dryRun.actions).Count -eq 6) "$($task.taskId): actual All -DryRun did not compile one three-cell controller."
    $dryRunCells += [int]$dryRun.runCount
    $newInfos.Add([pscustomobject]@{
        taskId=[string]$task.taskId
        campaignRoot=(Resolve-ConditionPath $context.workspace ([string]$context.experiment.driverConfig.campaignRoot))
        stateRoot=(Resolve-ConditionPath $context.workspace ([string]$context.experiment.stateRoot))
        reportRoot=(Split-Path -Parent (Resolve-ConditionPath $conditionRoot ([string]$task.resultPath)))
    })
}
Assert-Condition ($dryRunCells -eq 24) 'Eight actual task DryRuns did not compile 24 logical cells.'

$roleProbe = Get-EvolutionContext (Resolve-ConditionPath $conditionRoot ([string]$manifest.tasks[0].experiment)
)
$roleProbe.experiment.model = 'gpt-5.6-luna'
$driftRejected = $false
try { Assert-EvolutionRoleConfiguration $roleProbe }
catch { $driftRejected = $_.Exception.Message -match 'experiment.model must be' }
Assert-Condition $driftRejected 'Condition-relative role validation did not reject a Candidate model drift.'

$oldManifest = Read-ConditionJson (Join-Path $h0Root 'generation.json')
$oldInfos = @($oldManifest.tasks | ForEach-Object {
    $task = $_
    $experimentPath = Resolve-ConditionPath $h0Root ([string]$task.experiment)
    $experiment = Read-ConditionJson $experimentPath
    $directory = Split-Path -Parent $experimentPath
    $experimentWorkspace = Resolve-ConditionPath $directory ([string]$experiment.workspaceRoot)
    [pscustomobject]@{
        taskId=[string]$task.taskId
        campaignRoot=(Resolve-ConditionPath $experimentWorkspace ([string]$experiment.driverConfig.campaignRoot))
        stateRoot=(Resolve-ConditionPath $experimentWorkspace ([string]$experiment.stateRoot))
        reportRoot=(Split-Path -Parent (Resolve-ConditionPath $h0Root ([string]$task.resultPath)))
    }
})
foreach ($new in $newInfos) {
    foreach ($old in $oldInfos) {
        foreach ($kind in @('campaignRoot','stateRoot','reportRoot')) {
            Assert-Condition (-not (Test-ConditionOverlap ([string]$new.$kind) ([string]$old.$kind))) "$($new.taskId): $kind overlaps protected Luna evidence."
        }
    }
}

[pscustomobject]@{
    valid=$true;generationBundleId=[string]$manifest.generationBundleId
    waves='4+4';controllers=8;controllerScope='single-task';logicalCells=24;logicalCellsPerWave=12
    candidateHarness='gpt-5.6-terra/high';operator='gpt-5.6-terra/xhigh';judges='2 x gpt-5.6-terra/xhigh'
    protectedLunaRoots='non-overlapping';modelCalls=0
}
