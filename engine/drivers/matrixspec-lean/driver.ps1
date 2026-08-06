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

function New-LeanSpecificationPrompt([string]$Task, [string]$ChangeId) {
    @"
Use `$matspec to execute only the current Lean delta-spec stage for $ChangeId.

This is a controlled experiment in a sealed checkout. First read the complete
repository skill at `.agents/skills/matspec/SKILL.md`, then use
`matspec go --json` as the workflow authority. Do not browse, use the network,
read Git history, inspect hidden evaluation assets, or access sibling runs.
Do not implement product code.

Inspect the repository to recover existing behavior. Ask at most one
consolidated, decision-changing question packet for product facts that cannot
be recovered from the repository. End a question turn with exactly:
OPERATOR_QUESTION: <numbered consolidated questions>

After product decisions are closed, write only the delta-spec.md path returned
by MatSpec. Follow the frozen Lean template: stable REQ-* IDs, changed and
preserved behavior, inputs/defaults/order/precedence, failure and fallback,
end-to-end propagation across existing seams, public contract, acceptance
examples, non-goals, and decision closure. Do not create proposal, design,
tasks, validation, review, or full-spec documents. Do not accept the stage.
Request product-owner confirmation with exactly:
OPERATOR_QUESTION: Please confirm the completed Lean delta-spec artifact.

# Frozen feature request

$Task
"@
}

function New-LeanImplementationPrompt([string]$Task, [string]$ChangeId) {
    @"
Use `$matspec to execute only the current Lean implementation stage for $ChangeId.

This is a fresh implementation session in a controlled, sealed checkout.
First read `.agents/skills/matspec/SKILL.md`, then run `matspec go --json` and
follow the returned stage contract. Do not browse, use the network, read Git
history, inspect hidden evaluation assets, or access sibling runs.

Read the single confirmed delta-spec input exactly once, derive a compact
REQ-* checklist in working memory, and implement it directly using the
repository's existing architecture. Add focused tests and run focused local
verification. Do not call `matspec implement`; Lean has no tasks.md. Do not
create or read proposal, design, tasks, validation, review, or full-spec
documents. Do not use subagents or collaboration tools. Do not accept or
archive the change; the experiment controller owns those transitions.

Before finishing, check every REQ-* item against the resulting product code
and tests. End with exactly:
MATSPEC_STAGE_READY

# Frozen feature request

$Task
"@
}

function Invoke-LeanOneRun($Context, $Row, [bool]$Resume = $false) {
    $runId = [string]$Row.runId
    $paths = Get-MatrixRunPaths $Context $runId
    $statePath = Join-Path $paths.evidence 'state.json'
    $resumeSpecification = $false
    $existing = $null
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $existing = Read-MatrixJson $statePath
        if ($existing.status -eq 'completed') { return $existing }
        $acceptedPath = Join-Path $paths.evidence 'accept-implementation.stdout.txt'
        if ($Resume -and (Test-Path -LiteralPath $acceptedPath -PathType Leaf)) {
            $accepted = Read-MatrixJson $acceptedPath
            if ($accepted.completed) {
                $candidateHome = Join-Path $paths.homeRoot 'candidate'
                $recoveryPath = Join-Path $paths.evidence 'change-done-controller-recovery.stdout.txt'
                $recovered = if (Test-Path -LiteralPath $recoveryPath -PathType Leaf) { Read-MatrixJson $recoveryPath } else { $null }
                if ($null -eq $recovered -or -not $recovered.ok) {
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
        if ($Resume) { $resumeSpecification = $true }
        else { throw "$runId has partial state; pass -Resume for stage-aware recovery." }
    }

    $started = if ($resumeSpecification) { ([DateTime]$existing.startedAtUtc).ToUniversalTime() } else { [DateTime]::UtcNow }
    $status = 'running'
    $task = Get-Content -Raw -LiteralPath (Join-Path $Context.campaign 'task.md')
    $changeId = "REQ-20260803-$([string]$Context.task.id)"
    $specHome = Join-Path $paths.homeRoot 'generation'
    $candidateHome = Join-Path $paths.homeRoot 'candidate'
    $specThread = if ($resumeSpecification) { [string]$existing.specificationThreadId } else { '' }
    $implementationThread = ''
    try {
        if (-not $resumeSpecification) {
            foreach ($file in @('matspec\specs\spec.md','matspec\specs\design.md')) {
                if (Test-Path -LiteralPath (Join-Path $paths.worktree $file)) { throw "Lean unexpectedly exposes $file." }
            }
            Write-MatrixJson (Join-Path $paths.evidence 'full-baseline.json') ([ordered]@{
                generated=$false;baselineMode='none';protocol='lean-delta-only-v1';specExists=$false;designExists=$false
            })
            Write-MatrixJson (Join-Path $paths.evidence 'pre-implementation-baseline-isolation.json') ([ordered]@{
                profile='lean';baselineMode='none';baselineProtocol='lean-delta-only-v1';fullBaseline=$false
                specExists=$false;designExists=$false;recordedAtUtc=[DateTime]::UtcNow.ToString('o')
            })

            $startedChange = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('start',$changeId,'--profile','lean','--json') $paths.evidence 'change-start'
            if ($null -eq $startedChange.payload -or -not $startedChange.payload.ok -or [string]$startedChange.payload.profile -ne 'lean') {
                throw 'MatrixSpec Lean change start failed.'
            }

            $specification = Invoke-MatrixDocumentStage $Context $paths 'delta-spec' 'candidate-spec' 'generation' (New-LeanSpecificationPrompt $task $changeId)
            $specThread = [string]$specification.threadId
        }
        $acceptedSpec = Invoke-MatrixStageAcceptance $Context $paths 'delta-spec' $specThread 'candidate-spec' 'generation'
        $specThread = [string]$acceptedSpec.threadId
        $deltaArtifact = Get-MatrixStageArtifact $paths 'delta-spec'
        if ($null -eq $deltaArtifact) { throw 'Lean delta-spec disappeared after acceptance.' }
        Copy-Item -LiteralPath $deltaArtifact.path -Destination (Join-Path $paths.evidence 'frozen-delta-spec.md') -Force
        if ([string]$acceptedSpec.payload.continuation.nextAction -ne 'implement-from-spec') {
            throw 'Lean did not hand the confirmed delta-spec directly to implementation.'
        }

        $implementation = Invoke-MatrixStageTurn $Context $paths 'candidate-main' 'candidate' (New-LeanImplementationPrompt $task $changeId)
        $implementationThread = [string]$implementation.summary.threadId
        if ($implementationThread -eq $specThread) { throw 'Lean implementation reused the specification thread.' }
        $acceptedImplementation = Accept-MatrixStage $Context $paths 'accept-implementation'
        if (-not $acceptedImplementation.completed) { throw 'Lean implementation acceptance did not complete the workflow.' }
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
        $candidateLogs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $specLogs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-spec-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $implementationLogs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-main-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        Write-MatrixJson $statePath ([ordered]@{
            schemaVersion=1;runId=$runId;arm=[string]$Row.arm;treatment=[string]$Row.treatment
            profile='lean';baselineMode='none';baselineProtocol='lean-delta-only-v1';fullBaseline=$false
            status=$status;startedAtUtc=$started.ToString('o');endedAtUtc=[DateTime]::UtcNow.ToString('o')
            wallClockSeconds=[math]::Round(([DateTime]::UtcNow-$started).TotalSeconds,3)
            specificationThreadId=$specThread;mainThreadId=$implementationThread
            candidate=(Get-MatrixLogSummary $candidateLogs)
            specAgent=(Get-MatrixLogSummary $specLogs)
            implementationAgent=(Get-MatrixLogSummary $implementationLogs)
        })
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
        $allSessionText = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-*.jsonl' -File | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName }) -join "`n"
        $specText = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-spec-*.jsonl' -File | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName }) -join "`n"
        $implementationText = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-main-*.jsonl' -File | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName }) -join "`n"
        $allCommands = [Collections.Generic.List[string]]::new()
        $specCommands = [Collections.Generic.List[string]]::new()
        $implementationCommands = [Collections.Generic.List[string]]::new()
        foreach ($log in Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-*.jsonl' -File) {
            foreach ($line in Get-Content -LiteralPath $log.FullName) {
                try { $event = $line | ConvertFrom-Json } catch { continue }
                if ([string]$event.type -ne 'item.completed' -or [string]$event.item.type -ne 'command_execution') { continue }
                $command = [string]$event.item.command
                $allCommands.Add($command)
                if ($log.Name -like 'candidate-spec-*') { $specCommands.Add($command) }
                if ($log.Name -like 'candidate-main-*') { $implementationCommands.Add($command) }
            }
        }
        $artifactRoot = Join-Path $paths.evidence 'process-artifacts\matspec'
        $forbidden = @('proposal.md','delta-design.md','tasks.md','validation.md','review.md')
        $unexpected = @(Get-ChildItem -LiteralPath $artifactRoot -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -in $forbidden })
        $findings = @()
        if ($state.status -ne 'completed') { $findings += 'run-not-completed' }
        if (-not $state.specificationThreadId -or -not $state.mainThreadId -or $state.specificationThreadId -eq $state.mainThreadId) { $findings += 'sessions-not-distinct' }
        if (-not @($specCommands | Where-Object { $_ -match '(?i)Get-Content[^\r\n]*\.agents[/\\]+skills[/\\]+matspec[/\\]+SKILL\.md' }).Count) { $findings += 'spec-entry-skill-not-read' }
        if (-not @($implementationCommands | Where-Object { $_ -match '(?i)Get-Content[^\r\n]*\.agents[/\\]+skills[/\\]+matspec[/\\]+SKILL\.md' }).Count) { $findings += 'implementation-entry-skill-not-read' }
        $deltaReads = 0
        foreach ($log in Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-main-*.jsonl' -File) {
            foreach ($line in Get-Content -LiteralPath $log.FullName) {
                try { $event = $line | ConvertFrom-Json } catch { continue }
                if ([string]$event.type -ne 'item.completed' -or [string]$event.item.type -ne 'command_execution') { continue }
                if ([string]$event.item.command -match '(?i)(?:Get-Content|\btype\b|\bcat\b)[^\r\n]*delta-spec\.md') { $deltaReads++ }
            }
        }
        if ($deltaReads -ne 1) { $findings += "implementation-delta-spec-read-count:$deltaReads" }
        if ($allSessionText -match '(?i)collaboration\.(?:spawn_agent|send_message|followup_task)|spawn_agent') { $findings += 'collaboration-call-observed' }
        if (@($allCommands | Where-Object { $_ -match '(?i)\bgit\s+(?:log|show|blame|reflog|rev-list)\b' }).Count) { $findings += 'git-history-access-observed' }
        if (@($allCommands | Where-Object { $_ -match '(?i)\b(?:curl|wget|Invoke-WebRequest|gh\s+api|gh\s+repo)\b' }).Count) { $findings += 'network-command-observed' }
        if ($unexpected.Count) { $findings += "forbidden-artifacts:$((@($unexpected.Name | Sort-Object -Unique)) -join ',')" }
        if (@($tests | Where-Object { [int]$_.exitCode -ne 0 -or $_.timedOut }).Count) { $findings += 'focused-tests-failed' }
        $audit = [ordered]@{
            runId=[string]$row.runId;profile='lean';passed=($findings.Count -eq 0);findings=$findings
            specificationThreadId=[string]$state.specificationThreadId;implementationThreadId=[string]$state.mainThreadId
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
