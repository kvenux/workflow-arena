Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\matrixspec-profiled\harness.ps1')
. (Join-Path $PSScriptRoot 'contract.ps1')

function Get-EvolutionContext([string]$ExperimentPath, [string]$PlanPath = '') {
    $resolvedExperiment = (Resolve-Path -LiteralPath $ExperimentPath).Path
    $experiment = Read-EvolutionJson $resolvedExperiment
    $experimentDirectory = Split-Path -Parent $resolvedExperiment
    $workspace = Resolve-EvolutionPath $experimentDirectory ([string](Get-EvolutionProperty $experiment 'workspaceRoot' '../..'))
    $taskPath = Resolve-EvolutionPath $experimentDirectory ([string](Get-EvolutionProperty $experiment 'taskPack' ''))
    $task = Read-EvolutionJson $taskPath
    $driverConfig = Get-EvolutionProperty $experiment 'driverConfig'
    $descriptorPath = Resolve-EvolutionPath $experimentDirectory ([string](Get-EvolutionProperty $driverConfig 'generationDescriptor' ''))
    $registryPath = Resolve-EvolutionPath $experimentDirectory ([string](Get-EvolutionProperty $driverConfig 'baselineRegistry' ''))
    $generationManifestPath = Resolve-EvolutionPath $experimentDirectory ([string](Get-EvolutionProperty $driverConfig 'generationManifest' ''))
    $descriptor = Read-EvolutionJson $descriptorPath
    $generationManifest = Read-EvolutionJson $generationManifestPath
    $contract = Compile-EvolutionWorkflowContract $descriptor
    $matrixRoot = Resolve-EvolutionPath $workspace ([string]$contract.source.checkout)
    $campaign = Resolve-EvolutionPath $workspace ([string](Get-EvolutionProperty $driverConfig 'campaignRoot' "campaigns/$($experiment.id)"))
    $referenceRoot = Resolve-EvolutionPath $workspace ([string](Get-EvolutionProperty (Get-EvolutionProperty $task 'assets') 'reference' ''))
    $plan = if ($PlanPath) { Read-EvolutionJson $PlanPath } else { $null }
    [pscustomobject]@{
        experimentPath=$resolvedExperiment;experimentDirectory=$experimentDirectory;workspace=$workspace
        experiment=$experiment;taskPath=$taskPath;task=$task;plan=$plan;campaign=$campaign
        descriptorPath=$descriptorPath;descriptor=$descriptor;contract=$contract
        generationManifestPath=$generationManifestPath;generationManifest=$generationManifest
        registryPath=$registryPath;registry=(Read-EvolutionJson $registryPath)
        matrixRoot=$matrixRoot;matrixCli=(Join-Path $matrixRoot 'bin\matspec.js')
        referenceRoot=$referenceRoot
        capability=[pscustomobject]@{source=[pscustomobject]@{checkout=[string]$contract.source.checkout;commit=[string]$contract.source.commit;tree=[string]$contract.source.tree}}
    }
}

function Get-EvolutionBaselineEntry($Context) {
    $taskId = [string]$Context.task.id
    $matches = @($Context.registry.tasks | Where-Object { [string]$_.taskId -eq $taskId })
    if ($matches.Count -ne 1) { throw "Baseline registry must contain exactly one entry for task '$taskId'." }
    $matches[0]
}

function Get-EvolutionGenerationBundleId($Context) {
    $generationId = [string]$Context.contract.generationId
    $manifest = Get-EvolutionProperty $Context 'generationManifest' $null
    if ($null -eq $manifest) { return $generationId }
    [string](Get-EvolutionProperty $manifest 'generationBundleId' $generationId)
}

function Assert-EvolutionRoleConfiguration($Context) {
    $config = $Context.experiment.driverConfig
    $roles = $Context.generationManifest.roles
    $bundleId = [string](Get-EvolutionProperty $Context.generationManifest 'generationBundleId' $Context.generationManifest.generationId)
    $checks = [ordered]@{
        'experiment.model' = @([string]$Context.experiment.model, [string]$roles.candidateHarness.model)
        'experiment.reasoningEffort' = @([string]$Context.experiment.reasoningEffort, [string]$roles.candidateHarness.reasoningEffort)
        'driverConfig.operatorModel' = @([string](Get-EvolutionProperty $config 'operatorModel' ''), [string]$roles.operator.model)
        'driverConfig.operatorReasoningEffort' = @([string](Get-EvolutionProperty $config 'operatorReasoningEffort' ''), [string]$roles.operator.reasoningEffort)
        'driverConfig.judgeModel' = @([string](Get-EvolutionProperty $config 'judgeModel' ''), [string]$roles.blindJudge.model)
        'driverConfig.judgeReasoningEffort' = @([string](Get-EvolutionProperty $config 'judgeReasoningEffort' ''), [string]$roles.blindJudge.reasoningEffort)
        'driverConfig.judgeReplicates' = @([string](Get-EvolutionProperty $config 'judgeReplicates' 0), [string]$roles.blindJudge.replicates)
        'driverConfig.generationBundleId' = @([string](Get-EvolutionProperty $config 'generationBundleId' $Context.generationManifest.generationId), $bundleId)
    }
    foreach ($entry in $checks.GetEnumerator()) {
        if ($entry.Value[0] -ne $entry.Value[1]) { throw "$($entry.Key) must be '$($entry.Value[1])'." }
    }
    if ([string]$Context.generationManifest.generationId -ne [string]$Context.contract.generationId) {
        throw 'Generation manifest protocol generation does not match the frozen workflow descriptor.'
    }
}

function Assert-EvolutionCodexCli {
    $command = Get-MatrixCodexExecutable
    $versionText = ([string](& $command --version 2>&1)).Trim()
    if ($LASTEXITCODE -ne 0 -or $versionText -notmatch '^codex-cli\s+(?<version>\d+\.\d+\.\d+)') {
        throw "Unsupported Codex CLI version response: $versionText"
    }
    $version = [version]$Matches.version
    if ($version -lt [version]'0.147.0') { throw "MatrixSpec evolution requires the new Codex telemetry schema (codex-cli >= 0.147.0); found $versionText" }
    $versionText
}

function Assert-EvolutionSourcePin($Context) {
    if (-not (Test-Path -LiteralPath $Context.matrixRoot -PathType Container)) { throw "Missing generation source checkout: $($Context.matrixRoot)" }
    $commit = ([string](Invoke-MatrixGit $Context.matrixRoot rev-parse HEAD)).Trim()
    $tree = ([string](Invoke-MatrixGit $Context.matrixRoot rev-parse 'HEAD^{tree}')).Trim()
    if ($commit -ne [string]$Context.contract.source.commit) { throw "Generation source commit mismatch: expected $($Context.contract.source.commit), got $commit" }
    if ($tree -ne [string]$Context.contract.source.tree) { throw "Generation source tree mismatch: expected $($Context.contract.source.tree), got $tree" }
    if (@(Invoke-MatrixGit $Context.matrixRoot remote).Count) { throw 'Generation source checkout must not expose Git remotes.' }
    if (@(Invoke-MatrixGit $Context.matrixRoot status --porcelain --untracked-files=no).Count) { throw 'Generation source tracked files are dirty.' }
    foreach ($required in @('bin\matspec.js','package-lock.json','node_modules\yaml\package.json')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Context.matrixRoot $required))) { throw "Generation runtime input is missing: $required" }
    }
}

function Assert-EvolutionSurface($Context) {
    $parent = Get-EvolutionProperty $Context.contract 'parent' $null
    if ($null -eq $parent) { return }
    $parentCommit = [string](Get-EvolutionProperty $parent 'commit' '')
    Assert-EvolutionHexPin $parentCommit 'generation parent.commit'
    $allowed = @((Get-EvolutionProperty $Context.contract.evolutionSurface 'allowedPaths' @()) | ForEach-Object { [string]$_ })
    $denied = @((Get-EvolutionProperty $Context.contract.evolutionSurface 'deniedPaths' @()) | ForEach-Object { [string]$_ })
    if (-not $allowed.Count) { throw 'A descendant generation must declare evolutionSurface.allowedPaths.' }
    $null = Invoke-MatrixGit -Repository $Context.matrixRoot -Arguments @('cat-file','-e',"$parentCommit^{commit}")
    $changed = @(Invoke-MatrixGit $Context.matrixRoot diff --name-only $parentCommit ([string]$Context.contract.source.commit))
    $deniedChanges = @($changed | Where-Object {
        $path = ([string]$_).Replace('\','/')
        @($denied | Where-Object { $path -like $_ }).Count -gt 0
    })
    if ($deniedChanges.Count) { throw "Generation changed denied paths: $($deniedChanges -join ', ')" }
    $outside = @($changed | Where-Object {
        $path = ([string]$_).Replace('\','/')
        -not @($allowed | Where-Object { $path -like $_ }).Count
    })
    if ($outside.Count) { throw "Generation changed paths outside the evolution surface: $($outside -join ', ')" }
}

function Assert-EvolutionBaselineRegistry($Context) {
    if ([int](Get-EvolutionProperty $Context.registry 'schemaVersion' 0) -ne 1) { throw 'baseline registry schemaVersion must be 1.' }
    $expected = [int](Get-EvolutionProperty $Context.registry 'expectedTaskCount' 0)
    $entries = @($Context.registry.tasks)
    if ($expected -ne 8 -or $entries.Count -ne $expected) { throw "Formal baseline registry must contain exactly 8 tasks; expectedTaskCount=$expected entries=$($entries.Count)." }
    $ids = @($entries | ForEach-Object { [string]$_.taskId })
    if (@($ids | Sort-Object -Unique).Count -ne $entries.Count) { throw 'Formal baseline registry contains duplicate task ids.' }
    foreach ($entry in $entries) {
        $taskId = [string](Get-EvolutionProperty $entry 'taskId' '')
        $taskPackRelative = [string](Get-EvolutionProperty $entry 'taskPack' '')
        if (-not $taskId -or -not $taskPackRelative) { throw 'Formal baseline registry contains an incomplete task entry.' }
        $taskPackPath = Resolve-EvolutionPath $Context.workspace $taskPackRelative
        $registeredTask = Read-EvolutionJson $taskPackPath
        if ([string]$registeredTask.id -ne $taskId) { throw "Baseline registry taskPack identity mismatch for $taskId." }
        $code = Get-EvolutionProperty $entry 'codeBaseline'
        $baselineCommit = [string](Get-EvolutionProperty $code 'commit' '')
        $baselineCheckout = [string](Get-EvolutionProperty $code 'checkout' '')
        if ($baselineCommit -ne [string]$registeredTask.baseline.commit -or $baselineCheckout -ne [string]$registeredTask.baseline.checkout) {
            throw "Baseline registry code baseline metadata mismatch for $taskId."
        }
        $bootstrap = Get-EvolutionProperty $entry 'bootstrap'
        if ([string](Get-EvolutionProperty $bootstrap 'model' '') -ne 'gpt-5.6-luna' -or
            [string](Get-EvolutionProperty $bootstrap 'reasoningEffort' '') -ne 'xhigh') {
            throw "Baseline registry bootstrap provenance mismatch for $taskId."
        }
        $review = Get-EvolutionProperty $entry 'humanReview'
        if ([string](Get-EvolutionProperty $review 'status' '') -ne 'approved' -or
            [string]::IsNullOrWhiteSpace([string](Get-EvolutionProperty $review 'approvedBy' '')) -or
            [string]::IsNullOrWhiteSpace([string](Get-EvolutionProperty $review 'approvedAtUtc' ''))) {
            throw "Full baseline for $taskId is not human-approved with complete provenance."
        }
        $approvedAt = [DateTimeOffset]::MinValue
        if (-not [DateTimeOffset]::TryParse([string]$review.approvedAtUtc,[ref]$approvedAt)) { throw "Invalid baseline approval timestamp for $taskId." }
        foreach ($name in @('spec','design')) {
            $document = Get-EvolutionProperty (Get-EvolutionProperty $entry 'documents') $name
            $relative = [string](Get-EvolutionProperty $document 'path' '')
            $expectedHash = [string](Get-EvolutionProperty $document 'sha256' '')
            $path = Resolve-EvolutionPath (Split-Path -Parent $Context.registryPath) $relative
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing approved full baseline $name for $taskId`: $path" }
            if ($expectedHash -notmatch '^[a-f0-9]{64}$') { throw "Approved full baseline $name for $taskId has no valid sha256." }
            $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($actual -ne $expectedHash) { throw "Approved full baseline $name hash mismatch for $taskId." }
        }
    }
    Get-EvolutionBaselineEntry $Context
}

function Invoke-MatrixEvolutionValidate {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-EvolutionContext $ExperimentPath
    Assert-EvolutionRoleConfiguration $context
    $codexVersion = Assert-EvolutionCodexCli
    Assert-EvolutionSourcePin $context
    Assert-EvolutionSurface $context
    $null = Assert-EvolutionBaselineRegistry $context
    $null = Assert-EvolutionRustRuntimeReady $context
    [pscustomobject][ordered]@{
        valid=$true;driver='matrixspec-evolution';generationId=[string]$context.contract.generationId
        contractSha256=[string]$context.contract.canonicalSha256;workflowSha256=[string]$context.contract.workflowSha256
        task=[string]$context.task.id;baselineApproved=$true;codexVersion=$codexVersion
    }
}

function Install-EvolutionCapability($Context,$Paths,$Row) {
    $gitignore = Join-Path $Paths.worktree '.gitignore'
    $before = if (Test-Path -LiteralPath $gitignore -PathType Leaf) { [IO.File]::ReadAllBytes($gitignore) } else { $null }
    $stdout = Join-Path $Paths.evidence 'matspec-init.stdout.txt'
    $stderr = Join-Path $Paths.evidence 'matspec-init.stderr.txt'
    $environment = @{MATSPEC_LANG='en';MATSPEC_NPM_REGISTRY='http://127.0.0.1:9'}
    $result = Invoke-MatrixProcess -Executable (Get-Command node -ErrorAction Stop).Source -Arguments @($Context.matrixCli,'init',$Paths.worktree,'--integration','codex','--lang','en','--no-template-update','--json') -WorkingDirectory $Paths.worktree -StdoutPath $stdout -StderrPath $stderr -TimeoutMinutes 10 -Environment $environment
    if ($result.timedOut -or $result.exitCode -ne 0) { throw 'MatrixSpec generation capability init failed.' }
    if ($null -eq $before) { if (Test-Path -LiteralPath $gitignore) { Remove-Item -LiteralPath $gitignore } }
    else { [IO.File]::WriteAllBytes($gitignore,$before) }
    New-ArenaCommandWrapper -Directory (Join-Path $Paths.worktree '.experiment-bin') -Name 'matspec' -Executable (Get-Command node -ErrorAction Stop).Source -PrefixArguments @($Context.matrixCli) | Out-Null
    $exclude = ([string](Invoke-MatrixGit $Paths.worktree rev-parse --path-format=absolute --git-path info/exclude)).Trim()
    if (-not (Test-Path -LiteralPath $exclude)) { New-Item -ItemType File -Force -Path $exclude | Out-Null }
    foreach ($item in @('/.agents/','/.experiment-bin/','/.experiment-capability.json','/.matspec-cli/','/matspec/')) {
        if ($item -notin @(Get-Content -LiteralPath $exclude -ErrorAction SilentlyContinue)) { $item | Add-Content -LiteralPath $exclude -Encoding utf8NoBOM }
    }
    Write-EvolutionJson (Join-Path $Paths.worktree '.experiment-capability.json') ([ordered]@{
        schemaVersion=1;generationId=[string]$Context.contract.generationId;sourceCommit=[string]$Context.contract.source.commit
        sourceTree=[string]$Context.contract.source.tree;contractSha256=[string]$Context.contract.canonicalSha256;installedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
}

function Install-EvolutionFullBaseline($Context,$Paths) {
    $entry = Get-EvolutionBaselineEntry $Context
    $targetRoot = Join-Path $Paths.worktree 'matspec\specs'
    [IO.Directory]::CreateDirectory($targetRoot) | Out-Null
    $record = [ordered]@{schemaVersion=1;taskId=[string]$Context.task.id;documents=[ordered]@{}}
    foreach ($name in @('spec','design')) {
        $document = Get-EvolutionProperty (Get-EvolutionProperty $entry 'documents') $name
        $source = Resolve-EvolutionPath (Split-Path -Parent $Context.registryPath) ([string]$document.path)
        $target = Join-Path $targetRoot "$name.md"
        Copy-Item -LiteralPath $source -Destination $target -Force
        $record.documents[$name] = [ordered]@{path="matspec/specs/$name.md";sha256=(Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()}
    }
    Write-EvolutionJson (Join-Path $Paths.evidence 'full-baseline.json') $record
}

function Invoke-EvolutionFocusedPreflight($Context,$Paths) {
    $preflightRoot = Join-Path $Paths.evidence 'prepare-focused-preflight'
    [IO.Directory]::CreateDirectory($preflightRoot) | Out-Null
    $preflightPaths = [pscustomobject]@{worktree=$Paths.worktree;evidence=$preflightRoot}
    $declaredChecks = Get-EvolutionProperty $Context.task.validation 'prepareChecks' $null
    $commands = @()
    if ($null -eq $declaredChecks) { $commands = @($Context.task.validation.focusedTests) }
    else { $commands = @($declaredChecks) }
    if (-not $commands.Count) { throw 'EVOLUTION_INFRA: no Prepare runtime checks are declared.' }
    $results = @(Invoke-MatrixFocusedTests $Context $preflightPaths $commands)
    $passed = $results.Count -gt 0 -and (Test-MatrixFocusedTestsPassed $results)
    $receipt = [ordered]@{
        schemaVersion=1;commands=$commands;results=$results
        passed=$passed;checkedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    Write-EvolutionJson (Join-Path $Paths.evidence 'prepare-focused-preflight.json') $receipt
    if (-not $passed) { throw 'EVOLUTION_INFRA: focused command preflight failed in the final run worktree.' }
    [pscustomobject]$receipt
}

function Invoke-EvolutionCapturedProcess([string]$Executable,[string[]]$Arguments,[hashtable]$Environment) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $Executable
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($argument in $Arguments) { $null = $info.ArgumentList.Add($argument) }
    foreach ($entry in $Environment.GetEnumerator()) { $info.Environment[[string]$entry.Key] = [string]$entry.Value }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $info
    if (-not $process.Start()) { throw "Could not start prepared runtime executable: $Executable" }
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    [pscustomobject]@{exitCode=$process.ExitCode;stdout=$stdout;stderr=$stderr}
}

function Get-EvolutionRustRuntime($Context) {
    $runtime = Get-EvolutionProperty $Context.task 'runtime' $null
    Get-EvolutionProperty $runtime 'rust' $null
}

function Get-EvolutionRustExecutable([string]$Directory,[string]$Name) {
    Join-Path $Directory $(if ($IsWindows) { "$Name.exe" } else { $Name })
}

function Assert-EvolutionRustRuntimeReady($Context) {
    $rust = Get-EvolutionRustRuntime $Context
    if ($null -eq $rust) { return $null }

    $version = [string](Get-EvolutionProperty $rust 'version' '')
    if ($version -ne '1.88.0') { throw "EVOLUTION_INFRA: D5/D7 require prepared Rust 1.88.0; declared '$version'." }
    $root = Resolve-EvolutionPath $Context.workspace ([string](Get-EvolutionProperty $rust 'target' ''))
    $receiptPath = Resolve-EvolutionPath $Context.workspace ([string](Get-EvolutionProperty $rust 'receipt' ''))
    $cargoHome = Join-Path $root 'cargo-home'
    $rustupHome = Join-Path $root 'rustup-home'
    $cargoProxy = Get-EvolutionRustExecutable (Join-Path $cargoHome 'bin') 'cargo'
    if (-not (Test-Path -LiteralPath $cargoProxy -PathType Leaf)) {
        throw "EVOLUTION_INFRA: prepared Rust 1.88.0 cargo executable is missing: $cargoProxy"
    }
    if (-not (Test-Path -LiteralPath $receiptPath -PathType Leaf)) {
        throw "EVOLUTION_INFRA: prepared Rust runtime receipt is missing: $receiptPath"
    }
    $toolchainsRoot = Join-Path $rustupHome 'toolchains'
    $toolchains = @(if (Test-Path -LiteralPath $toolchainsRoot -PathType Container) {
        Get-ChildItem -LiteralPath $toolchainsRoot -Directory -Filter "$version-*"
    })
    if ($toolchains.Count -ne 1) { throw "EVOLUTION_INFRA: prepared Rust 1.88.0 toolchain is missing or ambiguous under $toolchainsRoot" }
    $cargo = Get-EvolutionRustExecutable (Join-Path $toolchains[0].FullName 'bin') 'cargo'
    $rustc = Get-EvolutionRustExecutable (Join-Path $toolchains[0].FullName 'bin') 'rustc'
    if (-not (Test-Path -LiteralPath $cargo -PathType Leaf) -or -not (Test-Path -LiteralPath $rustc -PathType Leaf)) {
        throw 'EVOLUTION_INFRA: prepared Rust 1.88.0 cargo/rustc toolchain binaries are incomplete.'
    }

    $lockPath = Join-Path (Resolve-EvolutionPath $Context.workspace ([string]$Context.task.baseline.checkout)) 'Cargo.lock'
    $expectedLock = [string](Get-EvolutionProperty $rust 'cargoLockSha256' '')
    if ($expectedLock -notmatch '^[a-f0-9]{64}$' -or -not (Test-Path -LiteralPath $lockPath -PathType Leaf)) {
        throw "EVOLUTION_INFRA: prepared Rust runtime has no valid Cargo.lock binding for $($Context.task.id)."
    }
    $actualLock = (Get-FileHash -LiteralPath $lockPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualLock -ne $expectedLock) { throw "EVOLUTION_INFRA: Cargo.lock hash mismatch for $($Context.task.id)." }

    $receipt = Read-EvolutionJson $receiptPath
    $taskReceipt = @($receipt.tasks | Where-Object { [string]$_.taskId -eq [string]$Context.task.id })
    if ([int](Get-EvolutionProperty $receipt 'schemaVersion' 0) -ne 1 -or
        [string](Get-EvolutionProperty $receipt.runtime 'version' '') -ne $version -or
        $taskReceipt.Count -ne 1 -or [string]$taskReceipt[0].cargoLockSha256 -ne $actualLock -or
        -not [bool](Get-EvolutionProperty $taskReceipt[0] 'lockedDependenciesReady' $false)) {
        throw "EVOLUTION_INFRA: prepared Rust runtime receipt does not close locked dependencies for $($Context.task.id)."
    }
    $cargoHash = (Get-FileHash -LiteralPath $cargo -Algorithm SHA256).Hash.ToLowerInvariant()
    $rustcHash = (Get-FileHash -LiteralPath $rustc -Algorithm SHA256).Hash.ToLowerInvariant()
    if ([string]$receipt.runtime.cargoSha256 -ne $cargoHash -or [string]$receipt.runtime.rustcSha256 -ne $rustcHash) {
        throw 'EVOLUTION_INFRA: prepared Rust runtime binary hashes differ from the readiness receipt.'
    }
    $environment = Get-MatrixTaskRuntimeEnvironment $Context $Context.workspace
    $cargoVersion = Invoke-EvolutionCapturedProcess $cargo @('--version') $environment
    $rustcVersion = Invoke-EvolutionCapturedProcess $rustc @('--version') $environment
    if ($cargoVersion.exitCode -ne 0 -or $cargoVersion.stdout.Trim() -notmatch '^cargo 1\.88\.0\b' -or
        $rustcVersion.exitCode -ne 0 -or $rustcVersion.stdout.Trim() -notmatch '^rustc 1\.88\.0\b') {
        throw 'EVOLUTION_INFRA: prepared Rust runtime version check failed; expected cargo/rustc 1.88.0.'
    }
    [pscustomobject]@{
        version=$version;root=$root;receiptPath=$receiptPath;cargo=$cargo;rustc=$rustc
        cargoSha256=$cargoHash;rustcSha256=$rustcHash;cargoLockSha256=$actualLock
    }
}

function Invoke-EvolutionRustReadinessPreflight($Context) {
    $runtime = Assert-EvolutionRustRuntimeReady $Context
    if ($null -eq $runtime) { return $null }
    $commands = @((Get-EvolutionProperty $Context.task.validation 'prepareChecks' @()))
    if (-not $commands.Count) { throw "EVOLUTION_INFRA: Rust task $($Context.task.id) has no locked offline Prepare check." }

    $readinessId = '{0}-{1}' -f ([string]$Context.task.id),([guid]::NewGuid().ToString('N'))
    $evidence = Join-Path $Context.campaign "state\rust-runtime-readiness\$readinessId"
    $checkout = Join-Path $Context.workspace ".scratch\rust-runtime-readiness\$readinessId"
    [IO.Directory]::CreateDirectory($evidence) | Out-Null
    try {
        $baseline = Resolve-EvolutionPath $Context.workspace ([string]$Context.task.baseline.checkout)
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $checkout
        if ($LASTEXITCODE -ne 0) { throw "EVOLUTION_INFRA: could not create Rust readiness checkout for $($Context.task.id)." }
        Invoke-MatrixGit $checkout remote remove origin | Out-Null
        Assert-MatrixFrozenGit $checkout ([string]$Context.task.baseline.commit) | Out-Null
        $paths = [pscustomobject]@{worktree=$checkout;evidence=$evidence}
        $results = @(Invoke-MatrixFocusedTests $Context $paths $commands)
        $passed = $results.Count -gt 0 -and (Test-MatrixFocusedTestsPassed $results)
        $target = Join-Path $checkout 'target'
        $receipt = [ordered]@{
            schemaVersion=1;taskId=[string]$Context.task.id;runtimeVersion=[string]$runtime.version
            cargoSha256=[string]$runtime.cargoSha256;rustcSha256=[string]$runtime.rustcSha256
            cargoLockSha256=[string]$runtime.cargoLockSha256;commands=$commands;results=$results
            cargoNetOffline=$true;cargoTargetDir=$target;targetWithinCheckout=(Test-ArenaPathWithin $target $checkout)
            passed=$passed;checkedAtUtc=[DateTime]::UtcNow.ToString('o')
        }
        Write-EvolutionJson (Join-Path $evidence 'rust-runtime-readiness.json') $receipt
        if (-not $passed) {
            throw "EVOLUTION_INFRA: prepared Rust 1.88.0 cache cannot satisfy the locked offline Prepare check for $($Context.task.id)."
        }
        [pscustomobject]$receipt
    }
    finally {
        if (Test-Path -LiteralPath $checkout) { Remove-Item -LiteralPath $checkout -Recurse -Force }
    }
}

function Get-EvolutionAttemptKey([string]$RunId,[int]$Attempt) {
    if ($Attempt -lt 1) { throw 'Attempt must be positive.' }
    "$RunId-attempt-$('{0:d2}' -f $Attempt)"
}

function Get-EvolutionAttemptRecords($Context,[string]$RunId) {
    $root = Join-Path $Context.campaign 'runs'
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { return @() }
    $records = [Collections.Generic.List[object]]::new()
    foreach ($directory in @(Get-ChildItem -LiteralPath $root -Directory -Filter "$RunId-attempt-*" -ErrorAction SilentlyContinue)) {
        if ($directory.Name -notmatch '-attempt-(?<attempt>[0-9]+)$') { continue }
        $attempt = [int]$Matches.attempt
        $statePath = Join-Path $directory.FullName 'state.json'
        if (Test-Path -LiteralPath $statePath -PathType Leaf) {
            $records.Add([pscustomobject]@{attempt=$attempt;physicalRunId=$directory.Name;state=(Read-EvolutionJson $statePath)})
            continue
        }
        if (Test-Path -LiteralPath (Join-Path $directory.FullName 'attempt-preparation.json') -PathType Leaf) { continue }
        if (@(Get-ChildItem -LiteralPath $directory.FullName -Force -ErrorAction SilentlyContinue).Count) {
            throw "EVOLUTION_INFRA: orphan attempt evidence requires append-only recovery: $($directory.Name)"
        }
    }
    @($records | Sort-Object attempt)
}

function Get-EvolutionAttemptDecision($Records,[bool]$Resume) {
    $records = @($Records | Sort-Object attempt)
    $selected = @($records | Where-Object { [string](Get-EvolutionProperty $_ 'validity' $_.state.validity) -eq 'valid_behavior' } | Select-Object -First 1)
    if ($selected.Count) { return [pscustomobject]@{action='return';attempt=[int]$selected[0].attempt;record=$selected[0]} }
    if (-not $records.Count) { return [pscustomobject]@{action='new';attempt=1;record=$null} }
    $last = $records[-1]
    if ([string](Get-EvolutionProperty $last 'validity' $last.state.validity) -eq 'infrastructure_invalid') {
        if ($Resume) { return [pscustomobject]@{action='new';attempt=([int]$last.attempt + 1);record=$last} }
        return [pscustomobject]@{action='return';attempt=[int]$last.attempt;record=$last}
    }
    if ([string]$last.state.status -in @('completed','failed','timed_out')) { return [pscustomobject]@{action='return';attempt=[int]$last.attempt;record=$last} }
    [pscustomobject]@{action='resume';attempt=[int]$last.attempt;record=$last}
}

function Get-EvolutionClassificationCorrection($Context,[string]$PhysicalRunId) {
    $path = Join-Path $Context.campaign "state\classification-corrections\$PhysicalRunId.json"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    $correction = Read-EvolutionJson $path
    if ([string]$correction.physicalRunId -ne $PhysicalRunId -or [string]$correction.validity -ne 'infrastructure_invalid' -or
        [string]::IsNullOrWhiteSpace([string]$correction.reason)) {
        throw "EVOLUTION_INFRA: malformed classification correction: $PhysicalRunId"
    }
    $correction
}

function Write-EvolutionPreparationFailureState($Context,$Row,[int]$Attempt,[Exception]$Exception) {
    $physicalRunId = Get-EvolutionAttemptKey ([string]$Row.runId) $Attempt
    $paths = Get-MatrixRunPaths $Context $physicalRunId
    [IO.Directory]::CreateDirectory($paths.evidence) | Out-Null
    $statePath = Join-Path $paths.evidence 'state.json'
    if (Test-Path -LiteralPath $statePath -PathType Leaf) { return Read-EvolutionJson $statePath }
    $classification = Get-EvolutionOutcomeClassification 'infrastructure_invalid'
    Write-EvolutionRunState $Context $paths $Row $Attempt $physicalRunId $classification '' '' ([DateTime]::UtcNow) $Exception.Message
}

function Install-EvolutionTaskRuntimeAssets($Context,$Paths,[string]$SourceCheckout) {
    $assets = Get-EvolutionProperty $Context.task 'assets' $null
    $runtimeVersion = [string](Get-EvolutionProperty $assets 'runtimeVersion' '')
    $versionSource = if ($runtimeVersion) {
        Resolve-EvolutionPath $Context.workspace $runtimeVersion
    }
    else {
        Join-Path $SourceCheckout 'src\_pytest\_version.py'
    }
    $versionTarget = Join-Path $Paths.worktree 'src\_pytest\_version.py'
    if ($runtimeVersion -and -not (Test-Path -LiteralPath $versionSource -PathType Leaf)) {
        throw "EVOLUTION_INFRA: declared runtimeVersion asset is missing: $runtimeVersion"
    }
    if ((Test-Path -LiteralPath $versionSource -PathType Leaf) -and -not (Test-Path -LiteralPath $versionTarget)) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $versionTarget)) | Out-Null
        Copy-Item -LiteralPath $versionSource -Destination $versionTarget
    }
}

function Initialize-EvolutionAttempt($Context,$Row,[int]$Attempt) {
    $physicalRunId = Get-EvolutionAttemptKey ([string]$Row.runId) $Attempt
    $paths = Get-MatrixRunPaths $Context $physicalRunId
    $attemptPreparationPath = Join-Path $paths.evidence 'attempt-preparation.json'
    if ($null -ne (Get-EvolutionRustRuntime $Context) -and
        -not (Test-Path -LiteralPath $attemptPreparationPath -PathType Leaf) -and
        -not [bool](Get-EvolutionProperty $Context 'rustReadinessComplete' $false)) {
        $null = Invoke-EvolutionRustReadinessPreflight $Context
        $Context | Add-Member -NotePropertyName rustReadinessComplete -NotePropertyValue $true -Force
    }
    $baseline = Resolve-EvolutionPath $Context.workspace ([string]$Context.task.baseline.checkout)
    $baselineCommit = [string]$Context.task.baseline.commit
    $auth = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex/auth.json'
    [IO.Directory]::CreateDirectory($paths.evidence) | Out-Null
    [IO.Directory]::CreateDirectory((Split-Path -Parent $paths.base)) | Out-Null
    [IO.Directory]::CreateDirectory((Split-Path -Parent $paths.worktree)) | Out-Null
    if (-not (Test-Path -LiteralPath $paths.base)) {
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $paths.base
        if ($LASTEXITCODE -ne 0) { throw "Failed to clone run base: $physicalRunId" }
        Invoke-MatrixGit $paths.base remote remove origin | Out-Null
        Invoke-MatrixGit $paths.base config core.autocrlf false | Out-Null
    }
    Assert-MatrixFrozenGit $paths.base $baselineCommit | Out-Null
    if (-not (Test-Path -LiteralPath $paths.worktree)) {
        & git -C $paths.base worktree add -b $physicalRunId $paths.worktree $baselineCommit
        if ($LASTEXITCODE -ne 0) { throw "Failed to create run worktree: $physicalRunId" }
    }
    Assert-MatrixFrozenGit $paths.worktree $baselineCommit -AllowDirty | Out-Null

    if (Test-Path -LiteralPath $attemptPreparationPath -PathType Leaf) {
        $prepared = Read-EvolutionJson $attemptPreparationPath
        if ([string]$prepared.physicalRunId -ne $physicalRunId -or [int]$prepared.attempt -ne $Attempt -or
            [string]$prepared.baselineCommit -ne $baselineCommit -or [string]$prepared.contractSha256 -ne [string]$Context.contract.canonicalSha256 -or
            -not [bool]$prepared.focusedPreflightPassed) {
            throw "EVOLUTION_INFRA: attempt preparation receipt drifted: $physicalRunId"
        }
        return [pscustomobject]@{physicalRunId=$physicalRunId;paths=$paths;attempt=$Attempt}
    }
    $candidateLogs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-*-turn-*.jsonl' -File -ErrorAction SilentlyContinue)
    if ($candidateLogs.Count) { throw "EVOLUTION_INFRA: attempt has Candidate evidence but no preparation receipt: $physicalRunId" }

    $worktreeNodeModules = Join-Path $paths.worktree 'node_modules'
    $baselineNodeModules = Join-Path $baseline 'node_modules'
    if ((Test-Path -LiteralPath $baselineNodeModules -PathType Container) -and -not (Test-Path -LiteralPath $worktreeNodeModules)) {
        New-ArenaDirectoryLink -Path $worktreeNodeModules -Target $baselineNodeModules | Out-Null
    }
    $sourceCheckout = Resolve-EvolutionPath $Context.workspace ([string]$Context.task.source.checkout)
    $sourceNodeModules = Join-Path $sourceCheckout 'node_modules'
    if ((Test-Path -LiteralPath $sourceNodeModules -PathType Container) -and -not (Test-Path -LiteralPath $worktreeNodeModules)) {
        New-ArenaDirectoryLink -Path $worktreeNodeModules -Target $sourceNodeModules | Out-Null
    }
    $runtime = Get-EvolutionProperty $Context.task 'runtime' $null
    foreach ($link in @(Get-EvolutionProperty $runtime 'links' @())) {
        if (([string]$link.path).Replace('\','/') -in @('.venv','./.venv','venv')) { continue }
        $linkPath = Join-Path $paths.worktree ([string]$link.path)
        $target = Resolve-EvolutionPath $Context.workspace ([string]$link.target)
        if (-not (Test-Path -LiteralPath $linkPath)) { New-ArenaDirectoryLink -Path $linkPath -Target $target | Out-Null }
    }
    Install-EvolutionTaskRuntimeAssets $Context $paths $sourceCheckout
    if ($null -ne $runtime -and $null -ne (Get-Command Initialize-MatrixPythonRuntime -ErrorAction SilentlyContinue)) {
        $null = Initialize-MatrixPythonRuntime $Context $paths $runtime $baseline
    }
    foreach ($actor in @('candidate','validator','reviewer')) {
        Initialize-MatrixCodexHome (Join-Path $paths.homeRoot $actor) $auth ([string]$Context.experiment.model) ([string]$Context.experiment.reasoningEffort)
    }
    Initialize-MatrixCodexHome (Join-Path $paths.homeRoot 'operator') $auth ([string]$Context.experiment.driverConfig.operatorModel) ([string]$Context.experiment.driverConfig.operatorReasoningEffort)
    $capabilityPath = Join-Path $paths.worktree '.experiment-capability.json'
    if (-not (Test-Path -LiteralPath $capabilityPath -PathType Leaf)) { Install-EvolutionCapability $Context $paths $Row }
    else {
        $capability = Read-EvolutionJson $capabilityPath
        if ([string]$capability.contractSha256 -ne [string]$Context.contract.canonicalSha256) { throw "EVOLUTION_INFRA: installed capability contract drifted: $physicalRunId" }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $paths.evidence 'full-baseline.json') -PathType Leaf)) { Install-EvolutionFullBaseline $Context $paths }
    $preflight = Invoke-EvolutionFocusedPreflight $Context $paths
    Write-EvolutionJson $attemptPreparationPath ([ordered]@{
        schemaVersion=1;physicalRunId=$physicalRunId;attempt=$Attempt;baselineCommit=$baselineCommit
        contractSha256=[string]$Context.contract.canonicalSha256;focusedPreflightPassed=[bool]$preflight.passed
        preparedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
    [pscustomobject]@{physicalRunId=$physicalRunId;paths=$paths;attempt=$Attempt}
}

function Invoke-MatrixEvolutionPrepare {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $null = Invoke-MatrixEvolutionValidate @PSBoundParameters
    $context = Get-EvolutionContext $ExperimentPath $PlanPath
    $baseline = Resolve-EvolutionPath $context.workspace ([string]$context.task.baseline.checkout)
    Assert-MatrixFrozenGit $baseline ([string]$context.task.baseline.commit) | Out-Null
    if (-not (Test-Path -LiteralPath $context.referenceRoot -PathType Container)) { throw 'Missing Ground Truth reference checkout.' }
    if ($null -ne (Get-EvolutionRustRuntime $context)) {
        $null = Invoke-EvolutionRustReadinessPreflight $context
        $context | Add-Member -NotePropertyName rustReadinessComplete -NotePropertyValue $true -Force
    }
    Copy-MatrixTaskAssets $context
    [IO.Directory]::CreateDirectory((Join-Path $context.campaign 'state')) | Out-Null
    Write-EvolutionJson (Join-Path $context.campaign 'state\workflow-contract.json') $context.contract
    Copy-Item -LiteralPath $context.descriptorPath -Destination (Join-Path $context.campaign 'state\generation-descriptor.json') -Force
    Copy-Item -LiteralPath $context.generationManifestPath -Destination (Join-Path $context.campaign 'state\generation-manifest.json') -Force
    foreach ($row in @($context.plan.rows)) {
        $records = @(Get-EvolutionAttemptRecords $context ([string]$row.runId) | ForEach-Object { Get-EvolutionEffectiveAttempt $context $_ })
        $decision = Get-EvolutionAttemptDecision $records $Resume
        if ([string]$decision.action -eq 'return') {
            if ([string]$decision.record.state.validity -eq 'infrastructure_invalid' -and -not $Resume) {
                throw "EVOLUTION_INFRA: $($row.runId) has an infrastructure-invalid attempt; pass -Resume to create a replacement attempt."
            }
            continue
        }
        $attempt = [int]$decision.attempt
        try { $null = Initialize-EvolutionAttempt $context $row $attempt }
        catch {
            $null = Write-EvolutionPreparationFailureState $context $row $attempt $_.Exception
            throw
        }
    }
    Write-EvolutionJson (Join-Path $context.campaign 'state\preparation.json') ([ordered]@{
        schemaVersion=1;generationId=[string]$context.contract.generationId
        generationBundleId=(Get-EvolutionGenerationBundleId $context)
        contractSha256=[string]$context.contract.canonicalSha256
        preparedAtUtc=[DateTime]::UtcNow.ToString('o');runs=@($context.plan.rows.runId)
    })
    [pscustomobject]@{action='Prepare';campaign=$context.campaign;runs=@($context.plan.rows).Count;status='complete'}
}

function Copy-EvolutionContextWithModel($Context, [string]$Model, [string]$Effort) {
    $copy = $Context | ConvertTo-Json -Depth 30 | ConvertFrom-Json
    $copy.experiment.model = $Model
    $copy.experiment.reasoningEffort = $Effort
    $copy
}

function Assert-EvolutionCliIdentity($Payload, [string]$ChangeId, [string]$FlowId = '') {
    if ($null -eq $Payload -or -not [bool](Get-EvolutionProperty $Payload 'ok' $false)) { throw 'MatrixSpec CLI did not return an ok payload.' }
    $returnedChange = [string](Get-EvolutionProperty $Payload 'change' '')
    if ($returnedChange -and $returnedChange -ne $ChangeId) { throw "MatrixSpec returned the wrong change: $returnedChange" }
    $returnedFlow = [string](Get-EvolutionProperty $Payload 'flowId' '')
    if ($FlowId -and $returnedFlow -and $returnedFlow -ne $FlowId) { throw "MatrixSpec returned the wrong flow: $returnedFlow" }
}

function Get-EvolutionActiveState($Context,$Paths,[string]$ChangeId) {
    $path = Join-Path $Paths.worktree "matspec\changes\$ChangeId\.matspec-state.json"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing MatrixSpec state for exact change: $ChangeId" }
    Read-EvolutionJson $path
}

function Get-EvolutionCurrentStage($Context,$Paths,[string]$ChangeId,[string]$FlowId,[string]$ExpectedKey,[int]$Index) {
    $candidateHome = Join-Path $Paths.homeRoot 'candidate'
    $go = Invoke-MatrixCli $Context $Paths.worktree $candidateHome @('go',$ChangeId,'--json') $Paths.evidence ("go-{0:d2}-{1}" -f ($Index + 1),$ExpectedKey) 10 $true
    Assert-EvolutionCliIdentity $go.payload $ChangeId $FlowId
    if ([string](Get-EvolutionProperty $go.payload 'nextAction' '') -eq 'review' -and $ExpectedKey -eq 'review') {
        $entry = Invoke-MatrixCli $Context $Paths.worktree $candidateHome @('review',$ChangeId,'--json') $Paths.evidence 'review-entry' 10 $true
        Assert-EvolutionCliIdentity $entry.payload $ChangeId $FlowId
        $go = Invoke-MatrixCli $Context $Paths.worktree $candidateHome @('go',$ChangeId,'--json') $Paths.evidence 'go-review-after-entry' 10 $true
        Assert-EvolutionCliIdentity $go.payload $ChangeId $FlowId
    }
    $stage = Get-EvolutionProperty $go.payload 'stage' $null
    if ($null -eq $stage -or [string]$stage.key -ne $ExpectedKey) {
        throw "Expected MatrixSpec stage '$ExpectedKey', got '$([string](Get-EvolutionProperty $stage 'key' ''))'."
    }
    [pscustomobject]@{command=$go;payload=$go.payload;stage=$stage}
}

function New-EvolutionStagePrompt($Context,$StagePayload,[string]$Handler,[string]$Task,[string]$ChangeId) {
    $stageJson = $StagePayload | ConvertTo-Json -Depth 20
    $stageKeys = @($Context.contract.workflow.stages | ForEach-Object { [string]$_.key })
    $implementationIndex = [array]::IndexOf($stageKeys,'implementation')
    $implementationBackTargets = if ($implementationIndex -gt 0) { @($stageKeys[0..($implementationIndex - 1)]) -join ', ' } else { '' }
    $actorRule = switch ($Handler) {
        'validation' { 'Act as the independent Validator. Produce only the current validation artifact; do not modify product code.' }
        'implementation' { @"
Act as the implementation Candidate. Read the current stage.inputs and account only for confirmed public observable obligations relevant to this change. Proposal owns scope, non-goals, and confirmed decisions. Delta-spec and the affected full spec own public locations or entry points, names, signatures or data shapes, defaults, allowed values, error behavior, and compatibility boundaries. Tasks must carry those obligations without narrowing them. Delta-design supplies implementation context; purely internal design details are not public obligations by themselves.

Implement and verify the product change. Execute the native tasks.md plan and mark every implementation task done. Before declaring ready, compare each relevant obligation with the implementation and verification evidence. If code, tests, or evidence are missing, continue modifying and testing in this execution; never end with `blocked: implementation` and do not mark a task blocked as a readiness shortcut.
"@ }
        'review' { 'Act as the independent Reviewer. Inspect the confirmed workflow artifacts, product diff, and verification evidence. Write Decision: Approved only when the implementation satisfies the confirmed documents; otherwise write Decision: Changes Required.' }
        default { 'Act as the MatrixSpec document-stage Candidate. Produce only the current stage artifact.' }
    }
    $terminal = if ($Handler -eq 'implementation') {
        @"
There are only two legal readiness results.

When every relevant obligation is implemented and has verification evidence, end with this compact form:
IMPLEMENTATION_READINESS:
- <obligation> -> <implementation evidence> -> <verification evidence>
MATSPEC_READINESS_READY
MATSPEC_STAGE_READY

Only when confirmed documents are missing, ambiguous, conflicting, or tasks omit an explicit upstream obligation, end with:
IMPLEMENTATION_READINESS:
- <unresolved document obligation>
MATSPEC_READINESS_BACK: <earlier-stage-key>

The back target must be one of: $implementationBackTargets. Do not emit MATSPEC_STAGE_READY for back, and do not silently choose or invent the contract.
"@
    } elseif ($Handler -eq 'review') {
        'End with exactly `MATSPEC_STAGE_READY`.'
    } else {
        'When product input, generation permission, or artifact confirmation is needed, end with exactly `OPERATOR_QUESTION: <question>`. Never call matspec accept.'
    }
    @"
You are running generation $($Context.contract.generationId) under a fixed Arena adapter.
Exact change id: $ChangeId. Use `matspec go $ChangeId --json`; never select an implicit active change.
$actorRule

The controller-frozen current stage payload is:

$stageJson

Respect `allowedWritePath` exactly. Do not call `matspec accept`, `matspec done`, or `matspec archive`; the controller owns transitions.
$terminal

# Feature request

$Task
"@
}

function Get-EvolutionExactArtifact($Paths,$StagePayload) {
    $relative = [string](Get-EvolutionProperty $StagePayload 'allowedWritePath' (Get-EvolutionProperty $StagePayload 'file' ''))
    if (-not $relative) { return $null }
    $path = Join-Path $Paths.worktree $relative
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    [pscustomobject]@{path=$path;relativePath=$relative;content=(Get-Content -Raw -LiteralPath $path)}
}

function Invoke-EvolutionOperatorGatedStage($Context,$Paths,$StagePayload,[string]$Handler,[string]$Task,[string]$ChangeId,[string]$PromptOverride='') {
    $actor = if ($Handler -eq 'validation') { 'candidate-validation' } else { 'candidate-main' }
    $homeName = if ($Handler -eq 'validation') { 'validator' } else { 'candidate' }
    $maxTurns = [int](Get-EvolutionProperty $Context.experiment.driverConfig 'maxStageTurns' 12)
    $thread = ''
    $prompt = if ($PromptOverride) { $PromptOverride } else { New-EvolutionStagePrompt $Context $StagePayload $Handler $Task $ChangeId }
    $allowArtifactBackedTurn = [int](Get-EvolutionProperty $Context.contract 'schemaVersion' 1) -eq 2 -and $Handler -in @('document','validation')
    for ($attempt = 1; $attempt -le $maxTurns; $attempt++) {
        $turn = Invoke-MatrixStageTurn $Context $Paths $actor $homeName $prompt $thread -AllowClarification $true -AllowMissingSentinel $allowArtifactBackedTurn
        if (-not $thread) { $thread = [string]$turn.summary.threadId }
        $artifact = Get-EvolutionExactArtifact $Paths $StagePayload
        if (-not [bool]$turn.sentinelAccepted -and $null -eq $artifact) {
            throw "$actor did not finish with an accepted MatrixSpec stage sentinel or produce the required $($StagePayload.key) artifact."
        }
        $operatorContext = Copy-EvolutionContextWithModel $Context ([string]$Context.experiment.driverConfig.operatorModel) ([string]$Context.experiment.driverConfig.operatorReasoningEffort)
        $operatorContext.experiment.driverConfig.candidateTimeoutMinutes = [int]$Context.experiment.driverConfig.operatorTimeoutMinutes
        try {
            $operator = Invoke-MatrixOperatorAnswer $operatorContext $Paths ([string]$turn.summary.finalMessage) "$($StagePayload.key)-product-owner" ([string]$StagePayload.key) $artifact -Permissions ':read-only'
        } catch {
            $exception = [InvalidOperationException]::new("EVOLUTION_INFRA: Operator failed for $($StagePayload.key): $($_.Exception.Message)", $_.Exception)
            throw $exception
        }
        $operator = Resolve-MatrixOperatorDecision $operator $artifact ([string]$StagePayload.key)
        ([ordered]@{
            timestampUtc=[DateTime]::UtcNow.ToString('o');stage=[string]$StagePayload.key;handler=$Handler
            decision=[string]$operator.decision;artifactPath=if($artifact){[string]$artifact.relativePath}else{$null}
        } | ConvertTo-Json -Compress) | Add-Content -LiteralPath (Join-Path $Paths.evidence 'operator-decisions.jsonl') -Encoding utf8NoBOM
        if ([string]$operator.decision -eq 'CONFIRM') {
            return [pscustomobject]@{threadId=$thread;artifact=$artifact}
        }
        $formalReminder = if ($PromptOverride) { 'Preserve the required formal matspec YAML verdict front matter and do not emit a blocked field.' } else { '' }
        $revisionInstruction = if ($Handler -eq 'document' -and $null -ne $artifact) {
            'The exact stage artifact already exists. This is an authorized revision turn, not an initial generation turn. Apply the Operator corrections directly to the existing artifact now, then request confirmation of the written artifact. Do not ask for generation authorization again.'
        } else { '' }
        $prompt = @"
$($operator.answer)

Continue exact change `$ChangeId` and revise only stage `$($StagePayload.key)` at `$([string](Get-EvolutionProperty $StagePayload 'allowedWritePath' ''))`.
$revisionInstruction
When the next product decision or confirmation is needed, end with exactly `OPERATOR_QUESTION: <question>`.
Do not call matspec accept, done, or archive.
$formalReminder
"@
    }
    throw "Operator confirmation was not reached for stage $($StagePayload.key) within $maxTurns turns."
}

function Accept-EvolutionStage($Context,$Paths,$ContractStage,$StagePayload,[string]$ChangeId,[string]$FlowId,[int]$Index,$Extra=@{}) {
    $accepted = Invoke-MatrixCli $Context $Paths.worktree (Join-Path $Paths.homeRoot 'candidate') @('accept',$ChangeId,'--json') $Paths.evidence ("accept-{0:d2}-{1}" -f ($Index + 1),$ContractStage.key) 10 $true
    Assert-EvolutionCliIdentity $accepted.payload $ChangeId $FlowId
    if ([string](Get-EvolutionProperty $accepted.payload 'acceptedStage' '') -ne [string]$ContractStage.key) {
        throw "MatrixSpec accepted the wrong stage for $($ContractStage.key)."
    }
    $event = [ordered]@{
        schemaVersion=1;event='stage-accepted';timestampUtc=[DateTime]::UtcNow.ToString('o')
        changeId=$ChangeId;flowId=$FlowId;contractSha256=[string]$Context.contract.canonicalSha256
        stageIndex=$Index;stageKey=[string]$ContractStage.key;handler=[string]$ContractStage.handler
        requiredForDone=[bool]$ContractStage.requiredForDone
    }
    foreach ($key in $Extra.Keys) { $event[$key] = $Extra[$key] }
    Add-EvolutionStageEvent (Join-Path $Paths.evidence 'stage-events.jsonl') $event
    $accepted.payload
}

function Invoke-EvolutionDocumentHandler($Context,$Paths,$ContractStage,$Current,[string]$Task,[string]$ChangeId,[string]$FlowId,[int]$Index) {
    $result = Invoke-EvolutionOperatorGatedStage $Context $Paths $Current.stage 'document' $Task $ChangeId
    if ($null -eq $result.artifact) { throw "Document stage $($ContractStage.key) was confirmed without its exact artifact." }
    Accept-EvolutionStage $Context $Paths $ContractStage $Current.stage $ChangeId $FlowId $Index | Out-Null
}

function Invoke-EvolutionValidationHandler($Context,$Paths,$ContractStage,$Current,[string]$Task,[string]$ChangeId,[string]$FlowId,[int]$Index) {
    $result = Invoke-EvolutionOperatorGatedStage $Context $Paths $Current.stage 'validation' $Task $ChangeId
    if ($null -eq $result.artifact) { throw "Validation stage $($ContractStage.key) was confirmed without its exact artifact." }
    Accept-EvolutionStage $Context $Paths $ContractStage $Current.stage $ChangeId $FlowId $Index | Out-Null
}

function Get-EvolutionImplementationTaskSummary($Paths,[string]$ChangeId) {
    $path = Join-Path $Paths.worktree "matspec\changes\$ChangeId\tasks.md"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return [pscustomobject]@{taskPlanPresent=$false;taskCount=0;pending=0;inProgress=0;done=0;blocked=0;terminal=$true}
    }
    $content = Get-Content -Raw -LiteralPath $path
    $headers = @([regex]::Matches($content, '(?m)^### Task \d+[：:].*$'))
    $markers = [Collections.Generic.List[string]]::new()
    if ($headers.Count) {
        for ($index = 0; $index -lt $headers.Count; $index++) {
            $start = $headers[$index].Index + $headers[$index].Length
            $end = if ($index + 1 -lt $headers.Count) { $headers[$index + 1].Index } else { $content.Length }
            $block = $content.Substring($start, $end - $start)
            $status = @([regex]::Matches($block, '(?m)^- \[([ →✓⚠xX])\]\s*$'))
            $markers.Add($(if ($status.Count) { [string]$status[-1].Groups[1].Value } else { ' ' }))
        }
    }
    else {
        foreach ($match in @([regex]::Matches($content, '(?m)^- \[([ →✓⚠xX])\]\s+.+$'))) {
            $markers.Add([string]$match.Groups[1].Value)
        }
    }
    if (-not $markers.Count) { throw 'Implementation tasks.md contains no supported task status markers.' }
    $pending = @($markers | Where-Object { $_ -eq ' ' }).Count
    $inProgress = @($markers | Where-Object { $_ -eq '→' }).Count
    $blocked = @($markers | Where-Object { $_ -eq '⚠' }).Count
    $done = @($markers | Where-Object { $_ -in @('✓','x','X') }).Count
    [pscustomobject]@{
        taskPlanPresent=$true;taskCount=$markers.Count;pending=$pending;inProgress=$inProgress
        done=$done;blocked=$blocked;terminal=($pending -eq 0 -and $inProgress -eq 0)
    }
}

function Get-EvolutionImplementationReadinessDecision($Context,$TaskSummary,[string]$FinalMessage) {
    $ready = $FinalMessage -match '(?m)^MATSPEC_READINESS_READY\s*$'
    $back = [regex]::Match($FinalMessage,'(?m)^MATSPEC_READINESS_BACK:\s*([a-z0-9-]+)\s*$')
    $stageReady = $FinalMessage -match '(?m)^MATSPEC_STAGE_READY\s*$'
    $summaryMatch = [regex]::Match($FinalMessage,'(?ms)^IMPLEMENTATION_READINESS:\s*\r?\n(?<body>.*?)(?=^MATSPEC_READINESS_(?:READY|BACK:)|\z)')
    $readinessSummary = if ($summaryMatch.Success) { $summaryMatch.Groups['body'].Value.Trim() } else { '' }

    if ($FinalMessage -match '(?im)^\s*blocked:\s*implementation\b' -or [int]$TaskSummary.blocked -gt 0) {
        return [pscustomobject]@{action='behavior-failure';reason='implementation-blocked'}
    }
    if ($ready -and $back.Success) {
        return [pscustomobject]@{action='behavior-failure';reason='conflicting-readiness-results'}
    }
    if ($back.Success) {
        if ($stageReady -or [string]::IsNullOrWhiteSpace($readinessSummary)) {
            return [pscustomobject]@{action='behavior-failure';reason='invalid-back-readiness'}
        }
        $target = [string]$back.Groups[1].Value
        $stageKeys = @($Context.contract.workflow.stages | ForEach-Object { [string]$_.key })
        $implementationIndex = [array]::IndexOf($stageKeys,'implementation')
        $targetIndex = [array]::IndexOf($stageKeys,$target)
        if ($targetIndex -lt 0 -or $targetIndex -ge $implementationIndex) {
            return [pscustomobject]@{action='behavior-failure';reason='invalid-back-target'}
        }
        return [pscustomobject]@{action='back';repairTarget=$target;readinessSummary=$readinessSummary}
    }
    if (-not $ready -or -not $stageReady -or [string]::IsNullOrWhiteSpace($readinessSummary)) {
        return [pscustomobject]@{action='behavior-failure';reason='missing-ready-readiness'}
    }
    if (-not [bool]$TaskSummary.taskPlanPresent -or [int]$TaskSummary.taskCount -lt 1 -or
        [int]$TaskSummary.pending -gt 0 -or [int]$TaskSummary.inProgress -gt 0 -or
        [int]$TaskSummary.done -ne [int]$TaskSummary.taskCount) {
        return [pscustomobject]@{action='behavior-failure';reason='implementation-tasks-not-done'}
    }
    [pscustomobject]@{action='ready';readinessSummary=$readinessSummary}
}

function Invoke-EvolutionImplementationHandler($Context,$Paths,$ContractStage,$Current,[string]$Task,[string]$ChangeId,[string]$FlowId,[int]$Index) {
    $prompt = New-EvolutionStagePrompt $Context $Current.stage 'implementation' $Task $ChangeId
    $turn = Invoke-MatrixStageTurn $Context $Paths 'candidate-main' 'candidate' $prompt ''
    $summary = Get-EvolutionImplementationTaskSummary $Paths $ChangeId
    if (-not [bool]$summary.terminal) { throw "Implementation tasks are not terminal: pending=$($summary.pending) in_progress=$($summary.inProgress)" }
    Accept-EvolutionStage $Context $Paths $ContractStage $Current.stage $ChangeId $FlowId $Index @{
        taskPlanPresent=[bool]$summary.taskPlanPresent;taskCount=[int]$summary.taskCount
        blockedTasks=[int]$summary.blocked;blockedTerminal=([int]$summary.blocked -gt 0)
    } | Out-Null
    [pscustomobject]@{blockedTerminal=([int]$summary.blocked -gt 0);blockedTasks=[int]$summary.blocked;threadId=[string]$turn.summary.threadId}
}

function Invoke-EvolutionReviewHandler($Context,$Paths,$ContractStage,$Current,[string]$Task,[string]$ChangeId,[string]$FlowId,[int]$Index) {
    $max = [int](Get-EvolutionProperty $Context.experiment.driverConfig 'maxReviewAttempts' 4)
    $reviewThread = ''
    $candidateThread = ''
    for ($attempt = 1; $attempt -le $max; $attempt++) {
        $prompt = New-EvolutionStagePrompt $Context $Current.stage 'review' $Task $ChangeId
        $review = Invoke-MatrixStageTurn $Context $Paths 'candidate-review' 'reviewer' $prompt $reviewThread
        if (-not $reviewThread) { $reviewThread = [string]$review.summary.threadId }
        $artifact = Get-EvolutionExactArtifact $Paths $Current.stage
        if ($null -eq $artifact) { throw "Review stage $($ContractStage.key) omitted its exact artifact." }
        if ($artifact.content -match '(?im)^\s*(?:[-*]\s*)?\*{0,2}Decision\*{0,2}\s*:\s*Approved\b') {
            Accept-EvolutionStage $Context $Paths $ContractStage $Current.stage $ChangeId $FlowId $Index @{reviewAttempts=$attempt;decision='Approved'} | Out-Null
            return
        }
        if ($attempt -lt $max) {
            $fixPrompt = @"
The independent review for exact change `$ChangeId` requested changes. Read the current review artifact, correct the product implementation and tests, and verify the result. Do not edit the review artifact or advance MatrixSpec. End with exactly `MATSPEC_STAGE_READY`.
"@
            $fix = Invoke-MatrixStageTurn $Context $Paths 'candidate-main' 'candidate' $fixPrompt $candidateThread
            if (-not $candidateThread) { $candidateThread = [string]$fix.summary.threadId }
        }
    }
    throw "Review did not reach Decision: Approved after $max attempts."
}

function Assert-EvolutionV2FinalizationProductProjection($Context,$Paths,[string]$ChangeId,[string]$FlowId,[string]$ExpectedSha256) {
    if (-not $ExpectedSha256) { return }
    $actualSha256 = [string](Get-EvolutionV2ProductProjection $Context $Paths).sha256
    if ($actualSha256 -eq $ExpectedSha256) { return }
    $details = [pscustomobject][ordered]@{expectedProductProjectionSha256=$ExpectedSha256;actualProductProjectionSha256=$actualSha256}
    $null = Write-EvolutionV2TerminalReceipt $Context $Paths 'post_review_product_drift' $ChangeId $FlowId $details
    throw 'Post-Review product projection drifted during finalization.'
}

function Invoke-EvolutionFinalization($Context,$Paths,[string]$Task,[string]$ChangeId,[string]$FlowId,[bool]$BlockedTerminal) {
    $files = @($Context.contract.workflow.finalizationFiles)
    $expectedProductSha256 = ''
    if ($null -ne (Get-EvolutionPositiveGateStage $Context.contract)) {
        $events = Read-EvolutionStageEvents (Join-Path $Paths.evidence 'stage-events.jsonl')
        $projection = Get-EvolutionStageEventProjection $Context.contract $events $ChangeId $FlowId
        $gateProof = Test-EvolutionPositiveGateProof $Context.contract $projection
        if (-not [bool]$projection.ok -or -not [bool]$projection.complete -or -not [bool]$gateProof.ok) {
            throw 'EVOLUTION_INFRA: H04 finalization began without a complete controller-evidence-bound confirmation projection.'
        }
        $implementation = @($projection.activeConfirmations | Where-Object stageKey -eq ([string]$gateProof.implementationStageKey) | Select-Object -First 1)[0]
        $expectedProductSha256 = [string]$implementation.evidenceSha256
    }
    $prompt = @"
Complete finalization for exact MatrixSpec change `$ChangeId`. Update every controller-frozen finalization file below so it reflects the accepted delta and final implementation:

$($files | ForEach-Object { "- $_" } | Out-String)
Run focused verification, but do not call matspec done or archive. End with exactly `MATSPEC_STAGE_READY`.

# Feature request

$Task
"@
    $null = Invoke-MatrixStageTurn $Context $Paths 'candidate-main' 'candidate' $prompt ''
    foreach ($file in $files) {
        if (-not (Test-Path -LiteralPath (Join-Path $Paths.worktree ([string]$file)) -PathType Leaf)) { throw "Finalization omitted required file: $file" }
    }
    $events = Read-EvolutionStageEvents (Join-Path $Paths.evidence 'stage-events.jsonl')
    if ([int](Get-EvolutionProperty $Context.contract 'schemaVersion' 1) -eq 2) {
        $projection = Get-EvolutionStageEventProjection $Context.contract $events $ChangeId $FlowId
        if (-not [bool]$projection.ok -or -not [bool]$projection.complete) {
            throw 'EVOLUTION_INFRA: v2 finalization began without a complete active confirmation projection.'
        }
    }
    Assert-EvolutionV2FinalizationProductProjection $Context $Paths $ChangeId $FlowId $expectedProductSha256
    $done = Invoke-MatrixCli $Context $Paths.worktree (Join-Path $Paths.homeRoot 'candidate') @('done',$ChangeId,'--json') $Paths.evidence 'change-done' 10 $true
    Assert-EvolutionCliIdentity $done.payload $ChangeId $FlowId
    $archive = [string](Get-EvolutionProperty $done.payload 'archive' '')
    $archiveRoot = Join-Path $Paths.worktree $archive
    $archivedStatePath = Join-Path $archiveRoot '.matspec-state.json'
    if (-not (Test-Path -LiteralPath $archivedStatePath -PathType Leaf)) { throw "MatrixSpec done did not produce the exact readable archive: $archive" }
    $receipt = [pscustomobject][ordered]@{
        controller='arena';command="matspec done $ChangeId --json";force=$false
        exitCode=[int]$done.process.exitCode;payload=$done.payload;stdoutPath=[string]$done.stdoutPath;stderrPath=[string]$done.stderrPath
    }
    Write-EvolutionJson (Join-Path $Paths.evidence 'done-receipt.json') $receipt
    $completion = New-EvolutionCompletionRecord -Contract $Context.contract -Events $events -RunId (Split-Path -Leaf $Paths.evidence) -ChangeId $ChangeId -FlowId $FlowId -ArchivePath $archive -ArchivedState (Read-EvolutionJson $archivedStatePath) -BlockedTerminal $BlockedTerminal -DoneReceipt $receipt
    Write-EvolutionJson (Join-Path $Paths.evidence 'completion.json') $completion
    $completion
}

function Assert-EvolutionCampaignContract($Context) {
    $path = Join-Path $Context.campaign 'state\workflow-contract.json'
    $frozen = Read-EvolutionJson $path
    if ([string]$frozen.canonicalSha256 -ne [string]$Context.contract.canonicalSha256 -or
        (Get-EvolutionObjectSha256 (Get-EvolutionContractCanonicalPayload $frozen)) -ne [string]$frozen.canonicalSha256) {
        throw 'EVOLUTION_INFRA: campaign workflow contract is missing, malformed, or drifted.'
    }
    $frozen
}

function Get-EvolutionChangeId($Context,$Row,[int]$Attempt) {
    $suffix = ((([string]$Row.runId) + "-attempt-$('{0:d2}' -f $Attempt)").ToLowerInvariant() -replace '[^a-z0-9-]+','-' -replace '^-+|-+$','')
    $value = "AR20260808-$([string]$Context.task.id)-$suffix"
    if ($value.Length -le 190) { return $value }
    $hash = (Get-EvolutionTextSha256 $value).Substring(0,12)
    "AR20260808-$($suffix.Substring(0,[math]::Min(145,$suffix.Length)))-$hash"
}

function Test-EvolutionInfrastructureError([Exception]$Exception) {
    $text = $Exception.ToString()
    $text -match 'EVOLUTION_INFRA:|(?i)authentication|authorization|auth\.json|selected model is at capacity|model(?:\s+is)?\s+at capacity|model.+(?:unavailable|not found)|isolation|workflow contract.+drift|source (?:commit|tree).+mismatch|cannot freeze'
}

function Test-EvolutionTimeoutError([Exception]$Exception) {
    $Exception.ToString() -match '(?i)timed?\s*out|timeout'
}

function Test-EvolutionCandidateBehaviorStarted($Paths) {
    @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-*-turn-*.jsonl' -File -ErrorAction SilentlyContinue).Count -gt 0
}

function Write-EvolutionRunState($Context,$Paths,$Row,[int]$Attempt,[string]$PhysicalRunId,$Classification,[string]$ChangeId,[string]$FlowId,[DateTime]$Started,[string]$ErrorMessage='',[string]$FailureKind='') {
    $state = [ordered]@{
        schemaVersion=1;runId=[string]$Row.runId;cellId=[string]$Row.runId;physicalRunId=$PhysicalRunId;attempt=$Attempt
        generationId=[string]$Context.contract.generationId
        generationBundleId=(Get-EvolutionGenerationBundleId $Context)
        contractSha256=[string]$Context.contract.canonicalSha256
        validity=[string]$Classification.validity;behaviorOutcome=$Classification.behaviorOutcome
        workflowCompleted=[bool]$Classification.workflowCompleted;occupiesCell=[bool]$Classification.occupiesCell
        blockedTerminal=[bool]$Classification.blockedTerminal
        status=switch ([string]$Classification.behaviorOutcome) {
            'completed' { 'completed' }
            'workflow_timed_out' { 'timed_out' }
            'workflow_failed' { 'failed' }
            default { 'infrastructure_invalid' }
        }
        changeId=$ChangeId;flowId=$FlowId;error=if($ErrorMessage){$ErrorMessage}else{$null}
        startedAtUtc=$Started.ToString('o');endedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    if ($FailureKind) { $state.failureKind = $FailureKind }
    Write-EvolutionJson (Join-Path $Paths.evidence 'state.json') $state
    [pscustomobject]$state
}

function Get-EvolutionV2RelativePath([string]$Path, [string]$ChangeId) {
    $value = $Path.Replace('{change}',$ChangeId).Replace('\','/')
    if (-not (Test-EvolutionSafeRelativePath $value)) { throw "EVOLUTION_INFRA: unsafe v2 evidence path: $value" }
    $value
}

function Get-EvolutionV2PathRecord($Paths,[string]$RelativePath,[string]$Kind) {
    $relative = $RelativePath.Replace('\','/')
    $absolute = Join-Path $Paths.worktree $relative
    if (-not (Test-Path -LiteralPath $absolute)) {
        return New-EvolutionCanonicalSourceRecord -Path $relative -State missing -Kind $Kind -Sha256 $null
    }
    if (Test-Path -LiteralPath $absolute -PathType Container) {
        $files = @(Get-ChildItem -LiteralPath $absolute -File -Recurse | ForEach-Object {
            $child = [IO.Path]::GetRelativePath($Paths.worktree,$_.FullName).Replace('\','/')
            [pscustomobject][ordered]@{path=$child;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}
        } | Sort-Object path -CaseSensitive)
        return New-EvolutionCanonicalSourceRecord -Path $relative -State present -Kind $Kind -Sha256 (Get-EvolutionObjectSha256 $files)
    }
    $sha256 = (Get-FileHash -LiteralPath $absolute -Algorithm SHA256).Hash.ToLowerInvariant()
    New-EvolutionCanonicalSourceRecord -Path $relative -State present -Kind $Kind -Sha256 $sha256
}

function Get-EvolutionV2ProductProjection($Context,$Paths) {
    $records = @((Get-EvolutionProperty (Get-EvolutionProperty $Context.task 'validation') 'productDiffPaths' @()) | ForEach-Object {
        $relative = Get-EvolutionV2RelativePath ([string]$_) ''
        Get-EvolutionV2PathRecord $Paths $relative 'product-projection'
    })
    if (-not $records.Count) { throw 'EVOLUTION_INFRA: v2 implementation scope requires task validation.productDiffPaths.' }
    Get-EvolutionCanonicalEvidenceSet $records
}

function Get-EvolutionV2RuntimeStage($Active,[string]$StageKey) {
    $matches = @((Get-EvolutionProperty (Get-EvolutionProperty $Active 'workflow') 'stages' @()) | Where-Object { [string]$_.key -eq $StageKey })
    if ($matches.Count -ne 1) { throw "EVOLUTION_INFRA: runtime workflow does not contain exact stage '$StageKey'." }
    $matches[0]
}

function Get-EvolutionV2StageArtifactPath($Active,[string]$ChangeId,[string]$StageKey) {
    $stage = Get-EvolutionV2RuntimeStage $Active $StageKey
    $file = [string](Get-EvolutionProperty $stage 'file' '')
    if (-not $file) { return '' }
    Get-EvolutionV2RelativePath "matspec/changes/$ChangeId/$file" $ChangeId
}

function Get-EvolutionV2AcceptedArtifactDigests($Context,$Paths,$Active,[string]$ChangeId) {
    $records = [Collections.Generic.List[object]]::new()
    foreach ($stage in @($Context.contract.workflow.stages)) {
        $key = [string]$stage.key
        $stateRecord = Get-EvolutionProperty (Get-EvolutionProperty $Active 'stages') $key $null
        if (-not [bool](Get-EvolutionProperty $stateRecord 'confirmed' $false)) { continue }
        if ([string]$stage.handler -eq 'implementation') {
            $projection = Get-EvolutionV2ProductProjection $Context $Paths
            $records.Add([pscustomobject][ordered]@{stageKey=$key;sha256=[string]$projection.sha256})
            continue
        }
        $relative = Get-EvolutionV2StageArtifactPath $Active $ChangeId $key
        $sha256 = if ($relative) { [string](Get-EvolutionV2PathRecord $Paths $relative 'stage-artifact').sha256 } else { $null }
        $records.Add([pscustomobject][ordered]@{stageKey=$key;sha256=$sha256})
    }
    @($records)
}

function Get-EvolutionV2Snapshot($Context,$Paths,[string]$ChangeId,[string]$FlowId) {
    $active = Get-EvolutionActiveState $Context $Paths $ChangeId
    if ([string](Get-EvolutionProperty $active 'change' '') -ne $ChangeId -or [string](Get-EvolutionProperty $active 'flowId' '') -ne $FlowId) {
        throw 'EVOLUTION_INFRA: exact active change identity drifted.'
    }
    try { $null = Assert-EvolutionRuntimeWorkflow (Get-EvolutionProperty $active 'workflow') $Context.contract }
    catch { throw "EVOLUTION_INFRA: frozen runtime workflow does not match the generation contract: $($_.Exception.Message)" }
    $history = @(Get-EvolutionProperty $active 'history' @())
    $revisionEpoch = @($history | Where-Object { [string](Get-EvolutionProperty $_ 'action' '') -eq 'backtrack' }).Count
    $confirmations = @($Context.contract.workflow.stages | Where-Object {
        [bool](Get-EvolutionProperty (Get-EvolutionProperty (Get-EvolutionProperty $active 'stages') ([string]$_.key) $null) 'confirmed' $false)
    } | ForEach-Object { [string]$_.key })
    $acceptedArtifactDigests = @(Get-EvolutionV2AcceptedArtifactDigests $Context $Paths $active $ChangeId)
    [pscustomobject][ordered]@{
        active=$active;history=@($history);currentStage=[string](Get-EvolutionProperty $active 'currentStage' '');revisionEpoch=$revisionEpoch
        activeConfirmations=@($confirmations);acceptedArtifactDigests=@($acceptedArtifactDigests)
    }
}

function Assert-EvolutionV2CliIdentity($Payload,[string]$ChangeId,[string]$FlowId,[bool]$RequireFlow=$true) {
    Assert-EvolutionCliIdentity $Payload $ChangeId $FlowId
    if ([string](Get-EvolutionProperty $Payload 'change' '') -ne $ChangeId) { throw 'EVOLUTION_INFRA: MatrixSpec v2 receipt omitted the exact change identity.' }
    if ($RequireFlow -and [string](Get-EvolutionProperty $Payload 'flowId' '') -ne $FlowId) { throw 'EVOLUTION_INFRA: MatrixSpec v2 receipt omitted the exact flow identity.' }
}

function Get-EvolutionV2NormalizedBlockedVerdict($Context,$Payload,$Snapshot,[string]$ChangeId,[string]$FlowId) {
    if ([string](Get-EvolutionProperty $Payload 'change' '') -ne $ChangeId -or [string](Get-EvolutionProperty $Payload 'flowId' '') -ne $FlowId) {
        throw 'EVOLUTION_INFRA: blocked verdict identity does not match the exact active change.'
    }
    $blockedAtStage = [string](Get-EvolutionProperty $Payload 'stage' '')
    if ($blockedAtStage -ne [string]$Snapshot.currentStage) { throw 'EVOLUTION_INFRA: blocked verdict stage does not match currentStage.' }
    $stageKeys = @($Context.contract.workflow.stages | ForEach-Object { [string]$_.key })
    $blockedIndex = [array]::IndexOf($stageKeys,$blockedAtStage)
    $repairTarget = [string](Get-EvolutionProperty $Payload 'repairTarget' '')
    $repairIndex = [array]::IndexOf($stageKeys,$repairTarget)
    if ($repairIndex -lt 0 -or $repairIndex -ge $blockedIndex) { throw "EVOLUTION_INFRA: formal verdict repairTarget is not an earlier stage: $repairTarget" }
    $repairStage = @($Context.contract.workflow.stages)[$repairIndex]
    if ([string]$repairStage.handler -eq 'implementation') {
        if (-not @((Get-EvolutionProperty (Get-EvolutionProperty $Context.task 'validation') 'productDiffPaths' @())).Count) {
            throw 'EVOLUTION_INFRA: implementation repair target has no task validation.productDiffPaths.'
        }
    }
    elseif (-not (Get-EvolutionV2StageArtifactPath $Snapshot.active $ChangeId $repairTarget)) {
        throw "EVOLUTION_INFRA: repair target '$repairTarget' has no allowed write path."
    }
    $blockerIds = @((Get-EvolutionProperty $Payload 'blockers' @()) | ForEach-Object { [string](Get-EvolutionProperty $_ 'id' '') } | Sort-Object -Unique -CaseSensitive)
    if (-not $blockerIds.Count -or @($blockerIds | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count) {
        throw 'EVOLUTION_INFRA: formal blocked verdict contains no complete blocker IDs.'
    }
    if ($blockerIds.Count -ne @((Get-EvolutionProperty $Payload 'blockers' @())).Count) {
        throw 'EVOLUTION_INFRA: formal blocked verdict contains duplicate blocker IDs.'
    }
    $fingerprint = Get-EvolutionObjectSha256 ([pscustomobject][ordered]@{
        blockedAtStage=$blockedAtStage;blockerIds=@($blockerIds);repairTarget=$repairTarget
    })
    [pscustomobject][ordered]@{
        blockedAtStage=$blockedAtStage;blockerIds=@($blockerIds);repairTarget=$repairTarget
        blockerFingerprint=$fingerprint
    }
}

function Add-EvolutionV2ProjectedEvent($Context,$Paths,$Event,[string]$ChangeId,[string]$FlowId) {
    $path = Join-Path $Paths.evidence 'stage-events.jsonl'
    $pathExisted = Test-Path -LiteralPath $path -PathType Leaf
    $events = Read-EvolutionStageEvents $path
    if ($pathExisted -and $null -eq $events) { throw 'EVOLUTION_INFRA: stage event log is empty before append.' }
    $before = Get-EvolutionStageEventProjection $Context.contract $events $ChangeId $FlowId
    if (-not [bool]$before.ok) { throw "EVOLUTION_INFRA: stage event fold is invalid before append: $($before.reason)" }
    Add-EvolutionStageEvent $path $Event
    $after = Get-EvolutionStageEventProjection $Context.contract (Read-EvolutionStageEvents $path) $ChangeId $FlowId
    if (-not [bool]$after.ok) { throw "EVOLUTION_INFRA: stage event fold is invalid after append: $($after.reason)" }
    $after
}

function Sync-EvolutionV2BacktrackReceipts($Context,$Paths,[string]$ChangeId,[string]$FlowId) {
    $snapshot = Get-EvolutionV2Snapshot $Context $Paths $ChangeId $FlowId
    $eventPath = Join-Path $Paths.evidence 'stage-events.jsonl'
    $events = @(Read-EvolutionStageEvents $eventPath)
    $backtracks = @($snapshot.history | Where-Object { [string](Get-EvolutionProperty $_ 'action' '') -eq 'backtrack' })
    foreach ($record in $backtracks) {
        $identity = [string](Get-EvolutionProperty $record 'backtrackRecordDigest' '')
        if ($identity -notmatch '^[a-f0-9]{64}$') { throw 'EVOLUTION_INFRA: runtime backtrack history has no receipt identity.' }
        $canonicalRecord = ConvertFrom-EvolutionJsonText ($record | ConvertTo-Json -Depth 20)
        $canonicalRecord.PSObject.Properties.Remove('backtrackRecordDigest')
        if ((Get-EvolutionObjectSha256 $canonicalRecord) -ne $identity) {
            throw "EVOLUTION_INFRA: runtime backtrack history receipt digest is not canonical: $identity"
        }
        if ([string](Get-EvolutionProperty $record 'change' '') -ne $ChangeId -or [string](Get-EvolutionProperty $record 'flowId' '') -ne $FlowId) {
            throw "EVOLUTION_INFRA: runtime backtrack history identity drifted: $identity"
        }
        $from = [string](Get-EvolutionProperty $record 'from' '')
        $target = [string](Get-EvolutionProperty $record 'to' '')
        $ordinal = [int](Get-EvolutionProperty $record 'backtrackOrdinal' 0)
        $keys = @($Context.contract.workflow.stages | ForEach-Object { [string]$_.key })
        $index = [array]::IndexOf($keys,$target)
        $expectedSuffix = if ($index -ge 0) { @($keys[$index..($keys.Count - 1)]) } else { @() }
        if (-not $from -or $ordinal -lt 1 -or (ConvertTo-EvolutionCanonicalJson @((Get-EvolutionProperty $record 'invalidated' @()))) -ne (ConvertTo-EvolutionCanonicalJson $expectedSuffix)) {
            throw "EVOLUTION_INFRA: runtime backtrack receipt is incomplete or has a non-suffix invalidation: $identity"
        }
        $matches = @($events | Where-Object { [string]$_.event -eq 'backtrack-consumed' -and [string](Get-EvolutionProperty $_ 'receiptIdentity' '') -eq $identity })
        if ($matches.Count -gt 1) { throw "EVOLUTION_INFRA: duplicate consumed backtrack receipt: $identity" }
        if ($matches.Count -eq 1) {
            $existing = $matches[0]
            if ([string](Get-EvolutionProperty $existing 'fromStageKey' '') -ne $from -or
                [string](Get-EvolutionProperty $existing 'targetStageKey' '') -ne $target -or
                [int](Get-EvolutionProperty $existing 'revisionEpoch' 0) -ne $ordinal -or
                (ConvertTo-EvolutionCanonicalJson @((Get-EvolutionProperty $existing 'invalidatedStageKeys' @()))) -ne (ConvertTo-EvolutionCanonicalJson $expectedSuffix)) {
                throw "EVOLUTION_INFRA: consumed backtrack event does not match persisted runtime history: $identity"
            }
            continue
        }
        $event = [pscustomobject][ordered]@{
            schemaVersion=2;event='backtrack-consumed';timestampUtc=[DateTime]::UtcNow.ToString('o')
            changeId=$ChangeId;flowId=$FlowId;contractSha256=[string]$Context.contract.canonicalSha256
            receiptIdentity=$identity;revisionEpoch=$ordinal;fromStageKey=$from
            targetStageKey=$target;invalidatedStageKeys=@($expectedSuffix)
        }
        $null = Add-EvolutionV2ProjectedEvent $Context $Paths $event $ChangeId $FlowId
        $events = @(Read-EvolutionStageEvents $eventPath)
    }
    $projection = Get-EvolutionStageEventProjection $Context.contract $events $ChangeId $FlowId
    $projectedKeys = @($projection.activeConfirmations | ForEach-Object { [string]$_.stageKey })
    $expectedNextStage = if ([string]$snapshot.currentStage -eq 'completed') { $null } else { [string]$snapshot.currentStage }
    if (-not [bool]$projection.ok -or [int]$projection.revisionEpoch -ne [int]$snapshot.revisionEpoch -or
        [string](Get-EvolutionProperty $projection 'nextStageKey' '') -ne [string]$expectedNextStage -or
        (ConvertTo-EvolutionCanonicalJson $projectedKeys) -ne (ConvertTo-EvolutionCanonicalJson @($snapshot.activeConfirmations))) {
        throw 'EVOLUTION_INFRA: runtime history and controller event fold do not reconcile.'
    }
    $snapshot
}

function Get-EvolutionV2CurrentStage($Context,$Paths,[string]$ChangeId,[string]$FlowId,[int]$Sequence) {
    $candidateHome = Join-Path $Paths.homeRoot 'candidate'
    $go = Invoke-MatrixCli $Context $Paths.worktree $candidateHome @('go',$ChangeId,'--json') $Paths.evidence ("v2-go-{0:d3}" -f $Sequence) 10 $true
    Assert-EvolutionV2CliIdentity $go.payload $ChangeId $FlowId ([string](Get-EvolutionProperty $go.payload 'nextAction' '') -ne 'done')
    if ([string](Get-EvolutionProperty $go.payload 'nextAction' '') -eq 'review') {
        $entry = Invoke-MatrixCli $Context $Paths.worktree $candidateHome @('review',$ChangeId,'--json') $Paths.evidence ("v2-review-entry-{0:d3}" -f $Sequence) 10 $true
        Assert-EvolutionV2CliIdentity $entry.payload $ChangeId $FlowId $false
        $go = Invoke-MatrixCli $Context $Paths.worktree $candidateHome @('go',$ChangeId,'--json') $Paths.evidence ("v2-go-review-{0:d3}" -f $Sequence) 10 $true
        Assert-EvolutionV2CliIdentity $go.payload $ChangeId $FlowId ([string](Get-EvolutionProperty $go.payload 'nextAction' '') -ne 'done')
    }
    $stage = Get-EvolutionProperty $go.payload 'stage' $null
    [pscustomobject]@{command=$go;payload=$go.payload;stage=$stage;complete=([string](Get-EvolutionProperty $go.payload 'nextAction' '') -eq 'done')}
}

function New-EvolutionV2CheckerPrompt($Context,$StagePayload,[string]$Handler,[string]$Task,[string]$ChangeId) {
    $prompt = New-EvolutionStagePrompt $Context $StagePayload $Handler $Task $ChangeId
    $positiveVerdict = if ($Handler -eq 'validation') { 'allow' } else { 'approved' }
    $negativeVerdict = if ($Handler -eq 'validation') { 'revise' } else { 'changes-required' }
    $verdictExample = @"
---
matspec:
  stage: $Handler
  verdict: $positiveVerdict
  blockers: []
  reviseStages: []
  repairTarget: null
---
"@
    $verificationRule = if ($Handler -eq 'review') {
        "Read the controller-owned focused verification receipt at ``matspec/changes/$ChangeId/focused-verification.json`` and treat it as review evidence."
    } else { '' }
    @"
$prompt

Formal controller requirement: the exact artifact must begin with YAML front matter whose top-level matspec value is a nested object. Never use dotted keys such as matspec.stage or matspec.verdict. The only allowed verdict values for this stage are $positiveVerdict and $negativeVerdict.

Use this exact shape for a positive verdict:

$verdictExample

For a negative verdict, set verdict: $negativeVerdict, include blockers as objects with a unique non-empty id, and include an explicit earlier-stage repairTarget. For a positive verdict, use empty blockers and reviseStages plus a null repairTarget as shown. Do not emit a blocked field; the runtime derives blocking from the verdict. Actor-provided source references are not controller authority.
$verificationRule
"@
}

function Test-EvolutionV2CorrectableVerdict($ContractStage,[string]$Code) {
    [string]$ContractStage.handler -in @('validation','review') -and
        $Code -like 'STAGE_VERDICT_*' -and $Code -ne 'STAGE_VERDICT_BLOCKED'
}

function New-EvolutionV2VerdictCorrectionPrompt($Context,$StagePayload,$ContractStage,$Payload,[string]$ChangeId) {
    $stageKey = [string]$ContractStage.key
    $writePath = [string](Get-EvolutionProperty $StagePayload 'allowedWritePath' '')
    $stageKeys = @($Context.contract.workflow.stages | ForEach-Object { [string]$_.key })
    $stageIndex = [array]::IndexOf($stageKeys,$stageKey)
    $earlierStages = if ($stageIndex -gt 0) { @($stageKeys[0..($stageIndex - 1)]) } else { @() }
    $earlierStageText = @($earlierStages | ForEach-Object { "'$_'" }) -join ', '
    $payloadJson = $Payload | ConvertTo-Json -Depth 20
    @"
MatrixSpec formal confirmation rejected the current '$stageKey' verdict metadata.

Exact runtime response:

$payloadJson

Revise only the matspec YAML front matter in '$writePath'. Preserve the substantive findings and all implementation evidence. Do not guess or rename workflow stages. If the verdict requires repair, repairTarget must be one exact earlier stage key from: $earlierStageText. Keep blockers as objects with unique non-empty ids and use only the verdict enum declared by the current checker prompt.

Do not call matspec confirm, back, done, or archive. The controller owns transitions. When the metadata is corrected, end with exactly:
MATSPEC_STAGE_READY
"@
}

function Invoke-EvolutionV2VerdictCorrection($Context,$Paths,$ContractStage,$StagePayload,$Payload,$Extra,[string]$ChangeId,[int]$Attempt) {
    $handler = [string]$ContractStage.handler
    $actor = if ($handler -eq 'validation') { 'candidate-validation' } else { 'candidate-review' }
    $homeName = if ($handler -eq 'validation') { 'validator' } else { 'reviewer' }
    $threadId = [string](Get-EvolutionProperty $Extra 'threadId' '')
    $prompt = New-EvolutionV2VerdictCorrectionPrompt $Context $StagePayload $ContractStage $Payload $ChangeId
    $turn = Invoke-MatrixStageTurn $Context $Paths $actor $homeName $prompt $threadId
    if ($null -eq (Get-EvolutionExactArtifact $Paths $StagePayload)) { throw "Verdict correction removed the exact $($ContractStage.key) artifact." }
    ([ordered]@{
        schemaVersion=1;stageKey=[string]$ContractStage.key;handler=$handler;attempt=$Attempt
        code=[string](Get-EvolutionProperty $Payload 'code' '');threadId=[string]$turn.summary.threadId
        correctedAtUtc=[DateTime]::UtcNow.ToString('o')
    } | ConvertTo-Json -Compress) | Add-Content -LiteralPath (Join-Path $Paths.evidence 'verdict-corrections.jsonl') -Encoding utf8NoBOM
    $turn
}

function Write-EvolutionV2FocusedVerification($Context,$Paths,[string]$ChangeId,[string]$FlowId='',$Snapshot=$null) {
    $commands = @((Get-EvolutionProperty (Get-EvolutionProperty $Context.task 'validation') 'focusedTests' @()) | ForEach-Object { [string]$_ })
    if (-not $commands.Count) { throw 'EVOLUTION_INFRA: v2 review evidence requires at least one focused verification command.' }
    $results = @(Invoke-MatrixFocusedTests $Context $Paths $commands)
    $testsLog = Join-Path $Paths.evidence 'tests.log'
    if (-not (Test-Path -LiteralPath $testsLog -PathType Leaf)) { throw 'EVOLUTION_INFRA: focused verification produced no tests.log.' }
    $receiptRecord = [ordered]@{
        schemaVersion=2;changeId=$ChangeId;commands=@($commands);results=@($results)
        passed=($results.Count -gt 0 -and (Test-MatrixFocusedTestsPassed $results))
        testsLogSha256=(Get-FileHash -LiteralPath $testsLog -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $positiveGateStage = Get-EvolutionPositiveGateStage (Get-EvolutionProperty $Context 'contract')
    if ($null -ne $positiveGateStage) {
        if (-not $FlowId -or $null -eq $Snapshot) { throw 'EVOLUTION_INFRA: H04 focused verification requires the current flow snapshot.' }
        $receiptRecord.flowId = $FlowId
        $receiptRecord.contractSha256 = [string]$Context.contract.canonicalSha256
        $receiptRecord.revisionEpoch = [int]$Snapshot.revisionEpoch
        $receiptRecord.productProjectionSha256 = [string](Get-EvolutionV2ProductProjection $Context $Paths).sha256
    }
    $receipt = [pscustomobject]$receiptRecord
    $relative = "matspec/changes/$ChangeId/focused-verification.json"
    $absolute = Join-Path $Paths.worktree $relative
    Write-EvolutionJson $absolute $receipt
    if ($null -ne $positiveGateStage) {
        $receipt | Add-Member -NotePropertyName focusedVerificationReceiptSha256 -NotePropertyValue ((Get-FileHash -LiteralPath $absolute -Algorithm SHA256).Hash.ToLowerInvariant())
    }
    $receipt
}

function Invoke-EvolutionV2StageWork($Context,$Paths,$ContractStage,$Current,[string]$Task,[string]$ChangeId,[string]$FlowId='',$Snapshot=$null) {
    switch ([string]$ContractStage.handler) {
        'document' {
            $result = Invoke-EvolutionOperatorGatedStage $Context $Paths $Current.stage 'document' $Task $ChangeId
            if ($null -eq $result.artifact) { throw "Document stage $($ContractStage.key) omitted its exact artifact." }
            return [pscustomobject]@{extra=@{}}
        }
        'validation' {
            $prompt = New-EvolutionV2CheckerPrompt $Context $Current.stage 'validation' $Task $ChangeId
            $result = Invoke-EvolutionOperatorGatedStage $Context $Paths $Current.stage 'validation' $Task $ChangeId $prompt
            if ($null -eq $result.artifact) { throw "Validation stage $($ContractStage.key) omitted its exact artifact." }
            return [pscustomobject]@{extra=@{threadId=[string]$result.threadId}}
        }
        'implementation' {
            $prompt = New-EvolutionStagePrompt $Context $Current.stage 'implementation' $Task $ChangeId
            $turn = Invoke-MatrixStageTurn $Context $Paths 'candidate-main' 'candidate' $prompt '' -AllowMissingSentinel $true
            $summary = Get-EvolutionImplementationTaskSummary $Paths $ChangeId
            $readiness = Get-EvolutionImplementationReadinessDecision $Context $summary ([string]$turn.summary.finalMessage)
            if ([string]$readiness.action -eq 'behavior-failure') {
                throw "Implementation readiness behavior failure: $($readiness.reason)"
            }
            if ([string]$readiness.action -eq 'back') {
                return [pscustomobject]@{
                    action='back';repairTarget=[string]$readiness.repairTarget
                    readinessSummary=[string]$readiness.readinessSummary;threadId=[string]$turn.summary.threadId
                }
            }
            $verification = Write-EvolutionV2FocusedVerification $Context $Paths $ChangeId $FlowId $Snapshot
            $extra = [ordered]@{
                taskPlanPresent=[bool]$summary.taskPlanPresent;taskCount=[int]$summary.taskCount
                blockedTasks=0;blockedTerminal=$false
                focusedVerificationPassed=[bool]$verification.passed
                threadId=[string]$turn.summary.threadId
            }
            $receiptSha256 = [string](Get-EvolutionProperty $verification 'focusedVerificationReceiptSha256' '')
            if ($receiptSha256) { $extra.focusedVerificationReceiptSha256 = $receiptSha256 }
            return [pscustomobject]@{action='confirm';extra=$extra}
        }
        'review' {
            $prompt = New-EvolutionV2CheckerPrompt $Context $Current.stage 'review' $Task $ChangeId
            $review = Invoke-MatrixStageTurn $Context $Paths 'candidate-review' 'reviewer' $prompt ''
            $artifact = Get-EvolutionExactArtifact $Paths $Current.stage
            if ($null -eq $artifact) { throw "Review stage $($ContractStage.key) omitted its exact artifact." }
            return [pscustomobject]@{extra=@{reviewAttempts=1;threadId=[string]$review.summary.threadId}}
        }
        default { throw "EVOLUTION_INFRA: compiled contract exposed unknown handler '$($ContractStage.handler)'." }
    }
}

function Get-EvolutionV2FormalStageVerdict($Context,$Paths,$ContractStage,$Snapshot,[string]$ChangeId,[int]$Sequence) {
    $relative = Get-EvolutionV2StageArtifactPath $Snapshot.active $ChangeId ([string]$ContractStage.key)
    if (-not $relative) { throw "EVOLUTION_INFRA: formal verdict stage has no artifact path: $($ContractStage.key)" }
    $scriptPath = Join-Path $PSScriptRoot 'read-stage-verdict.mjs'
    $statePath = Join-Path $Paths.worktree "matspec/changes/$ChangeId/.matspec-state.json"
    $stdout = Join-Path $Paths.evidence ("v2-verdict-probe-{0:d3}-{1}.stdout.txt" -f $Sequence,$ContractStage.key)
    $stderr = Join-Path $Paths.evidence ("v2-verdict-probe-{0:d3}-{1}.stderr.txt" -f $Sequence,$ContractStage.key)
    $result = Invoke-MatrixProcess -Executable (Get-Command node -ErrorAction Stop).Source `
        -Arguments @($scriptPath,$Context.matrixRoot,$statePath,(Join-Path $Paths.worktree $relative),([string]$ContractStage.key)) `
        -WorkingDirectory $Paths.worktree -StdoutPath $stdout -StderrPath $stderr -TimeoutMinutes 2
    if ($result.timedOut -or $result.exitCode -ne 0) { throw "EVOLUTION_INFRA: formal verdict probe failed for stage $($ContractStage.key)." }
    try { ConvertFrom-EvolutionJsonText $result.stdout }
    catch { throw "EVOLUTION_INFRA: formal verdict probe returned invalid JSON for stage $($ContractStage.key)." }
}

function Get-EvolutionV2ReviewPositiveGate($Context,$Paths,$ContractStage,[string]$ChangeId,[string]$FlowId,[int]$Sequence) {
    $gate = [string](Get-EvolutionProperty (Get-EvolutionProperty $ContractStage 'checker') 'positiveGate' '')
    if ($gate -ne $script:MatrixEvolutionPositiveGate) { return [pscustomobject]@{action='bypass'} }
    $snapshot = Get-EvolutionV2Snapshot $Context $Paths $ChangeId $FlowId
    $verdict = Get-EvolutionV2FormalStageVerdict $Context $Paths $ContractStage $snapshot $ChangeId $Sequence
    if (-not [bool](Get-EvolutionProperty $verdict 'ok' $false) -or [bool](Get-EvolutionProperty $verdict 'blocked' $false)) {
        return [pscustomobject]@{action='bypass'}
    }

    $events = Read-EvolutionStageEvents (Join-Path $Paths.evidence 'stage-events.jsonl')
    $projection = Get-EvolutionStageEventProjection $Context.contract $events $ChangeId $FlowId
    if (-not [bool]$projection.ok) { throw "EVOLUTION_INFRA: cannot evaluate Review gate from stage events: $($projection.reason)" }
    $reviewIndex = [array]::IndexOf(@($Context.contract.workflow.stages.key),[string]$ContractStage.key)
    $implementationStage = @($Context.contract.workflow.stages[0..($reviewIndex - 1)] | Where-Object handler -eq 'implementation' | Select-Object -Last 1)[0]
    $implementations = @($projection.activeConfirmations | Where-Object stageKey -eq ([string]$implementationStage.key) | Select-Object -First 1)
    if (-not $implementations.Count) { throw 'EVOLUTION_INFRA: Review gate has no active implementation confirmation.' }
    $implementation = $implementations[0]
    $anchoredSha256 = [string](Get-EvolutionProperty $implementation 'focusedVerificationReceiptSha256' '')
    if ($anchoredSha256 -notmatch '^[a-f0-9]{64}$') { throw 'EVOLUTION_INFRA: Review gate has no controller-anchored focused verification receipt.' }

    $receiptInputs = @((Get-EvolutionProperty (Get-EvolutionProperty $ContractStage 'checker') 'evidenceInputs' @()) | Where-Object kind -eq 'evidence-receipt' | Select-Object -First 1)
    if (-not $receiptInputs.Count) { throw 'EVOLUTION_INFRA: Review positiveGate has no evidence-receipt input.' }
    $receiptInput = $receiptInputs[0]
    $relative = Get-EvolutionV2RelativePath ([string]$receiptInput.path) $ChangeId
    $absolute = Join-Path $Paths.worktree $relative
    if (-not (Test-Path -LiteralPath $absolute -PathType Leaf)) { throw "Controller-anchored focused verification receipt is missing: $relative" }
    if ((Get-FileHash -LiteralPath $absolute -Algorithm SHA256).Hash.ToLowerInvariant() -ne $anchoredSha256) {
        throw 'Controller-anchored focused verification receipt was modified after implementation confirmation.'
    }
    $receipt = Read-EvolutionJson $absolute
    if ([string](Get-EvolutionProperty $receipt 'changeId' '') -ne $ChangeId -or
        [string](Get-EvolutionProperty $receipt 'flowId' '') -ne $FlowId -or
        [string](Get-EvolutionProperty $receipt 'contractSha256' '') -ne [string]$Context.contract.canonicalSha256 -or
        [int](Get-EvolutionProperty $receipt 'revisionEpoch' -1) -ne [int]$snapshot.revisionEpoch) {
        throw 'Controller-anchored focused verification receipt is stale for the current change revision.'
    }
    $productSha256 = [string](Get-EvolutionV2ProductProjection $Context $Paths).sha256
    if ([string](Get-EvolutionProperty $receipt 'productProjectionSha256' '') -ne $productSha256 -or [string]$implementation.evidenceSha256 -ne $productSha256) {
        throw 'Controller-anchored focused verification receipt is stale for the current product projection.'
    }
    $commands = @((Get-EvolutionProperty (Get-EvolutionProperty $Context.task 'validation') 'focusedTests' @()) | ForEach-Object { [string]$_ })
    $receiptCommands = @((Get-EvolutionProperty $receipt 'commands' @()) | ForEach-Object { [string]$_ })
    $results = @((Get-EvolutionProperty $receipt 'results' @()))
    if ((ConvertTo-EvolutionCanonicalJson $receiptCommands) -ne (ConvertTo-EvolutionCanonicalJson $commands) -or
        (ConvertTo-EvolutionCanonicalJson @($results | ForEach-Object { [string](Get-EvolutionProperty $_ 'command' '') })) -ne (ConvertTo-EvolutionCanonicalJson $commands)) {
        throw 'Controller-anchored focused verification receipt does not match the focused command set.'
    }
    $testsLog = Join-Path $Paths.evidence 'tests.log'
    if (-not (Test-Path -LiteralPath $testsLog -PathType Leaf) -or
        [string](Get-EvolutionProperty $receipt 'testsLogSha256' '') -ne (Get-FileHash -LiteralPath $testsLog -Algorithm SHA256).Hash.ToLowerInvariant()) {
        throw 'Controller-anchored focused verification tests.log does not match its receipt.'
    }
    $passed = $results.Count -gt 0 -and (Test-MatrixFocusedTestsPassed $results)
    if ([bool](Get-EvolutionProperty $receipt 'passed' (-not $passed)) -ne $passed) {
        throw 'Controller-anchored focused verification receipt has an inconsistent passed result.'
    }
    if (-not $passed) {
        return [pscustomobject]@{action='block';payload=[pscustomobject][ordered]@{
            ok=$false;code='STAGE_CONTROLLER_EVIDENCE_BLOCKED';change=$ChangeId;flowId=$FlowId
            stage=[string]$ContractStage.key;verdict='approved';verdictSource='structured'
            blockers=@([pscustomobject]@{id='FOCUSED_VERIFICATION_RED'});repairTarget=[string]$implementationStage.key
            reviseStages=@([string]$implementationStage.key);message='Controller focused verification is not green for the current implementation.'
        }}
    }
    [pscustomobject]@{action='allow';focusedVerificationReceiptSha256=$anchoredSha256}
}

function Invoke-EvolutionV2FormalConfirm($Context,$Paths,$ContractStage,[string]$ChangeId,[string]$FlowId,[int]$Index,[int]$Sequence,$Extra) {
    $gate = Get-EvolutionV2ReviewPositiveGate $Context $Paths $ContractStage $ChangeId $FlowId $Sequence
    if ([string]$gate.action -eq 'block') { return [pscustomobject]@{accepted=$false;payload=$gate.payload;command=$null} }
    $result = Invoke-MatrixCli $Context $Paths.worktree (Join-Path $Paths.homeRoot 'candidate') @('confirm',([string]$ContractStage.key),$ChangeId,'--formal','--json') $Paths.evidence ("v2-confirm-{0:d3}-{1}" -f $Sequence,$ContractStage.key) 10 $true
    if ($result.process.timedOut) { throw "Formal confirm timed out for stage $($ContractStage.key)." }
    $payload = $result.payload
    if ($null -eq $payload) { throw "EVOLUTION_INFRA: formal confirm returned no JSON payload for stage $($ContractStage.key)." }
    if (-not [bool](Get-EvolutionProperty $payload 'ok' $false)) { return [pscustomobject]@{accepted=$false;payload=$payload;command=$result} }
    if ([string](Get-EvolutionProperty $payload 'change' '') -ne $ChangeId -or [string](Get-EvolutionProperty $payload 'flowId' '') -ne $FlowId -or
        [string](Get-EvolutionProperty $payload 'acceptedStage' '') -ne [string]$ContractStage.key) {
        throw 'EVOLUTION_INFRA: formal confirm receipt identity or accepted stage drifted.'
    }
    $snapshot = Get-EvolutionV2Snapshot $Context $Paths $ChangeId $FlowId
    $event = [ordered]@{
        schemaVersion=2;event='stage-accepted';timestampUtc=[DateTime]::UtcNow.ToString('o')
        changeId=$ChangeId;flowId=$FlowId;contractSha256=[string]$Context.contract.canonicalSha256
        stageIndex=$Index;stageKey=[string]$ContractStage.key;handler=[string]$ContractStage.handler
        requiredForDone=[bool]$ContractStage.requiredForDone;revisionEpoch=[int]$snapshot.revisionEpoch
        evidenceSha256=[string](@($snapshot.acceptedArtifactDigests | Where-Object stageKey -eq ([string]$ContractStage.key)).sha256 | Select-Object -First 1)
    }
    if ([string]$gate.action -eq 'allow') { $event.focusedVerificationReceiptSha256 = [string]$gate.focusedVerificationReceiptSha256 }
    foreach ($key in $Extra.Keys) { $event[$key] = $Extra[$key] }
    $null = Add-EvolutionV2ProjectedEvent $Context $Paths ([pscustomobject]$event) $ChangeId $FlowId
    [pscustomobject]@{accepted=$true;payload=$payload;command=$result;snapshot=$snapshot}
}

function Write-EvolutionV2TerminalReceipt($Context,$Paths,[string]$FailureKind,[string]$ChangeId,[string]$FlowId,$Details) {
    $receipt = [pscustomobject][ordered]@{
        schemaVersion=2;failureKind=$FailureKind;behaviorOutcome='workflow_failed'
        changeId=$ChangeId;flowId=$FlowId;contractSha256=[string]$Context.contract.canonicalSha256
        details=$Details;timestampUtc=[DateTime]::UtcNow.ToString('o')
    }
    Write-EvolutionJson (Join-Path $Paths.evidence 'terminal-receipt.json') $receipt
    $receipt
}

function Invoke-EvolutionV2Back($Context,$Paths,$Decision,$Snapshot,[string]$ChangeId,[string]$FlowId,[int]$Sequence) {
    $keys = @($Context.contract.workflow.stages | ForEach-Object { [string]$_.key })
    $targetIndex = [array]::IndexOf($keys,[string]$Decision.repairTarget)
    $suffix = @($keys[$targetIndex..($keys.Count - 1)])
    $reason = "arena:$($Decision.blockerFingerprint)"
    $back = Invoke-MatrixCli $Context $Paths.worktree (Join-Path $Paths.homeRoot 'candidate') @('back',$ChangeId,'--to',([string]$Decision.repairTarget),'--reason',$reason,'--json') $Paths.evidence ("v2-back-{0:d3}" -f $Sequence) 10 $true
    $payload = $back.payload
    Assert-EvolutionV2CliIdentity $payload $ChangeId $FlowId
    if ([string](Get-EvolutionProperty $payload 'from' '') -ne [string]$Decision.blockedAtStage -or
        [string](Get-EvolutionProperty $payload 'to' '') -ne [string]$Decision.repairTarget -or
        [string](Get-EvolutionProperty $payload 'currentStage' '') -ne [string]$Decision.repairTarget -or
        [string](Get-EvolutionProperty $payload 'reason' '') -ne $reason -or
        (ConvertTo-EvolutionCanonicalJson @((Get-EvolutionProperty $payload 'invalidated' @()))) -ne (ConvertTo-EvolutionCanonicalJson $suffix)) {
        throw 'EVOLUTION_INFRA: matspec back receipt does not match the requested exact suffix invalidation.'
    }
    $fresh = Get-EvolutionV2Snapshot $Context $Paths $ChangeId $FlowId
    if ([int]$fresh.revisionEpoch -ne ([int]$Snapshot.revisionEpoch + 1)) { throw 'EVOLUTION_INFRA: runtime backtrack epoch did not advance exactly once.' }
    $history = @($fresh.history | Where-Object { [string](Get-EvolutionProperty $_ 'action' '') -eq 'backtrack' })
    $last = $history[-1]
    if ([string](Get-EvolutionProperty $last 'change' '') -ne $ChangeId -or
        [string](Get-EvolutionProperty $last 'flowId' '') -ne $FlowId -or
        [string](Get-EvolutionProperty $last 'from' '') -ne [string]$Decision.blockedAtStage -or
        [string](Get-EvolutionProperty $last 'to' '') -ne [string]$Decision.repairTarget -or
        (ConvertTo-EvolutionCanonicalJson @((Get-EvolutionProperty $last 'invalidated' @()))) -ne (ConvertTo-EvolutionCanonicalJson $suffix) -or
        [string](Get-EvolutionProperty $last 'backtrackRecordDigest' '') -ne [string](Get-EvolutionProperty $payload 'backtrackRecordDigest' '') -or
        [int](Get-EvolutionProperty $last 'backtrackOrdinal' 0) -ne [int](Get-EvolutionProperty $payload 'backtrackOrdinal' -1)) {
        throw 'EVOLUTION_INFRA: matspec back payload and persisted history receipt do not match.'
    }
    $null = Sync-EvolutionV2BacktrackReceipts $Context $Paths $ChangeId $FlowId
    $fresh
}

function Invoke-MatrixEvolutionOneRunV1($Context,$Row,[bool]$Resume=$false) {
    $runId = [string]$Row.runId
    $records = @(Get-EvolutionAttemptRecords $Context $runId | ForEach-Object { Get-EvolutionEffectiveAttempt $Context $_ })
    $decision = Get-EvolutionAttemptDecision $records $Resume
    if ([string]$decision.action -eq 'return') { return $decision.record.state }
    $attempt = [int]$decision.attempt
    $attemptInfo = Initialize-EvolutionAttempt $Context $Row $attempt
    $physicalRunId = [string]$attemptInfo.physicalRunId
    $paths = $attemptInfo.paths
    $statePath = Join-Path $paths.evidence 'state.json'
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $existing = Read-EvolutionJson $statePath
        if ([string]$existing.status -in @('completed','failed','timed_out')) { return $existing }
        if (-not $Resume) { throw "$runId has partial state; pass -Resume for exact-change recovery." }
    }
    $started = [DateTime]::UtcNow
    $changeId = Get-EvolutionChangeId $Context $Row $attempt
    $flowId = ''
    $behaviorStarted = $false
    $blockedTerminal = $false
    try {
        $null = Assert-EvolutionCampaignContract $Context
        $candidateHome = Join-Path $paths.homeRoot 'candidate'
        $activeStatePath = Join-Path $paths.worktree "matspec\changes\$changeId\.matspec-state.json"
        if ($Resume -and (Test-Path -LiteralPath $activeStatePath -PathType Leaf)) {
            $active = Read-EvolutionJson $activeStatePath
            $flowId = [string]$active.flowId
        }
        else {
            $start = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('start',$changeId,'--json') $paths.evidence 'change-start' 10 $true
            Assert-EvolutionCliIdentity $start.payload $changeId
            $flowId = [string](Get-EvolutionProperty $start.payload 'flowId' '')
            if (-not $flowId) { throw 'EVOLUTION_INFRA: MatrixSpec start returned no flowId.' }
            $active = Get-EvolutionActiveState $Context $paths $changeId
        }
        if ([string]$active.change -ne $changeId -or [string]$active.flowId -ne $flowId) { throw 'EVOLUTION_INFRA: exact active change identity drifted.' }
        try { $null = Assert-EvolutionRuntimeWorkflow $active.workflow $Context.contract }
        catch { throw "EVOLUTION_INFRA: frozen runtime workflow does not match the generation contract: $($_.Exception.Message)" }
        $behaviorStarted = $true
        $task = Get-Content -Raw -LiteralPath (Join-Path $Context.campaign 'task.md')
        $acceptedEvents = @(Read-EvolutionStageEvents (Join-Path $paths.evidence 'stage-events.jsonl') | Where-Object event -eq 'stage-accepted')
        $startIndex = $acceptedEvents.Count
        if (@($acceptedEvents | Where-Object { [bool](Get-EvolutionProperty $_ 'blockedTerminal' $false) }).Count) { $blockedTerminal = $true }
        for ($index = $startIndex; $index -lt @($Context.contract.workflow.stages).Count; $index++) {
            $stage = @($Context.contract.workflow.stages)[$index]
            $current = Get-EvolutionCurrentStage $Context $paths $changeId $flowId ([string]$stage.key) $index
            switch ([string]$stage.handler) {
                'document' { Invoke-EvolutionDocumentHandler $Context $paths $stage $current $task $changeId $flowId $index }
                'validation' { Invoke-EvolutionValidationHandler $Context $paths $stage $current $task $changeId $flowId $index }
                'implementation' {
                    $result = Invoke-EvolutionImplementationHandler $Context $paths $stage $current $task $changeId $flowId $index
                    $blockedTerminal = $blockedTerminal -or [bool]$result.blockedTerminal
                }
                'review' { Invoke-EvolutionReviewHandler $Context $paths $stage $current $task $changeId $flowId $index }
                default { throw "EVOLUTION_INFRA: compiled contract exposed unknown handler '$($stage.handler)'." }
            }
        }
        $completion = Invoke-EvolutionFinalization $Context $paths $task $changeId $flowId $blockedTerminal
        if (-not [bool]$completion.workflowCompleted) { throw 'EVOLUTION_INFRA: controller completion record was not completed.' }
        $classification = Get-EvolutionOutcomeClassification 'completed' $blockedTerminal
        Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started
    }
    catch {
        $outcome = if (-not (Test-EvolutionCandidateBehaviorStarted $paths) -or (Test-EvolutionInfrastructureError $_.Exception)) {
            'infrastructure_invalid'
        }
        elseif (Test-EvolutionTimeoutError $_.Exception) { 'workflow_timed_out' }
        else { 'workflow_failed' }
        $classification = Get-EvolutionOutcomeClassification $outcome $blockedTerminal
        Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started $_.Exception.Message
    }
}

function Invoke-MatrixEvolutionOneRunV2($Context,$Row,[bool]$Resume=$false) {
    $runId = [string]$Row.runId
    $records = @(Get-EvolutionAttemptRecords $Context $runId | ForEach-Object { Get-EvolutionEffectiveAttempt $Context $_ })
    $decision = Get-EvolutionAttemptDecision $records $Resume
    if ([string]$decision.action -eq 'return') { return $decision.record.state }
    $attempt = [int]$decision.attempt
    $attemptInfo = Initialize-EvolutionAttempt $Context $Row $attempt
    $physicalRunId = [string]$attemptInfo.physicalRunId
    $paths = $attemptInfo.paths
    $statePath = Join-Path $paths.evidence 'state.json'
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $existing = Read-EvolutionJson $statePath
        if ([string]$existing.status -in @('completed','failed','timed_out')) { return $existing }
        if (-not $Resume) { throw "$runId has partial state; pass -Resume for exact-change recovery." }
    }
    $rawMaxBacktracks = Get-EvolutionProperty $Context.experiment.driverConfig 'maxBacktracks' $null
    if ($null -eq $rawMaxBacktracks) { throw 'EVOLUTION_INFRA: v2 experiment must explicitly declare driverConfig.maxBacktracks.' }
    $maxBacktracks = [int]$rawMaxBacktracks
    if ($maxBacktracks -lt 0 -or [string]$rawMaxBacktracks -notmatch '^\d+$') { throw 'EVOLUTION_INFRA: driverConfig.maxBacktracks must be a non-negative integer.' }
    $stageCount = @($Context.contract.workflow.stages).Count
    $transitionCeiling = ($stageCount * ($maxBacktracks + 1)) + $maxBacktracks + 1
    $transitionCount = 0
    $started = [DateTime]::UtcNow
    $changeId = Get-EvolutionChangeId $Context $Row $attempt
    $flowId = ''
    $blockedTerminal = $false
    try {
        $null = Assert-EvolutionCampaignContract $Context
        $candidateHome = Join-Path $paths.homeRoot 'candidate'
        $activeStatePath = Join-Path $paths.worktree "matspec\changes\$changeId\.matspec-state.json"
        if ($Resume -and (Test-Path -LiteralPath $activeStatePath -PathType Leaf)) {
            $active = Read-EvolutionJson $activeStatePath
            $flowId = [string](Get-EvolutionProperty $active 'flowId' '')
            if (-not $flowId) { throw 'EVOLUTION_INFRA: resumed MatrixSpec state has no flowId.' }
            $snapshot = Sync-EvolutionV2BacktrackReceipts $Context $paths $changeId $flowId
        }
        else {
            $start = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('start',$changeId,'--json') $paths.evidence 'change-start' 10 $true
            Assert-EvolutionCliIdentity $start.payload $changeId
            $flowId = [string](Get-EvolutionProperty $start.payload 'flowId' '')
            if (-not $flowId) { throw 'EVOLUTION_INFRA: MatrixSpec start returned no flowId.' }
            $snapshot = Get-EvolutionV2Snapshot $Context $paths $changeId $flowId
        }
        $durableEvents = @(Read-EvolutionStageEvents (Join-Path $paths.evidence 'stage-events.jsonl'))
        $transitionCount = @($durableEvents | Where-Object { [string]$_.event -in @('stage-accepted','backtrack-consumed') }).Count
        $task = Get-Content -Raw -LiteralPath (Join-Path $Context.campaign 'task.md')
        while ($true) {
            $transitionCount++
            if ($transitionCount -gt $transitionCeiling) {
                $details = [pscustomobject][ordered]@{reason='transition-ceiling';transitionCount=$transitionCount;transitionCeiling=$transitionCeiling;revisionEpoch=[int]$snapshot.revisionEpoch}
                $receipt = Write-EvolutionV2TerminalReceipt $Context $paths 'workflow_blocked' $changeId $flowId $details
                $classification = Get-EvolutionOutcomeClassification 'workflow_failed' $blockedTerminal
                return Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started 'State transition ceiling was reached.' 'workflow_blocked'
            }
            $current = Get-EvolutionV2CurrentStage $Context $paths $changeId $flowId $transitionCount
            $snapshot = Get-EvolutionV2Snapshot $Context $paths $changeId $flowId
            if ([bool]$current.complete -or [string]$snapshot.currentStage -eq 'completed') {
                $completion = Invoke-EvolutionFinalization $Context $paths $task $changeId $flowId $blockedTerminal
                if (-not [bool]$completion.workflowCompleted) { throw 'EVOLUTION_INFRA: controller completion record was not completed.' }
                $classification = Get-EvolutionOutcomeClassification 'completed' $blockedTerminal
                return Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started
            }
            if ($null -eq $current.stage) { throw 'EVOLUTION_INFRA: matspec go returned neither a current stage nor done.' }
            $stageKey = [string](Get-EvolutionProperty $current.stage 'key' '')
            if ($stageKey -ne [string]$snapshot.currentStage) { throw 'EVOLUTION_INFRA: matspec go stage does not match persisted currentStage.' }
            $keys = @($Context.contract.workflow.stages | ForEach-Object { [string]$_.key })
            $stageIndex = [array]::IndexOf($keys,$stageKey)
            if ($stageIndex -lt 0) { throw "EVOLUTION_INFRA: runtime selected stage outside the contract: $stageKey" }
            $contractStage = @($Context.contract.workflow.stages)[$stageIndex]
            $work = Invoke-EvolutionV2StageWork $Context $paths $contractStage $current $task $changeId $flowId $snapshot
            if ([string](Get-EvolutionProperty $work 'action' 'confirm') -eq 'back') {
                $backPayload = [pscustomobject][ordered]@{
                    ok=$false;change=$changeId;flowId=$flowId;stage=$stageKey
                    blockers=@([pscustomobject]@{id='IMPLEMENTATION_READINESS'})
                    repairTarget=[string]$work.repairTarget
                }
                $recovery = Get-EvolutionV2NormalizedBlockedVerdict $Context $backPayload $snapshot $changeId $flowId
                if ([int]$snapshot.revisionEpoch -ge $maxBacktracks) {
                    $details = [pscustomobject][ordered]@{reason='max-backtracks';maxBacktracks=$maxBacktracks;recovery=$recovery}
                    $receipt = Write-EvolutionV2TerminalReceipt $Context $paths 'workflow_blocked' $changeId $flowId $details
                    $classification = Get-EvolutionOutcomeClassification 'workflow_failed' $blockedTerminal
                    return Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started 'Workflow recovery stopped: max-backtracks' 'workflow_blocked'
                }
                $snapshot = Invoke-EvolutionV2Back $Context $paths $recovery $snapshot $changeId $flowId $transitionCount
                continue
            }
            $confirm = Invoke-EvolutionV2FormalConfirm $Context $paths $contractStage $changeId $flowId $stageIndex $transitionCount $work.extra
            $verdictCorrectionCount = 0
            while (-not [bool]$confirm.accepted -and (Test-EvolutionV2CorrectableVerdict $contractStage ([string](Get-EvolutionProperty $confirm.payload 'code' '')))) {
                if ($transitionCount -ge $transitionCeiling) {
                    $details = [pscustomobject][ordered]@{reason='verdict-correction-transition-ceiling';transitionCount=$transitionCount;transitionCeiling=$transitionCeiling;stageKey=$stageKey}
                    $receipt = Write-EvolutionV2TerminalReceipt $Context $paths 'workflow_blocked' $changeId $flowId $details
                    $classification = Get-EvolutionOutcomeClassification 'workflow_failed' $blockedTerminal
                    return Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started 'Formal verdict correction reached the transition ceiling.' 'workflow_blocked'
                }
                $verdictCorrectionCount++
                $transitionCount++
                $null = Invoke-EvolutionV2VerdictCorrection $Context $paths $contractStage $current.stage $confirm.payload $work.extra $changeId $verdictCorrectionCount
                $confirm = Invoke-EvolutionV2FormalConfirm $Context $paths $contractStage $changeId $flowId $stageIndex $transitionCount $work.extra
            }
            if ([bool]$confirm.accepted) {
                $blockedTerminal = $blockedTerminal -or [bool](Get-EvolutionProperty $work.extra 'blockedTerminal' $false)
                $snapshot = $confirm.snapshot
                continue
            }
            $code = [string](Get-EvolutionProperty $confirm.payload 'code' '')
            if ($code -in @('STAGE_VERDICT_BLOCKED','STAGE_CONTROLLER_EVIDENCE_BLOCKED')) {
                $recovery = Get-EvolutionV2NormalizedBlockedVerdict $Context $confirm.payload $snapshot $changeId $flowId
                if ([int]$snapshot.revisionEpoch -ge $maxBacktracks) {
                    $details = [pscustomobject][ordered]@{reason='max-backtracks';maxBacktracks=$maxBacktracks;recovery=$recovery}
                    $receipt = Write-EvolutionV2TerminalReceipt $Context $paths 'workflow_blocked' $changeId $flowId $details
                    $classification = Get-EvolutionOutcomeClassification 'workflow_failed' $blockedTerminal
                    return Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started 'Workflow recovery stopped: max-backtracks' 'workflow_blocked'
                }
                $snapshot = Invoke-EvolutionV2Back $Context $paths $recovery $snapshot $changeId $flowId $transitionCount
                continue
            }
            if ($code -like 'STAGE_VERDICT_*') {
                $details = [pscustomobject][ordered]@{code=$code;stageKey=$stageKey;payload=$confirm.payload}
                $receipt = Write-EvolutionV2TerminalReceipt $Context $paths 'verdict_invalid' $changeId $flowId $details
                $classification = Get-EvolutionOutcomeClassification 'workflow_failed' $blockedTerminal
                return Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started "Formal verdict was invalid: $code" 'verdict_invalid'
            }
            throw "EVOLUTION_INFRA: formal confirm failed outside verdict handling: $code"
        }
    }
    catch {
        $outcome = if (-not (Test-EvolutionCandidateBehaviorStarted $paths) -or (Test-EvolutionInfrastructureError $_.Exception)) {
            'infrastructure_invalid'
        }
        elseif (Test-EvolutionTimeoutError $_.Exception) { 'workflow_timed_out' }
        else { 'workflow_failed' }
        $classification = Get-EvolutionOutcomeClassification $outcome $blockedTerminal
        Write-EvolutionRunState $Context $paths $Row $attempt $physicalRunId $classification $changeId $flowId $started $_.Exception.Message
    }
}

function Invoke-MatrixEvolutionOneRun($Context,$Row,[bool]$Resume=$false) {
    switch ([string]$Context.contract.adapterProtocol) {
        'matrixspec-start-go-accept-done-v1' { Invoke-MatrixEvolutionOneRunV1 $Context $Row $Resume }
        'matrixspec-start-go-accept-back-done-v2' { Invoke-MatrixEvolutionOneRunV2 $Context $Row $Resume }
        default { throw "EVOLUTION_INFRA: unsupported MatrixSpec evolution adapter protocol: $($Context.contract.adapterProtocol)" }
    }
}

function Invoke-MatrixEvolutionRun {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-EvolutionContext $ExperimentPath $PlanPath
    if ($InternalRunId) {
        $row = @($context.plan.rows | Where-Object { [string]$_.runId -eq $InternalRunId })
        if ($row.Count -ne 1) { throw "Unknown internal run: $InternalRunId" }
        return Invoke-MatrixEvolutionOneRun $context $row[0] $Resume
    }
    $ordered = @(Get-MatrixDeterministicRunOrder $context.plan.rows ([int](Get-EvolutionProperty $context.experiment.driverConfig 'runOrderSeed' 0)))
    Write-EvolutionJson (Join-Path $context.campaign 'state\run-order.json') ([ordered]@{
        schemaVersion=1;order=@($ordered | ForEach-Object { [ordered]@{runId=[string]$_.runId;replicate=[int]$_.replicate} })
    })
    $driverValue=$DriverPath;$experimentValue=$context.experimentPath;$planValue=$PlanPath;$resumeValue=$Resume
    $outcomes = @($ordered | ForEach-Object -Parallel {
        try {
            $state = & $using:driverValue -Action Run -ExperimentPath $using:experimentValue -PlanPath $using:planValue -InternalRunId ([string]$_.runId) -Resume:$using:resumeValue
            [pscustomobject]@{runId=[string]$_.runId;ok=$true;validity=[string]$state.validity;behaviorOutcome=$state.behaviorOutcome;error=$state.error}
        }
        catch { [pscustomobject]@{runId=[string]$_.runId;ok=$false;validity='infrastructure_invalid';behaviorOutcome=$null;error=$_.Exception.Message} }
    } -ThrottleLimit ([int]$context.experiment.driverConfig.maxParallel))
    Write-EvolutionJson (Join-Path $context.campaign 'reports\run-outcomes.json') ([ordered]@{schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o');outcomes=$outcomes})
    [pscustomobject]@{action='Run';campaign=$context.campaign;runs=$outcomes.Count;infrastructureInvalid=@($outcomes | Where-Object validity -eq 'infrastructure_invalid').Count;status='complete'}
}

function Set-EvolutionInfrastructureInvalid($Context,$Paths,$State,[string]$Reason) {
    $state = $State | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $state.validity = 'infrastructure_invalid'
    $state.behaviorOutcome = $null
    $state.workflowCompleted = $false
    $state.occupiesCell = $false
    $state.status = 'infrastructure_invalid'
    $state | Add-Member -NotePropertyName infrastructureReason -NotePropertyValue $Reason -Force
    Write-EvolutionJson (Join-Path $Paths.evidence 'state.json') $state
    $state
}

function Write-EvolutionGitEvidence($Context,$Paths) {
    $productPaths = @($Context.task.validation.productDiffPaths | ForEach-Object { ([string]$_).Replace('\','/') })
    $base = ([string](Invoke-MatrixGit $Paths.worktree rev-list --max-parents=0 HEAD)).Trim()
    $intentPaths = @($productPaths | Where-Object { Test-Path -LiteralPath (Join-Path $Paths.worktree $_) })
    if ($intentPaths.Count) {
        $null = @(& git -C $Paths.worktree add -N -- @intentPaths)
        if ($LASTEXITCODE -ne 0) { throw 'Cannot freeze product intent-to-add paths.' }
    }
    $productDiff = @(& git -C $Paths.worktree diff --binary $base -- @productPaths)
    if ($LASTEXITCODE -ne 0) { throw 'Cannot freeze product diff.' }
    Write-MatrixText (Join-Path $Paths.evidence 'product-code.diff') (($productDiff -join "`n") + "`n")
    $fullDiff = @(& git -C $Paths.worktree diff --binary $base)
    if ($LASTEXITCODE -ne 0) { throw 'Cannot freeze workspace diff.' }
    Write-MatrixText (Join-Path $Paths.evidence 'workspace.diff') (($fullDiff -join "`n") + "`n")
    Write-MatrixText (Join-Path $Paths.evidence 'git-status.txt') ((@(& git -C $Paths.worktree status --short --untracked-files=all) -join "`n") + "`n")
    Write-MatrixText (Join-Path $Paths.evidence 'git-log.txt') ((@(& git -C $Paths.worktree log --oneline --decorate -5) -join "`n") + "`n")
}

function Invoke-MatrixEvolutionFreeze {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-EvolutionContext $ExperimentPath $PlanPath
    $null = Assert-EvolutionCampaignContract $context
    $invalid = 0
    $attemptCount = 0
    foreach ($row in @($context.plan.rows)) {
        $records = @(Get-EvolutionAttemptRecords $context ([string]$row.runId))
        if (-not $records.Count) { throw "Cannot freeze missing cell attempts: $($row.runId)" }
        foreach ($record in $records) {
            $attemptCount++
            $paths = Get-MatrixRunPaths $context ([string]$record.physicalRunId)
            $state = Read-EvolutionJson (Join-Path $paths.evidence 'state.json')
            $correction = Get-EvolutionClassificationCorrection $context ([string]$record.physicalRunId)
            $effectiveStateValidity = if ($null -ne $correction) { [string]$correction.validity } else { [string]$state.validity }
            if ([string]$state.status -notin @('completed','failed','timed_out','infrastructure_invalid')) { throw "Cannot freeze non-terminal attempt: $($record.physicalRunId)" }
            $existingManifestPath = Join-Path $paths.evidence 'manifest.json'
            if (Test-Path -LiteralPath $existingManifestPath -PathType Leaf) {
                $existingManifest = Test-EvolutionEvidenceManifest $paths.evidence
                $disposition = Get-EvolutionFrozenAttemptDisposition $existingManifest $correction ([string]$record.physicalRunId)
                if ($disposition -eq 'quarantined') { $invalid++; continue }
                if ($effectiveStateValidity -eq 'infrastructure_invalid') { $invalid++ }
                continue
            }
            if ($effectiveStateValidity -eq 'valid_behavior') {
                try {
                Assert-MatrixFrozenGit $paths.worktree ([string]$context.task.baseline.commit) -AllowDirty | Out-Null
                $tests = @(Invoke-MatrixFocusedTests $context $paths)
                Write-EvolutionJson (Join-Path $paths.evidence 'focused-tests.json') $tests
                Write-EvolutionGitEvidence $context $paths
                foreach ($entry in @(
                    @{source='matspec';target='process-artifacts\matspec'},
                    @{source='.matspec-cli\runs';target='process-artifacts\runtime-runs'},
                    @{source='.agents\skills';target='process-artifacts\installed-skills'}
                )) {
                    $source = Join-Path $paths.worktree $entry.source
                    if (Test-Path -LiteralPath $source) { Copy-MatrixDirectorySnapshot $source (Join-Path $paths.evidence $entry.target) }
                }
                }
                catch {
                    $invalid++
                    $state = Set-EvolutionInfrastructureInvalid $context $paths $state "cannot-freeze-or-isolation-broken:$($_.Exception.Message)"
                }
            }
            else { $invalid++ }
            Copy-MatrixSessionTrees $paths
            Write-EvolutionJson (Join-Path $paths.evidence 'freeze.json') ([ordered]@{
                schemaVersion=1;runId=[string]$row.runId;physicalRunId=[string]$record.physicalRunId;attempt=[int]$record.attempt
                validity=$effectiveStateValidity;frozenAtUtc=[DateTime]::UtcNow.ToString('o')
            })
            Write-MatrixEvidenceManifest $paths.evidence
        }
    }
    [pscustomobject]@{action='Freeze';campaign=$context.campaign;cells=@($context.plan.rows).Count;attempts=$attemptCount;infrastructureInvalid=$invalid;status='complete'}
}

function Get-EvolutionFrozenAttemptDisposition($Manifest,$Correction,[string]$PhysicalRunId) {
    if ([bool]$Manifest.ok) { return 'accepted' }
    if ($null -ne $Correction -and [string]$Correction.physicalRunId -eq $PhysicalRunId -and
        [string]$Correction.validity -eq 'infrastructure_invalid' -and
        -not [string]::IsNullOrWhiteSpace([string]$Correction.reason)) {
        return 'quarantined'
    }
    throw "Existing frozen attempt evidence drifted: $PhysicalRunId"
}

function Test-EvolutionEvidenceManifest([string]$EvidenceRoot) {
    $path = Join-Path $EvidenceRoot 'manifest.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return [pscustomobject]@{ok=$false;findings=@('manifest-missing')} }
    $manifest = Read-EvolutionJson $path
    $findings = @()
    $listed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($file in @($manifest.files)) {
        $relative = ([string]$file.path).Replace('\','/')
        $null = $listed.Add($relative)
        $candidate = Join-Path $EvidenceRoot $relative
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { $findings += "manifest-file-missing:$($file.path)"; continue }
        $hash = (Get-FileHash -LiteralPath $candidate -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($hash -ne [string]$file.sha256) { $findings += "manifest-hash-mismatch:$($file.path)" }
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $EvidenceRoot -File -Recurse | Where-Object FullName -ne $path)) {
        $relative = $file.FullName.Substring($EvidenceRoot.Length).TrimStart('\','/').Replace('\','/')
        if (-not $listed.Contains($relative)) { $findings += "manifest-unlisted-file:$relative" }
    }
    [pscustomobject]@{ok=($findings.Count -eq 0);findings=$findings}
}

function Invoke-MatrixEvolutionAudit {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-EvolutionContext $ExperimentPath $PlanPath
    $null = Assert-EvolutionCampaignContract $context
    $audits = @()
    foreach ($row in @($context.plan.rows)) {
      foreach ($record in @(Get-EvolutionAttemptRecords $context ([string]$row.runId))) {
        $paths = Get-MatrixRunPaths $context ([string]$record.physicalRunId)
        $state = Read-EvolutionJson (Join-Path $paths.evidence 'state.json')
        $correction = Get-EvolutionClassificationCorrection $context ([string]$record.physicalRunId)
        $manifest = Test-EvolutionEvidenceManifest $paths.evidence
        $findings = @($manifest.findings)
        $workflowFindings = @()
        $testsPath = Join-Path $paths.evidence 'focused-tests.json'
        $tests = if (Test-Path -LiteralPath $testsPath -PathType Leaf) { @(Read-EvolutionJson $testsPath) } else { @() }
        if ([string]$state.validity -eq 'valid_behavior') {
            foreach ($required in @('product-code.diff','workspace.diff','tests.log','focused-tests.json','freeze.json')) {
                if (-not (Test-Path -LiteralPath (Join-Path $paths.evidence $required) -PathType Leaf)) { $findings += "required-evidence-missing:$required" }
            }
            if ([string]$state.contractSha256 -ne [string]$context.contract.canonicalSha256) { $findings += 'state-contract-mismatch' }
            if ([bool]$state.workflowCompleted) {
                $events = Read-EvolutionStageEvents (Join-Path $paths.evidence 'stage-events.jsonl')
                $check = Test-EvolutionStageEvents $context.contract $events ([string]$state.changeId) ([string]$state.flowId)
                if (-not $check.ok) { $findings += "completion-events-invalid:$($check.reason)" }
                $completionPath = Join-Path $paths.evidence 'completion.json'
                if (-not (Test-Path -LiteralPath $completionPath -PathType Leaf)) { $findings += 'completion-record-missing' }
                else {
                    $completion = Read-EvolutionJson $completionPath
                    if (-not [bool]$completion.workflowCompleted -or [string]$completion.contractSha256 -ne [string]$context.contract.canonicalSha256 -or
                        [string]$completion.changeId -ne [string]$state.changeId -or [string]$completion.flowId -ne [string]$state.flowId) {
                        $findings += 'completion-record-mismatch'
                    }
                }
            }
            else { $workflowFindings += "behavior-outcome:$($state.behaviorOutcome)" }
            if (-not (Test-MatrixFocusedTestsPassed $tests)) { $workflowFindings += 'focused-tests-failed' }
        }
        $effectiveValidity = if ($null -ne $correction) { [string]$correction.validity }
            elseif ($findings.Count -and [string]$state.validity -eq 'valid_behavior') { 'infrastructure_invalid' }
            else { [string]$state.validity }
        $audit = [ordered]@{
            schemaVersion=1;runId=[string]$row.runId;physicalRunId=[string]$record.physicalRunId;attempt=[int]$record.attempt
            originalValidity=[string]$state.validity;validity=$effectiveValidity
            evidenceIntegrityPassed=($findings.Count -eq 0);workflowCompleted=[bool]$state.workflowCompleted
            focusedTestsPassed=($effectiveValidity -eq 'valid_behavior' -and (Test-MatrixFocusedTestsPassed $tests))
            passed=($findings.Count -eq 0);findings=$findings;workflowFindings=$workflowFindings
            classificationCorrection=if($null -ne $correction){$correction}else{$null}
        }
        Write-EvolutionJson (Join-Path $context.campaign "audit\attempts\$($record.physicalRunId).json") $audit
        $audits += $audit
      }
    }
    Write-EvolutionJson (Join-Path $context.campaign 'reports\treatment-audit.json') ([ordered]@{schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o');runs=$audits})
    [pscustomobject]@{action='Audit';campaign=$context.campaign;runs=$audits.Count;infrastructureInvalid=@($audits | Where-Object validity -eq 'infrastructure_invalid').Count;status='complete'}
}

function Get-EvolutionEffectiveAttempt($Context,$Record) {
    $auditPath = Join-Path $Context.campaign "audit\attempts\$($Record.physicalRunId).json"
    $audit = if (Test-Path -LiteralPath $auditPath -PathType Leaf) { Read-EvolutionJson $auditPath } else { $null }
    $correction = Get-EvolutionClassificationCorrection $Context ([string]$Record.physicalRunId)
    [pscustomobject]@{
        attempt=[int]$Record.attempt;physicalRunId=[string]$Record.physicalRunId;state=$Record.state;audit=$audit;correction=$correction
        validity=if($null -ne $correction){[string]$correction.validity}elseif($null -ne $audit){[string]$audit.validity}else{[string]$Record.state.validity}
    }
}

function Get-EvolutionSelectedAttempts($Context) {
    $selected = @()
    foreach ($row in @($Context.plan.rows)) {
        $effective = @(Get-EvolutionAttemptRecords $Context ([string]$row.runId) | ForEach-Object { Get-EvolutionEffectiveAttempt $Context $_ })
        $match = @($effective | Where-Object validity -eq 'valid_behavior' | Sort-Object attempt | Select-Object -First 1)
        if ($match.Count) { $selected += [pscustomobject]@{row=$row;attempt=$match[0]} }
    }
    $selected
}

function Get-EvolutionValidBehaviorContext($Context) {
    $copy = $Context | ConvertTo-Json -Depth 30 | ConvertFrom-Json
    $rows = @(Get-EvolutionSelectedAttempts $Context | ForEach-Object {
        $row = $_.row | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $logicalRunId = [string]$row.runId
        $row.runId = [string]$_.attempt.physicalRunId
        $row | Add-Member -NotePropertyName cellId -NotePropertyValue $logicalRunId -Force
        $row | Add-Member -NotePropertyName logicalRunId -NotePropertyValue $logicalRunId -Force
        $row | Add-Member -NotePropertyName attempt -NotePropertyValue ([int]$_.attempt.attempt) -Force
        $row
    })
    $copy.plan.rows = @($rows)
    $copy.experiment.model = [string]$Context.experiment.driverConfig.judgeModel
    $copy.experiment.reasoningEffort = [string]$Context.experiment.driverConfig.judgeReasoningEffort
    $copy
}

function Get-EvolutionBlindMap($Context) {
    $path = Join-Path $Context.campaign 'state\blind-map.json'
    $runIds = @($Context.plan.rows | ForEach-Object { [string]$_.runId } | Sort-Object)
    $entries = [Collections.Generic.List[object]]::new()
    $existing = $null
    $mapChanged = $false
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $existing = Read-EvolutionJson $path
        $existingRunIds = @($existing.candidates | ForEach-Object { [string]$_.runId } | Sort-Object)
        $stale = @($existingRunIds | Where-Object { $_ -notin $runIds })
        foreach ($entry in @($existing.candidates)) { $entries.Add($entry) }
        foreach ($staleRunId in $stale) {
            $correction = Get-EvolutionClassificationCorrection $Context $staleRunId
            $statePath = Join-Path $Context.campaign "runs\$staleRunId\state.json"
            if ($null -eq $correction -or -not (Test-Path -LiteralPath $statePath -PathType Leaf)) {
                throw 'EVOLUTION_INFRA: a previously blinded valid attempt is no longer selected.'
            }
            $staleState = Read-EvolutionJson $statePath
            $cellId = [string](Get-EvolutionProperty $staleState 'cellId' '')
            $staleAttempt = [int](Get-EvolutionProperty $staleState 'attempt' 0)
            $replacementRows = @($Context.plan.rows | Where-Object {
                [string](Get-EvolutionProperty $_ 'cellId' '') -eq $cellId -and
                [int](Get-EvolutionProperty $_ 'attempt' 0) -gt $staleAttempt -and
                [string]$_.runId -notin $existingRunIds
            })
            $staleEntries = @($entries | Where-Object { [string]$_.runId -eq $staleRunId })
            if (-not $cellId -or $staleAttempt -lt 1 -or $replacementRows.Count -ne 1 -or $staleEntries.Count -ne 1) {
                throw 'EVOLUTION_INFRA: a previously blinded valid attempt is no longer selected.'
            }
            $staleEntries[0] | Add-Member -NotePropertyName runId -NotePropertyValue ([string]$replacementRows[0].runId) -Force
            $mapChanged = $true
        }
    }
    $mapped = @($entries | ForEach-Object { [string]$_.runId })
    $missing = @($Context.plan.rows | Where-Object { [string]$_.runId -notin $mapped } | Sort-Object { [guid]::NewGuid() })
    foreach ($row in $missing) {
        $index = $entries.Count
        if ($index -ge 26) { throw 'MatrixSpec blind map supports at most 26 candidates.' }
        $entries.Add([ordered]@{candidate=('Candidate-' + [char]([int][char]'A' + $index));runId=[string]$row.runId})
    }
    if ((Test-Path -LiteralPath $path -PathType Leaf) -and -not $missing.Count -and -not $mapChanged) { return $existing }
    Write-EvolutionJson $path ([ordered]@{
        schemaVersion=1;generatedAtUtc=if($null -ne $existing){[string]$existing.generatedAtUtc}else{[DateTime]::UtcNow.ToString('o')}
        updatedAtUtc=[DateTime]::UtcNow.ToString('o');candidates=@($entries)
    })
    Read-EvolutionJson $path
}

function Invoke-MatrixEvolutionJudge {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $base = Get-EvolutionContext $ExperimentPath $PlanPath
    $context = Get-EvolutionValidBehaviorContext $base
    if (-not @($context.plan.rows).Count) { return [pscustomobject]@{action='Judge';campaign=$context.campaign;judgments=0;status='complete'} }
    $map = Get-EvolutionBlindMap $context
    if ($InternalCandidate) {
        if ($JudgeReplicate -lt 1 -or -not @($map.candidates | Where-Object candidate -eq $InternalCandidate).Count) { throw 'Unknown internal Judge candidate or replicate.' }
        Invoke-MatrixOneJudge $context $InternalCandidate $JudgeReplicate
        return
    }
    $null = New-MatrixJudgePackages $context $map
    $jobs = foreach ($replicate in 1..([int]$context.experiment.driverConfig.judgeReplicates)) {
        foreach ($entry in @($map.candidates)) { [pscustomobject]@{candidate=[string]$entry.candidate;replicate=$replicate} }
    }
    $driverValue=$DriverPath;$experimentValue=$context.experimentPath;$planValue=$PlanPath
    $outcomes = @($jobs | ForEach-Object -Parallel {
        try { $null = & $using:driverValue -Action Judge -ExperimentPath $using:experimentValue -PlanPath $using:planValue -InternalCandidate $_.candidate -JudgeReplicate $_.replicate;[pscustomobject]@{candidate=$_.candidate;replicate=$_.replicate;ok=$true;error=$null} }
        catch { [pscustomobject]@{candidate=$_.candidate;replicate=$_.replicate;ok=$false;error=$_.Exception.Message} }
    } -ThrottleLimit 6)
    $failed = @($outcomes | Where-Object { -not $_.ok })
    if ($failed.Count) { throw "Judge failures: $(($failed | ForEach-Object { "$($_.candidate)/$($_.replicate): $($_.error)" }) -join '; ')" }
    [pscustomobject]@{action='Judge';campaign=$context.campaign;judgments=$outcomes.Count;status='complete'}
}

function Get-EvolutionCandidateCost($Context,$Paths,$State) {
    $pricing = Read-EvolutionJson (Join-Path $Context.campaign 'pricing.json')
    $total = [ordered]@{inputTokens=0L;cachedInputTokens=0L;outputTokens=0L;reasoningOutputTokens=0L;totalTokens=0L;novelTokens=0L;sessions=0L;toolCalls=0L;actionToolCalls=0L;waitCalls=0L}
    $actors = [ordered]@{}
    foreach ($actor in @($Context.contract.billableActors)) {
        $root = Join-Path $Paths.evidence "raw-sessions\$actor"
        $usage = Get-MatrixRawSessionUsage $root
        $actors[[string]$actor] = [ordered]@{usage=$usage;credits=(Get-MatrixCredits $usage $pricing)}
        foreach ($field in @('inputTokens','cachedInputTokens','outputTokens','reasoningOutputTokens','totalTokens','novelTokens','sessions','toolCalls','actionToolCalls','waitCalls')) {
            $total[$field] += [long]$usage.$field
        }
    }
    [pscustomobject][ordered]@{
        included=([string]$State.validity -eq 'valid_behavior');actors=$actors;usage=$total
        totalTokens=[long]$total.totalTokens
        credits=if([string]$State.validity -eq 'valid_behavior'){Get-MatrixCredits ([pscustomobject]$total) $pricing}else{0}
    }
}

function Test-EvolutionTaskSummaryReady([int]$ExpectedCells,[int]$ValidCells,[int]$JudgeCompleteCells) {
    $ExpectedCells -gt 0 -and $ValidCells -eq $ExpectedCells -and $JudgeCompleteCells -eq $ExpectedCells
}

function Invoke-MatrixEvolutionSummarize {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-EvolutionContext $ExperimentPath $PlanPath
    $mapPath = Join-Path $context.campaign 'state\blind-map.json'
    $map = if (Test-Path -LiteralPath $mapPath -PathType Leaf) { Read-EvolutionJson $mapPath } else { [pscustomobject]@{candidates=@()} }
    $runs = @();$selectedRuns=@()
    foreach ($row in @($context.plan.rows)) {
        $runId = [string]$row.runId
        $effective = @(Get-EvolutionAttemptRecords $context $runId | ForEach-Object { Get-EvolutionEffectiveAttempt $context $_ })
        $selected = @($effective | Where-Object validity -eq 'valid_behavior' | Sort-Object attempt | Select-Object -First 1)
        foreach ($attemptRecord in $effective) {
            $state = $attemptRecord.state
            $paths = Get-MatrixRunPaths $context ([string]$attemptRecord.physicalRunId)
            $isSelected = $selected.Count -and [string]$selected[0].physicalRunId -eq [string]$attemptRecord.physicalRunId
            $audit = $attemptRecord.audit
            $candidateEntry = @()
            if ($isSelected) {
                $candidateEntry = @($map.candidates | Where-Object runId -eq ([string]$attemptRecord.physicalRunId) | Select-Object -First 1)
            }
            $candidate = if ($candidateEntry.Count) { [string]$candidateEntry[0].candidate } else { '' }
            $scores = @()
            if ($candidate) {
                foreach ($replicate in 1..([int]$context.experiment.driverConfig.judgeReplicates)) {
                    $resultPath = Join-Path $context.campaign ("evaluation\results\judge-{0:d2}\$candidate\judge.final.json" -f $replicate)
                    if (Test-Path -LiteralPath $resultPath -PathType Leaf) { $scores += [int](Read-EvolutionJson $resultPath).totalScore }
                }
            }
            $cost = if ($isSelected -and [string]$attemptRecord.validity -eq 'valid_behavior') { Get-EvolutionCandidateCost $context $paths $state } else { $null }
            $run = [ordered]@{
                cellId=[string]$state.cellId;runId=$runId;physicalRunId=[string]$attemptRecord.physicalRunId;attempt=[int]$state.attempt;selected=[bool]$isSelected
                validity=[string]$attemptRecord.validity;behaviorOutcome=if([string]$attemptRecord.validity -eq 'valid_behavior'){$state.behaviorOutcome}else{$null}
                workflowCompleted=([string]$attemptRecord.validity -eq 'valid_behavior' -and [bool]$state.workflowCompleted)
                focusedTestsPassed=($null -ne $audit -and [bool]$audit.focusedTestsPassed)
                judgeScores=$scores;candidateCost=$cost
            }
            $runs += $run
            if ($isSelected) { $selectedRuns += $run }
        }
    }
    $valid = @($selectedRuns | Where-Object validity -eq 'valid_behavior')
    $judgeComplete = @($valid | Where-Object { @($_.judgeScores).Count -eq [int]$context.experiment.driverConfig.judgeReplicates })
    $totalTokens = (@($valid | ForEach-Object { [long]$_.candidateCost.totalTokens }) | Measure-Object -Sum).Sum
    $toolCalls = (@($valid | ForEach-Object { [long]$_.candidateCost.usage.toolCalls }) | Measure-Object -Sum).Sum
    $credits = (@($valid | ForEach-Object { [double]$_.candidateCost.credits }) | Measure-Object -Sum).Sum
    $expectedCells = @($context.plan.rows).Count
    $summary = [ordered]@{
        schemaVersion=1;scope='task';generationId=[string]$context.contract.generationId
        generationBundleId=(Get-EvolutionGenerationBundleId $context)
        taskId=[string]$context.task.id
        status=if(Test-EvolutionTaskSummaryReady $expectedCells $valid.Count $judgeComplete.Count){'complete'}else{'blocked'}
        expectedCells=$expectedCells;validCells=$valid.Count
        workflowCompleted=@($valid | Where-Object workflowCompleted).Count
        focusedTestsPassed=@($valid | Where-Object focusedTestsPassed).Count
        judgeReplicates=[int]$context.experiment.driverConfig.judgeReplicates
        judgeCompleteCells=$judgeComplete.Count
        candidateCost=[ordered]@{includedRuns=$valid.Count;totalTokens=[long]$totalTokens;toolCalls=[long]$toolCalls;credits=[math]::Round([double]$credits,2)}
        runs=$runs;generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    $path = Join-Path $context.campaign 'reports\matrixspec-evolution-task-summary.json'
    Write-EvolutionJson $path $summary
    [pscustomobject]@{action='Summarize';campaign=$context.campaign;path=$path;validCells=$valid.Count;expectedCells=$expectedCells;status=[string]$summary.status}
}
