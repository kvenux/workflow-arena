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
    supportedEngines = '^20.19.0 || ^22.13.0 || >=24'
    readinessPolicy = 'package-engines-and-prepared-host-closure'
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
if ([string]$runtime.readinessPolicy -ne $expected.readinessPolicy -or
    [string]$runtime.supportedEngines -ne $expected.supportedEngines -or
    [string]$runtime.hostPlatform.os -ne 'darwin' -or [string]$runtime.hostPlatform.arch -ne 'arm64') {
    throw 'D2 host-compatible runtime readiness policy changed.'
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
$nodeVersion = ((& node --version | Out-String).Trim()).TrimStart('v')
$npmVersion = (& npm --version | Out-String).Trim()
$nodeModules = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$runtime.preparedNodeModules)))
$receiptPath = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$runtime.receipt)))
$projectedLockPath = Join-Path (Split-Path -Parent $receiptPath) 'package-lock.darwin-arm64.json'
$dependencyTreePath = Join-Path (Split-Path -Parent $receiptPath) 'dependency-tree.json'
$requiredHostBindings = @(
    [ordered]@{
        parent = 'oxc-parser'
        name = '@oxc-parser/binding-darwin-arm64'
        version = '0.140.0'
        resolved = 'https://registry.npmjs.org/@oxc-parser/binding-darwin-arm64/-/binding-darwin-arm64-0.140.0.tgz'
        integrity = 'sha512-G6VK0nK61pH0d0mBjUqSZbVxGqqO5uzeginLDQj+gOO6ObfJjXRwgkD/ol0w1INcnFeAb6YGGO7qc3ueGHaycQ=='
        binary = 'parser.darwin-arm64.node'
    },
    [ordered]@{
        parent = 'oxc-resolver'
        name = '@oxc-resolver/binding-darwin-arm64'
        version = '11.24.2'
        resolved = 'https://registry.npmjs.org/@oxc-resolver/binding-darwin-arm64/-/binding-darwin-arm64-11.24.2.tgz'
        integrity = 'sha512-At29QEMF6HajbQvgY8K6OXnHD1x9rad74xBEfmCB6ZqCGsdq75aK7tOYcTbOanMy8qdIBrfL3SMr3p/lfSlb9w=='
        binary = 'resolver.darwin-arm64.node'
    }
)
$runtimeSupported = $false
$semverCli = Join-Path $nodeModules 'semver/bin/semver.js'
if ((Test-Path -LiteralPath $semverCli -PathType Leaf) -and [string]$package.engines.node -eq $expected.supportedEngines) {
    $semverOutput = @(& node $semverCli -r ([string]$package.engines.node) $nodeVersion 2>$null)
    $runtimeSupported = $LASTEXITCODE -eq 0 -and @($semverOutput).Count -gt 0
}

$receiptBlockers = [Collections.Generic.List[string]]::new()
$receipt = $null
$projectedLock = $null
if (-not (Test-Path -LiteralPath $receiptPath -PathType Leaf)) {
    $receiptBlockers.Add('prepared runtime receipt is missing')
}
else {
    $receipt = Read-Json $receiptPath
    if ([int]$receipt.schemaVersion -ne 1 -or [string]$receipt.taskId -ne [string]$task.id) { $receiptBlockers.Add('receipt identity changed') }
    if ([string]$receipt.sourceCommit -ne $expected.sourceCommit -or [string]$receipt.baselineCommit -ne $expected.sourceCommit) { $receiptBlockers.Add('receipt source pin changed') }
    if ([string]$receipt.platform.os -ne 'darwin' -or [string]$receipt.platform.arch -ne 'arm64') { $receiptBlockers.Add('receipt host platform changed') }
    if ([string]$receipt.runtime.packageEngines -ne $expected.supportedEngines -or -not [bool]$receipt.runtime.packageEnginesSupported) { $receiptBlockers.Add('receipt package engines are unsupported') }
    if ([string]$receipt.lock.sourceSha256 -ne $expected.lockSha256 -or [string]$receipt.lock.projection -ne 'darwin-arm64-host-optional-dependencies-only' -or
        [string]$receipt.lock.projectedPath -ne '.scratch/matrixspec-d2-runtime-prep/package-lock.darwin-arm64.json') { $receiptBlockers.Add('receipt lock provenance changed') }
    if (-not [bool]$receipt.acquisition.performed -or [string]$receipt.acquisition.networkPolicy -ne 'explicit-network-enabled-for-npm-ci' -or
        [string]$receipt.acquisition.registry -ne 'https://registry.npmjs.org/' -or
        [string]$receipt.acquisition.command -ne 'npm ci --package-lock=true --ignore-scripts --no-audit --no-fund') { $receiptBlockers.Add('receipt npm acquisition provenance changed') }
    if ([string]$receipt.prepared.nodeModulesPath -ne 'baselines/eslint-preserve-caught-error/node_modules' -or
        [string]$receipt.prepared.dependencyTreePath -ne '.scratch/matrixspec-d2-runtime-prep/dependency-tree.json') { $receiptBlockers.Add('receipt prepared runtime paths changed') }
    if ([string]$receipt.verification.focusedCommand -ne [string]$task.validation.focusedTests[0]) { $receiptBlockers.Add('receipt focused command changed') }
    if ([int]$receipt.verification.focusedExitCode -ne 0 -or [int]$receipt.verification.hostBindingsLoadExitCode -ne 0 -or [int]$receipt.verification.npmLsExitCode -ne 0) { $receiptBlockers.Add('receipt verification did not pass') }
}
if (-not (Test-Path -LiteralPath $nodeModules -PathType Container)) { $receiptBlockers.Add('prepared node_modules is missing') }
if (-not (Test-Path -LiteralPath $projectedLockPath -PathType Leaf)) { $receiptBlockers.Add('host-projected runtime lock is missing') }
if (-not (Test-Path -LiteralPath $dependencyTreePath -PathType Leaf)) { $receiptBlockers.Add('dependency tree evidence is missing') }

$hostNativeRecordsComplete = $false
$hostBindingsVerified = $false
$frozenDependencyTreeVerified = $false
if ($null -ne $receipt -and (Test-Path -LiteralPath $projectedLockPath -PathType Leaf)) {
    if ((Get-FileHash -LiteralPath $projectedLockPath -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$receipt.lock.projectedSha256) {
        $receiptBlockers.Add('host-projected runtime lock hash changed')
    }
    else {
        $projectedLock = Get-Content -Raw -LiteralPath $projectedLockPath | ConvertFrom-Json -AsHashtable
        $hostRecordsValid = $true
        foreach ($binding in $requiredHostBindings) {
            $parentOptionals = $projectedLock['packages']["node_modules/$($binding.parent)"]['optionalDependencies']
            if (@($parentOptionals.Keys).Count -ne 1 -or [string]$parentOptionals[$binding.name] -ne [string]$binding.version) { $hostRecordsValid = $false }
            $record = $projectedLock['packages']["node_modules/$($binding.name)"]
            if ($null -eq $record -or [string]$record['version'] -ne [string]$binding.version -or
                [string]$record['resolved'] -ne [string]$binding.resolved -or [string]$record['integrity'] -ne [string]$binding.integrity -or
                -not [bool]$record['optional'] -or @($record['os']) -notcontains 'darwin' -or @($record['cpu']) -notcontains 'arm64') {
                $hostRecordsValid = $false
            }
        }
        $hostNativeRecordsComplete = $hostRecordsValid
        if (-not $hostNativeRecordsComplete) { $receiptBlockers.Add('darwin-arm64 host lock records changed') }
    }
}

if ($null -ne $receipt -and (Test-Path -Literal $nodeModules -PathType Container)) {
    $internalLock = Join-Path $nodeModules '.package-lock.json'
    if (-not (Test-Path -LiteralPath $internalLock -PathType Leaf) -or
        (Get-FileHash -LiteralPath $internalLock -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$receipt.prepared.internalLockSha256) {
        $receiptBlockers.Add('prepared node_modules internal lock changed')
    }
    elseif ((Test-Path -LiteralPath $dependencyTreePath -PathType Leaf) -and
        (Get-FileHash -LiteralPath $dependencyTreePath -Algorithm SHA256).Hash.ToLowerInvariant() -eq [string]$receipt.prepared.dependencyTreeSha256) {
        $frozenDependencyTreeVerified = $true
    }
    else { $receiptBlockers.Add('prepared dependency tree evidence changed') }

    $focusedEvidencePath = Join-Path (Split-Path -Parent $receiptPath) 'focused-tests.stdout.log'
    $loadEvidencePath = Join-Path (Split-Path -Parent $receiptPath) 'host-bindings-load.stdout.log'
    if (-not (Test-Path -LiteralPath $focusedEvidencePath -PathType Leaf) -or
        (Get-FileHash -LiteralPath $focusedEvidencePath -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$receipt.verification.focusedStdoutSha256) {
        $receiptBlockers.Add('focused test evidence changed')
    }
    if (-not (Test-Path -LiteralPath $loadEvidencePath -PathType Leaf) -or
        (Get-FileHash -LiteralPath $loadEvidencePath -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$receipt.verification.hostBindingsLoadStdoutSha256) {
        $receiptBlockers.Add('host binding load evidence changed')
    }

    $bindingEvidenceValid = $true
    foreach ($binding in $requiredHostBindings) {
        $bindingReceipt = @($receipt.prepared.hostBindings | Where-Object { [string]$_.name -eq [string]$binding.name })
        $packagePath = Join-Path $nodeModules "$($binding.name)/package.json"
        $binaryPath = Join-Path $nodeModules "$($binding.name)/$($binding.binary)"
        if ($bindingReceipt.Count -ne 1 -or -not (Test-Path -LiteralPath $packagePath -PathType Leaf) -or
            -not (Test-Path -LiteralPath $binaryPath -PathType Leaf) -or [string]$bindingReceipt[0].version -ne [string]$binding.version -or
            [string]$bindingReceipt[0].resolved -ne [string]$binding.resolved -or [string]$bindingReceipt[0].integrity -ne [string]$binding.integrity -or
            (Get-FileHash -LiteralPath $packagePath -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$bindingReceipt[0].packageJsonSha256 -or
            (Get-FileHash -LiteralPath $binaryPath -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$bindingReceipt[0].binarySha256) {
            $bindingEvidenceValid = $false
        }
    }
    $hostBindingsVerified = $bindingEvidenceValid
    if (-not $hostBindingsVerified) { $receiptBlockers.Add('installed darwin-arm64 host binding evidence changed') }
}
$preparedRuntimeReceiptVerified = $receiptBlockers.Count -eq 0
$focusedPreflightPassed = $false
if ($Mode -eq 'Ready' -and $preparedRuntimeReceiptVerified -and $runtimeSupported) {
    $preflightRoot = Join-Path ([IO.Path]::GetTempPath()) ("d2-ready-{0}" -f [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($preflightRoot) | Out-Null
    try {
        $focused = Invoke-OfflineCommand $baseline ([string]$task.validation.focusedTests[0]) (Join-Path $preflightRoot 'focused.log')
        $load = Invoke-OfflineCommand $baseline 'node -e "require(''oxc-parser'');require(''oxc-resolver'');console.log(''oxc-load-ok'')"' (Join-Path $preflightRoot 'oxc-load.log')
        $tree = Invoke-OfflineCommand $baseline 'npm ls --all --json' (Join-Path $preflightRoot 'npm-ls.log')
        $focusedPreflightPassed = $focused.exitCode -eq 0 -and $load.exitCode -eq 0 -and $tree.exitCode -eq 0
    }
    finally {
        if (Test-Path -LiteralPath $preflightRoot) { Remove-Item -LiteralPath $preflightRoot -Recurse -Force }
    }
}
$nativeBindingClosureFrozen = $runtimeSupported -and $preparedRuntimeReceiptVerified -and $hostNativeRecordsComplete -and $hostBindingsVerified -and $frozenDependencyTreeVerified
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
    if (-not $runtimeSupported) { $externalBlockers += "Node.js $nodeVersion does not satisfy package engines $($expected.supportedEngines)" }
    if (-not $preparedRuntimeReceiptVerified) { $externalBlockers += "prepared host runtime receipt is invalid: $($receiptBlockers -join ', ')" }
    if (-not $nativeBindingClosureFrozen) { $externalBlockers += 'darwin-arm64 native binding closure is not verified' }
    if (-not $focusedPreflightPassed) { $externalBlockers += 'prepared host runtime focused preflight failed' }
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
    packageEngines = $expected.supportedEngines
    runtimeSupported = $runtimeSupported
    readinessPolicy = $expected.readinessPolicy
    runtimeLockSha256 = $expected.lockSha256
    nativeBindingClosureFrozen = $nativeBindingClosureFrozen
    hostNativeRecordsComplete = $hostNativeRecordsComplete
    hostBindingsVerified = $hostBindingsVerified
    frozenDependencyTreeVerified = $frozenDependencyTreeVerified
    preparedRuntimeReceiptVerified = $preparedRuntimeReceiptVerified
    preparedRuntimeReceipt = ([string]$runtime.receipt).Replace('\','/')
    focusedPreflightPassed = $focusedPreflightPassed
    offline = $offline
}
