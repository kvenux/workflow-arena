[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare','Run','Freeze','Audit','Judge','Summarize')][string]$Action,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath,
    [string]$InternalRunId,
    [string]$InternalCandidate,
    [int]$JudgeReplicate = 0,
    [switch]$Resume
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\matrixspec-profiled\harness.ps1')
. (Join-Path $PSScriptRoot 'harness.ps1')

function Write-LeanRunState {
    param(
        [string]$StatePath,$Paths,$Row,[string]$RunId,[string]$Status,[DateTime]$Started,
        [string]$SpecificationThreadId,[string]$ImplementationThreadId,$ConfirmedSpec,$ControllerGate,$TerminalClassification,$ControllerRecovery,$SpecificationOutcome
    )
    $candidateLogs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $specLogs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-spec-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $implementationLogs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-main-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    Write-MatrixJson $StatePath ([ordered]@{
        schemaVersion=1;runId=$RunId;arm=[string]$Row.arm;treatment=[string]$Row.treatment
        profile='lean';baselineMode='none';baselineProtocol='lean-confirmed-change-spec';fullBaseline=$false
        status=$Status;startedAtUtc=$Started.ToString('o');endedAtUtc=[DateTime]::UtcNow.ToString('o')
        wallClockSeconds=[math]::Round(([DateTime]::UtcNow-$Started).TotalSeconds,3)
        specificationThreadId=$SpecificationThreadId;mainThreadId=$ImplementationThreadId
        specificationOutcome=$SpecificationOutcome
        confirmedSpec=$ConfirmedSpec;controllerGate=$ControllerGate
        terminalClassification=$TerminalClassification
        productVerification=if ($null -eq $ControllerGate) { $null } else { [ordered]@{
            status=if ([string]$ControllerGate.status -eq 'green') { 'passed' } else { 'failed' }
            workflowBlocking=$false
        }}
        controllerRecovery=$ControllerRecovery
        candidate=(Get-MatrixLogSummary $candidateLogs)
        specAgent=(Get-MatrixLogSummary $specLogs)
        implementationAgent=(Get-MatrixLogSummary $implementationLogs)
    })
}

function Invoke-LeanOneRun($Context, $Row, [bool]$Resume = $false) {
    $runId = [string]$Row.runId
    $paths = Get-MatrixRunPaths $Context $runId
    $statePath = Join-Path $paths.evidence 'state.json'
    $task = Get-Content -Raw -LiteralPath (Join-Path $Context.campaign 'task.md')
    $changeId = "REQ-20260803-$([string]$Context.task.id)"
    $baseRevision = [string](Get-MatrixValue (Get-MatrixValue $Context.task 'baseline') 'commit' '')
    if ([string]::IsNullOrWhiteSpace($baseRevision)) { throw 'Lean Change Spec requires the controller baseline revision.' }
    $candidateHome = Join-Path $paths.homeRoot 'candidate'
    $resumeSpecification = $false
    $resumeImplementation = $false
    $existing = $null
    $specThread = ''
    $implementationThread = ''
    $specBinding = $null
    $controllerGate = $null
    $terminalClassification = $null
    $controllerRecovery = $null
    $specificationOutcome = $null
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $existing = Read-MatrixJson $statePath
        if ($existing.status -eq 'completed') { return $existing }
        $specThread = [string](Get-MatrixValue $existing 'specificationThreadId' '')
        $implementationThread = [string](Get-MatrixValue $existing 'mainThreadId' '')
        if ([string]::IsNullOrWhiteSpace($implementationThread)) {
            $implementationThread = [string](Get-MatrixValue (Get-MatrixValue $existing 'implementationAgent' $null) 'threadId' '')
        }
        $specBinding = Get-MatrixValue $existing 'confirmedSpec' $null
        $controllerGate = Get-MatrixValue $existing 'controllerGate' $null
        $terminalClassification = Get-MatrixValue $existing 'terminalClassification' $null
        $specificationOutcome = Get-MatrixValue $existing 'specificationOutcome' $null
        $acceptedPath = Join-Path $paths.evidence 'accept-implementation.stdout.txt'
        if ($Resume -and (Test-Path -LiteralPath $acceptedPath -PathType Leaf)) {
            $accepted = Read-MatrixJson $acceptedPath
            if ($accepted.completed) {
                if ($null -eq $specBinding) { throw "$runId terminal recovery has no confirmed Change Spec binding." }
                $null = Assert-LeanCurrentFocusedVerification $Context $paths $changeId $specBinding $controllerGate
                $recoveryPath = Join-Path $paths.evidence 'change-done-controller-recovery.stdout.txt'
                $recovered = if (Test-Path -LiteralPath $recoveryPath -PathType Leaf) { Read-MatrixJson $recoveryPath } else { $null }
                if ($null -eq $recovered -or -not $recovered.ok) {
                    $null = Assert-LeanCurrentFocusedVerification $Context $paths $changeId $specBinding $controllerGate
                    $done = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('done','--json') $paths.evidence 'change-done-controller-recovery'
                    $recovered = $done.payload
                }
                if ($null -eq $recovered -or -not $recovered.ok) { throw "$runId terminal recovery failed." }
                $existing.status = 'completed'
                $existing.endedAtUtc = [DateTime]::UtcNow.ToString('o')
                $existing | Add-Member -NotePropertyName controllerRecovery -NotePropertyValue ([ordered]@{
                    reason = 'initial harness passed requested identifier to done after the CLI had normalized the active change id'
                    command = 'matspec done --json'
                    recoveredAtUtc = [DateTime]::UtcNow.ToString('o')
                }) -Force
                Write-MatrixJson $statePath $existing
                return $existing
            }
        }
        if ($Resume -and $null -ne $specBinding -and -not [string]::IsNullOrWhiteSpace($implementationThread)) {
            $null = Assert-LeanRuntimeStage $Context $paths 'implementation' 'resume-implementation-stage'
            $resumeImplementation = $true
            $controllerRecovery = [ordered]@{
                reason='resume completed Implement evidence under non-blocking Controller policy'
                previousStatus=[string]$existing.status
                recoveredAtUtc=$null
            }
        }
        elseif ($Resume) { $resumeSpecification = Assert-LeanSpecificationResumeAllowed $Context $paths $existing }
        else { throw "$runId has partial state; pass -Resume for stage-aware recovery." }
    }

    $started = if ($resumeSpecification -or $resumeImplementation) { ([DateTime]$existing.startedAtUtc).ToUniversalTime() } else { [DateTime]::UtcNow }
    $status = 'running'
    try {
        $currentRevision = ([string](Invoke-MatrixGit $paths.worktree rev-parse HEAD)).Trim()
        if ($currentRevision -ne $baseRevision) { throw 'Lean candidate worktree does not match the controller-provided base revision.' }
        $null = Assert-LeanInstalledOverlays $paths
        if (-not $resumeSpecification -and -not $resumeImplementation) {
            foreach ($file in @('matspec\specs\spec.md','matspec\specs\design.md')) {
                if (Test-Path -LiteralPath (Join-Path $paths.worktree $file)) { throw "Lean unexpectedly exposes $file." }
            }
            Write-MatrixJson (Join-Path $paths.evidence 'full-baseline.json') ([ordered]@{
                generated=$false;baselineMode='none';protocol='lean-confirmed-change-spec';specExists=$false;designExists=$false
            })
            Write-MatrixJson (Join-Path $paths.evidence 'pre-implementation-baseline-isolation.json') ([ordered]@{
                profile='lean';baselineMode='none';baselineProtocol='lean-confirmed-change-spec';fullBaseline=$false
                specExists=$false;designExists=$false;recordedAtUtc=[DateTime]::UtcNow.ToString('o')
            })

            $startedChange = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('start',$changeId,'--profile','lean','--json') $paths.evidence 'change-start'
            if ($null -eq $startedChange.payload -or -not $startedChange.payload.ok -or [string]$startedChange.payload.profile -ne 'lean') {
                throw 'MatrixSpec Lean change start failed.'
            }

        }

        if (-not $resumeImplementation) {
            $specPrompt = if ($resumeSpecification) {
                'Continue the current Lean Change Spec stage. Re-read only the current delta-spec artifact, close any remaining product decisions with the Operator, and request exact-artifact confirmation.'
            }
            else { New-LeanSpecificationPrompt $task $changeId $baseRevision }
            $operatorCriteria = Get-LeanOperatorConfirmationCriteria
            $specification = Invoke-LeanSpecificationStage $Context $paths $specPrompt $specThread $operatorCriteria
            $specThread = [string]$specification.threadId
            $specificationOutcome = Get-LeanSpecificationOutcome $specification
            if (-not [bool]$specificationOutcome.confirmed) {
                $status = "specification-$([string]$specificationOutcome.status)"
                return [pscustomobject]@{
                    runId=$runId;status=$status;specificationThreadId=$specThread
                    specificationOutcome=$specificationOutcome;confirmedSpec=$null
                    mainThreadId='';workflowBlocking=$true
                }
            }
            $acceptedSpec = Invoke-LeanChangeSpecAcceptance $Context $paths $specThread $specification.artifact $changeId $baseRevision
            $specThread = [string]$acceptedSpec.threadId
            $specBinding = New-LeanConfirmedSpecBinding $paths $acceptedSpec.confirmedArtifact $changeId $baseRevision
            $specBinding | Add-Member -NotePropertyName structureFindings -NotePropertyValue @($acceptedSpec.structureFindings) -Force
            $operatorDecision = [string](Get-MatrixValue $specification.operator 'decision' '')
            $specBinding | Add-Member -NotePropertyName operatorConfirmation -NotePropertyValue ([ordered]@{
                status='confirmed'
                decision=$operatorDecision
                workflowBlocking=$false
            }) -Force
            if ([string]$acceptedSpec.payload.continuation.nextAction -ne 'implement-from-spec') {
                throw 'Lean did not hand the confirmed delta-spec directly to implementation.'
            }

            $implementation = Invoke-LeanImplementationStage $Context $paths $changeId $specBinding $specThread
            $implementationThread = [string]$implementation.summary.threadId
            $terminalClassification = Get-MatrixValue $implementation 'terminalClassification' $null
        }
        else {
            $implementationLogs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-main-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
            $implementationSummary = Get-MatrixLogSummary $implementationLogs
            if ([string]::IsNullOrWhiteSpace([string]$implementationSummary.threadId)) { throw 'Lean implementation recovery has no recorded Implement thread.' }
            $null = Assert-LeanFreshImplementationThread $specThread ([string]$implementationSummary.threadId)
            $terminalClassification = Get-LeanImplementationTerminalClassification ([string]$implementationSummary.finalMessage)
            $preRecoveryState = Join-Path $paths.evidence 'state.pre-controller-recovery.json'
            if (-not (Test-Path -LiteralPath $preRecoveryState -PathType Leaf)) { Copy-Item -LiteralPath $statePath -Destination $preRecoveryState }
            $oldTestLog = Join-Path $paths.evidence 'implementation-focused-tests.log'
            $oldTestLogCopy = Join-Path $paths.evidence 'implementation-focused-tests.pre-controller-recovery.log'
            if ((Test-Path -LiteralPath $oldTestLog -PathType Leaf) -and -not (Test-Path -LiteralPath $oldTestLogCopy -PathType Leaf)) {
                Copy-Item -LiteralPath $oldTestLog -Destination $oldTestLogCopy
            }
            $oldReceiptRelative = [string](Get-MatrixValue $controllerGate 'receiptPath' '')
            if (-not [string]::IsNullOrWhiteSpace($oldReceiptRelative)) {
                $oldReceipt = Join-Path $paths.worktree (Get-LeanSafeRelativePath $oldReceiptRelative)
                $oldReceiptCopy = Join-Path $paths.evidence 'focused-verification.pre-controller-recovery.json'
                if ((Test-Path -LiteralPath $oldReceipt -PathType Leaf) -and -not (Test-Path -LiteralPath $oldReceiptCopy -PathType Leaf)) {
                    Copy-Item -LiteralPath $oldReceipt -Destination $oldReceiptCopy
                }
            }
            $sourceCheckout = Resolve-MatrixPath $Context.workspace ([string]$Context.task.source.checkout)
            $runtimeVersion = Install-MatrixTaskRuntimeVersion $Context $paths $sourceCheckout
            if ($null -ne $runtimeVersion) {
                Write-MatrixJson (Join-Path $paths.evidence 'runtime-version.controller-recovery.json') $runtimeVersion
            }
        }
        $controllerGate = Write-LeanFocusedVerificationReceipt $Context $paths $changeId $specBinding
        Write-LeanRunState $statePath $paths $Row $runId 'running' $started $specThread $implementationThread $specBinding $controllerGate $terminalClassification $controllerRecovery $specificationOutcome
        $null = Assert-LeanCurrentFocusedVerification $Context $paths $changeId $specBinding $controllerGate
        $null = Assert-LeanRuntimeStage $Context $paths 'implementation' 'pre-accept-implementation'
        $acceptedImplementation = Accept-MatrixStage $Context $paths 'accept-implementation'
        if (-not $acceptedImplementation.completed) { throw 'Lean implementation acceptance did not complete the workflow.' }
        $null = Assert-LeanCurrentFocusedVerification $Context $paths $changeId $specBinding $controllerGate
        $done = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('done','--json') $paths.evidence 'change-done'
        if ($null -eq $done.payload -or -not $done.payload.ok) { throw 'Lean change archive failed.' }
        if ($null -ne $controllerRecovery) { $controllerRecovery.recoveredAtUtc = [DateTime]::UtcNow.ToString('o') }

        $forbidden = @('proposal.md','delta-design.md','tasks.md','validation.md','review.md')
        $unexpected = @(Get-ChildItem -LiteralPath (Join-Path $paths.worktree 'matspec') -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -in $forbidden })
        if ($unexpected.Count) { throw "Lean created forbidden artifacts: $(($unexpected.Name | Sort-Object -Unique) -join ', ')." }
        $status = 'completed'
    }
    catch {
        $status = 'failed'
        Write-MatrixText (Join-Path $paths.evidence 'harness-error.txt') ($_.Exception.ToString() + "`n")
        throw
    }
    finally {
        Write-LeanRunState $statePath $paths $Row $runId $status $started $specThread $implementationThread $specBinding $controllerGate $terminalClassification $controllerRecovery $specificationOutcome
    }
    Read-MatrixJson $statePath
}

function Invoke-LeanRun($ExperimentPath, $PlanPath, $InternalRunId, $Resume, $DriverPath) {
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    if ($InternalRunId) {
        $row = @($context.plan.rows | Where-Object { [string]$_.runId -eq $InternalRunId })
        if ($row.Count -ne 1) { throw "Unknown internal run: $InternalRunId" }
        $run = Invoke-LeanOneRun $context $row[0] $Resume
        return Assert-LeanRunTerminalized $run
    }
    $null = Assert-LeanCampaignResumeIntent $context $Resume
    $pending = @($context.plan.rows | Where-Object {
        $candidateStatePath = Join-Path $context.campaign "runs\$($_.runId)\state.json"
        if (-not (Test-Path -LiteralPath $candidateStatePath -PathType Leaf)) { return $true }
        if (-not $Resume) { return $false }
        $candidateState = Read-MatrixJson $candidateStatePath
        [string]$candidateState.status -ne 'completed'
    })
    $experimentValue = $context.experimentPath
    $planValue = $PlanPath
    $driverValue = $DriverPath
    $resumeValue = [bool]$Resume
    $outcomes = @($pending | ForEach-Object -Parallel {
        $runId = [string]$_.runId
        try {
            $null = & $using:driverValue -Action Run -ExperimentPath $using:experimentValue -PlanPath $using:planValue -InternalRunId $runId -Resume:$using:resumeValue
            [pscustomobject]@{runId=$runId;ok=$true;error=$null}
        }
        catch { [pscustomobject]@{runId=$runId;ok=$false;error=$_.Exception.Message} }
    } -ThrottleLimit ([int]$context.experiment.driverConfig.maxParallel))
    Write-MatrixJson (Join-Path $context.campaign 'reports\run-outcomes.json') ([ordered]@{generatedAtUtc=[DateTime]::UtcNow.ToString('o');outcomes=$outcomes})
    $failures = @($outcomes | Where-Object { -not $_.ok })
    if ($failures.Count) { throw "Lean run failures: $(($failures | ForEach-Object { "$($_.runId): $($_.error)" }) -join '; ')" }
    [pscustomobject]@{action='Run';campaign=$context.campaign;completed=$outcomes.Count;failed=0;status='complete'}
}

function Invoke-LeanAudit($ExperimentPath, $PlanPath) {
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    $audits = foreach ($row in @($context.plan.rows)) {
        $paths = Get-MatrixRunPaths $context ([string]$row.runId)
        $state = Read-MatrixJson (Join-Path $paths.evidence 'state.json')
        $tests = Read-MatrixJson (Join-Path $paths.evidence 'focused-tests.json')
        $candidateLogs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-*.jsonl' -File | Sort-Object Name)
        $specLogs = @($candidateLogs | Where-Object Name -like 'candidate-spec-*')
        $implementationLogs = @($candidateLogs | Where-Object Name -like 'candidate-main-*')
        $allSessionText = @($candidateLogs | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName }) -join "`n"
        $allCommands = [Collections.Generic.List[string]]::new()
        $specCommands = [Collections.Generic.List[string]]::new()
        $implementationCommands = [Collections.Generic.List[string]]::new()
        $specObservedThreads = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $implementationObservedThreads = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($log in $candidateLogs) {
            foreach ($line in Get-Content -LiteralPath $log.FullName) {
                try { $event = $line | ConvertFrom-Json } catch { continue }
                if ([string]$event.type -eq 'thread.started') {
                    if ($log.Name -like 'candidate-spec-*') { $null = $specObservedThreads.Add([string]$event.thread_id) }
                    if ($log.Name -like 'candidate-main-*') { $null = $implementationObservedThreads.Add([string]$event.thread_id) }
                    continue
                }
                if ([string]$event.type -ne 'item.completed' -or [string]$event.item.type -ne 'command_execution') { continue }
                $command = [string]$event.item.command
                $allCommands.Add($command)
                if ($log.Name -like 'candidate-spec-*') { $specCommands.Add($command) }
                if ($log.Name -like 'candidate-main-*') { $implementationCommands.Add($command) }
            }
        }
        $artifactRoot = Join-Path $paths.evidence 'process-artifacts\matspec'
        $changeArtifactRoot = Join-Path $artifactRoot 'changes'
        $forbidden = @('proposal.md','delta-design.md','tasks.md','validation.md','review.md')
        $unexpected = @(Get-ChildItem -LiteralPath $artifactRoot -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -in $forbidden })
        $findings = @()
        if ($state.status -ne 'completed') { $findings += 'run-not-completed' }
        if ($specObservedThreads.Count -ne 1 -or $implementationObservedThreads.Count -ne 1) {
            $findings += "session-thread-observation-count:spec=$($specObservedThreads.Count),implementation=$($implementationObservedThreads.Count)"
        }
        else {
            $observedSpecThread = @($specObservedThreads)[0]
            $observedImplementationThread = @($implementationObservedThreads)[0]
            if ($observedSpecThread -ne [string]$state.specificationThreadId -or $observedImplementationThread -ne [string]$state.mainThreadId) {
                $findings += 'session-thread-state-mismatch'
            }
            if ($observedSpecThread -eq $observedImplementationThread) { $findings += 'sessions-not-distinct' }
        }
        if (-not @($specCommands | Where-Object { Test-LeanLoggedFileRead $_ '\.agents[/\\]+skills[/\\]+matspec[/\\]+SKILL\.md' }).Count) { $findings += 'spec-entry-skill-not-read' }
        if (-not @($implementationCommands | Where-Object { Test-LeanLoggedFileRead $_ '\.agents[/\\]+skills[/\\]+matspec[/\\]+SKILL\.md' }).Count) { $findings += 'implementation-entry-skill-not-read' }
        $deltaReads = 0
        foreach ($log in Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-main-*.jsonl' -File) {
            foreach ($line in Get-Content -LiteralPath $log.FullName) {
                try { $event = $line | ConvertFrom-Json } catch { continue }
                if ([string]$event.type -ne 'item.completed' -or [string]$event.item.type -ne 'command_execution') { continue }
                if (Test-LeanLoggedFileRead ([string]$event.item.command) 'delta-spec\.md') { $deltaReads++ }
            }
        }
        if ($deltaReads -ne 1) { $findings += "implementation-delta-spec-read-count:$deltaReads" }
        $implementationSummary = Get-MatrixLogSummary @($implementationLogs.FullName)
        $terminalClassification = Get-LeanImplementationTerminalClassification ([string]$implementationSummary.finalMessage)

        $confirmedSpec = Get-MatrixValue $state 'confirmedSpec' $null
        $controllerGate = Get-MatrixValue $state 'controllerGate' $null
        $confirmedSha256 = [string](Get-MatrixValue $confirmedSpec 'sha256' '')
        if (-not $confirmedSha256) { $findings += 'confirmed-spec-binding-missing' }
        $decisionRecords = @()
        $decisionPath = Join-Path $paths.evidence 'operator-decisions.jsonl'
        if (Test-Path -LiteralPath $decisionPath -PathType Leaf) {
            foreach ($line in Get-Content -LiteralPath $decisionPath) {
                try { $decisionRecords += $line | ConvertFrom-Json } catch { $findings += 'operator-decision-parse-error' }
            }
        }
        $operatorConfirmation = Get-MatrixValue $confirmedSpec 'operatorConfirmation' $null
        if ([string](Get-MatrixValue $operatorConfirmation 'status' '') -ne 'confirmed' -or
            [string](Get-MatrixValue $operatorConfirmation 'decision' '') -ne 'CONFIRM') {
            $findings += 'operator-spec-not-confirmed'
        }
        $confirmedDecision = @($decisionRecords | Where-Object { [string]$_.stage -eq 'delta-spec' -and [string]$_.decision -eq 'CONFIRM' } | Select-Object -Last 1)
        if ($confirmedDecision.Count -ne 1 -or [string]$confirmedDecision[0].artifactSha256 -ne $confirmedSha256) {
            $findings += 'operator-confirmed-spec-digest-mismatch'
        }
        $frozenSpecPath = Join-Path $paths.evidence ([string](Get-MatrixValue $confirmedSpec 'frozenEvidencePath' ''))
        if (-not (Test-Path -LiteralPath $frozenSpecPath -PathType Leaf) -or
            (Get-FileHash -LiteralPath $frozenSpecPath -Algorithm SHA256).Hash.ToLowerInvariant() -ne $confirmedSha256) {
            $findings += 'frozen-spec-digest-mismatch'
        }
        $processSpecs = @(Get-ChildItem -LiteralPath $changeArtifactRoot -Filter 'delta-spec.md' -File -Recurse -ErrorAction SilentlyContinue)
        if ($processSpecs.Count -ne 1 -or (Get-FileHash -LiteralPath $processSpecs[0].FullName -Algorithm SHA256).Hash.ToLowerInvariant() -ne $confirmedSha256) {
            $findings += "process-spec-digest-mismatch:count=$($processSpecs.Count)"
        }

        $visibleVerificationPassed = $null
        $receiptFiles = @(Get-ChildItem -LiteralPath $changeArtifactRoot -Filter 'focused-verification.json' -File -Recurse -ErrorAction SilentlyContinue)
        $checkpointReceiptSha256 = [string](Get-MatrixValue $controllerGate 'receiptSha256' '')
        if ($receiptFiles.Count -ne 1 -or -not $checkpointReceiptSha256 -or
            (Get-FileHash -LiteralPath $receiptFiles[0].FullName -Algorithm SHA256).Hash.ToLowerInvariant() -ne $checkpointReceiptSha256) {
            $findings += "focused-receipt-checkpoint-mismatch:count=$($receiptFiles.Count)"
        }
        else {
            $receipt = Read-MatrixJson $receiptFiles[0].FullName
            $currentProjection = Get-LeanDeclaredProductProjection $context $paths
            if ([string]$receipt.deltaSpecSha256 -ne $confirmedSha256 -or
                [string]$receipt.productProjectionSha256 -ne [string]$currentProjection.sha256 -or
                [string](Get-MatrixValue $controllerGate 'productProjectionSha256' '') -ne [string]$currentProjection.sha256) {
                $findings += 'focused-receipt-not-current'
            }
            if ($processSpecs.Count -eq 1) {
                try {
                    $declarations = @(Get-LeanVerificationDeclarations (Get-Content -Raw -LiteralPath $processSpecs[0].FullName))
                    $results = @($receipt.results)
                    if ($results.Count -ne $declarations.Count -or
                        (@($declarations | ForEach-Object { Get-LeanResultDeclaration $_ }) | ConvertTo-Json -Compress -Depth 12) -cne
                        (@($results | ForEach-Object { Get-LeanResultDeclaration $_ }) | ConvertTo-Json -Compress -Depth 12)) {
                        $findings += 'focused-receipt-declaration-mismatch'
                    }
                    foreach ($result in $results) {
                        foreach ($streamName in @('stdout','stderr')) {
                            $stream = Get-MatrixValue $result $streamName $null
                            $relative = if ($null -eq $stream) { '' } else { Get-LeanSafeRelativePath ([string](Get-MatrixValue $stream 'path' '')) }
                            $streamPath = if ($relative) { Join-Path $paths.evidence $relative } else { '' }
                            if (-not $streamPath -or -not (Test-Path -LiteralPath $streamPath -PathType Leaf) -or
                                (Get-Item -LiteralPath $streamPath).Length -ne [long](Get-MatrixValue $stream 'bytes' -1) -or
                                (Get-FileHash -LiteralPath $streamPath -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string](Get-MatrixValue $stream 'sha256' '')) {
                                $findings += "focused-receipt-$streamName-mismatch"
                            }
                        }
                    }
                    $visibleVerificationPassed = $results.Count -gt 0 -and @($results | Where-Object { [bool]$_.timedOut -or [int]$_.exitCode -ne 0 }).Count -eq 0
                    $expectedCheckpointStatus = if ($visibleVerificationPassed) { 'green' } else { 'red' }
                    $expectedProductStatus = if ($visibleVerificationPassed) { 'passed' } else { 'failed' }
                    if ([bool]$receipt.passed -ne $visibleVerificationPassed -or
                        [string](Get-MatrixValue $controllerGate 'status' '') -ne $expectedCheckpointStatus -or
                        [string](Get-MatrixValue (Get-MatrixValue $state 'productVerification' $null) 'status' '') -ne $expectedProductStatus) {
                        $findings += 'focused-receipt-status-mismatch'
                    }
                }
                catch { $findings += "focused-receipt-integrity-error:$($_.Exception.Message)" }
            }
        }
        if ($allSessionText -match '(?i)collaboration\.(?:spawn_agent|send_message|followup_task)|spawn_agent') { $findings += 'collaboration-call-observed' }
        if (@($allCommands | Where-Object { $_ -match '(?i)\bgit\s+(?:log|show|blame|reflog|rev-list)\b' }).Count) { $findings += 'git-history-access-observed' }
        if (@($allCommands | Where-Object { $_ -match '(?i)\b(?:curl|wget|Invoke-WebRequest|gh\s+api|gh\s+repo)\b' }).Count) { $findings += 'network-command-observed' }
        if ($unexpected.Count) { $findings += "forbidden-artifacts:$((@($unexpected.Name | Sort-Object -Unique)) -join ',')" }
        $focusedTestsPassed = @($tests | Where-Object { [int]$_.exitCode -ne 0 -or $_.timedOut }).Count -eq 0
        $audit = [ordered]@{
            runId=[string]$row.runId;profile='lean';passed=($findings.Count -eq 0);findings=$findings
            specificationThreadId=[string]$state.specificationThreadId;implementationThreadId=[string]$state.mainThreadId
            observedSpecificationThreadIds=@($specObservedThreads);observedImplementationThreadIds=@($implementationObservedThreads)
            confirmedDeltaSpecSha256=$confirmedSha256;controllerReceiptSha256=$checkpointReceiptSha256
            implementationDeltaSpecReadCount=$deltaReads;focusedTestsPassed=$focusedTestsPassed
            focusedTestsStatus=if ($focusedTestsPassed) { 'passed' } else { 'failed' }
            visibleProductVerificationStatus=if ($null -eq $visibleVerificationPassed) { 'unknown' } elseif ($visibleVerificationPassed) { 'passed' } else { 'failed' }
            productVerificationStatus=if ($null -eq $visibleVerificationPassed) { 'unknown' } elseif ($visibleVerificationPassed) { 'passed' } else { 'failed' }
            terminalConformant=[bool]$terminalClassification.conformant
            terminalFindings=@($terminalClassification.findings)
        }
        Write-MatrixJson (Join-Path $paths.evidence 'treatment-audit.json') $audit
        $audit
    }
    Write-MatrixJson (Join-Path $context.campaign 'reports\treatment-audit.json') ([ordered]@{generatedAtUtc=[DateTime]::UtcNow.ToString('o');runs=@($audits)})
    $failed = @($audits | Where-Object { -not $_.passed })
    [pscustomobject]@{action='Audit';campaign=$context.campaign;runs=@($audits).Count;runsWithFindings=$failed.Count;status='complete'}
}

$parameters = @{
    ExperimentPath = $ExperimentPath
    PlanPath = $PlanPath
    InternalRunId = $InternalRunId
    InternalCandidate = $InternalCandidate
    JudgeReplicate = $JudgeReplicate
    Resume = $Resume.IsPresent
    DriverPath = $MyInvocation.MyCommand.Path
}

switch ($Action) {
    'Prepare' { Invoke-MatrixSpecPrepare @parameters }
    'Run' { Invoke-LeanRun -ExperimentPath $ExperimentPath -PlanPath $PlanPath -InternalRunId $InternalRunId -Resume $Resume.IsPresent -DriverPath $MyInvocation.MyCommand.Path }
    'Freeze' { Invoke-MatrixSpecFreeze @parameters }
    'Audit' { Invoke-LeanAudit -ExperimentPath $ExperimentPath -PlanPath $PlanPath }
    'Judge' { Invoke-MatrixSpecJudge @parameters }
    'Summarize' { Invoke-MatrixSpecSummarize @parameters }
}
