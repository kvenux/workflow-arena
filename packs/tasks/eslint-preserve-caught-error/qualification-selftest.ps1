[CmdletBinding()]
param(
    [ValidateSet('Assets', 'Ready')][string]$Mode = 'Ready',
    [switch]$CheckOfflineInstall,
    [string]$AcceptanceDependencyRoot = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..'))
. (Join-Path $workspace 'engine/platform.ps1')

function Read-Json {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing JSON file: $Path" }
    Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function Get-GitValue {
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][string[]]$Arguments
    )

    $output = @(& git -C $Repository @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "git failed in '$Repository': $($output -join [Environment]::NewLine)"
    }
    ([string]($output | Out-String)).Trim()
}

function Assert-CleanCheckout {
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][string]$Commit,
        [switch]$SingleCommit,
        [switch]$NoRemotes
    )

    if (-not (Test-Path -LiteralPath (Join-Path $Repository '.git'))) { throw "Missing Git checkout: $Repository" }
    $head = Get-GitValue $Repository @('rev-parse', 'HEAD')
    if ($head -ne $Commit) { throw "Unexpected HEAD in '$Repository': expected $Commit, got $head" }
    if (@(& git -C $Repository status --porcelain 2>$null).Count) { throw "Dirty checkout: $Repository" }
    if ($SingleCommit -and [int](Get-GitValue $Repository @('rev-list', '--count', 'HEAD')) -ne 1) {
        throw "Checkout exposes post-task Git history: $Repository"
    }
    if ($NoRemotes -and @(& git -C $Repository remote 2>$null).Count) { throw "Checkout exposes a Git remote: $Repository" }
}

function Invoke-OfflineCommand {
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string]$LogPath
    )

    $previous = @{
        HTTP_PROXY = $env:HTTP_PROXY
        HTTPS_PROXY = $env:HTTPS_PROXY
        ALL_PROXY = $env:ALL_PROXY
        NO_PROXY = $env:NO_PROXY
        NPM_CONFIG_OFFLINE = $env:NPM_CONFIG_OFFLINE
    }
    try {
        $env:HTTP_PROXY = 'http://127.0.0.1:9'
        $env:HTTPS_PROXY = 'http://127.0.0.1:9'
        $env:ALL_PROXY = 'http://127.0.0.1:9'
        $env:NO_PROXY = ''
        $env:NPM_CONFIG_OFFLINE = 'true'
        Push-Location $Repository
        try {
            $output = @(& sandbox-exec -p '(version 1)(allow default)(deny network*)' /bin/zsh -lc $Command 2>&1)
            $exitCode = $LASTEXITCODE
        }
        finally { Pop-Location }
    }
    finally {
        foreach ($name in $previous.Keys) {
            if ($null -eq $previous[$name]) { Remove-Item -LiteralPath "env:$name" -ErrorAction SilentlyContinue }
            else { Set-Item -LiteralPath "env:$name" -Value $previous[$name] }
        }
    }
    $lines = @("COMMAND: $Command", 'NETWORK: sandbox-exec deny network*') + $output + @("EXIT_CODE: $exitCode")
    [IO.File]::WriteAllLines($LogPath, [string[]]$lines, [Text.UTF8Encoding]::new($false))
    [pscustomobject]@{exitCode=$exitCode;output=$output}
}

$taskPath = Join-Path $PSScriptRoot 'task-dense-spec-v1.json'
$task = Read-Json $taskPath
$experimentPath = Join-Path $workspace 'experiments/matrixspec-dense-spec-eslint-retry-v4/experiment.json'
$experiment = Read-Json $experimentPath
$expected = [ordered]@{
    repository = 'eslint/eslint'
    sourceCommit = 'c30d80801ca561bdf65c6c3eba4ee57dced278cf'
    referenceCommit = 'cf2a9bf2d982642f760370c15f1196f4658f4e27'
    referenceTree = 'def285760ba27c23d63e85966303445368c7c5ca'
    capabilityCommit = 'f7c4911ecdc3892abfde216921e53d301c96f883'
    node = '22.17.1'
    npm = '10.9.2'
    lockSha256 = '0e22748971efe042748bee7c237943b126841969ca47132692eea51a8324949c'
    acceptanceFixtureLockSha256 = 'e3bcb5c1819cee4ca0d6f64d2e1675970c9b1b0b690645acfd657c328f4b9e48'
}
if ([string]$task.repository -ne $expected.repository -or [string]$task.source.commit -ne $expected.sourceCommit -or
    [string]$task.baseline.sourceCommit -ne $expected.sourceCommit -or [string]$task.baseline.commit -ne $expected.sourceCommit) {
    throw 'D2 repository, source, or baseline pin changed.'
}
if ([string]$task.reference.commit -ne $expected.referenceCommit -or [string]$task.reference.tree -ne $expected.referenceTree) {
    throw 'D2 Ground Truth reference pin changed.'
}
if ([string]$experiment.taskPack -ne '../../packs/tasks/eslint-preserve-caught-error/task-dense-spec-v1.json' -or
    [string]$experiment.id -ne 'eslint-preserve-caught-error-matrixspec-dense-spec-v4') {
    throw 'D2 qualification must use matrixspec-dense-spec-eslint-retry-v4.'
}
if ([int]$experiment.replicates -ne 3 -or @($experiment.arms).Count -ne 2 -or
    @($experiment.arms | Where-Object { $_.id -notin @('L0', 'L1') }).Count) {
    throw 'D2 v4 must plan L0/L1 with three repetitions per arm.'
}
$runIds = foreach ($arm in @($experiment.arms)) {
    foreach ($replicate in 1..([int]$experiment.replicates)) {
        ([string]$arm.runIdPattern).Replace('{replicate}', [string]$replicate)
    }
}
if (($runIds -join ',') -ne 'esv4-l0-r1,esv4-l0-r2,esv4-l0-r3,esv4-l1-r1,esv4-l1-r2,esv4-l1-r3') {
    throw 'D2 v4 run plan no longer has three repetitions for both arms.'
}

$source = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$task.source.checkout)))
$baseline = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$task.baseline.checkout)))
$reference = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$task.assets.reference)))
Assert-CleanCheckout $source $expected.sourceCommit
Assert-CleanCheckout $baseline $expected.sourceCommit -SingleCommit -NoRemotes
Assert-CleanCheckout $reference $expected.referenceCommit -SingleCommit -NoRemotes
$sourceTree = Get-GitValue $source @('rev-parse', 'HEAD^{tree}')
$baselineTree = Get-GitValue $baseline @('rev-parse', 'HEAD^{tree}')
$referenceTree = Get-GitValue $reference @('rev-parse', 'HEAD^{tree}')
if ($sourceTree -ne $baselineTree) { throw 'D2 sealed baseline tree differs from the pinned local source.' }
if ($referenceTree -ne $expected.referenceTree) { throw 'D2 reference tree differs from the task pin.' }

$capabilityPath = [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $experimentPath) ([string]$experiment.capabilities.matrixSpec)))
$capability = Read-Json $capabilityPath
$capabilitySource = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$capability.source.checkout)))
if ([string]$capability.source.commit -ne $expected.capabilityCommit) { throw 'D2 v4 MatrixSpec capability pin changed.' }
Assert-CleanCheckout $capabilitySource $expected.capabilityCommit
foreach ($required in @('bin/matspec.js', 'package-lock.json', 'node_modules/yaml/package.json')) {
    if (-not (Test-Path -LiteralPath (Join-Path $capabilitySource $required) -PathType Leaf)) {
        throw "Missing pinned MatrixSpec runtime input: $required"
    }
}

$isolation = $task.isolation
if (-not [bool]$isolation.requireSingleCommit -or -not [bool]$isolation.requireNoRemotes -or
    [bool]$isolation.networkDuringRun -or -not [bool]$isolation.hideSiblingRuns -or
    -not [bool]$isolation.hideGroundTruthFromCandidate) {
    throw 'D2 candidate-isolation declarations changed.'
}
foreach ($name in @('contract', 'rubric', 'operatorGuide', 'reference')) {
    $asset = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$task.assets.$name)))
    if (Test-ArenaPathWithin $asset $baseline) { throw "Evaluator-only asset is inside the candidate baseline: $name" }
}
foreach ($relativeValue in @($task.validation.judgeContextPaths)) {
    $relative = [string]$relativeValue
    $path = Join-Path $baseline $relative
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "D2 Judge context must remain file-only until shared recursive packaging is fixed: $relative"
    }
}
foreach ($name in @('task', 'contract', 'rubric', 'operatorGuide', 'judgePrompt', 'judgeSchema', 'specBaseline')) {
    $path = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$task.assets.$name)))
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing D2 task/Judge asset: $name" }
}

$runtime = $task.runtime.node
if ([string]$runtime.version -ne $expected.node -or [string]$runtime.npmVersion -ne $expected.npm) {
    throw 'D2 Node.js/npm runtime pin changed.'
}
$lockPath = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$runtime.lockfile)))
$lock = Get-Content -Raw -LiteralPath $lockPath | ConvertFrom-Json -AsHashtable
$package = Read-Json (Join-Path $baseline 'package.json')
$lockRoot = $lock['packages']['']
if ((Get-FileHash -LiteralPath $lockPath -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expected.lockSha256) {
    throw 'D2 runtime lock asset differs from its reviewed pin.'
}
if ([int]$lock['lockfileVersion'] -ne 3 -or [string]$lockRoot['name'] -ne [string]$package.name -or
    [string]$lockRoot['version'] -ne [string]$package.version) {
    throw 'D2 runtime lock does not describe the pinned source package.'
}
$incompleteNativeBindingRecords = [Collections.Generic.List[string]]::new()
$completeNativeBindingRecords = 0
foreach ($parent in @('oxc-parser', 'oxc-resolver')) {
    $parentKey = "node_modules/$parent"
    $declaredBindings = $lock['packages'][$parentKey]['optionalDependencies']
    foreach ($binding in $declaredBindings.Keys) {
        $hoistedKey = "node_modules/$binding"
        $nestedKey = "$parentKey/node_modules/$binding"
        $record = if ($lock['packages'].ContainsKey($hoistedKey)) {
            $lock['packages'][$hoistedKey]
        }
        elseif ($lock['packages'].ContainsKey($nestedKey)) {
            $lock['packages'][$nestedKey]
        }
        else { $null }
        $reasons = [Collections.Generic.List[string]]::new()
        if ($null -eq $record) {
            $reasons.Add('missing package record')
        }
        else {
            if ([string]$record['version'] -ne [string]$declaredBindings[$binding]) { $reasons.Add('missing or mismatched version') }
            if ([string]::IsNullOrWhiteSpace([string]$record['resolved'])) { $reasons.Add('missing resolved tarball') }
            if ([string]::IsNullOrWhiteSpace([string]$record['integrity'])) { $reasons.Add('missing integrity') }
            if (-not [bool]$record['optional']) { $reasons.Add('optional flag is not true') }
            if (@($record['os']).Count -eq 0) { $reasons.Add('missing os metadata') }
            if (@($record['cpu']).Count -eq 0) { $reasons.Add('missing cpu metadata') }
        }
        if ($reasons.Count) { $incompleteNativeBindingRecords.Add("$parent -> $binding ($($reasons -join ', '))") }
        else { $completeNativeBindingRecords++ }
    }
}
$nativeBindingRecordMetadataComplete = $incompleteNativeBindingRecords.Count -eq 0
$requiredHostBindings = @(
    '@oxc-parser/binding-darwin-arm64'
    '@oxc-resolver/binding-darwin-arm64'
)
$hostNativeRecordsComplete = -not @($incompleteNativeBindingRecords | Where-Object {
    $entry = [string]$_
    @($requiredHostBindings | Where-Object { $entry -like "*$_*" }).Count
}).Count
# No authoritative darwin-arm64 package records means there is no resolved URL
# and integrity with which to bind a cached tarball. The reviewed inputs also do
# not contain a frozen node_modules tree/receipt, so readiness must stay closed.
$hostNativeTarballsCached = $false
$frozenDependencyTreeVerified = $false
$nativeBindingClosureFrozen = $nativeBindingRecordMetadataComplete -and $hostNativeRecordsComplete -and $hostNativeTarballsCached -and $frozenDependencyTreeVerified

$nodeVersion = ((& node --version | Out-String).Trim()).TrimStart('v')
$npmVersion = (& npm --version | Out-String).Trim()
$runtimeIdentityMatch = $nodeVersion -eq $expected.node -and $npmVersion -eq $expected.npm
$offline = $null
if ($CheckOfflineInstall) {
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ("d2-qualification-{0}" -f [guid]::NewGuid().ToString('N'))
    $lockProbeRoot = Join-Path $temporary 'lock-probe'
    $oracleRoot = Join-Path $temporary 'oracle'
    $baselineControl = Join-Path $temporary 'baseline-control'
    [IO.Directory]::CreateDirectory($temporary) | Out-Null
    try {
        if ([string]::IsNullOrWhiteSpace($AcceptanceDependencyRoot)) {
            throw 'D2 acceptance execution requires an explicit local AcceptanceDependencyRoot; it is not a formal frozen runtime.'
        }
        $acceptanceDependencies = [IO.Path]::GetFullPath($AcceptanceDependencyRoot)
        $acceptanceLock = Join-Path $acceptanceDependencies '.package-lock.json'
        if (-not (Test-Path -LiteralPath (Join-Path $acceptanceDependencies 'mocha/bin/mocha.js') -PathType Leaf) -or
            -not (Test-Path -LiteralPath $acceptanceLock -PathType Leaf)) {
            throw "D2 explicit acceptance dependency fixture is incomplete: $acceptanceDependencies"
        }
        if ((Get-FileHash -LiteralPath $acceptanceLock -Algorithm SHA256).Hash.ToLowerInvariant() -ne $expected.acceptanceFixtureLockSha256) {
            throw 'D2 explicit acceptance dependency fixture differs from its reviewed local-cache receipt.'
        }

        & git clone --no-hardlinks --quiet $baseline $lockProbeRoot
        if ($LASTEXITCODE -ne 0) { throw 'Could not create D2 offline lock probe.' }
        Copy-Item -LiteralPath $lockPath -Destination (Join-Path $lockProbeRoot 'package-lock.json')
        $installLog = Join-Path $temporary 'npm-ci.log'
        $install = Invoke-OfflineCommand $lockProbeRoot 'npm ci --offline --package-lock=true --ignore-scripts --no-audit --no-fund' $installLog
        $npmCiStatus = if ($install.exitCode -eq 0) {
            'passed-on-host-not-frozen-proof'
        }
        else {
            'failed-as-expected-native-lock-closure-not-frozen'
        }

        & git clone --no-hardlinks --quiet $reference $oracleRoot
        if ($LASTEXITCODE -ne 0) { throw 'Could not create D2 reference verification fixture.' }
        & git clone --no-hardlinks --quiet $baseline $baselineControl
        if ($LASTEXITCODE -ne 0) { throw 'Could not create D2 baseline-control fixture.' }
        New-ArenaDirectoryLink -Path (Join-Path $oracleRoot 'node_modules') -Target $acceptanceDependencies | Out-Null
        New-ArenaDirectoryLink -Path (Join-Path $baselineControl 'node_modules') -Target $acceptanceDependencies | Out-Null
        foreach ($relative in @(
            'tests/lib/rules/preserve-caught-error.js',
            'tests/tools/config-rule.js',
            'tests/fixtures/config-rule/schemas.js'
        )) {
            Copy-Item -LiteralPath (Join-Path $reference $relative) -Destination (Join-Path $baselineControl $relative) -Force
        }
        $focusedCommand = [string]$task.validation.focusedTests[0]
        $oracleLog = Join-Path $temporary 'reference-focused.log'
        $controlLog = Join-Path $temporary 'baseline-reference-tests.log'
        $oracle = Invoke-OfflineCommand $oracleRoot $focusedCommand $oracleLog
        $control = Invoke-OfflineCommand $baselineControl $focusedCommand $controlLog
        if ($oracle.exitCode -ne 0) { throw "D2 pinned reference fails focused acceptance; see $oracleLog" }
        if ($control.exitCode -eq 0) { throw 'D2 reference tests do not distinguish the sealed baseline from the accepted reference.' }
        $offline = [ordered]@{
            npmCi = $npmCiStatus
            npmCiFrozenProof = $false
            dependencyFixture = $acceptanceDependencies
            dependencyFixtureLockSha256 = $expected.acceptanceFixtureLockSha256
            dependencyFixtureFrozenProof = $false
            referenceFocused = 'passed'
            sealedBaselineWithReferenceTests = 'failed-as-expected'
            network = 'npm-offline-and-sandbox-exec-deny-network'
        }
    }
    finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Recurse -Force }
    }
}

if ($Mode -eq 'Ready') {
    $externalBlockers = @()
    if (-not $runtimeIdentityMatch) {
        $externalBlockers += "expected Node.js $($expected.node)/npm $($expected.npm), got Node.js $nodeVersion/npm $npmVersion"
    }
    if (-not $nativeBindingRecordMetadataComplete) { $externalBlockers += "runtime lock has $($incompleteNativeBindingRecords.Count) incomplete native binding records" }
    if (-not $hostNativeRecordsComplete) { $externalBlockers += 'darwin-arm64 native binding records are incomplete or missing' }
    if (-not $hostNativeTarballsCached) { $externalBlockers += 'darwin-arm64 native tarballs are not authoritatively bound in the offline cache' }
    if (-not $frozenDependencyTreeVerified) { $externalBlockers += 'no lock-matched frozen ESLint dependency tree/receipt is available' }
    if ($externalBlockers.Count) { throw "External readiness blockers: $($externalBlockers -join '; ')." }
}

[pscustomobject][ordered]@{
    valid = $true
    mode = $Mode
    task = [string]$task.id
    experiment = [string]$experiment.id
    sourceCommit = $expected.sourceCommit
    sourceTree = $sourceTree
    baselineCommit = $expected.sourceCommit
    referenceCommit = $expected.referenceCommit
    referenceTree = $referenceTree
    capabilityCommit = $expected.capabilityCommit
    runs = $runIds.Count
    repetitionsPerArm = 3
    node = $nodeVersion
    npm = $npmVersion
    runtimeIdentityMatch = $runtimeIdentityMatch
    runtimeLockSha256 = $expected.lockSha256
    nativeBindingClosureFrozen = $nativeBindingClosureFrozen
    nativeBindingRecordMetadataComplete = $nativeBindingRecordMetadataComplete
    completeNativeBindingRecords = $completeNativeBindingRecords
    incompleteNativeBindingRecords = $incompleteNativeBindingRecords.Count
    hostNativeRecordsComplete = $hostNativeRecordsComplete
    hostNativeTarballsCached = $hostNativeTarballsCached
    frozenDependencyTreeVerified = $frozenDependencyTreeVerified
    offline = $offline
}
