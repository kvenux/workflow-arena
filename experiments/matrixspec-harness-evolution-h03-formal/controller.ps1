[CmdletBinding()]
param(
    [ValidateSet('Preflight','RunTask','CompleteWave','Summarize')][string]$Action = 'Preflight',
    [string]$TaskId,
    [ValidateSet(0,1,2)][int]$Wave = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$formalRoot = [IO.Path]::GetFullPath($PSScriptRoot)
$workspace = [IO.Path]::GetFullPath((Join-Path $formalRoot '..\..'))
$manifestPath = Join-Path $formalRoot 'generation.json'
$generationScript = Join-Path $workspace 'experiments\matrixspec-harness-evolution-h0\generation.ps1'
$engineScript = Join-Path $workspace 'engine\invoke-experiment.ps1'
$receiptRoot = Join-Path $workspace '.scratch\matrixspec-h03-formal-20260811-r1'

function Read-FormalJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing JSON input: $Path" }
    Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function Write-FormalJson([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    $temporary = "$Path.tmp"
    [IO.File]::WriteAllText($temporary, (($Value | ConvertTo-Json -Depth 32) + "`n"), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Get-FormalProperty($Object, [string]$Name, $Default = $null) {
    if ($null -eq $Object) { return $Default }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    $property.Value
}

function Resolve-FormalPath([string]$Base, [string]$Value) {
    if ([IO.Path]::IsPathRooted($Value)) { return [IO.Path]::GetFullPath($Value) }
    [IO.Path]::GetFullPath((Join-Path $Base $Value))
}

function Get-GitValue([string]$Repository, [string[]]$Arguments) {
    $value = @(& git -C $Repository @Arguments)
    if ($LASTEXITCODE -ne 0 -or $value.Count -ne 1) { throw "git command failed for ${Repository}: $($Arguments -join ' ')" }
    ([string]$value[0]).Trim()
}

function Assert-SealedRepository([string]$Path, [string]$ExpectedCommit, [string]$ExpectedTree, [switch]$SingleCommit) {
    if (-not (Test-Path -LiteralPath (Join-Path $Path '.git'))) { throw "Missing independent Git repository: $Path" }
    $commit = Get-GitValue $Path @('rev-parse','HEAD')
    $tree = Get-GitValue $Path @('rev-parse','HEAD^{tree}')
    if ($commit -ne $ExpectedCommit) { throw "Commit mismatch: $Path" }
    if ($ExpectedTree -and $tree -ne $ExpectedTree) { throw "Tree mismatch: $Path" }
    if (@(& git -C $Path status --porcelain=v1 --untracked-files=all).Count) { throw "Repository is dirty: $Path" }
    if (@(& git -C $Path remote).Count) { throw "Repository has a remote: $Path" }
    if ((Get-GitValue $Path @('rev-parse','--git-common-dir')) -ne '.git') { throw "Repository is not an independent copy: $Path" }
    if ($SingleCommit -and (Get-GitValue $Path @('rev-list','--count','HEAD')) -ne '1') { throw "Repository is not single-commit: $Path" }
    [ordered]@{path=$Path;commit=$commit;tree=$tree;singleCommit=[bool]$SingleCommit}
}

function Get-FormalTask($Manifest, [string]$Id) {
    $matches = @($Manifest.tasks | Where-Object { [string]$_.taskId -eq $Id })
    if ($matches.Count -ne 1) { throw "Task controller must resolve exactly one task: $Id" }
    $matches[0]
}

function Get-FormalTaskInfo($Manifest, $Task) {
    $experimentPath = Resolve-FormalPath $formalRoot ([string]$Task.experiment)
    $experiment = Read-FormalJson $experimentPath
    $experimentDirectory = Split-Path -Parent $experimentPath
    $experimentWorkspace = Resolve-FormalPath $experimentDirectory ([string]$experiment.workspaceRoot)
    $campaignRoot = Resolve-FormalPath $experimentWorkspace ([string]$experiment.driverConfig.campaignRoot)
    $stateRoot = Resolve-FormalPath $experimentWorkspace ([string]$experiment.stateRoot)
    $resultPath = Resolve-FormalPath $formalRoot ([string]$Task.resultPath)
    [pscustomobject]@{
        taskId=[string]$Task.taskId;experimentPath=$experimentPath;experiment=$experiment
        campaignRoot=$campaignRoot;stateRoot=$stateRoot;resultPath=$resultPath
    }
}

function Get-FormalWave($Manifest, [int]$Number) {
    $matches = @($Manifest.waves | Where-Object { [int]$_.wave -eq $Number })
    if ($matches.Count -ne 1 -or @($matches[0].taskIds).Count -ne 4) { throw "Wave $Number must contain exactly four tasks." }
    $matches[0]
}

function Get-FormalTaskWave($Manifest, [string]$Id) {
    $matches = @($Manifest.waves | Where-Object { $Id -in @($_.taskIds) })
    if ($matches.Count -ne 1) { throw "Task must belong to exactly one wave: $Id" }
    [int]$matches[0].wave
}

function Invoke-FormalPreflight($Manifest) {
    $preflightPath = Join-Path $receiptRoot 'preflight.json'
    if (Test-Path -LiteralPath $preflightPath) { throw "Formal preflight receipt already exists: $preflightPath" }
    $tracked = @(& git -C $workspace status --porcelain=v1 --untracked-files=no)
    if ($LASTEXITCODE -ne 0 -or $tracked.Count) { throw 'Tracked workspace must be clean before formal preflight.' }

    $definition = & $generationScript -Action Validate -GenerationManifest $manifestPath
    if (-not [bool]$definition.valid -or [int]$definition.tasks -ne 8 -or [int]$definition.cells -ne 24 -or -not [bool]$definition.baselinesReady) {
        throw 'H03 formal definition did not validate as 8 tasks and 24 ready cells.'
    }

    $aggregatePath = Join-Path $formalRoot 'reports\generation-result.json'
    if (Test-Path -LiteralPath $aggregatePath) { throw "Formal aggregate already exists: $aggregatePath" }

    $checks = [Collections.Generic.List[object]]::new()
    $inputs = [Collections.Generic.List[object]]::new()
    $infos = [Collections.Generic.List[object]]::new()
    foreach ($task in @($Manifest.tasks)) {
        $info = Get-FormalTaskInfo $Manifest $task
        $infos.Add($info)
        foreach ($path in @($info.campaignRoot,$info.stateRoot,$info.resultPath)) {
            if (Test-Path -LiteralPath $path) { throw "$($info.taskId): formal output already exists: $path" }
        }

        $validation = & $engineScript -Experiment $info.experimentPath -Action Validate -PassThru
        $dryRun = & $engineScript -Experiment $info.experimentPath -Action All -DryRun -PassThru
        if (-not [bool]$validation.valid -or -not [bool]$dryRun.dryRun -or [int]$dryRun.runCount -ne 3 -or
            @($dryRun.actions).Count -ne 6 -or [int]$info.experiment.driverConfig.maxParallel -ne 3) {
            throw "$($info.taskId): Validate or All-DryRun did not prove one three-cell task controller."
        }

        $experimentDirectory = Split-Path -Parent $info.experimentPath
        $taskPackPath = Resolve-FormalPath $experimentDirectory ([string]$info.experiment.taskPack)
        $taskPack = Read-FormalJson $taskPackPath
        $sourcePath = Resolve-FormalPath $workspace ([string]$taskPack.source.checkout)
        $baselinePath = Resolve-FormalPath $workspace ([string]$taskPack.baseline.checkout)
        $referencePath = Resolve-FormalPath $workspace ([string]$taskPack.assets.reference)
        $sourceReceipt = Assert-SealedRepository $sourcePath ([string]$taskPack.source.commit) ''
        $baselineReceipt = Assert-SealedRepository $baselinePath ([string]$taskPack.baseline.commit) $sourceReceipt.tree -SingleCommit
        $referenceReceipt = Assert-SealedRepository $referencePath ([string]$taskPack.reference.commit) ([string]$taskPack.reference.tree) -SingleCommit
        $inputs.Add([ordered]@{taskId=$info.taskId;kind='source';receipt=$sourceReceipt})
        $inputs.Add([ordered]@{taskId=$info.taskId;kind='baseline';receipt=$baselineReceipt})
        $inputs.Add([ordered]@{taskId=$info.taskId;kind='oracle';receipt=$referenceReceipt})
        $checks.Add([ordered]@{
            taskId=$info.taskId;experimentId=[string]$info.experiment.id
            experimentSha256=(Get-FileHash -LiteralPath $info.experimentPath -Algorithm SHA256).Hash.ToLowerInvariant()
            runCount=[int]$dryRun.runCount;maxParallel=[int]$info.experiment.driverConfig.maxParallel
            campaignRoot=$info.campaignRoot;stateRoot=$info.stateRoot
            contractSha256=[string]$validation.driverValidation.contractSha256
            workflowSha256=[string]$validation.driverValidation.workflowSha256
        })
    }
    if ($inputs.Count -ne 24) { throw 'Formal preflight must seal exactly 24 source, baseline, and oracle repositories.' }

    foreach ($info in $infos) {
        $null = & $engineScript -Experiment $info.experimentPath -Action Prepare -PassThru
    }
    $modelArtifacts = @($infos | ForEach-Object {
        $campaignRoot = $_.campaignRoot
        foreach ($path in @((Join-Path $campaignRoot 'state\codex-homes'), (Join-Path $campaignRoot 'evaluation'))) {
            if (Test-Path -LiteralPath $path) {
                Get-ChildItem -LiteralPath $path -File -Recurse -Filter '*.jsonl' -ErrorAction SilentlyContinue
            }
        }
        $runsRoot = Join-Path $campaignRoot 'runs'
        $worktreesRoot = (Join-Path $runsRoot 'worktrees') + [IO.Path]::DirectorySeparatorChar
        if (Test-Path -LiteralPath $runsRoot) {
            Get-ChildItem -LiteralPath $runsRoot -File -Recurse -Filter '*.jsonl' -ErrorAction SilentlyContinue |
                Where-Object { -not $_.FullName.StartsWith($worktreesRoot, [StringComparison]::Ordinal) }
        }
    })
    if ($modelArtifacts.Count) { throw 'Formal Prepare unexpectedly created model-call artifacts.' }

    $receipt = [ordered]@{
        schemaVersion=1;status='ready';generationId=[string]$Manifest.generationId
        generationBundleId=[string]$Manifest.generationBundleId
        workspace=[ordered]@{
            branch=(Get-GitValue $workspace @('branch','--show-current'))
            commit=(Get-GitValue $workspace @('rev-parse','HEAD'))
            tree=(Get-GitValue $workspace @('rev-parse','HEAD^{tree}'))
            trackedClean=$true
        }
        matrixSpec=[ordered]@{
            commit=(Get-GitValue (Join-Path $workspace 'tools\matrixspec') @('rev-parse','HEAD'))
            tree=(Get-GitValue (Join-Path $workspace 'tools\matrixspec') @('rev-parse','HEAD^{tree}'))
        }
        manifestSha256=(Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        waves=@($Manifest.waves);controllerScope='single-task';controllers=8
        logicalCells=24;logicalCellsPerWave=12;modelCalls=0;preparedCells=24
        automaticRetry=$false;inputs=@($inputs);checks=@($checks)
        generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    Write-FormalJson $preflightPath $receipt
    [pscustomobject]$receipt
}

function Invoke-FormalTask($Manifest, [string]$Id) {
    if ([string]::IsNullOrWhiteSpace($Id)) { throw 'RunTask requires -TaskId.' }
    $preflight = Read-FormalJson (Join-Path $receiptRoot 'preflight.json')
    if ([string]$preflight.status -ne 'ready' -or [string]$preflight.manifestSha256 -ne (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()) {
        throw 'Formal preflight receipt is missing or stale.'
    }
    $task = Get-FormalTask $Manifest $Id
    $info = Get-FormalTaskInfo $Manifest $task
    $waveNumber = Get-FormalTaskWave $Manifest $Id
    $receiptPath = Join-Path $receiptRoot "controllers\$Id.json"
    if (Test-Path -LiteralPath $receiptPath) { throw "Controller receipt already exists; automatic retry is forbidden: $receiptPath" }
    $started = [DateTime]::UtcNow
    Write-FormalJson $receiptPath ([ordered]@{
        schemaVersion=1;status='running';generationBundleId=[string]$Manifest.generationBundleId
        taskId=$Id;wave=$waveNumber;experimentId=[string]$info.experiment.id;startedAtUtc=$started.ToString('o')
    })
    try {
        $null = & $engineScript -Experiment $info.experimentPath -Action All -PassThru
        $summary = Read-FormalJson $info.resultPath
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
        Write-FormalJson $receiptPath $receipt
        [pscustomobject]$receipt
    }
    catch {
        Write-FormalJson $receiptPath ([ordered]@{
            schemaVersion=1;status='attention';generationBundleId=[string]$Manifest.generationBundleId
            taskId=$Id;wave=$waveNumber;experimentId=[string]$info.experiment.id
            error=$_.Exception.Message;startedAtUtc=$started.ToString('o');stoppedAtUtc=[DateTime]::UtcNow.ToString('o')
        })
        throw
    }
}

function Complete-FormalWave($Manifest, [int]$Number) {
    if ($Number -notin @(1,2)) { throw 'CompleteWave requires -Wave 1 or -Wave 2.' }
    $waveDefinition = Get-FormalWave $Manifest $Number
    $path = Join-Path $receiptRoot "waves\wave-$Number.json"
    if (Test-Path -LiteralPath $path) { throw "Wave receipt already exists; automatic retry is forbidden: $path" }
    $controllers = @($waveDefinition.taskIds | ForEach-Object {
        $controllerPath = Join-Path $receiptRoot "controllers\$_.json"
        if (Test-Path -LiteralPath $controllerPath -PathType Leaf) { Read-FormalJson $controllerPath }
        else { [pscustomobject]@{taskId=[string]$_;status='missing'} }
    })
    $status = if (@($controllers | Where-Object status -ne 'complete').Count) { 'attention' } else { 'complete' }
    $receipt = [ordered]@{
        schemaVersion=1;status=$status;generationBundleId=[string]$Manifest.generationBundleId
        wave=$Number;label=[string]$waveDefinition.label;tasks=@($waveDefinition.taskIds)
        validCells=(@($controllers | ForEach-Object { [int](Get-FormalProperty $_ 'validCells' 0) }) | Measure-Object -Sum).Sum
        judgeOutputs=(@($controllers | ForEach-Object { [int](Get-FormalProperty $_ 'judgeOutputs' 0) }) | Measure-Object -Sum).Sum
        controllers=$controllers;generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    Write-FormalJson $path $receipt
    if ($status -ne 'complete') { throw "Wave $Number requires attention; receipt: $path" }
    [pscustomobject]$receipt
}

function Complete-FormalGeneration($Manifest) {
    foreach ($number in @(1,2)) {
        $waveReceipt = Read-FormalJson (Join-Path $receiptRoot "waves\wave-$number.json")
        if ([string]$waveReceipt.status -ne 'complete') { throw "Wave $number is not complete." }
    }
    $completionPath = Join-Path $receiptRoot 'generation-complete.json'
    if (Test-Path -LiteralPath $completionPath) { throw "Generation completion receipt already exists: $completionPath" }
    $output = Join-Path $formalRoot 'reports\generation-result.json'
    if (Test-Path -LiteralPath $output) { throw "Generation result already exists: $output" }
    $result = & $generationScript -Action Summarize -GenerationManifest $manifestPath -OutputPath $output
    $judgeOutputs = @($result.cells | ForEach-Object { @($_.judgeScores).Count } | Measure-Object -Sum).Sum
    if ([string]$result.status -ne 'complete' -or [int]$result.validCells -ne 24 -or [int]$judgeOutputs -ne 48) {
        throw 'Generation aggregate did not reach 24 valid cells and 48 Judge outputs.'
    }
    Write-FormalJson $completionPath ([ordered]@{
        schemaVersion=1;status='complete';generationBundleId=[string]$Manifest.generationBundleId
        validCells=[int]$result.validCells;judgeOutputs=[int]$judgeOutputs;candidateCost=$result.candidateCost
        resultPath=$output;resultSha256=(Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
        generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
    $result
}

$manifest = Read-FormalJson $manifestPath
switch ($Action) {
    'Preflight' { Invoke-FormalPreflight $manifest }
    'RunTask' { Invoke-FormalTask $manifest $TaskId }
    'CompleteWave' { Complete-FormalWave $manifest $Wave }
    'Summarize' { Complete-FormalGeneration $manifest }
}
