[CmdletBinding()]
param(
    [string]$ExperimentPath = (Join-Path $PSScriptRoot '..\..\..\..\experiments\pytest-plugin-entry-points-matrix\experiment.json'),
    [switch]$CoreOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$workspace = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..\..')).Path
. (Join-Path $workspace 'engine\lib.ps1')

function Invoke-GitValue([string]$Repository, [string[]]$Arguments) {
    $output = @(& git -C $Repository @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "git failed in '$Repository': $($output -join [Environment]::NewLine)" }
    ([string]($output | Out-String)).Trim()
}

function Assert-CleanRepository([string]$Repository) {
    if (@(& git -C $Repository status --porcelain 2>$null).Count) { throw "Repository is dirty: $Repository" }
}

function Invoke-FocusedCommands($Task, [string]$Repository, [string]$LogPath) {
    $previousTmp = $env:TMPDIR
    try {
        Remove-Item -LiteralPath 'env:TMPDIR' -ErrorAction SilentlyContinue
        Push-Location -LiteralPath $Repository
        try {
            $lines = [Collections.Generic.List[string]]::new()
            foreach ($command in @($Task.validation.focusedTests)) {
                $lines.Add("COMMAND: $command")
                $output = @(& pwsh -NoLogo -NoProfile -NonInteractive -Command ([string]$command) 2>&1)
                $exitCode = $LASTEXITCODE
                foreach ($line in $output) { $lines.Add([string]$line) }
                $lines.Add("EXIT_CODE: $exitCode")
                if ($exitCode -ne 0) { throw "Focused command failed in '$Repository': $command" }
            }
            [IO.File]::WriteAllLines($LogPath, $lines, [Text.UTF8Encoding]::new($false))
        }
        finally { Pop-Location }
    }
    finally {
        if ($null -eq $previousTmp) { Remove-Item -LiteralPath 'env:TMPDIR' -ErrorAction SilentlyContinue }
        else { $env:TMPDIR = $previousTmp }
    }
}

function Assert-FocusedCommandsReject($Task, [string]$Repository, [string]$LogPath) {
    $previousTmp = $env:TMPDIR
    try {
        Remove-Item -LiteralPath 'env:TMPDIR' -ErrorAction SilentlyContinue
        Push-Location -LiteralPath $Repository
        try {
            $lines = [Collections.Generic.List[string]]::new()
            $rejected = $false
            foreach ($command in @($Task.validation.focusedTests)) {
                $lines.Add("COMMAND: $command")
                $output = @(& pwsh -NoLogo -NoProfile -NonInteractive -Command ([string]$command) 2>&1)
                $exitCode = $LASTEXITCODE
                foreach ($line in $output) { $lines.Add([string]$line) }
                $lines.Add("EXIT_CODE: $exitCode")
                if ($exitCode -ne 0) { $rejected = $true }
            }
            [IO.File]::WriteAllLines($LogPath, $lines, [Text.UTF8Encoding]::new($false))
            if (-not $rejected) { throw "Focused commands unexpectedly accepted baseline control: $Repository" }
        }
        finally { Pop-Location }
    }
    finally {
        if ($null -eq $previousTmp) { Remove-Item -LiteralPath 'env:TMPDIR' -ErrorAction SilentlyContinue }
        else { $env:TMPDIR = $previousTmp }
    }
}

$experimentPath = (Resolve-Path -LiteralPath $ExperimentPath).Path
$context = Get-ExperimentContext $experimentPath
$validation = Test-Experiment $context
$plan = New-RunPlan $context
$task = $context.task

$legacyDriver = Resolve-PathFrom $context.experimentDirectory ([string]$context.experiment.driver)
$expectedLegacyDriver = Join-Path $workspace 'packs\tasks\pytest-plugin-entry-points\hooks\matrix-driver.ps1'
if ([string]$context.experiment.id -ne 'pytest-plugin-entry-points-matrix-v1') { throw 'D3 task-local exercise must use the legacy matrix-v1 manifest.' }
if ([IO.Path]::GetFullPath($legacyDriver) -ne [IO.Path]::GetFullPath($expectedLegacyDriver)) { throw 'D3 legacy exercise is not wired to the task-local matrix driver.' }

$latestExperimentPath = Join-Path $workspace 'experiments\matrixspec-dense-spec-pytest-plugin-retry-v5\experiment.json'
$latestContext = Get-ExperimentContext $latestExperimentPath
$latestValidation = Test-Experiment $latestContext
$latestPlan = New-RunPlan $latestContext
$expectedLatestTask = Join-Path $workspace 'packs\tasks\pytest-plugin-entry-points\task-dense-spec-v1.json'
$latestDriver = Resolve-PathFrom $latestContext.experimentDirectory ([string]$latestContext.experiment.driver)
$expectedLatestDriver = Join-Path $workspace 'engine\drivers\matrixspec-profiled\driver.ps1'
if ([string]$latestContext.experiment.id -ne 'pytest-plugin-entry-points-matrixspec-dense-spec-v5') { throw 'Unexpected latest D3 v5 experiment id.' }
if ([string]$latestContext.experiment.taskPack -ne '../../packs/tasks/pytest-plugin-entry-points/task-dense-spec-v1.json') { throw 'Latest D3 v5 taskPack wiring changed.' }
if ([IO.Path]::GetFullPath($latestContext.taskPath) -ne [IO.Path]::GetFullPath($expectedLatestTask)) { throw 'Latest D3 v5 does not resolve to the dense task pack.' }
if ([string]$latestContext.experiment.driver -ne '../../engine/drivers/matrixspec-profiled/driver.ps1') { throw 'Latest D3 v5 driver wiring changed.' }
if ([IO.Path]::GetFullPath($latestDriver) -ne [IO.Path]::GetFullPath($expectedLatestDriver)) { throw 'Latest D3 v5 does not resolve to the shared MatrixSpec-profiled driver.' }
if ([int]$latestValidation.arms -ne 2 -or [int]$latestValidation.runs -ne 6 -or [int]$latestContext.experiment.replicates -ne 3) { throw 'Latest D3 v5 must compile L0/L1 x three repetitions to six runs.' }
$expectedLatestRows = @(
    'ppv5-l0-r1|L0|1|matrixspec-light-no-baseline-spec-only|matrixSpec|light-no-baseline-spec-only|none|none',
    'ppv5-l0-r2|L0|2|matrixspec-light-no-baseline-spec-only|matrixSpec|light-no-baseline-spec-only|none|none',
    'ppv5-l0-r3|L0|3|matrixspec-light-no-baseline-spec-only|matrixSpec|light-no-baseline-spec-only|none|none',
    'ppv5-l1-r1|L1|1|matrixspec-light-dense-spec-baseline|matrixSpec|light-spec-baseline|spec-only|task-asset',
    'ppv5-l1-r2|L1|2|matrixspec-light-dense-spec-baseline|matrixSpec|light-spec-baseline|spec-only|task-asset',
    'ppv5-l1-r3|L1|3|matrixspec-light-dense-spec-baseline|matrixSpec|light-spec-baseline|spec-only|task-asset'
)
$actualLatestRows = @($latestPlan.rows | Sort-Object runId | ForEach-Object {
    if (-not [string]$_.trajectory -or [string]$_.stage -ne 'final' -or -not [bool]$_.factors.matrixSpec -or [string]$_.factors.profile -ne 'light' -or [string]$_.factors.documentMode -ne 'spec-only') {
        throw "Latest D3 v5 plan row is incomplete: $($_.runId)"
    }
    "$($_.runId)|$($_.arm)|$($_.replicate)|$($_.prompt)|$($_.capability)|$($_.treatment)|$($_.factors.baselineMode)|$($_.factors.specBaselineSource)"
})
if (($actualLatestRows -join "`n") -cne ($expectedLatestRows -join "`n")) { throw 'Latest D3 v5 compiled plan differs from the expected complete six-run plan.' }

$latestDriverText = Get-Content -Raw -LiteralPath $latestDriver
$latestHarnessPath = Join-Path (Split-Path -Parent $latestDriver) 'harness.ps1'
$latestHarnessText = Get-Content -Raw -LiteralPath $latestHarnessPath
$latestV5SharedPackageOnlyReady = $latestDriverText -match '(?i)PackageOnly' -and $latestHarnessText -match '(?i)PackageOnly'
$sharedRuntimePreparationReady = $latestHarnessText -match '(?i)runtimeVersion'
if ($latestV5SharedPackageOnlyReady) { throw 'Latest D3 v5 shared PackageOnly readiness changed; requalify the boundary.' }
if ($sharedRuntimePreparationReady) { throw 'Latest D3 v5 shared runtime preparation readiness changed; requalify the boundary.' }

if ([int]$context.experiment.replicates -ne 3) { throw 'D3 must retain three repetitions per arm.' }
foreach ($group in @($plan.rows | Group-Object arm)) {
    if ($group.Count -ne 3 -or (@($group.Group.replicate | Sort-Object) -join ',') -ne '1,2,3') {
        throw "Arm '$($group.Name)' does not compile to repetitions 1,2,3."
    }
}

$source = Join-Path $workspace ([string]$task.source.checkout)
$baseline = Join-Path $workspace ([string]$task.baseline.checkout)
$reference = Join-Path $workspace ([string]$task.assets.reference)
$sourceHead = Invoke-GitValue $source @('rev-parse','HEAD')
$baselineHead = Invoke-GitValue $baseline @('rev-parse','HEAD')
$referenceHead = Invoke-GitValue $reference @('rev-parse','HEAD')
if ($sourceHead -ne [string]$task.source.commit) { throw 'Pinned D3 source commit mismatch.' }
if ($baselineHead -ne [string]$task.baseline.commit) { throw 'Sealed D3 baseline commit mismatch.' }
if ($referenceHead -ne [string]$task.reference.commit) { throw 'Pinned D3 reference commit mismatch.' }
if ((Invoke-GitValue $source @('rev-parse','HEAD^{tree}')) -ne (Invoke-GitValue $baseline @('rev-parse','HEAD^{tree}'))) { throw 'D3 source and baseline trees differ.' }
if ((Invoke-GitValue $reference @('rev-parse','HEAD^{tree}')) -ne [string]$task.reference.tree) { throw 'D3 reference tree mismatch.' }
if ([int](Invoke-GitValue $baseline @('rev-list','--count','HEAD')) -ne 1) { throw 'D3 baseline exposes Git history.' }
if (@(& git -C $baseline remote).Count) { throw 'D3 baseline has a Git remote.' }
if ([int](Invoke-GitValue $reference @('rev-list','--count','HEAD')) -ne 1) { throw 'D3 reference exposes post-task Git history.' }
if (@(& git -C $reference remote).Count) { throw 'D3 reference has a Git remote.' }
Assert-CleanRepository $source
Assert-CleanRepository $baseline
Assert-CleanRepository $reference
$runtimeVersionPath = Join-Path $workspace ([string]$task.assets.runtimeVersion)
$referenceRuntimeVersionPath = Join-Path $workspace ([string]$task.assets.referenceRuntimeVersion)
$runtimeVersionText = Get-Content -Raw -LiteralPath $runtimeVersionPath
$referenceRuntimeVersionText = Get-Content -Raw -LiteralPath $referenceRuntimeVersionPath
if ($runtimeVersionText -notmatch "(?m)^__commit_id__ = commit_id = 'g$([regex]::Escape($sourceHead.Substring(0, 9)))'$" ) { throw 'D3 runtime version artifact is not bound to the source commit.' }
if ($referenceRuntimeVersionText -notmatch "(?m)^__commit_id__ = commit_id = 'g$([regex]::Escape($referenceHead.Substring(0, 9)))'$" ) { throw 'D3 reference runtime version artifact is not bound to the reference commit.' }

$runtimeRoot = Join-Path $workspace ([string]$task.runtime.python.target)
$runtimePython = Get-ArenaVenvPython $runtimeRoot
if (-not (Test-Path -LiteralPath $runtimePython -PathType Leaf)) { throw 'Missing D3 Python runtime.' }
$pythonVersion = (& $runtimePython -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")' | Out-String).Trim()
if ($pythonVersion -ne [string]$task.runtime.python.version) { throw "D3 Python runtime version mismatch: $pythonVersion" }
$lockPath = Join-Path $workspace ([string]$task.runtime.python.requirements)
$locked = @((Get-Content -LiteralPath $lockPath) | Where-Object { $_.Trim() } | Sort-Object)
$installed = @(& uv -q pip freeze --python $runtimePython | Sort-Object)
if (($locked -join "`n") -ne ($installed -join "`n")) { throw 'D3 Python runtime does not exactly match runtime-lock.txt.' }

foreach ($relative in @($task.validation.judgeContextPaths)) {
    if (-not (Test-Path -LiteralPath (Join-Path $baseline ([string]$relative)) -PathType Leaf)) {
        throw "D3 Judge context must remain a list of existing leaf files: $relative"
    }
}

$prepareText = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'matrix\prepare.ps1')
if ($prepareText -match '(?i)https?://|\bgit\s+fetch\b|\bnpm\b|\buv\s+pip\b|\bcargo\s+fetch\b|\bgo\s+mod\s+download\b') {
    throw 'D3 Prepare contains an acquisition path; preparation must remain local-only.'
}

$scratchRoot = Join-Path (Join-Path $workspace '.scratch') "pytest-plugin-entry-points-qualification-$([guid]::NewGuid().ToString('N'))"
[IO.Directory]::CreateDirectory($scratchRoot) | Out-Null
try {
$corePlan = [pscustomobject][ordered]@{
    schemaVersion = 1
    experimentId = [string]$plan.experimentId
    taskPack = [string]$plan.taskPack
    model = $plan.model
    reasoningEffort = $plan.reasoningEffort
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    rows = @($plan.rows | Where-Object { [string]$_.arm -eq 'B' -and [int]$_.replicate -eq 1 })
}
$planPath = Join-Path $scratchRoot 'state\plan.json'
Write-Json $planPath $corePlan
& (Join-Path $PSScriptRoot 'matrix\prepare.ps1') -Root $scratchRoot -ExperimentPath $experimentPath -PlanPath $planPath | Out-Null
$prepared = Join-Path $scratchRoot 'runs\worktrees\b-r1'
Assert-CleanRepository $prepared
& git -C $prepared cat-file -e "$referenceHead^{commit}" 2>$null
if ($LASTEXITCODE -eq 0) { throw 'D3 candidate repository exposes the reference commit.' }
Invoke-FocusedCommands $task $prepared (Join-Path $scratchRoot 'baseline-tests.log')

$baselineControl = Join-Path $scratchRoot 'baseline-control'
& git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $baselineControl
if ($LASTEXITCODE -ne 0) { throw 'Could not clone the sealed D3 baseline control.' }
& git -C $baselineControl remote remove origin
if ($LASTEXITCODE -ne 0) { throw 'Could not remove the D3 baseline-control clone remote.' }
if ((Invoke-GitValue $baselineControl @('rev-parse','HEAD')) -ne $baselineHead) { throw 'D3 baseline-control commit mismatch.' }
if ([int](Invoke-GitValue $baselineControl @('rev-list','--count','HEAD')) -ne 1) { throw 'D3 baseline-control exposes Git history.' }
if (@(& git -C $baselineControl remote).Count) { throw 'D3 baseline-control has a Git remote.' }
$controlExclude = Invoke-GitValue $baselineControl @('rev-parse','--path-format=absolute','--git-path','info/exclude')
[IO.File]::AppendAllText($controlExclude, "/.venv`n", [Text.UTF8Encoding]::new($false))
New-ArenaDirectoryLink -Path (Join-Path $baselineControl '.venv') -Target $runtimeRoot | Out-Null
Copy-Item -LiteralPath $runtimeVersionPath -Destination (Join-Path $baselineControl 'src\_pytest\_version.py')
Assert-CleanRepository $baselineControl
$controlTestPaths = @('testing/test_config.py','testing/test_pluginmanager.py')
foreach ($relative in $controlTestPaths) {
    Copy-Item -LiteralPath (Join-Path $reference $relative) -Destination (Join-Path $baselineControl $relative) -Force
}
$controlDiffNames = @(& git -C $baselineControl diff --name-only | Sort-Object)
if ($LASTEXITCODE -ne 0 -or ($controlDiffNames -join "`n") -cne (($controlTestPaths | Sort-Object) -join "`n")) {
    throw 'D3 baseline-control must overlay only the two pinned reference test files.'
}
Assert-FocusedCommandsReject $task $baselineControl (Join-Path $scratchRoot 'baseline-control-tests.log')

$referenceClone = Join-Path $scratchRoot 'reference'
& git -c core.autocrlf=false clone --no-hardlinks --quiet $reference $referenceClone
if ($LASTEXITCODE -ne 0) { throw 'Could not clone the local D3 reference.' }
& git -C $referenceClone remote remove origin
$exclude = Invoke-GitValue $referenceClone @('rev-parse','--path-format=absolute','--git-path','info/exclude')
[IO.File]::AppendAllText($exclude, "/.venv`n", [Text.UTF8Encoding]::new($false))
New-ArenaDirectoryLink -Path (Join-Path $referenceClone '.venv') -Target $runtimeRoot | Out-Null
Copy-Item -LiteralPath $referenceRuntimeVersionPath -Destination (Join-Path $referenceClone 'src\_pytest\_version.py')
Assert-CleanRepository $referenceClone
Invoke-FocusedCommands $task $referenceClone (Join-Path $scratchRoot 'reference-tests.log')

$runRoot = Join-Path $scratchRoot 'runs\b-r1'
[IO.Directory]::CreateDirectory($runRoot) | Out-Null
Write-Json (Join-Path $runRoot 'manifest.json') ([ordered]@{schemaVersion=1;runId='b-r1';files=@()})
[IO.File]::WriteAllText((Join-Path $runRoot 'product-code.diff'), '', [Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText((Join-Path $runRoot 'tests.log'), "qualification fixture only`n", [Text.UTF8Encoding]::new($false))
& (Join-Path $PSScriptRoot 'matrix\freeze.ps1') -Root $scratchRoot -ExperimentPath $experimentPath -PlanPath $planPath | Out-Null
& (Join-Path $PSScriptRoot 'matrix\judge.ps1') -Root $scratchRoot -ExperimentPath $experimentPath -PlanPath $planPath -PackageOnly | Out-Null
$blindMap = Get-Content -Raw -LiteralPath (Join-Path $scratchRoot 'state\blind-map.json') | ConvertFrom-Json
$firstPackage = Join-Path $scratchRoot "evaluation\candidates\$([string]$blindMap.candidates[0].candidate)"
$stalePath = Join-Path $firstPackage 'stale-input.txt'
[IO.File]::WriteAllText($stalePath, 'must be removed', [Text.UTF8Encoding]::new($false))
& (Join-Path $PSScriptRoot 'matrix\judge.ps1') -Root $scratchRoot -ExperimentPath $experimentPath -PlanPath $planPath -PackageOnly | Out-Null
if (Test-Path -LiteralPath $stalePath) { throw 'D3 Judge package rebuild retained a stale input.' }
$packageManifest = Get-Content -Raw -LiteralPath (Join-Path $firstPackage 'manifest.json') | ConvertFrom-Json
$declaredPackageFiles = @($packageManifest.files | ForEach-Object { [string]$_.name } | Sort-Object)
$actualPackageFiles = @(Get-ChildItem -LiteralPath $firstPackage -File -Recurse | Where-Object Name -ne 'manifest.json' | ForEach-Object {
    $_.FullName.Substring($firstPackage.Length).TrimStart('\','/').Replace('\','/')
} | Sort-Object)
if (($declaredPackageFiles -join "`n") -cne ($actualPackageFiles -join "`n")) { throw 'D3 Judge package leaf set differs from its manifest.' }

$capabilityFailures = [Collections.Generic.List[string]]::new()
if (-not $CoreOnly) {
    foreach ($arm in @($context.experiment.arms)) {
        try {
            & (Join-Path $workspace 'engine\install-capability.ps1') -Experiment $experimentPath -Arm ([string]$arm.id) -Worktree $prepared -ValidateOnly | Out-Null
        }
        catch { $capabilityFailures.Add("$($arm.id): $($_.Exception.Message)") }
    }
    if ($capabilityFailures.Count) { throw "D3 capability runtime preflight failed:`n$($capabilityFailures -join [Environment]::NewLine)" }
}

$qualificationResult = [pscustomobject][ordered]@{
    valid = $true
    legacyTaskLocalExperiment = [string]$validation.experiment
    legacyTaskLocalRuns = @($plan.rows).Count
    legacyTaskLocalRepetitions = [int]$context.experiment.replicates
    latestV5Experiment = [string]$latestValidation.experiment
    latestV5Runs = @($latestPlan.rows).Count
    latestV5Repetitions = [int]$latestContext.experiment.replicates
    baselineCommit = $baselineHead
    referenceCommit = $referenceHead
    python = $pythonVersion
    baselineControlRejected = $true
    candidateIsolation = 'single commit and no remotes verified; sibling and Ground Truth hiding remain declarative'
    legacyTaskLocalPackageOnly = $true
    latestV5SharedPackageOnlyReady = $latestV5SharedPackageOnlyReady
    sharedRuntimePreparationReady = $sharedRuntimePreparationReady
    capabilityRuntime = $(if ($CoreOnly) { 'skipped' } else { 'validated' })
}
}
finally {
    if (Test-Path -LiteralPath $scratchRoot) { Remove-Item -LiteralPath $scratchRoot -Recurse -Force }
}
$qualificationResult
