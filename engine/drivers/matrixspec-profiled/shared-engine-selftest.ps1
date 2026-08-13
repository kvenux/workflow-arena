[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'harness.ps1')

function Assert-Throws([scriptblock]$Action,[string]$Message) {
    $threw = $false
    try { & $Action } catch { $threw = $true }
    if (-not $threw) { throw $Message }
}

$scratchRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\.scratch'))
$testRoot = Join-Path $scratchRoot ("matrixspec-shared-engine-selftest-" + [guid]::NewGuid().ToString('N'))
if (-not (Test-ArenaPathWithin $testRoot $scratchRoot)) { throw 'Unsafe shared-engine self-test path.' }

try {
    [IO.Directory]::CreateDirectory($testRoot) | Out-Null

    $defaultArguments = New-MatrixCodexArguments 'model' 'high' 'final.txt' '' $testRoot
    if ($defaultArguments -notcontains 'default_permissions=":workspace"') { throw 'Codex argument default no longer preserves workspace permissions.' }
    $readOnlyArguments = New-MatrixCodexArguments 'model' 'high' 'final.txt' '' $testRoot ':read-only'
    if ($readOnlyArguments -notcontains 'default_permissions=":read-only"') { throw 'Codex arguments did not honor explicit read-only permissions.' }
    $codexExecutable = Get-MatrixCodexExecutable
    if (-not $IsWindows -and -not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $codexExecutable) 'codex-code-mode-host') -PathType Leaf)) {
        throw 'Resolved Codex executable does not have the required bundled code-mode host sibling.'
    }

    if ($IsMacOS) {
        $baseline = Join-Path $testRoot 'baseline-runtime'
        $prepared = Join-Path $testRoot 'prepared-runtime'
        $paths = [pscustomobject]@{
            worktree=Join-Path $testRoot 'runtime-worktree'
            evidence=Join-Path $testRoot 'runtime-evidence'
        }
        [IO.Directory]::CreateDirectory((Join-Path $baseline '.venv')) | Out-Null
        [IO.Directory]::CreateDirectory($paths.worktree) | Out-Null
        [IO.Directory]::CreateDirectory($paths.evidence) | Out-Null
        Write-MatrixText (Join-Path $baseline '.venv\copied-runtime-marker.txt') "must not be copied`n"
        $null = New-ArenaCommandWrapper -Directory (Join-Path $prepared 'bin') -Name 'python' -Executable (Get-Command pwsh -ErrorAction Stop).Source
        $context = [pscustomobject]@{workspace=$testRoot}
        $runtime = [pscustomobject]@{
            python=[pscustomobject]@{target='prepared-runtime'}
            links=@()
            preflightCommands=@('& ./.venv/bin/python --version')
        }
        $null = Initialize-MatrixPythonRuntime $context $paths $runtime $baseline
        $venv = Get-Item -Force -LiteralPath (Join-Path $paths.worktree '.venv')
        if ($venv.LinkType -ne 'SymbolicLink') { throw 'macOS prepared runtime was not mounted as a shared symbolic link.' }
        if (Test-Path -LiteralPath (Join-Path $paths.worktree '.venv\copied-runtime-marker.txt')) { throw 'macOS baseline .venv was recursively copied.' }
        $runtimeAudit = Read-MatrixJson (Join-Path $paths.evidence 'python-runtime-preflight.json')
        if (-not $runtimeAudit.sharedLink -or $runtimeAudit.interpreter.exitCode -ne 0 -or $runtimeAudit.interpreter.timedOut) { throw 'Final-worktree Python executable preflight did not pass.' }
        if (@($runtimeAudit.commands).Count -ne 1 -or $runtimeAudit.commands[0].exitCode -ne 0 -or $runtimeAudit.commands[0].timedOut) { throw 'Final-worktree focused-command preflight did not pass.' }
        $null = Initialize-MatrixPythonRuntime $context $paths $runtime $baseline

        $failureRuntime = [pscustomobject]@{preflightCommands=@('exit 17')}
        Assert-Throws { $null = Initialize-MatrixPythonRuntime $context $paths $failureRuntime $baseline } 'A failed runtime command preflight was accepted.'
        $failedRuntimeAudit = Read-MatrixJson (Join-Path $paths.evidence 'python-runtime-preflight.json')
        if (@($failedRuntimeAudit.commands).Count -ne 1 -or $failedRuntimeAudit.commands[0].exitCode -ne 17) { throw 'A failed runtime command preflight did not leave an evidence receipt.' }
    }

    $runtimeAssetRoot = Join-Path $testRoot 'runtime-version-assets'
    $declaredAsset = Join-Path $runtimeAssetRoot 'declared-version.py'
    $sourceCheckout = Join-Path $runtimeAssetRoot 'source-checkout'
    $fallbackVersion = Join-Path $sourceCheckout 'src\_pytest\_version.py'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $declaredAsset)) | Out-Null
    [IO.Directory]::CreateDirectory((Split-Path -Parent $fallbackVersion)) | Out-Null
    Write-MatrixText $declaredAsset "version = 'declared'`n"
    Write-MatrixText $fallbackVersion "version = 'fallback'`n"

    $declaredPaths = [pscustomobject]@{worktree=Join-Path $runtimeAssetRoot 'declared-worktree'}
    [IO.Directory]::CreateDirectory($declaredPaths.worktree) | Out-Null
    $declaredContext = [pscustomobject]@{
        workspace=$testRoot
        task=[pscustomobject]@{assets=[pscustomobject]@{runtimeVersion='runtime-version-assets/declared-version.py'}}
    }
    $declaredRecord = Install-MatrixTaskRuntimeVersion $declaredContext $declaredPaths $sourceCheckout
    $declaredTarget = Join-Path $declaredPaths.worktree 'src\_pytest\_version.py'
    if (-not $declaredRecord.declared -or (Get-Content -Raw -LiteralPath $declaredTarget) -ne "version = 'declared'`n") {
        throw 'Declared runtimeVersion asset did not override the source fallback.'
    }
    if ([string]$declaredRecord.sha256 -ne (Get-FileHash -LiteralPath $declaredTarget -Algorithm SHA256).Hash.ToLowerInvariant()) {
        throw 'Declared runtimeVersion materialization did not preserve its hash.'
    }
    $null = Install-MatrixTaskRuntimeVersion $declaredContext $declaredPaths $sourceCheckout
    Write-MatrixText $declaredTarget "version = 'drift'`n"
    Assert-Throws { $null = Install-MatrixTaskRuntimeVersion $declaredContext $declaredPaths $sourceCheckout } 'A drifted runtimeVersion target was accepted.'

    $missingContext = [pscustomobject]@{
        workspace=$testRoot
        task=[pscustomobject]@{assets=[pscustomobject]@{runtimeVersion='runtime-version-assets/missing.py'}}
    }
    $missingPaths = [pscustomobject]@{worktree=Join-Path $runtimeAssetRoot 'missing-worktree'}
    [IO.Directory]::CreateDirectory($missingPaths.worktree) | Out-Null
    Assert-Throws { $null = Install-MatrixTaskRuntimeVersion $missingContext $missingPaths $sourceCheckout } 'A missing declared runtimeVersion asset was accepted.'

    $fallbackContext = [pscustomobject]@{workspace=$testRoot;task=[pscustomobject]@{assets=[pscustomobject]@{}}}
    $fallbackPaths = [pscustomobject]@{worktree=Join-Path $runtimeAssetRoot 'fallback-worktree'}
    [IO.Directory]::CreateDirectory($fallbackPaths.worktree) | Out-Null
    $fallbackRecord = Install-MatrixTaskRuntimeVersion $fallbackContext $fallbackPaths $sourceCheckout
    $fallbackTarget = Join-Path $fallbackPaths.worktree 'src\_pytest\_version.py'
    if ($fallbackRecord.declared -or (Get-Content -Raw -LiteralPath $fallbackTarget) -ne "version = 'fallback'`n") {
        throw 'Undeclared runtimeVersion source fallback was not preserved.'
    }

    $campaign = Join-Path $testRoot 'campaigns\judge-campaign'
    $baselineRoot = Join-Path $testRoot 'judge-baseline'
    foreach ($directory in @(
        $campaign,
        (Join-Path $campaign 'ground-truth'),
        (Join-Path $campaign 'evaluation'),
        (Join-Path $campaign 'runs\run-1'),
        (Join-Path $baselineRoot 'src'),
        (Join-Path $baselineRoot 'tests\nested'),
        (Join-Path $baselineRoot 'empty')
    )) { [IO.Directory]::CreateDirectory($directory) | Out-Null }
    Write-MatrixText (Join-Path $campaign 'task.md') "# Task`n"
    Write-MatrixText (Join-Path $campaign 'ground-truth\contract.md') "# Contract`n"
    Write-MatrixText (Join-Path $campaign 'ground-truth\rubric.md') "# Rubric`n"
    Write-MatrixText (Join-Path $campaign 'evaluation\judge-prompt.md') "# Judge`n"
    Write-MatrixText (Join-Path $campaign 'evaluation\judge-output.schema.json') "{}`n"
    Write-MatrixText (Join-Path $campaign 'pricing.json') "{}`n"
    Write-MatrixJson (Join-Path $campaign 'experiment.json') ([ordered]@{schemaVersion=1;id='judge-campaign';model='model';reasoningEffort='high'})
    Write-MatrixJson (Join-Path $campaign 'runs\run-1\state.json') ([ordered]@{status='completed';runId='run-1';arm='LN';treatment='lean';profile='lean'})
    Write-MatrixText (Join-Path $campaign 'runs\run-1\product-code.diff') "diff --git a/a b/a`n"
    Write-MatrixText (Join-Path $campaign 'runs\run-1\tests.log') "EXIT_CODE: 0`n"
    Write-MatrixEvidenceManifest (Join-Path $campaign 'runs\run-1')
    Write-MatrixText (Join-Path $baselineRoot 'src\entry.txt') "entry`n"
    Write-MatrixText (Join-Path $baselineRoot 'tests\nested\case.txt') "case`n"

    $context = [pscustomobject]@{
        workspace=$testRoot
        campaign=$campaign
        experiment=[pscustomobject]@{id='judge-campaign';driverConfig=[pscustomobject]@{judgeReplicates=1}}
        plan=[pscustomobject]@{rows=@([pscustomobject]@{runId='run-1';arm='LN';treatment='lean';factors=[pscustomobject]@{profile='lean'}})}
        task=[pscustomobject]@{
            baseline=[pscustomobject]@{checkout='judge-baseline'}
            validation=[pscustomobject]@{judgeContextPaths=@(
                [pscustomobject]@{path='src/entry.txt';type='file'}
                [pscustomobject]@{path='tests';type='directory'}
            )}
        }
    }
    $map = Get-MatrixBlindMap $context
    if (@($map.candidates).Count -ne 1 -or -not $map.selectionSha256) { throw 'Completed frozen run was not selected into the exact blind map.' }
    $package = Join-Path $campaign 'evaluation\candidates\Candidate-A'
    [IO.Directory]::CreateDirectory($package) | Out-Null
    Write-MatrixText (Join-Path $package 'stale.txt') "stale`n"
    $manifest = @(New-MatrixJudgePackages $context $map)[0]
    if (Test-Path -LiteralPath (Join-Path $package 'stale.txt')) { throw 'Judge package clean rebuild retained a stale file.' }
    if (-not (Test-Path -LiteralPath (Join-Path $package 'baseline\tests\nested\case.txt') -PathType Leaf)) { throw 'Judge context directory was not copied recursively.' }
    if (-not $manifest.packageHash) { throw 'Judge package manifest omitted packageHash.' }
    if ($manifest.PSObject.Properties.Name -contains 'runId') { throw 'Judge package manifest leaked the physical run ID.' }
    $verified = Assert-MatrixJudgePackage $package
    if ([string]$verified.packageHash -ne [string]$manifest.packageHash) { throw 'Judge package preflight changed the package hash.' }

    Write-MatrixText (Join-Path $package 'baseline\tests\nested\case.txt') "tampered`n"
    Assert-Throws { $null = Assert-MatrixJudgePackage $package } 'Judge package preflight accepted tampered context.'
    $rebuilt = @(New-MatrixJudgePackages $context $map)[0]
    if ([string]$rebuilt.packageHash -ne [string]$manifest.packageHash) { throw 'Clean Judge package rebuild was not content deterministic.' }
    Assert-Throws { $null = Resolve-MatrixJudgeContextSpec ([pscustomobject]@{path='empty';type='directory'}) $baselineRoot } 'Empty Judge context directory was accepted.'

    $resultRoot = Join-Path $testRoot 'judge-result'
    [IO.Directory]::CreateDirectory($resultRoot) | Out-Null
    $final = Join-Path $resultRoot 'judge.final.json'
    $metadata = Join-Path $resultRoot 'metadata.json'
    $maxScores = @(20,20,20,15,15,10)
    Write-MatrixJson $final ([ordered]@{
        candidate='Candidate-A'
        dimensions=@(0..5 | ForEach-Object { [ordered]@{name="d$_";maxScore=$maxScores[$_];score=0;validation='Static';justification='ok'} })
        totalScore=0;summary='ok'
    })
    Write-MatrixJson $metadata ([ordered]@{candidate='Candidate-A';replicate=1;packageHash=[string]$rebuilt.packageHash})
    if (-not (Test-MatrixJudgeCache $final $metadata 'Candidate-A' 1 ([string]$rebuilt.packageHash))) { throw 'Matching Judge cache was not reusable.' }
    if (Test-MatrixJudgeCache $final $metadata 'Candidate-A' 1 'wrong-package-hash') { throw 'Judge cache ignored package hash drift.' }

    Assert-Throws { $null = Get-MatrixJudgeReplicateCount ([pscustomobject]@{experiment=[pscustomobject]@{driverConfig=[pscustomobject]@{judgeReplicates=0}}}) } 'Judge accepted zero replicates.'
    if ((Get-MatrixJudgeReplicateCount $context) -ne 1) { throw 'Judge replicate count rejected one replicate.' }

    $jobDriver = Join-Path $testRoot 'judge-job-stub.ps1'
    Write-MatrixText $jobDriver @'
param($Action,$ExperimentPath,$PlanPath,$InternalCandidate,$JudgeReplicate)
if ($InternalCandidate -eq 'Candidate-B') { throw 'stub-judge-failure' }
'@
    $jobOutcomes = @(Invoke-MatrixJudgeJobs @(
        [pscustomobject]@{candidate='Candidate-A';replicate=1}
        [pscustomobject]@{candidate='Candidate-B';replicate=2}
    ) $jobDriver 'experiment.json' 'plan.json' 2)
    $failedJob = @($jobOutcomes | Where-Object { -not $_.ok })
    if ($failedJob.Count -ne 1 -or [string]$failedJob[0].candidate -ne 'Candidate-B' -or [int]$failedJob[0].replicate -ne 2 -or [string]$failedJob[0].error -notmatch 'stub-judge-failure') {
        throw 'Judge parallel catch lost the original job after $_ became an ErrorRecord.'
    }

    $axes = Get-MatrixAuditAxes ([pscustomobject]@{status='failed'}) @() @([pscustomobject]@{exitCode=1;timedOut=$false})
    if (-not $axes.evidenceIntegrityPassed -or -not $axes.passed) { throw 'Legacy Audit passed alias no longer represents evidence integrity.' }
    if ($axes.workflowCompleted -or $axes.focusedTestsPassed -or $axes.validity -ne 'valid_behavior') { throw 'Audit axes are not independent.' }
    $timeoutAxes = Get-MatrixAuditAxes ([pscustomobject]@{status='completed';validity='infrastructure_invalid'}) @('evidence-drift') @([pscustomobject]@{exitCode=0;timedOut=$true})
    if ($timeoutAxes.evidenceIntegrityPassed -or -not $timeoutAxes.workflowCompleted -or $timeoutAxes.focusedTestsPassed -or $timeoutAxes.validity -ne 'infrastructure_invalid') { throw 'Audit axes lost timeout or validity state.' }

    $stageTurnPaths = [pscustomobject]@{
        evidence=Join-Path $testRoot 'stage-turn-evidence'
        worktree=Join-Path $testRoot 'stage-turn-worktree'
        homeRoot=Join-Path $testRoot 'stage-turn-homes'
    }
    foreach ($directory in @($stageTurnPaths.evidence,$stageTurnPaths.worktree,$stageTurnPaths.homeRoot)) {
        [IO.Directory]::CreateDirectory($directory) | Out-Null
    }
    $stageTurnContext = [pscustomobject]@{
        task=[pscustomobject]@{}
        experiment=[pscustomobject]@{
            model='model';reasoningEffort='high';driverConfig=[pscustomobject]@{candidateTimeoutMinutes=1}
        }
    }
    $script:stageTurnFinalMessage = 'Created the requested artifact.'
    function Invoke-MatrixCodexTurn {
        param($Worktree,$CodexHome,$Prompt,$LogRoot,$Actor,$Turn,$Model,$Effort,$TimeoutMinutes,$ThreadId)
        [pscustomobject]@{stdoutPath=Join-Path $LogRoot 'stage-turn.stdout.jsonl'}
    }
    function Add-MatrixProcessRecord { param($Path,$Actor,$Phase,$Result) }
    function Get-MatrixLogSummary {
        param($Paths)
        [pscustomobject]@{threadId='stage-turn-thread';finalMessage=$script:stageTurnFinalMessage}
    }
    Assert-Throws {
        $null = Invoke-MatrixStageTurn $stageTurnContext $stageTurnPaths 'candidate-validation' 'validator' 'prompt' '' $true
    } 'Matrix stage turn accepted a response with no recognized sentinel by default.'
    $artifactBackedTurn = Invoke-MatrixStageTurn $stageTurnContext $stageTurnPaths 'candidate-validation' 'validator' 'prompt' '' -AllowClarification $true -AllowMissingSentinel $true
    if ([bool]$artifactBackedTurn.sentinelAccepted) { throw 'Missing-sentinel diagnostic was not preserved for an artifact-backed stage turn.' }
    $script:stageTurnFinalMessage = 'OPERATOR_QUESTION: confirm the artifact'
    $clarificationTurn = Invoke-MatrixStageTurn $stageTurnContext $stageTurnPaths 'candidate-validation' 'validator' 'prompt' '' $true
    if (-not [bool]$clarificationTurn.sentinelAccepted) { throw 'Recognized clarification sentinel was no longer accepted.' }

    'matrixspec shared-engine self-test passed'
}
finally {
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}
