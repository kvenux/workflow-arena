[CmdletBinding()]
param(
    [string]$Experiment = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path 'experiments\matrixspec-dense-spec-cli-retry-v4\experiment.json')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path
. (Join-Path $workspace 'engine\drivers\matrixspec-profiled\harness.ps1')

function Assert-Equal($Actual, $Expected, [string]$Message) {
    if ([string]$Actual -ne [string]$Expected) {
        throw "$Message Expected '$Expected', got '$Actual'."
    }
}

function Invoke-QualificationGit([string]$Repository, [string[]]$Arguments) {
    $output = @(& git -C $Repository @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "git failed in '$Repository': git $($Arguments -join ' ')`n$($output -join [Environment]::NewLine)"
    }
    $output
}

function Get-QualificationGitValue([string]$Repository, [string[]]$Arguments) {
    ([string](Invoke-QualificationGit $Repository $Arguments | Out-String)).Trim()
}

function Assert-CleanCheckout(
    [string]$Repository,
    [string]$Commit,
    [string]$Tree,
    [bool]$RequireSingleCommit,
    [bool]$RequireNoRemotes
) {
    if (-not (Test-Path -LiteralPath (Join-Path $Repository '.git'))) {
        throw "Missing Git checkout: $Repository"
    }
    Assert-Equal (Get-QualificationGitValue $Repository @('rev-parse', 'HEAD')) $Commit "Checkout HEAD mismatch at $Repository."
    if ($Tree) {
        Assert-Equal (Get-QualificationGitValue $Repository @('rev-parse', 'HEAD^{tree}')) $Tree "Checkout tree mismatch at $Repository."
    }
    if (@(Invoke-QualificationGit $Repository @('status', '--porcelain')).Count) {
        throw "Checkout is dirty: $Repository"
    }
    if ($RequireSingleCommit) {
        Assert-Equal (Get-QualificationGitValue $Repository @('rev-list', '--count', 'HEAD')) '1' "Checkout exposes Git history at $Repository."
    }
    if ($RequireNoRemotes -and @(Invoke-QualificationGit $Repository @('remote')).Count) {
        throw "Checkout has a Git remote: $Repository"
    }
}

function Get-ContentMap([string]$Root) {
    $map = [ordered]@{}
    foreach ($file in Get-ChildItem -LiteralPath $Root -File -Force -Recurse) {
        $relative = [IO.Path]::GetRelativePath($Root, $file.FullName).Replace('\', '/')
        if ($relative -eq '.git' -or $relative.StartsWith('.git/')) { continue }
        $map[$relative] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $map
}

function Get-ChangedPaths([string]$Left, [string]$Right) {
    $leftMap = Get-ContentMap $Left
    $rightMap = Get-ContentMap $Right
    $paths = @($leftMap.Keys + $rightMap.Keys | Sort-Object -Unique)
    @($paths | Where-Object {
        -not $leftMap.Contains($_) -or
        -not $rightMap.Contains($_) -or
        [string]$leftMap[$_] -ne [string]$rightMap[$_]
    })
}

function Invoke-OfflineFocusedTestsRaw($Context, [string]$Worktree, [string]$Evidence) {
    [IO.Directory]::CreateDirectory($Evidence) | Out-Null
    $previous = @{ GOTOOLCHAIN=$env:GOTOOLCHAIN; GOSUMDB=$env:GOSUMDB }
    try {
        $env:GOTOOLCHAIN = 'local'
        $env:GOSUMDB = 'off'
        $paths = [pscustomobject]@{ worktree=$Worktree; evidence=$Evidence }
        $results = @(Invoke-MatrixFocusedTests $Context $paths)
    }
    finally {
        foreach ($name in $previous.Keys) {
            if ($null -eq $previous[$name]) { Remove-Item -LiteralPath "env:$name" -ErrorAction SilentlyContinue }
            else { Set-Item -LiteralPath "env:$name" -Value $previous[$name] }
        }
    }
    if (-not $results.Count) { throw "No focused tests ran in $Worktree" }
    $results
}

function Invoke-OfflineFocusedTests($Context, [string]$Worktree, [string]$Evidence) {
    $results = @(Invoke-OfflineFocusedTestsRaw $Context $Worktree $Evidence)
    $failed = @($results | Where-Object { $_.timedOut -or $_.exitCode -ne 0 })
    if ($failed.Count) {
        throw "Offline focused tests failed in $Worktree`: $(($failed | ForEach-Object { "$($_.command)=$($_.exitCode)" }) -join ', ')"
    }
    $results
}

$experimentPath = (Resolve-Path -LiteralPath $Experiment).Path
$experimentDirectory = Split-Path -Parent $experimentPath
$experimentManifest = Read-MatrixJson $experimentPath
$taskPath = Resolve-MatrixPath $experimentDirectory ([string]$experimentManifest.taskPack)
$task = Read-MatrixJson $taskPath
$expectedTaskPath = Join-Path $workspace 'packs\tasks\cli-item-list-fields\task-dense-spec-v1.json'
Assert-Equal ([IO.Path]::GetFullPath($taskPath)) ([IO.Path]::GetFullPath($expectedTaskPath)) 'The qualification experiment does not use the D1 dense-spec task pack.'
Assert-Equal ([string]$experimentManifest.id) 'cli-item-list-fields-matrixspec-dense-spec-v4' 'Unexpected D1 qualification experiment.'
Assert-Equal ([int]$experimentManifest.replicates) 3 'D1 must use three repetitions per arm.'

$plan = & (Join-Path $workspace 'engine\invoke-experiment.ps1') -Experiment $experimentPath -Action Plan -PassThru
$rows = @($plan.rows)
if ($rows.Count -ne 6 -or @($rows | Group-Object arm | Where-Object Count -ne 3).Count) {
    throw 'D1 v4 must expand to two arms with three repetitions each.'
}
if (@($rows.runId | Sort-Object -Unique).Count -ne 6) { throw 'D1 v4 run IDs are not unique.' }

$sourceCommit = 'ae66a1c02e08366858f3070664f493afbe0cdf18'
$sourceTree = '95735bbafb33f83b76c2e3fa3f5c99c2245621be'
$referenceCommit = 'efe3f165dd297c85fff11473dbf586f2d39fbf86'
$referenceTree = 'b4539ca014121861158af022e743c494436f1b1f'
Assert-Equal ([string]$task.repository) 'cli/cli' 'D1 repository pin changed.'
Assert-Equal ([string]$task.source.commit) $sourceCommit 'D1 source pin changed.'
Assert-Equal ([string]$task.baseline.commit) $sourceCommit 'D1 baseline pin changed.'
Assert-Equal ([string]$task.baseline.sourceCommit) $sourceCommit 'D1 baseline source pin changed.'
Assert-Equal ([string]$task.reference.commit) $referenceCommit 'D1 reference pin changed.'
Assert-Equal ([string]$task.reference.tree) $referenceTree 'D1 reference tree pin changed.'

$source = Resolve-MatrixPath $workspace ([string]$task.source.checkout)
$baseline = Resolve-MatrixPath $workspace ([string]$task.baseline.checkout)
$reference = Resolve-MatrixPath $workspace ([string]$task.assets.reference)
Assert-CleanCheckout $source $sourceCommit $sourceTree $true $false
Assert-CleanCheckout $baseline $sourceCommit $sourceTree $true $true
Assert-CleanCheckout $reference $referenceCommit $referenceTree $true $true

foreach ($name in @('requireSingleCommit','requireNoRemotes','hideSiblingRuns','hideGroundTruthFromCandidate')) {
    if (-not [bool]$task.isolation.$name) { throw "D1 isolation intent is missing: $name" }
}
if ([bool]$task.isolation.networkDuringRun) { throw 'D1 candidate networking must be disabled.' }

$expectedReferenceChanges = @(
    'pkg/cmd/project/item-list/item_list.go'
    'pkg/cmd/project/item-list/item_list_test.go'
    'pkg/cmd/project/shared/queries/queries.go'
    'pkg/cmd/project/shared/queries/queries_test.go'
    'pkg/cmd/project/shared/queries/resolve_fields.go'
    'pkg/cmd/project/shared/queries/resolve_fields_test.go'
)
$referenceTestPaths = @(
    'pkg/cmd/project/item-list/item_list_test.go'
    'pkg/cmd/project/shared/queries/queries_test.go'
    'pkg/cmd/project/shared/queries/resolve_fields_test.go'
)
$referenceChanges = @(Get-ChangedPaths $baseline $reference | Sort-Object)
if (Compare-Object ($expectedReferenceChanges | Sort-Object) $referenceChanges) {
    throw "D1 reference differs from the sealed baseline outside the six task files: $($referenceChanges -join ', ')"
}

$scratchRoot = Join-Path $workspace '.scratch'
[IO.Directory]::CreateDirectory($scratchRoot) | Out-Null
$testRoot = Join-Path $scratchRoot ('cli-item-list-fields-qualification-' + [guid]::NewGuid().ToString('N'))
if (-not (Test-ArenaPathWithin $testRoot $scratchRoot)) { throw "Unsafe qualification scratch path: $testRoot" }
$blockingReasons = [Collections.Generic.List[string]]::new()

try {
    $candidate = Join-Path $testRoot 'candidate'
    & git -c core.autocrlf=false -c advice.detachedHead=false clone --no-hardlinks --quiet $baseline $candidate
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the local-only D1 qualification candidate.' }
    $null = Invoke-QualificationGit $candidate @('remote', 'remove', 'origin')
    Assert-Equal (Get-QualificationGitValue $candidate @('rev-list', '--count', 'HEAD')) '1' 'Qualification candidate exposes Git history.'
    if (@(Invoke-QualificationGit $candidate @('remote')).Count) { throw 'Qualification candidate has a Git remote.' }
    foreach ($relative in $expectedReferenceChanges) {
        $target = Join-Path $candidate $relative
        [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
        Copy-Item -LiteralPath (Join-Path $reference $relative) -Destination $target -Force
    }
    if (Test-Path -LiteralPath (Join-Path $candidate 'ground-truth')) { throw 'Qualification candidate exposes Ground Truth.' }

    $context = [pscustomobject]@{ workspace=$workspace; task=$task }
    $baselineControlRoot = Join-Path $testRoot ('baseline-control-' + [guid]::NewGuid().ToString('N'))
    try {
        $baselineControl = Join-Path $baselineControlRoot 'candidate'
        & git -c core.autocrlf=false -c advice.detachedHead=false clone --no-hardlinks --quiet $baseline $baselineControl
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the local-only D1 baseline control.' }
        $null = Invoke-QualificationGit $baselineControl @('remote', 'remove', 'origin')
        foreach ($relative in $referenceTestPaths) {
            Copy-Item -LiteralPath (Join-Path $reference $relative) -Destination (Join-Path $baselineControl $relative) -Force
        }
        $baselineControlChanges = @(Get-ChangedPaths $baseline $baselineControl | Sort-Object)
        if (Compare-Object ($referenceTestPaths | Sort-Object) $baselineControlChanges) {
            throw "D1 baseline control differs from the sealed baseline outside the three pinned reference tests: $($baselineControlChanges -join ', ')"
        }
        $baselineControlTests = @(Invoke-OfflineFocusedTestsRaw $context $baselineControl (Join-Path $baselineControlRoot 'focused-tests'))
        if (@($baselineControlTests | Where-Object { $_.timedOut }).Count) {
            throw 'D1 baseline control focused tests timed out instead of rejecting the unimplemented baseline.'
        }
        if (-not @($baselineControlTests | Where-Object { $_.exitCode -ne 0 }).Count) {
            throw 'The three pinned reference tests did not reject the unimplemented sealed baseline.'
        }
    }
    finally {
        if (Test-Path -LiteralPath $baselineControlRoot) {
            Remove-Item -LiteralPath $baselineControlRoot -Recurse -Force
        }
    }
    $baselineTests = @(Invoke-OfflineFocusedTests $context $baseline (Join-Path $testRoot 'baseline-tests'))
    $referenceTests = @(Invoke-OfflineFocusedTests $context $candidate (Join-Path $testRoot 'reference-tests'))
    if (@(Invoke-QualificationGit $source @('status', '--porcelain')).Count -or
        @(Invoke-QualificationGit $baseline @('status', '--porcelain')).Count -or
        @(Invoke-QualificationGit $reference @('status', '--porcelain')).Count) {
        throw 'Offline focused tests dirtied a pinned D1 input.'
    }

    $campaign = Join-Path $testRoot 'campaign'
    $campaignContext = [pscustomobject]@{
        campaign=$campaign
        workspace=$workspace
        task=$task
        experimentPath=$experimentPath
    }
    Copy-MatrixTaskAssets $campaignContext
    $specPaths = [pscustomobject]@{
        worktree=(Join-Path $testRoot 'spec-worktree')
        evidence=(Join-Path $testRoot 'spec-evidence')
    }
    [IO.Directory]::CreateDirectory($specPaths.worktree) | Out-Null
    [IO.Directory]::CreateDirectory($specPaths.evidence) | Out-Null
    Install-MatrixTaskSpecBaseline $campaignContext $specPaths
    $densityAudit = Read-MatrixJson (Join-Path $specPaths.evidence 'spec-baseline-density-audit.json')
    if (-not $densityAudit.passed) { throw 'D1 dense specification baseline audit did not pass.' }

    $runId = 'qualification-run'
    $runRoot = Join-Path $campaign "runs\$runId"
    [IO.Directory]::CreateDirectory($runRoot) | Out-Null
    Copy-Item -LiteralPath (Join-Path $testRoot 'reference-tests\tests.log') -Destination (Join-Path $runRoot 'tests.log')
    $productPaths = @($task.validation.productDiffPaths | ForEach-Object { [string]$_ })
    $diff = @(& git -C $candidate diff --binary $sourceCommit -- @productPaths)
    if ($LASTEXITCODE -ne 0) { throw 'Could not freeze the D1 qualification product diff.' }
    Write-MatrixText (Join-Path $runRoot 'product-code.diff') (($diff -join "`n") + "`n")

    $map = [pscustomobject]@{ candidates=@([pscustomobject]@{candidate='Candidate-A';runId=$runId}) }
    New-MatrixJudgePackages $campaignContext $map
    $package = Join-Path $campaign 'evaluation\candidates\Candidate-A'
    $expectedPackageFiles = @(
        'baseline/pkg/cmd/project/item-list/item_list.go'
        'baseline/pkg/cmd/project/shared/queries/queries.go'
        'baseline/pkg/cmd/project/shared/queries/resolve_fields.go'
        'contract.md'
        'judge-prompt.md'
        'package-manifest.json'
        'product.diff'
        'rubric.md'
        'task.md'
        'tests.log'
    ) | Sort-Object
    $packageFiles = @(Get-ChildItem -LiteralPath $package -File -Recurse | ForEach-Object {
        [IO.Path]::GetRelativePath($package, $_.FullName).Replace('\', '/')
    } | Sort-Object)
    if (Compare-Object $expectedPackageFiles $packageFiles) {
        throw "D1 anonymous Judge package is incomplete or contains extra files: $($packageFiles -join ', ')"
    }
    $null = Get-Content -Raw -LiteralPath (Join-Path $campaign 'evaluation\judge-output.schema.json') | ConvertFrom-Json

    $capabilityPath = Resolve-MatrixPath $experimentDirectory ([string]$experimentManifest.capabilities.matrixSpec)
    $capability = Read-MatrixJson $capabilityPath
    $capabilityRoot = Resolve-MatrixPath $workspace ([string]$capability.source.checkout)
    Assert-CleanCheckout $capabilityRoot ([string]$capability.source.commit) '' $true $false
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        $blockingReasons.Add('missing Node.js runtime')
    }
    foreach ($required in @($capability.runtime.node.requiredPaths)) {
        $requiredPath = Join-Path $capabilityRoot ([string]$required)
        if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) {
            $blockingReasons.Add("missing capability runtime input: $required")
        }
    }
    if ($blockingReasons.Count -eq 0) {
        & npm --prefix $capabilityRoot ls --all --json *> $null
        if ($LASTEXITCODE -ne 0) { $blockingReasons.Add('capability dependency tree does not satisfy package-lock.json') }
        $runtimeLock = Join-Path $capabilityRoot 'node_modules\.package-lock.json'
        $sourceLock = Join-Path $capabilityRoot ([string]$capability.runtime.node.lockfile)
        if (-not (Test-Path -LiteralPath $runtimeLock -PathType Leaf) -or
            (Get-FileHash -LiteralPath $runtimeLock -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $sourceLock -Algorithm SHA256).Hash) {
            $blockingReasons.Add('capability runtime lock does not match the pinned source lock')
        }
        $matrixCli = Join-Path $capabilityRoot 'bin\matspec.js'
        $previousMetricsSetting = $env:MATSPEC_NO_LOCAL_METRICS
        try {
            $env:MATSPEC_NO_LOCAL_METRICS = '1'
            $versionJson = @(& node $matrixCli version --json --no-update-check 2>&1)
            $versionExitCode = $LASTEXITCODE
        }
        finally {
            if ($null -eq $previousMetricsSetting) { Remove-Item -LiteralPath 'env:MATSPEC_NO_LOCAL_METRICS' -ErrorAction SilentlyContinue }
            else { $env:MATSPEC_NO_LOCAL_METRICS = $previousMetricsSetting }
        }
        $version = $null
        if ($versionExitCode -ne 0) {
            $blockingReasons.Add('pinned MatrixSpec CLI version smoke failed')
        }
        else {
            try { $version = ($versionJson -join "`n") | ConvertFrom-Json }
            catch { $blockingReasons.Add('pinned MatrixSpec CLI returned invalid version JSON') }
            if ($null -ne $version -and [string]$version.version -ne [string]$capability.source.version) {
                $blockingReasons.Add("pinned MatrixSpec CLI version mismatch: $($version.version)")
            }
        }
    }

    $summary = [ordered]@{
        task='D1 cli/cli#13823'
        experiment=[string]$experimentManifest.id
        runs=$rows.Count
        sourceCommit=$sourceCommit
        sourceTree=$sourceTree
        referenceCommit=$referenceCommit
        referenceTree=$referenceTree
        referenceChangedPaths=$referenceChanges
        baselineControlFocusedTests=$baselineControlTests
        baselineFocusedTests=$baselineTests
        referenceFocusedTests=$referenceTests
        denseSpecAuditPassed=[bool]$densityAudit.passed
        judgePackageFiles=$packageFiles
        taskQualificationStatus=$(if ($blockingReasons.Count) { 'blocked' } else { 'ready' })
        blockingReasons=@($blockingReasons)
    }
    $summary | ConvertTo-Json -Depth 8
}
finally {
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}

if ($blockingReasons.Count) {
    throw "D1 qualification blocked: $($blockingReasons -join '; ')"
}

'cli-item-list-fields qualification self-test passed'
