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
        [string]$SpecificationThreadId,[string]$ImplementationThreadId,$ConfirmedSpec,$ControllerGate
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
        confirmedSpec=$ConfirmedSpec;controllerGate=$ControllerGate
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
    $existing = $null
    $specThread = ''
    $implementationThread = ''
    $specBinding = $null
    $controllerGate = $null
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $existing = Read-MatrixJson $statePath
        if ($existing.status -eq 'completed') { return $existing }
        $specThread = [string](Get-MatrixValue $existing 'specificationThreadId' '')
        $implementationThread = [string](Get-MatrixValue $existing 'mainThreadId' '')
        $specBinding = Get-MatrixValue $existing 'confirmedSpec' $null
        $controllerGate = Get-MatrixValue $existing 'controllerGate' $null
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
        if ($Resume) { $resumeSpecification = Assert-LeanSpecificationResumeAllowed $Context $paths $existing }
        else { throw "$runId has partial state; pass -Resume for stage-aware recovery." }
    }

    $started = if ($resumeSpecification) { ([DateTime]$existing.startedAtUtc).ToUniversalTime() } else { [DateTime]::UtcNow }
    $status = 'running'
    try {
        $currentRevision = ([string](Invoke-MatrixGit $paths.worktree rev-parse HEAD)).Trim()
        if ($currentRevision -ne $baseRevision) { throw 'Lean candidate worktree does not match the controller-provided base revision.' }
        $null = Assert-LeanInstalledOverlays $paths
        if (-not $resumeSpecification) {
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

        $specPrompt = if ($resumeSpecification) {
            'Continue the current Lean Change Spec stage. Re-read only the current delta-spec artifact, close any remaining product decisions with the Operator, and request exact-artifact confirmation.'
        }
        else { New-LeanSpecificationPrompt $task $changeId $baseRevision }
        $operatorCriteria = Get-LeanOperatorConfirmationCriteria
        $specification = Invoke-MatrixDocumentStage $Context $paths 'delta-spec' 'candidate-spec' 'generation' $specPrompt $specThread $operatorCriteria
        $specThread = [string]$specification.threadId
        $acceptedSpec = Invoke-LeanChangeSpecAcceptance $Context $paths $specThread $specification.artifact $changeId $baseRevision
        $specThread = [string]$acceptedSpec.threadId
        $specBinding = New-LeanConfirmedSpecBinding $paths $acceptedSpec.confirmedArtifact $changeId $baseRevision
        if ([string]$acceptedSpec.payload.continuation.nextAction -ne 'implement-from-spec') {
            throw 'Lean did not hand the confirmed delta-spec directly to implementation.'
        }

        $implementation = Invoke-LeanImplementationStage $Context $paths $changeId $specBinding $specThread
        $implementationThread = [string]$implementation.summary.threadId
        $controllerGate = Write-LeanFocusedVerificationReceipt $Context $paths $changeId $specBinding
        Write-LeanRunState $statePath $paths $Row $runId 'running' $started $specThread $implementationThread $specBinding $controllerGate
        $null = Assert-LeanCurrentFocusedVerification $Context $paths $changeId $specBinding $controllerGate
        $null = Assert-LeanRuntimeStage $Context $paths 'implementation' 'pre-accept-implementation'
        $acceptedImplementation = Accept-MatrixStage $Context $paths 'accept-implementation'
        if (-not $acceptedImplementation.completed) { throw 'Lean implementation acceptance did not complete the workflow.' }
        $null = Assert-LeanCurrentFocusedVerification $Context $paths $changeId $specBinding $controllerGate
        $done = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('done','--json') $paths.evidence 'change-done'
        if ($null -eq $done.payload -or -not $done.payload.ok) { throw 'Lean change archive failed.' }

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
        Write-LeanRunState $statePath $paths $Row $runId $status $started $specThread $implementationThread $specBinding $controllerGate
    }
    Read-MatrixJson $statePath
}

function Invoke-LeanRun($ExperimentPath, $PlanPath, $InternalRunId, $Resume, $DriverPath) {
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    if ($InternalRunId) {
        $row = @($context.plan.rows | Where-Object { [string]$_.runId -eq $InternalRunId })
        if ($row.Count -ne 1) { throw "Unknown internal run: $InternalRunId" }
        return Invoke-LeanOneRun $context $row[0] $Resume
    }
    $pending = @($context.plan.rows | Where-Object {
        -not (Test-Path -LiteralPath (Join-Path $context.campaign "runs\$($_.runId)\state.json") -PathType Leaf)
    })
    $experimentValue = $context.experimentPath
    $planValue = $PlanPath
    $driverValue = $DriverPath
    $outcomes = @($pending | ForEach-Object -Parallel {
        try {
            $null = & $using:driverValue -Action Run -ExperimentPath $using:experimentValue -PlanPath $using:planValue -InternalRunId ([string]$_.runId)
            [pscustomobject]@{runId=[string]$_.runId;ok=$true;error=$null}
        }
        catch { [pscustomobject]@{runId=[string]$_.runId;ok=$false;error=$_.Exception.Message} }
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
        if ([string]$implementationSummary.finalMessage.Trim() -ne 'MATSPEC_STAGE_READY') { $findings += 'implementation-ready-marker-missing' }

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
                [string](Get-MatrixValue $controllerGate 'productProjectionSha256' '') -ne [string]$currentProjection.sha256 -or
                -not [bool]$receipt.passed -or -not (Test-MatrixFocusedTestsPassed @($receipt.results))) {
                $findings += 'focused-receipt-not-current-green'
            }
        }
        if ($allSessionText -match '(?i)collaboration\.(?:spawn_agent|send_message|followup_task)|spawn_agent') { $findings += 'collaboration-call-observed' }
        if (@($allCommands | Where-Object { $_ -match '(?i)\bgit\s+(?:log|show|blame|reflog|rev-list)\b' }).Count) { $findings += 'git-history-access-observed' }
        if (@($allCommands | Where-Object { $_ -match '(?i)\b(?:curl|wget|Invoke-WebRequest|gh\s+api|gh\s+repo)\b' }).Count) { $findings += 'network-command-observed' }
        if ($unexpected.Count) { $findings += "forbidden-artifacts:$((@($unexpected.Name | Sort-Object -Unique)) -join ',')" }
        if (@($tests | Where-Object { [int]$_.exitCode -ne 0 -or $_.timedOut }).Count) { $findings += 'focused-tests-failed' }
        $audit = [ordered]@{
            runId=[string]$row.runId;profile='lean';passed=($findings.Count -eq 0);findings=$findings
            specificationThreadId=[string]$state.specificationThreadId;implementationThreadId=[string]$state.mainThreadId
            observedSpecificationThreadIds=@($specObservedThreads);observedImplementationThreadIds=@($implementationObservedThreads)
            confirmedDeltaSpecSha256=$confirmedSha256;controllerReceiptSha256=$checkpointReceiptSha256
            implementationDeltaSpecReadCount=$deltaReads;focusedTestsPassed=(@($tests | Where-Object { [int]$_.exitCode -ne 0 -or $_.timedOut }).Count -eq 0)
        }
        Write-MatrixJson (Join-Path $paths.evidence 'treatment-audit.json') $audit
        $audit
    }
    Write-MatrixJson (Join-Path $context.campaign 'reports\treatment-audit.json') ([ordered]@{generatedAtUtc=[DateTime]::UtcNow.ToString('o');runs=@($audits)})
    $failed = @($audits | Where-Object { -not $_.passed })
    if ($failed.Count) { throw "Lean treatment audit failed: $(($failed | ForEach-Object { "$($_.runId)[$($_.findings -join ',')]" }) -join '; ')" }
    [pscustomobject]@{action='Audit';campaign=$context.campaign;runs=@($audits).Count;status='complete'}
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
