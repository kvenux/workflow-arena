[CmdletBinding()]
param(
    [ValidateSet('Validate','Summarize')][string]$Action = 'Validate',
    [string]$GenerationManifest = (Join-Path $PSScriptRoot 'generation.json'),
    [switch]$AllowPendingBaselines,
    [string]$TaskResultRoot,
    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-GenerationPath([string]$Base, [string]$Value) {
    if ([IO.Path]::IsPathRooted($Value)) { return [IO.Path]::GetFullPath($Value) }
    [IO.Path]::GetFullPath((Join-Path $Base $Value))
}

function Get-GenerationProperty($Object, [string]$Name, $Default = $null) {
    if ($null -eq $Object) { return $Default }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    $property.Value
}

function Test-GenerationNonNegativeLong($Value) {
    if ($null -eq $Value) { return $false }
    $parsed = 0L
    [long]::TryParse([string]$Value, [ref]$parsed) -and $parsed -ge 0
}

function Test-GenerationNonNegativeDouble($Value) {
    if ($null -eq $Value) { return $false }
    $parsed = 0.0
    [double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed) -and
        -not [double]::IsNaN($parsed) -and -not [double]::IsInfinity($parsed) -and $parsed -ge 0
}

function Write-GenerationJson([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    $temporary = "$Path.tmp"
    [IO.File]::WriteAllText($temporary, (($Value | ConvertTo-Json -Depth 16) + "`n"), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Test-GenerationPathOverlap([string]$First, [string]$Second) {
    $a = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($First))
    $b = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Second))
    if ($a -eq $b) { return $true }
    $separator = [IO.Path]::DirectorySeparatorChar
    $a.StartsWith("$b$separator", [StringComparison]::Ordinal) -or
        $b.StartsWith("$a$separator", [StringComparison]::Ordinal)
}

function Test-GenerationDefinition($Manifest, [string]$ManifestPath, [switch]$AllowPending) {
    $errors = [Collections.Generic.List[string]]::new()
    $root = Split-Path -Parent ([IO.Path]::GetFullPath($ManifestPath))
    $tasks = @($Manifest.tasks)
    $bundleId = [string](Get-GenerationProperty $Manifest 'generationBundleId' $Manifest.generationId)
    if ([int]$Manifest.expectedTasks -ne 8 -or $tasks.Count -ne 8) { $errors.Add("Generation must contain exactly 8 tasks; found $($tasks.Count).") }
    if ([int]$Manifest.replicatesPerTask -ne 3) { $errors.Add('Generation replicatesPerTask must be 3.') }
    if ([int]$Manifest.expectedValidCells -ne 24) { $errors.Add('Generation expectedValidCells must be 24.') }
    if ([string]$Manifest.replacementPolicy.select -ne 'first-valid-behavior-attempt-per-cell') { $errors.Add('Generation replacement selection policy is invalid.') }
    if ([bool]$Manifest.replacementPolicy.infrastructureInvalidConsumesCell) { $errors.Add('Infrastructure-invalid attempts must not consume a cell.') }
    if ([string]::IsNullOrWhiteSpace($bundleId)) { $errors.Add('Generation bundle identity is required.') }
    foreach ($role in @('candidateHarness','operator','blindJudge')) {
        if ([string]::IsNullOrWhiteSpace([string]$Manifest.roles.$role.model) -or
            [string]::IsNullOrWhiteSpace([string]$Manifest.roles.$role.reasoningEffort)) {
            $errors.Add("Generation role '$role' must declare model and reasoningEffort.")
        }
    }
    if ([int]$Manifest.roles.blindJudge.replicates -ne 2) { $errors.Add('Blind Judge role must declare exactly two replicates.') }

    $descriptorPath = Resolve-GenerationPath $root ([string]$Manifest.generationDescriptor)
    $registryPath = Resolve-GenerationPath $root ([string]$Manifest.baselineRegistry)
    if (-not (Test-Path -LiteralPath $descriptorPath -PathType Leaf)) { $errors.Add("Missing generation descriptor: $descriptorPath") }
    if (-not (Test-Path -LiteralPath $registryPath -PathType Leaf)) { $errors.Add("Missing baseline registry: $registryPath") }
    $descriptor = $null
    if (Test-Path -LiteralPath $descriptorPath -PathType Leaf) {
        try { $descriptor = Get-Content -Raw -LiteralPath $descriptorPath | ConvertFrom-Json }
        catch { $errors.Add("Invalid generation descriptor JSON: $descriptorPath") }
    }
    if ($null -ne $descriptor) {
        if ([string]$descriptor.generationId -ne [string]$Manifest.generationId) { $errors.Add('Generation descriptor ID does not match the generation manifest.') }
        if ([string]$descriptor.adapterProtocol -notin @('matrixspec-start-go-accept-done-v1','matrixspec-start-go-accept-back-done-v2')) { $errors.Add('Generation descriptor adapter protocol is invalid.') }
        if ((@($descriptor.billableActors | Sort-Object -Unique) -join ',') -ne 'candidate,reviewer,validator') {
            $errors.Add('Generation billable actors must be candidate, validator, and reviewer only.')
        }
    }
    $registryValue = $null
    if (Test-Path -LiteralPath $registryPath -PathType Leaf) {
        try {
            $registryRaw = Get-Content -Raw -LiteralPath $registryPath
            $registrySchema = Join-Path (Split-Path -Parent $registryPath) 'full-baselines.schema.json'
            if (-not ($registryRaw | Test-Json -SchemaFile $registrySchema -ErrorAction SilentlyContinue)) { throw 'schema mismatch' }
            $registryValue = $registryRaw | ConvertFrom-Json
        }
        catch { $errors.Add("Invalid baseline registry: $registryPath") }
    }
    if ($null -ne $registryValue) {
        $manifestTaskIds = @($tasks.taskId | Sort-Object)
        $registryTaskIds = @($registryValue.tasks.taskId | Sort-Object)
        if (($manifestTaskIds -join ',') -ne ($registryTaskIds -join ',')) { $errors.Add('Baseline registry task IDs do not match the generation manifest.') }
    }
    if (-not $AllowPending -and (Test-Path -LiteralPath $registryPath -PathType Leaf)) {
        try { & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Validate -Registry $registryPath | Out-Null }
        catch { $errors.Add($_.Exception.Message) }
    }

    $allCells = [Collections.Generic.List[object]]::new()
    $experimentIds = [Collections.Generic.List[string]]::new()
    $writeRoots = [Collections.Generic.List[object]]::new()
    foreach ($task in $tasks) {
        $cells = @($task.cells)
        if ($cells.Count -ne 3) { $errors.Add("$($task.taskId): expected 3 cells, found $($cells.Count).") }
        $experimentPath = Resolve-GenerationPath $root ([string]$task.experiment)
        if (-not (Test-Path -LiteralPath $experimentPath -PathType Leaf)) {
            $errors.Add("$($task.taskId): missing experiment $experimentPath")
            continue
        }
        try { $experiment = Get-Content -Raw -LiteralPath $experimentPath | ConvertFrom-Json }
        catch { $errors.Add("$($task.taskId): invalid experiment JSON"); continue }
        $experimentIds.Add([string]$experiment.id)
        if ([int]$experiment.replicates -ne 3) { $errors.Add("$($task.taskId): experiment replicates must be 3") }
        if (@($experiment.arms).Count -ne 1 -or [string]$experiment.arms[0].id -ne [string]$Manifest.generationId) { $errors.Add("$($task.taskId): experiment must contain exactly one arm matching the generation ID") }
        if ([string]$experiment.model -ne [string]$Manifest.roles.candidateHarness.model -or [string]$experiment.reasoningEffort -ne [string]$Manifest.roles.candidateHarness.reasoningEffort) { $errors.Add("$($task.taskId): Candidate role does not match the generation condition") }
        if ([string]$experiment.driverConfig.operatorModel -ne [string]$Manifest.roles.operator.model -or [string]$experiment.driverConfig.operatorReasoningEffort -ne [string]$Manifest.roles.operator.reasoningEffort) { $errors.Add("$($task.taskId): Operator role does not match the generation condition") }
        if ([string]$experiment.driverConfig.judgeModel -ne [string]$Manifest.roles.blindJudge.model -or [string]$experiment.driverConfig.judgeReasoningEffort -ne [string]$Manifest.roles.blindJudge.reasoningEffort -or [int]$experiment.driverConfig.judgeReplicates -ne [int]$Manifest.roles.blindJudge.replicates) { $errors.Add("$($task.taskId): Judge role does not match the generation condition") }
        if ([string](Get-GenerationProperty $experiment.driverConfig 'generationBundleId' $experiment.arms[0].id) -ne $bundleId) { $errors.Add("$($task.taskId): generation bundle identity mismatch") }
        if (-not [bool]$experiment.driverConfig.validateWithDriver) { $errors.Add("$($task.taskId): validateWithDriver must be true") }
        $experimentDirectory = Split-Path -Parent $experimentPath
        $workspace = Resolve-GenerationPath $experimentDirectory ([string]$experiment.workspaceRoot)
        $taskPackPath = Resolve-GenerationPath $experimentDirectory ([string]$experiment.taskPack)
        try {
            $taskPack = Get-Content -Raw -LiteralPath $taskPackPath | ConvertFrom-Json
            if ([string]$taskPack.id -ne [string]$task.taskId) { $errors.Add("$($task.taskId): experiment task pack identity mismatch") }
        }
        catch { $errors.Add("$($task.taskId): experiment task pack is missing or invalid") }
        $campaignRoot = Resolve-GenerationPath $workspace ([string]$experiment.driverConfig.campaignRoot)
        $stateRoot = Resolve-GenerationPath $workspace ([string]$experiment.stateRoot)
        $resultPath = Resolve-GenerationPath $root ([string]$task.resultPath)
        $expectedResultPath = Join-Path $campaignRoot 'reports\matrixspec-evolution-task-summary.json'
        if ($resultPath -ne [IO.Path]::GetFullPath($expectedResultPath)) { $errors.Add("$($task.taskId): resultPath is not owned by its campaign root") }
        $writeRoots.Add([pscustomobject]@{taskId=[string]$task.taskId;kind='campaign';path=$campaignRoot})
        $writeRoots.Add([pscustomobject]@{taskId=[string]$task.taskId;kind='state';path=$stateRoot})
        if ((Resolve-GenerationPath $experimentDirectory ([string]$experiment.driverConfig.generationDescriptor)) -ne $descriptorPath) { $errors.Add("$($task.taskId): generation descriptor path mismatch") }
        if ((Resolve-GenerationPath $experimentDirectory ([string]$experiment.driverConfig.baselineRegistry)) -ne $registryPath) { $errors.Add("$($task.taskId): baseline registry path mismatch") }
        if ((Resolve-GenerationPath $experimentDirectory ([string]$experiment.driverConfig.generationManifest)) -ne ([IO.Path]::GetFullPath($ManifestPath))) { $errors.Add("$($task.taskId): generation manifest path mismatch") }
        $pattern = [string]$experiment.arms[0].runIdPattern
        foreach ($cell in $cells) {
            $expectedRun = $pattern.Replace('{replicate}', [string][int]$cell.replicate).Replace('{replicate:00}', ([int]$cell.replicate).ToString('00'))
            if ([string]$cell.runId -ne $expectedRun) { $errors.Add("$($task.taskId): cell $($cell.cellId) runId does not match experiment plan") }
            if ([string]$cell.cellId -ne [string]$cell.runId) { $errors.Add("$($task.taskId): logical cellId must equal the driver runId") }
            $allCells.Add($cell)
        }
    }
    if ($allCells.Count -ne 24) { $errors.Add("Generation must compile to 24 cells; found $($allCells.Count).") }
    $duplicateCellIds = @($allCells | Group-Object cellId | Where-Object Count -ne 1)
    $duplicateRunIds = @($allCells | Group-Object runId | Where-Object Count -ne 1)
    if ($duplicateCellIds.Count) { $errors.Add("Duplicate cell IDs: $(($duplicateCellIds.Name) -join ', ')") }
    if ($duplicateRunIds.Count) { $errors.Add("Duplicate run IDs: $(($duplicateRunIds.Name) -join ', ')") }
    if (@($experimentIds | Group-Object | Where-Object Count -ne 1).Count) { $errors.Add('Generation contains duplicate experiment IDs.') }
    for ($left = 0; $left -lt $writeRoots.Count; $left++) {
        for ($right = $left + 1; $right -lt $writeRoots.Count; $right++) {
            $a = $writeRoots[$left]
            $b = $writeRoots[$right]
            if ($a.kind -eq $b.kind -and (Test-GenerationPathOverlap $a.path $b.path)) {
                $errors.Add("Generation $($a.kind) roots overlap: $($a.taskId) and $($b.taskId)")
            }
        }
    }
    $waves = @(Get-GenerationProperty $Manifest 'waves' @())
    if ($waves.Count) {
        if ($waves.Count -ne 2 -or @($waves | Where-Object { @($_.taskIds).Count -ne 4 }).Count) {
            $errors.Add('Generation waves must contain exactly two waves of four tasks.')
        }
        $waveTaskIds = @($waves | ForEach-Object { @($_.taskIds) })
        if ($waveTaskIds.Count -ne 8 -or @($waveTaskIds | Sort-Object -Unique).Count -ne 8 -or
            (($waveTaskIds | Sort-Object) -join ',') -ne (($tasks.taskId | Sort-Object) -join ',')) {
            $errors.Add('Generation waves must schedule every task exactly once.')
        }
    }
    if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
    [pscustomobject]@{valid=$true;generationId=[string]$Manifest.generationId;generationBundleId=$bundleId;tasks=$tasks.Count;cells=$allCells.Count;baselinesReady=(-not $AllowPending)}
}

function Get-CellAttempts($Summary, $Cell) {
    $runs = @(Get-GenerationProperty $Summary 'runs' @())
    @($runs | Where-Object {
        ([string](Get-GenerationProperty $_ 'cellId' '') -eq [string]$Cell.cellId) -and
        ([string](Get-GenerationProperty $_ 'runId' '') -eq [string]$Cell.runId)
    } | Sort-Object @{Expression={ [int](Get-GenerationProperty $_ 'attempt' 1) }})
}

function Get-GenerationCandidateCost($Run) {
    $cost = Get-GenerationProperty $Run 'candidateCost' $null
    if ($null -eq $cost -or -not [bool](Get-GenerationProperty $cost 'included' $false)) { return $null }
    $usage = Get-GenerationProperty $cost 'usage' $null
    $totalTokens = Get-GenerationProperty $cost 'totalTokens' (Get-GenerationProperty $usage 'totalTokens' $null)
    $toolCalls = Get-GenerationProperty $cost 'toolCalls' (Get-GenerationProperty $usage 'toolCalls' 0)
    $credits = Get-GenerationProperty $cost 'credits' $null
    if (-not (Test-GenerationNonNegativeLong $totalTokens) -or
        -not (Test-GenerationNonNegativeLong $toolCalls) -or
        -not (Test-GenerationNonNegativeDouble $credits)) { return $null }
    $actors = Get-GenerationProperty $cost 'actors' $null
    if ($null -eq $usage -or $null -eq $actors) { return $null }
    $actorNames = @($actors.PSObject.Properties.Name | Sort-Object -Unique)
    if (($actorNames -join ',') -ne 'candidate,reviewer,validator') { return $null }
    [pscustomobject]@{totalTokens=[long]$totalTokens;toolCalls=[long]$toolCalls;credits=[double]$credits}
}

$manifestPath = [IO.Path]::GetFullPath($GenerationManifest)
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw "Missing generation manifest: $manifestPath" }
$manifest = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
$definition = Test-GenerationDefinition $manifest $manifestPath -AllowPending:$AllowPendingBaselines
if ($Action -eq 'Validate') { $definition; return }

$root = Split-Path -Parent $manifestPath
$selected = [Collections.Generic.List[object]]::new()
$blocked = [Collections.Generic.List[object]]::new()
$infrastructureInvalidAttempts = 0
foreach ($task in @($manifest.tasks)) {
    $resultPath = if ($TaskResultRoot) {
        Join-Path ([IO.Path]::GetFullPath($TaskResultRoot)) "$($task.taskId).json"
    }
    else { Resolve-GenerationPath $root ([string]$task.resultPath) }
    $summary = if (Test-Path -LiteralPath $resultPath -PathType Leaf) { Get-Content -Raw -LiteralPath $resultPath | ConvertFrom-Json } else { $null }
    $summaryProblem = $null
    if ($null -ne $summary) {
        if ([string](Get-GenerationProperty $summary 'scope' '') -ne 'task') { $summaryProblem = 'task-summary-scope-mismatch' }
        elseif ([string](Get-GenerationProperty $summary 'generationId' '') -ne [string]$manifest.generationId) { $summaryProblem = 'task-summary-generation-mismatch' }
        elseif ([string](Get-GenerationProperty $summary 'generationBundleId' $summary.generationId) -ne [string](Get-GenerationProperty $manifest 'generationBundleId' $manifest.generationId)) { $summaryProblem = 'task-summary-generation-bundle-mismatch' }
        elseif ([string](Get-GenerationProperty $summary 'taskId' '') -ne [string]$task.taskId) { $summaryProblem = 'task-summary-task-mismatch' }
    }
    foreach ($cell in @($task.cells)) {
        if ($null -eq $summary) {
            $blocked.Add([ordered]@{taskId=[string]$task.taskId;cellId=[string]$cell.cellId;runId=[string]$cell.runId;reason='task-summary-missing'})
            continue
        }
        if ($summaryProblem) {
            $blocked.Add([ordered]@{taskId=[string]$task.taskId;cellId=[string]$cell.cellId;runId=[string]$cell.runId;reason=$summaryProblem})
            continue
        }
        $attempts = @(Get-CellAttempts $summary $cell)
        $infrastructureInvalidAttempts += @($attempts | Where-Object { [string](Get-GenerationProperty $_ 'validity' '') -eq 'infrastructure_invalid' }).Count
        if (@($attempts | Where-Object { -not (Test-GenerationNonNegativeLong (Get-GenerationProperty $_ 'attempt' $null)) -or [long](Get-GenerationProperty $_ 'attempt' 0) -lt 1 }).Count -or
            @($attempts | Group-Object { [long](Get-GenerationProperty $_ 'attempt' 0) } | Where-Object Count -ne 1).Count) {
            $blocked.Add([ordered]@{taskId=[string]$task.taskId;cellId=[string]$cell.cellId;runId=[string]$cell.runId;reason='attempt-sequence-invalid';attempts=$attempts.Count})
            continue
        }
        $valid = @($attempts | Where-Object { [string](Get-GenerationProperty $_ 'validity' '') -eq 'valid_behavior' } | Select-Object -First 1)
        if ($valid.Count -eq 0) {
            $blocked.Add([ordered]@{taskId=[string]$task.taskId;cellId=[string]$cell.cellId;runId=[string]$cell.runId;reason='valid-behavior-attempt-missing';attempts=$attempts.Count})
            continue
        }
        $run = $valid[0]
        $judgeScores = @(Get-GenerationProperty $run 'judgeScores' @())
        $candidateCost = Get-GenerationCandidateCost $run
        if ($judgeScores.Count -ne [int]$manifest.roles.blindJudge.replicates -or
            @($judgeScores | Where-Object { -not (Test-GenerationNonNegativeDouble $_) }).Count -or
            $null -eq $candidateCost) {
            $blocked.Add([ordered]@{taskId=[string]$task.taskId;cellId=[string]$cell.cellId;runId=[string]$cell.runId;reason='valid-behavior-evidence-incomplete'})
            continue
        }
        $selected.Add([ordered]@{
            taskId=[string]$task.taskId;cellId=[string]$cell.cellId;runId=[string]$cell.runId
            attempt=[int](Get-GenerationProperty $run 'attempt' 1);validity='valid_behavior'
            behaviorOutcome=[string](Get-GenerationProperty $run 'behaviorOutcome' '')
            workflowCompleted=[bool](Get-GenerationProperty $run 'workflowCompleted' $false)
            focusedTestsPassed=[bool](Get-GenerationProperty $run 'focusedTestsPassed' $false)
            judgeScores=$judgeScores
            candidateCost=$candidateCost
        })
    }
}

$tokenTotal = [long]0
$toolTotal = [long]0
$creditTotal = [double]0
foreach ($cell in $selected) {
    $tokenTotal += [long](Get-GenerationProperty $cell.candidateCost 'totalTokens' 0)
    $toolTotal += [long](Get-GenerationProperty $cell.candidateCost 'toolCalls' 0)
    $creditTotal += [double](Get-GenerationProperty $cell.candidateCost 'credits' 0)
}
$result = [ordered]@{
    schemaVersion=1;scope='generation';generationId=[string]$manifest.generationId
    generationBundleId=[string](Get-GenerationProperty $manifest 'generationBundleId' $manifest.generationId)
    status=$(if ($selected.Count -eq [int]$manifest.expectedValidCells) { 'complete' } else { 'blocked' })
    expectedTasks=[int]$manifest.expectedTasks;expectedValidCells=[int]$manifest.expectedValidCells
    validCells=$selected.Count;blockedCells=$blocked.Count;infrastructureInvalidAttempts=$infrastructureInvalidAttempts
    workflowCompleted=@($selected | Where-Object workflowCompleted).Count
    focusedTestsPassed=@($selected | Where-Object focusedTestsPassed).Count
    candidateCost=[ordered]@{totalTokens=$tokenTotal;toolCalls=$toolTotal;credits=[math]::Round($creditTotal,6)}
    cells=@($selected);missing=@($blocked)
}
if (-not $OutputPath) { $OutputPath = Join-Path $root 'reports\generation-result.json' }
Write-GenerationJson ([IO.Path]::GetFullPath($OutputPath)) $result
[pscustomobject]$result
