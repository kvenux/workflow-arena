[CmdletBinding()]
param(
    [switch]$ValidateOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..'))
$taskRoot = Split-Path -Parent $PSScriptRoot
$task = Get-Content -Raw -LiteralPath (Join-Path $taskRoot 'task-dense-spec-v1.json') | ConvertFrom-Json
$runtime = $task.runtime.node
$baseline = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$task.baseline.checkout)))
$lockPath = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$runtime.lockfile)))
$nodeModules = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$runtime.preparedNodeModules)))
$receiptPath = [IO.Path]::GetFullPath((Join-Path $workspace ([string]$runtime.receipt)))
$auditRoot = Split-Path -Parent $receiptPath
$expectedCommit = 'c30d80801ca561bdf65c6c3eba4ee57dced278cf'
$expectedLockSha256 = '0e22748971efe042748bee7c237943b126841969ca47132692eea51a8324949c'
$requiredBindings = @(
    [ordered]@{
        name = '@oxc-parser/binding-darwin-arm64'
        version = '0.140.0'
        resolved = 'https://registry.npmjs.org/@oxc-parser/binding-darwin-arm64/-/binding-darwin-arm64-0.140.0.tgz'
        integrity = 'sha512-G6VK0nK61pH0d0mBjUqSZbVxGqqO5uzeginLDQj+gOO6ObfJjXRwgkD/ol0w1INcnFeAb6YGGO7qc3ueGHaycQ=='
        binary = 'parser.darwin-arm64.node'
        engines = '^20.19.0 || >=22.12.0'
    },
    [ordered]@{
        name = '@oxc-resolver/binding-darwin-arm64'
        version = '11.24.2'
        resolved = 'https://registry.npmjs.org/@oxc-resolver/binding-darwin-arm64/-/binding-darwin-arm64-11.24.2.tgz'
        integrity = 'sha512-At29QEMF6HajbQvgY8K6OXnHD1x9rad74xBEfmCB6ZqCGsdq75aK7tOYcTbOanMy8qdIBrfL3SMr3p/lfSlb9w=='
        binary = 'resolver.darwin-arm64.node'
        engines = $null
    }
)

function Get-Sha256([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-Captured {
    param(
        [Parameter(Mandatory)][string]$FileName,
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [Parameter(Mandatory)][string]$StdoutPath,
        [Parameter(Mandatory)][string]$StderrPath
    )

    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $FileName
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    foreach ($argument in $Arguments) { $null = $startInfo.ArgumentList.Add($argument) }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    if (-not $process.Start()) { throw "Could not start: $FileName" }
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    [IO.File]::WriteAllText($StdoutPath, $stdout, [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($StderrPath, $stderr, [Text.UTF8Encoding]::new($false))
    [pscustomobject]@{ exitCode=$process.ExitCode; stdout=$stdout; stderr=$stderr }
}

if ($ValidateOnly) {
    & (Join-Path $taskRoot 'qualification-selftest.ps1') -Mode Ready
    exit $LASTEXITCODE
}

if (-not (Test-Path -LiteralPath (Join-Path $baseline '.git') -PathType Container)) {
    throw "Missing sealed D2 baseline: $baseline"
}
$head = (& git -C $baseline rev-parse HEAD | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $head -ne $expectedCommit) { throw "D2 baseline HEAD mismatch: $head" }
if (@(& git -C $baseline status --porcelain 2>$null).Count) { throw "D2 baseline is dirty: $baseline" }
if (@(& git -C $baseline remote 2>$null).Count) { throw "D2 baseline exposes a remote: $baseline" }
if ([int]((& git -C $baseline rev-list --count HEAD | Out-String).Trim()) -ne 1) { throw 'D2 baseline must remain single-commit.' }
if ((Get-Sha256 $lockPath) -ne $expectedLockSha256) { throw 'D2 source runtime lock hash changed.' }
if ((& uname -s | Out-String).Trim() -ne 'Darwin' -or (& uname -m | Out-String).Trim() -ne 'arm64') {
    throw 'This prepared runtime is intentionally scoped to Darwin arm64.'
}
if (Test-Path -LiteralPath $nodeModules) {
    throw "Prepared D2 node_modules already exists; use -ValidateOnly instead: $nodeModules"
}

$nodeCommand = (Get-Command node -ErrorAction Stop).Source
$npmCommand = (Get-Command npm -ErrorAction Stop).Source
$nodeVersion = ((& $nodeCommand --version | Out-String).Trim()).TrimStart('v')
$npmVersion = (& $npmCommand --version | Out-String).Trim()
$package = Get-Content -Raw -LiteralPath (Join-Path $baseline 'package.json') | ConvertFrom-Json
if ([string]$package.engines.node -ne [string]$runtime.supportedEngines) {
    throw 'D2 manifest supportedEngines differs from the pinned package.json.'
}
$nodeMajor = [int]($nodeVersion.Split('.')[0])
$nodeMinor = [int]($nodeVersion.Split('.')[1])
$nodeSupported = ($nodeMajor -eq 20 -and $nodeMinor -ge 19) -or ($nodeMajor -eq 22 -and $nodeMinor -ge 13) -or $nodeMajor -ge 24
if (-not $nodeSupported) { throw "Node.js $nodeVersion does not satisfy $($package.engines.node)." }

[IO.Directory]::CreateDirectory($auditRoot) | Out-Null
$attemptRoot = Join-Path $auditRoot ("acquisition-{0}" -f [guid]::NewGuid().ToString('N'))
$staging = Join-Path $attemptRoot 'baseline'
[IO.Directory]::CreateDirectory($attemptRoot) | Out-Null
& git clone --no-hardlinks --quiet $baseline $staging
if ($LASTEXITCODE -ne 0) { throw 'Could not clone the sealed D2 baseline for runtime preparation.' }

$lock = Get-Content -Raw -LiteralPath $lockPath | ConvertFrom-Json -AsHashtable
$lock['packages']['node_modules/oxc-parser']['optionalDependencies'] = [ordered]@{
    '@oxc-parser/binding-darwin-arm64' = '0.140.0'
}
$lock['packages']['node_modules/oxc-resolver']['optionalDependencies'] = [ordered]@{
    '@oxc-resolver/binding-darwin-arm64' = '11.24.2'
}
foreach ($binding in $requiredBindings) {
    $record = [ordered]@{
        version = [string]$binding.version
        resolved = [string]$binding.resolved
        integrity = [string]$binding.integrity
        cpu = @('arm64')
        dev = $true
        license = 'MIT'
        optional = $true
        os = @('darwin')
    }
    if ($null -ne $binding.engines) { $record.engines = [ordered]@{ node=[string]$binding.engines } }
    $lock['packages']["node_modules/$($binding.name)"] = $record
}
$projectedLockPath = Join-Path $auditRoot 'package-lock.darwin-arm64.json'
$projectedJson = $lock | ConvertTo-Json -Depth 100
[IO.File]::WriteAllText($projectedLockPath, $projectedJson + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
Copy-Item -LiteralPath $projectedLockPath -Destination (Join-Path $staging 'package-lock.json')

$npmStdout = Join-Path $auditRoot 'npm-ci.stdout.log'
$npmStderr = Join-Path $auditRoot 'npm-ci.stderr.log'
$install = Invoke-Captured $npmCommand @('ci','--package-lock=true','--ignore-scripts','--no-audit','--no-fund') $staging $npmStdout $npmStderr
if ($install.exitCode -ne 0) { throw "D2 npm acquisition failed; see $npmStderr" }

$focusedStdout = Join-Path $auditRoot 'focused-tests.stdout.log'
$focusedStderr = Join-Path $auditRoot 'focused-tests.stderr.log'
$focused = Invoke-Captured $nodeCommand @(
    'node_modules/mocha/bin/mocha.js',
    'tests/lib/rules/preserve-caught-error.js',
    'tests/tools/config-rule.js'
) $staging $focusedStdout $focusedStderr
if ($focused.exitCode -ne 0) { throw "D2 prepared runtime fails focused tests; see $focusedStdout" }

$loadStdout = Join-Path $auditRoot 'host-bindings-load.stdout.log'
$loadStderr = Join-Path $auditRoot 'host-bindings-load.stderr.log'
$load = Invoke-Captured $nodeCommand @('-e',"require('oxc-parser');require('oxc-resolver');console.log('oxc-load-ok')") $staging $loadStdout $loadStderr
if ($load.exitCode -ne 0 -or $load.stdout.Trim() -ne 'oxc-load-ok') { throw 'D2 host OXC bindings do not load.' }

$treePath = Join-Path $auditRoot 'dependency-tree.json'
$treeStderr = Join-Path $auditRoot 'dependency-tree.stderr.log'
$tree = Invoke-Captured $npmCommand @('ls','--all','--json') $staging $treePath $treeStderr
if ($tree.exitCode -ne 0) { throw "D2 prepared dependency tree is invalid; see $treeStderr" }

$stagingNodeModules = Join-Path $staging 'node_modules'
if (-not (Test-Path -LiteralPath (Join-Path $stagingNodeModules 'mocha/bin/mocha.js') -PathType Leaf)) {
    throw 'D2 prepared runtime is missing Mocha.'
}
Move-Item -LiteralPath $stagingNodeModules -Destination $nodeModules

$bindingReceipts = foreach ($binding in $requiredBindings) {
    $packageRoot = Join-Path $nodeModules ([string]$binding.name)
    $packagePath = Join-Path $packageRoot 'package.json'
    $binaryPath = Join-Path $packageRoot ([string]$binding.binary)
    if (-not (Test-Path -LiteralPath $packagePath -PathType Leaf) -or -not (Test-Path -LiteralPath $binaryPath -PathType Leaf)) {
        throw "Missing prepared host binding: $($binding.name)"
    }
    [ordered]@{
        name = [string]$binding.name
        version = [string]$binding.version
        resolved = [string]$binding.resolved
        integrity = [string]$binding.integrity
        packageJsonSha256 = Get-Sha256 $packagePath
        binary = [string]$binding.binary
        binarySha256 = Get-Sha256 $binaryPath
    }
}

$internalLock = Join-Path $nodeModules '.package-lock.json'
$receipt = [ordered]@{
    schemaVersion = 1
    taskId = [string]$task.id
    sourceCommit = $expectedCommit
    baselineCommit = $expectedCommit
    platform = [ordered]@{ os='darwin'; arch='arm64' }
    runtime = [ordered]@{
        node = $nodeVersion
        npm = $npmVersion
        packageEngines = [string]$package.engines.node
        packageEnginesSupported = $true
    }
    lock = [ordered]@{
        sourcePath = ([string]$runtime.lockfile).Replace('\','/')
        sourceSha256 = $expectedLockSha256
        projection = 'darwin-arm64-host-optional-dependencies-only'
        projectedPath = '.scratch/matrixspec-d2-runtime-prep/package-lock.darwin-arm64.json'
        projectedSha256 = Get-Sha256 $projectedLockPath
    }
    acquisition = [ordered]@{
        performed = $true
        networkPolicy = 'explicit-network-enabled-for-npm-ci'
        registry = (& $npmCommand config get registry | Out-String).Trim()
        command = 'npm ci --package-lock=true --ignore-scripts --no-audit --no-fund'
        completedAtUtc = [DateTime]::UtcNow.ToString('o')
        stdoutPath = '.scratch/matrixspec-d2-runtime-prep/npm-ci.stdout.log'
        stderrPath = '.scratch/matrixspec-d2-runtime-prep/npm-ci.stderr.log'
    }
    prepared = [ordered]@{
        nodeModulesPath = ([string]$runtime.preparedNodeModules).Replace('\','/')
        internalLockSha256 = Get-Sha256 $internalLock
        dependencyTreePath = '.scratch/matrixspec-d2-runtime-prep/dependency-tree.json'
        dependencyTreeSha256 = Get-Sha256 $treePath
        hostBindings = @($bindingReceipts)
    }
    verification = [ordered]@{
        focusedCommand = [string]$task.validation.focusedTests[0]
        focusedExitCode = $focused.exitCode
        focusedStdoutPath = '.scratch/matrixspec-d2-runtime-prep/focused-tests.stdout.log'
        focusedStdoutSha256 = Get-Sha256 $focusedStdout
        hostBindingsLoadExitCode = $load.exitCode
        hostBindingsLoadStdoutSha256 = Get-Sha256 $loadStdout
        npmLsExitCode = $tree.exitCode
    }
}
[IO.File]::WriteAllText($receiptPath, ($receipt | ConvertTo-Json -Depth 20) + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))

[pscustomobject]@{
    valid = $true
    task = [string]$task.id
    node = $nodeVersion
    npm = $npmVersion
    packageEngines = [string]$package.engines.node
    preparedNodeModules = $nodeModules
    receipt = $receiptPath
    focusedTests = 'passed'
    hostBindings = $bindingReceipts.Count
}
