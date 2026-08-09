[CmdletBinding()]
param(
    [ValidateSet('Preflight','RunTask','CompleteWave','Summarize')][string]$Action = 'Preflight',
    [string]$TaskId,
    [ValidateSet(0,1,2)][int]$Wave = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$conditionRoot = [IO.Path]::GetFullPath($PSScriptRoot)
$h0Root = [IO.Path]::GetFullPath((Join-Path $conditionRoot '..\..'))
$workspace = [IO.Path]::GetFullPath((Join-Path $conditionRoot '..\..\..\..'))
$manifestPath = Join-Path $conditionRoot 'generation.json'
$generationScript = Join-Path $h0Root 'generation.ps1'
$engineScript = Join-Path $workspace 'engine\invoke-experiment.ps1'
$receiptRoot = Join-Path $workspace '.scratch\matrixspec-h0-terra-high-20260809'

function Read-ConditionJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing JSON input: $Path" }
    Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function Get-ConditionProperty($Object, [string]$Name, $Default = $null) {
    if ($null -eq $Object) { return $Default }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    $property.Value
}

function Write-ConditionJson([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    $temporary = "$Path.tmp"
    [IO.File]::WriteAllText($temporary, (($Value | ConvertTo-Json -Depth 24) + "`n"), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Resolve-ConditionPath([string]$Base, [string]$Value) {
    if ([IO.Path]::IsPathRooted($Value)) { return [IO.Path]::GetFullPath($Value) }
    [IO.Path]::GetFullPath((Join-Path $Base $Value))
}

function Test-ConditionPathWithin([string]$Path, [string]$Parent) {
    $pathValue = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Path))
    $parentValue = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Parent))
    if ($pathValue -eq $parentValue) { return $true }
    $pathValue.StartsWith("$parentValue$([IO.Path]::DirectorySeparatorChar)", [StringComparison]::Ordinal)
}

function Test-ConditionPathOverlap([string]$First, [string]$Second) {
    (Test-ConditionPathWithin $First $Second) -or (Test-ConditionPathWithin $Second $First)
}

function Get-ConditionTask($Manifest, [string]$Id) {
    $matches = @($Manifest.tasks | Where-Object { [string]$_.taskId -eq $Id })
    if ($matches.Count -ne 1) { throw "Task controller must resolve exactly one task: $Id" }
    $matches[0]
}

function Get-ConditionTaskInfo($Manifest, $Task) {
    $experimentPath = Resolve-ConditionPath $conditionRoot ([string]$Task.experiment)
    $experiment = Read-ConditionJson $experimentPath
    $experimentDirectory = Split-Path -Parent $experimentPath
    $experimentWorkspace = Resolve-ConditionPath $experimentDirectory ([string]$experiment.workspaceRoot)
    $campaignRoot = Resolve-ConditionPath $experimentWorkspace ([string]$experiment.driverConfig.campaignRoot)
    $stateRoot = Resolve-ConditionPath $experimentWorkspace ([string]$experiment.stateRoot)
    $resultPath = Resolve-ConditionPath $conditionRoot ([string]$Task.resultPath)
    [pscustomobject]@{
        taskId=[string]$Task.taskId;experimentPath=$experimentPath;experiment=$experiment
        campaignRoot=$campaignRoot;stateRoot=$stateRoot;reportRoot=(Split-Path -Parent $resultPath);resultPath=$resultPath
    }
}

function Get-ConditionWave($Manifest, [int]$Number) {
    $matches = @($Manifest.waves | Where-Object { [int]$_.wave -eq $Number })
    if ($matches.Count -ne 1 -or @($matches[0].taskIds).Count -ne 4) { throw "Wave $Number must contain exactly four tasks." }
    $matches[0]
}

function Get-ConditionTaskWave($Manifest, [string]$Id) {
    $matches = @($Manifest.waves | Where-Object { $Id -in @($_.taskIds) })
    if ($matches.Count -ne 1) { throw "Task must belong to exactly one wave: $Id" }
    [int]$matches[0].wave
}

function Invoke-ConditionPreflight($Manifest) {
    if ([string]$Manifest.controllerScope -ne 'single-task') { throw 'Condition controllerScope must be single-task.' }
    $tracked = @(& git -C $workspace status --porcelain=v1 --untracked-files=no)
    if ($LASTEXITCODE -ne 0 -or $tracked.Count) { throw 'Tracked workspace must be clean before formal preflight.' }

    $definition = & $generationScript -Action Validate -GenerationManifest $manifestPath
    $oldManifestPath = Join-Path $h0Root 'generation.json'
    $oldManifest = Read-ConditionJson $oldManifestPath
    $newInfos = @($Manifest.tasks | ForEach-Object { Get-ConditionTaskInfo $Manifest $_ })
    $oldInfos = @($oldManifest.tasks | ForEach-Object {
        $oldTask = $_
        $oldExperimentPath = Resolve-ConditionPath $h0Root ([string]$oldTask.experiment)
        $oldExperiment = Read-ConditionJson $oldExperimentPath
        $oldDirectory = Split-Path -Parent $oldExperimentPath
        $oldWorkspace = Resolve-ConditionPath $oldDirectory ([string]$oldExperiment.workspaceRoot)
        [pscustomobject]@{
            taskId=[string]$oldTask.taskId
            campaignRoot=(Resolve-ConditionPath $oldWorkspace ([string]$oldExperiment.driverConfig.campaignRoot))
            stateRoot=(Resolve-ConditionPath $oldWorkspace ([string]$oldExperiment.stateRoot))
            reportRoot=(Split-Path -Parent (Resolve-ConditionPath $h0Root ([string]$oldTask.resultPath)))
        }
    })
    foreach ($info in $newInfos) {
        if (-not (Test-ConditionPathWithin $info.campaignRoot (Join-Path $workspace 'campaigns')) -or
            -not (Test-ConditionPathWithin $info.stateRoot (Join-Path $workspace 'state\framework')) -or
            -not (Test-ConditionPathWithin $info.reportRoot $info.campaignRoot)) {
            throw "$($info.taskId): write roots are outside the condition-owned workspace prefixes."
        }
        foreach ($old in $oldInfos) {
            foreach ($kind in @('campaignRoot','stateRoot','reportRoot')) {
                if (Test-ConditionPathOverlap ([string]$info.$kind) ([string]$old.$kind)) {
                    throw "$($info.taskId): $kind overlaps protected Luna evidence for $($old.taskId)."
                }
            }
        }
    }

    $checks = [Collections.Generic.List[object]]::new()
    foreach ($info in $newInfos) {
        $validation = & $engineScript -Experiment $info.experimentPath -Action Validate -PassThru
        $dryRun = & $engineScript -Experiment $info.experimentPath -Action All -DryRun -PassThru
        if (-not [bool]$validation.valid -or -not [bool]$dryRun.dryRun -or [int]$dryRun.runCount -ne 3 -or
            @($dryRun.actions).Count -ne 6 -or [int]$info.experiment.driverConfig.maxParallel -ne 3) {
            throw "$($info.taskId): Validate or All -DryRun did not prove one three-cell task controller."
        }
        $checks.Add([ordered]@{
            taskId=$info.taskId;experimentId=[string]$info.experiment.id;experimentPath=$info.experimentPath
            experimentSha256=(Get-FileHash -LiteralPath $info.experimentPath -Algorithm SHA256).Hash.ToLowerInvariant()
            runCount=[int]$dryRun.runCount;maxParallel=[int]$info.experiment.driverConfig.maxParallel
            campaignRoot=$info.campaignRoot;stateRoot=$info.stateRoot;reportRoot=$info.reportRoot
            contractSha256=[string]$validation.driverValidation.contractSha256
            workflowSha256=[string]$validation.driverValidation.workflowSha256
        })
    }
    $head = ([string](& git -C $workspace rev-parse HEAD)).Trim()
    $h0Commit = ([string](& git -C (Join-Path $workspace 'tools\matrixspec') rev-parse HEAD)).Trim()
    $h0Tree = ([string](& git -C (Join-Path $workspace 'tools\matrixspec') rev-parse 'HEAD^{tree}')).Trim()
    $oldAggregate = Join-Path $h0Root 'reports\generation-result.json'
    $receipt = [ordered]@{
        schemaVersion=1;status='ready';generationId=[string]$Manifest.generationId
        generationBundleId=[string]$Manifest.generationBundleId;workspaceHead=$head
        manifestSha256=(Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        h0=[ordered]@{commit=$h0Commit;tree=$h0Tree}
        waves=@($Manifest.waves);controllerScope='single-task';controllers=8
        logicalCells=24;logicalCellsPerWave=12;modelCalls=0
        zeroModelBoundary='Validate plus engine All -DryRun only; no lifecycle Run or Judge action executed.'
        checks=@($checks)
        protectedLunaAggregateSha256=if(Test-Path -LiteralPath $oldAggregate){(Get-FileHash -LiteralPath $oldAggregate -Algorithm SHA256).Hash.ToLowerInvariant()}else{$null}
        generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    $path = Join-Path $receiptRoot 'preflight.json'
    Write-ConditionJson $path $receipt
    [pscustomobject]$receipt
}

function Invoke-ConditionTask($Manifest, [string]$Id) {
    if ([string]::IsNullOrWhiteSpace($Id)) { throw 'RunTask requires -TaskId.' }
    $preflightPath = Join-Path $receiptRoot 'preflight.json'
    $preflight = Read-ConditionJson $preflightPath
    if ([string]$preflight.status -ne 'ready' -or [string]$preflight.manifestSha256 -ne (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()) {
        throw 'Formal preflight receipt is missing or stale.'
    }
    $task = Get-ConditionTask $Manifest $Id
    $info = Get-ConditionTaskInfo $Manifest $task
    $waveNumber = Get-ConditionTaskWave $Manifest $Id
    $receiptPath = Join-Path $receiptRoot "controllers\$Id.json"
    $started = [DateTime]::UtcNow
    Write-ConditionJson $receiptPath ([ordered]@{
        schemaVersion=1;status='running';generationBundleId=[string]$Manifest.generationBundleId
        taskId=$Id;wave=$waveNumber;experimentId=[string]$info.experiment.id;startedAtUtc=$started.ToString('o')
    })
    try {
        $null = & $engineScript -Experiment $info.experimentPath -Action All -PassThru
        $summary = Read-ConditionJson $info.resultPath
        if ([string]$summary.status -ne 'complete' -or [string]$summary.generationBundleId -ne [string]$Manifest.generationBundleId -or
            [int]$summary.validCells -ne 3 -or [int]$summary.judgeCompleteCells -ne 3) {
            throw 'Infrastructure attention: task summary is blocked or incomplete.'
        }
        $receipt = [ordered]@{
            schemaVersion=1;status='complete';generationBundleId=[string]$Manifest.generationBundleId
            taskId=$Id;wave=$waveNumber;experimentId=[string]$info.experiment.id
            validCells=[int]$summary.validCells;judgeOutputs=([int]$summary.judgeCompleteCells * [int]$summary.judgeReplicates)
            workflowCompleted=[int]$summary.workflowCompleted;focusedTestsPassed=[int]$summary.focusedTestsPassed
            candidateCost=$summary.candidateCost;summaryPath=$info.resultPath
            summarySha256=(Get-FileHash -LiteralPath $info.resultPath -Algorithm SHA256).Hash.ToLowerInvariant()
            startedAtUtc=$started.ToString('o');completedAtUtc=[DateTime]::UtcNow.ToString('o')
        }
        Write-ConditionJson $receiptPath $receipt
        [pscustomobject]$receipt
    }
    catch {
        Write-ConditionJson $receiptPath ([ordered]@{
            schemaVersion=1;status='attention';generationBundleId=[string]$Manifest.generationBundleId
            taskId=$Id;wave=$waveNumber;experimentId=[string]$info.experiment.id
            error=$_.Exception.Message;startedAtUtc=$started.ToString('o');stoppedAtUtc=[DateTime]::UtcNow.ToString('o')
        })
        throw
    }
}

function Complete-ConditionWave($Manifest, [int]$Number) {
    if ($Number -notin @(1,2)) { throw 'CompleteWave requires -Wave 1 or -Wave 2.' }
    $waveDefinition = Get-ConditionWave $Manifest $Number
    $controllers = @($waveDefinition.taskIds | ForEach-Object {
        $path = Join-Path $receiptRoot "controllers\$_.json"
        if (Test-Path -LiteralPath $path -PathType Leaf) { Read-ConditionJson $path }
        else { [pscustomobject]@{taskId=[string]$_;status='missing'} }
    })
    $status = if (@($controllers | Where-Object status -ne 'complete').Count) { 'attention' } else { 'complete' }
    $receipt = [ordered]@{
        schemaVersion=1;status=$status;generationBundleId=[string]$Manifest.generationBundleId
        wave=$Number;label=[string]$waveDefinition.label;tasks=@($waveDefinition.taskIds)
        validCells=(@($controllers | ForEach-Object { [int](Get-ConditionProperty $_ 'validCells' 0) }) | Measure-Object -Sum).Sum
        judgeOutputs=(@($controllers | ForEach-Object { [int](Get-ConditionProperty $_ 'judgeOutputs' 0) }) | Measure-Object -Sum).Sum
        controllers=$controllers;generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    $path = Join-Path $receiptRoot "waves\wave-$Number.json"
    Write-ConditionJson $path $receipt
    if ($status -ne 'complete') { throw "Wave $Number requires attention; receipt: $path" }
    [pscustomobject]$receipt
}

function Complete-ConditionGeneration($Manifest) {
    foreach ($number in @(1,2)) {
        $waveReceipt = Read-ConditionJson (Join-Path $receiptRoot "waves\wave-$number.json")
        if ([string]$waveReceipt.status -ne 'complete') { throw "Wave $number is not complete." }
    }
    $output = Join-Path $conditionRoot 'reports\generation-result.json'
    $result = & $generationScript -Action Summarize -GenerationManifest $manifestPath -OutputPath $output
    $judgeOutputs = @($result.cells | ForEach-Object { @($_.judgeScores).Count } | Measure-Object -Sum).Sum
    if ([string]$result.status -ne 'complete' -or [int]$result.validCells -ne 24 -or [int]$judgeOutputs -ne 48) {
        throw 'Generation aggregate did not reach 24 valid cells and 48 Judge outputs.'
    }
    Write-ConditionJson (Join-Path $receiptRoot 'generation-complete.json') ([ordered]@{
        schemaVersion=1;status='complete';generationBundleId=[string]$Manifest.generationBundleId
        validCells=[int]$result.validCells;judgeOutputs=[int]$judgeOutputs;candidateCost=$result.candidateCost
        resultPath=$output;resultSha256=(Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
        generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
    $result
}

$manifest = Read-ConditionJson $manifestPath
switch ($Action) {
    'Preflight' { Invoke-ConditionPreflight $manifest }
    'RunTask' { Invoke-ConditionTask $manifest $TaskId }
    'CompleteWave' { Complete-ConditionWave $manifest $Wave }
    'Summarize' { Complete-ConditionGeneration $manifest }
}
