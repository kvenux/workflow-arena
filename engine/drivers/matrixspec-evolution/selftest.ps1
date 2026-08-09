Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'harness.ps1')

function Assert-True([bool]$Condition,[string]$Message) {
    if (-not $Condition) { throw "SELFTEST: $Message" }
}

function Assert-Throws([scriptblock]$Action,[string]$Pattern,[string]$Message) {
    try { & $Action; throw "SELFTEST: expected failure: $Message" }
    catch {
        if ($_.Exception.Message -like 'SELFTEST: expected failure:*') { throw }
        if ($Pattern -and $_.Exception.Message -notmatch $Pattern) { throw "SELFTEST: wrong failure for $Message`: $($_.Exception.Message)" }
    }
}

function New-TestDescriptor($Stages,[string[]]$Finalization=@('matspec/specs/spec.md','matspec/specs/design.md')) {
    [pscustomobject][ordered]@{
        schemaVersion=1;generationId='H0';adapterProtocol='matrixspec-start-go-accept-done-v1'
        source=[pscustomobject][ordered]@{checkout='tools/matrixspec';commit=('a' * 40);tree=('b' * 40)}
        workflow=[pscustomobject][ordered]@{stages=@($Stages);finalizationFiles=@($Finalization)}
        billableActors=@('candidate','validator','reviewer')
    }
}

$h0Stages = @(
    [pscustomobject]@{key='proposal';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='delta-spec';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='delta-design';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='tasks';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='validation';handler='validation';requiredForDone=$true},
    [pscustomobject]@{key='implementation';handler='implementation';requiredForDone=$true},
    [pscustomobject]@{key='review';handler='review';requiredForDone=$true}
)
$contract = Compile-EvolutionWorkflowContract (New-TestDescriptor $h0Stages)
Assert-True (@($contract.workflow.stages).Count -eq 7) 'H0 must compile all seven stages.'
Assert-True ([string]$contract.source.checkout -eq 'tools/matrixspec') 'source.checkout must be in the frozen contract.'
Assert-True ([string]$contract.workflow.stages[2].key -eq 'delta-design') 'H0 delta-design must not be erased.'

$fourStages = @(
    [pscustomobject]@{key='plan';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='validation';handler='validation';requiredForDone=$true},
    [pscustomobject]@{key='implementation';handler='implementation';requiredForDone=$true},
    [pscustomobject]@{key='review';handler='review';requiredForDone=$true}
)
$four = Compile-EvolutionWorkflowContract (New-TestDescriptor $fourStages @('matspec/specs/spec.md'))
Assert-True (@($four.workflow.stages).Count -eq 4) 'A descendant four-stage workflow must compile without H0 stage names.'

$badStages = @($fourStages | ForEach-Object { $_ | ConvertTo-Json | ConvertFrom-Json })
$badStages[1].handler = 'shell-anything'
Assert-Throws { Compile-EvolutionWorkflowContract (New-TestDescriptor $badStages) } 'Unknown evolution stage handler' 'unknown handlers must fail closed.'

$runtime = [pscustomobject]@{
    stages=@($h0Stages | ForEach-Object { [pscustomobject]@{key=$_.key;required_for_done=$_.requiredForDone} })
    finalization=[pscustomobject]@{require_updated=@('matspec/specs/spec.md','matspec/specs/design.md')}
}
Assert-True ((Assert-EvolutionRuntimeWorkflow $runtime $contract) -eq [string]$contract.workflowSha256) 'matching runtime workflow must verify.'
$drifted = $runtime | ConvertTo-Json -Depth 20 | ConvertFrom-Json
$drifted.stages[1].required_for_done = $false
Assert-Throws { Assert-EvolutionRuntimeWorkflow $drifted $contract } 'required_for_done drifted' 'runtime required gate drift must fail.'

$changeId = 'AR20260808-selftest'
$flowId = 'flow1234'
$events = for ($index=0;$index -lt $h0Stages.Count;$index++) {
    [pscustomobject][ordered]@{
        event='stage-accepted';stageIndex=$index;stageKey=[string]$h0Stages[$index].key
        changeId=$changeId;flowId=$flowId;contractSha256=[string]$contract.canonicalSha256
    }
}
Assert-True ((Test-EvolutionStageEvents $contract $events $changeId $flowId).ok) 'ordered accepted events must verify.'
$outOfOrder = @($events[3],$events[0],$events[1],$events[2],$events[4],$events[5],$events[6])
Assert-True (-not (Test-EvolutionStageEvents $contract $outOfOrder $changeId $flowId).ok) 'actual JSONL event order must be monotonic.'
Assert-True (-not (Test-EvolutionStageEvents $contract @($events | Select-Object -First 6) $changeId $flowId).ok) 'missing required accepted event must fail.'

$stageState = [ordered]@{}
foreach ($stage in $h0Stages) { $stageState[[string]$stage.key] = [pscustomobject]@{confirmed=$true} }
$archived = [pscustomobject]@{change=$changeId;flowId=$flowId;workflow=$runtime;stages=[pscustomobject]$stageState}
$receipt = [pscustomobject]@{controller='arena';command="matspec done $changeId --json";force=$false;exitCode=0;payload=[pscustomobject]@{ok=$true}}
$completion = New-EvolutionCompletionRecord -Contract $contract -Events $events -RunId 'run-1' -ChangeId $changeId -FlowId $flowId -ArchivePath "matspec/changes/archives/2026-08-08-$changeId" -ArchivedState $archived -BlockedTerminal $true -DoneReceipt $receipt
Assert-True ($completion.workflowCompleted -and $completion.blockedTerminal) 'blocked implementation tasks may be terminal after controller non-force done.'
$forceReceipt = $receipt | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$forceReceipt.force = $true
Assert-Throws { New-EvolutionCompletionRecord -Contract $contract -Events $events -RunId 'run-1' -ChangeId $changeId -FlowId $flowId -ArchivePath "matspec/changes/archives/2026-08-08-$changeId" -ArchivedState $archived -DoneReceipt $forceReceipt } 'non-force done receipt' 'force done must never prove completion.'

$completed = Get-EvolutionOutcomeClassification 'completed' $true
$failed = Get-EvolutionOutcomeClassification 'workflow_failed'
$timedOut = Get-EvolutionOutcomeClassification 'workflow_timed_out'
$invalid = Get-EvolutionOutcomeClassification 'infrastructure_invalid'
Assert-True ($completed.occupiesCell -and $failed.occupiesCell -and $timedOut.occupiesCell) 'all behavior outcomes must occupy a cell.'
Assert-True (-not $invalid.occupiesCell -and $null -eq $invalid.behaviorOutcome) 'infrastructure invalid must not occupy a cell or become behavior.'
$runtimeAssetRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-runtime-asset-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $asset = Join-Path $runtimeAssetRoot 'task/runtime-version.py'
    $worktree = Join-Path $runtimeAssetRoot 'run'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $asset)) | Out-Null
    [IO.Directory]::CreateDirectory((Join-Path $worktree 'src/_pytest')) | Out-Null
    [IO.File]::WriteAllText($asset, "__version__ = 'fixture'`n", [Text.UTF8Encoding]::new($false))
    $runtimeAssetContext = [pscustomobject]@{
        workspace=$runtimeAssetRoot
        task=[pscustomobject]@{assets=[pscustomobject]@{runtimeVersion='task/runtime-version.py'}}
    }
    Install-EvolutionTaskRuntimeAssets $runtimeAssetContext ([pscustomobject]@{worktree=$worktree}) (Join-Path $runtimeAssetRoot 'missing-source')
    Assert-True (([IO.File]::ReadAllText((Join-Path $worktree 'src/_pytest/_version.py'))) -eq "__version__ = 'fixture'`n") 'Prepare must materialize the task-declared runtimeVersion asset.'
}
finally {
    if (Test-Path -LiteralPath $runtimeAssetRoot) { Remove-Item -LiteralPath $runtimeAssetRoot -Recurse -Force }
}
$attempt1 = [pscustomobject]@{attempt=1;physicalRunId='cell-attempt-01';validity='infrastructure_invalid';state=[pscustomobject]@{status='infrastructure_invalid';validity='infrastructure_invalid'}}
$replacement = Get-EvolutionAttemptDecision @($attempt1) $true
Assert-True ([string]$replacement.action -eq 'new' -and [int]$replacement.attempt -eq 2) 'Resume must replace an infrastructure-invalid attempt with an independent next attempt.'
$behaviorEvidenceRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-behavior-evidence-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    [IO.Directory]::CreateDirectory($behaviorEvidenceRoot) | Out-Null
    $behaviorPaths = [pscustomobject]@{evidence=$behaviorEvidenceRoot}
    Assert-True (-not (Test-EvolutionCandidateBehaviorStarted $behaviorPaths)) 'Controller-only activity must not count as Candidate behavior.'
    [IO.File]::WriteAllText((Join-Path $behaviorEvidenceRoot 'candidate-document-turn-01.jsonl'), "{}`n", [Text.UTF8Encoding]::new($false))
    Assert-True (Test-EvolutionCandidateBehaviorStarted $behaviorPaths) 'Candidate session evidence must mark behavior as started.'
}
finally {
    if (Test-Path -LiteralPath $behaviorEvidenceRoot) { Remove-Item -LiteralPath $behaviorEvidenceRoot -Recurse -Force }
}
$correctionRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-correction-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $correctionContext = [pscustomobject]@{campaign=$correctionRoot}
    $correctionPath = Join-Path $correctionRoot 'state/classification-corrections/cell-attempt-01.json'
    Write-EvolutionJson $correctionPath ([ordered]@{schemaVersion=1;physicalRunId='cell-attempt-01';validity='infrastructure_invalid';reason='pre-candidate-controller-failure'})
    $corrected = Get-EvolutionEffectiveAttempt $correctionContext ([pscustomobject]@{
        attempt=1;physicalRunId='cell-attempt-01';state=[pscustomobject]@{validity='valid_behavior'}
    })
    Assert-True ([string]$corrected.validity -eq 'infrastructure_invalid') 'An external provenance correction must override a misclassified behavior attempt without editing run evidence.'
}
finally {
    if (Test-Path -LiteralPath $correctionRoot) { Remove-Item -LiteralPath $correctionRoot -Recurse -Force }
}
$orphanRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-orphan-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $orphanEvidence = Join-Path $orphanRoot 'runs/cell-attempt-01'
    [IO.Directory]::CreateDirectory($orphanEvidence) | Out-Null
    [IO.File]::WriteAllText((Join-Path $orphanEvidence 'sentinel.txt'), 'preserve', [Text.UTF8Encoding]::new($false))
    Assert-Throws { Get-EvolutionAttemptRecords ([pscustomobject]@{campaign=$orphanRoot}) 'cell' } 'orphan attempt evidence requires append-only recovery' 'Prepare must fail closed instead of overwriting orphan attempt evidence.'
    Assert-True (([IO.File]::ReadAllText((Join-Path $orphanEvidence 'sentinel.txt'))) -eq 'preserve') 'Orphan discovery must not mutate existing evidence.'
}
finally {
    if (Test-Path -LiteralPath $orphanRoot) { Remove-Item -LiteralPath $orphanRoot -Recurse -Force }
}
$prepareFailureRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-prepare-failure-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $prepareFailureContext = [pscustomobject]@{
        campaign=$prepareFailureRoot
        contract=[pscustomobject]@{generationId='H0';canonicalSha256=('a' * 64)}
    }
    $prepareFailureRow = [pscustomobject]@{runId='cell'}
    $null = Write-EvolutionPreparationFailureState $prepareFailureContext $prepareFailureRow 1 ([InvalidOperationException]::new('EVOLUTION_INFRA: fixture'))
    $prepareFailureRecords = @(Get-EvolutionAttemptRecords $prepareFailureContext 'cell')
    $prepareFailureDecision = Get-EvolutionAttemptDecision $prepareFailureRecords $true
    Assert-True ($prepareFailureRecords.Count -eq 1 -and [string]$prepareFailureRecords[0].state.validity -eq 'infrastructure_invalid' -and
        [int]$prepareFailureDecision.attempt -eq 2) 'Prepare failure evidence must remain discoverable and Resume must allocate a new physical attempt.'
}
finally {
    if (Test-Path -LiteralPath $prepareFailureRoot) { Remove-Item -LiteralPath $prepareFailureRoot -Recurse -Force }
}
$attempt2 = [pscustomobject]@{attempt=2;physicalRunId='cell-attempt-02';validity='valid_behavior';state=[pscustomobject]@{status='failed';validity='valid_behavior'}}
$locked = Get-EvolutionAttemptDecision @($attempt1,$attempt2) $true
Assert-True ([string]$locked.action -eq 'return' -and [int]$locked.attempt -eq 2) 'the first valid behavior attempt must lock the cell against further replacement.'
Assert-True (-not (Test-EvolutionTaskSummaryReady 3 3 2)) 'a task summary must remain blocked when either Judge result is missing for one cell.'
Assert-True (Test-EvolutionTaskSummaryReady 3 3 3) 'a task summary may complete only when every valid cell has its full Judge set.'

$implementationWorktree = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-implementation-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $changeTasks = Join-Path $implementationWorktree 'matspec/changes/change/tasks.md'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $changeTasks)) | Out-Null
    [IO.File]::WriteAllText($changeTasks, "### Task 1: Implement`n`n- [✓]`n`n### Task 2: Verify`n`n- [⚠]`n", [Text.UTF8Encoding]::new($false))
    $terminalTasks = Get-EvolutionImplementationTaskSummary ([pscustomobject]@{worktree=$implementationWorktree}) 'change'
    Assert-True ($terminalTasks.terminal -and $terminalTasks.taskCount -eq 2 -and $terminalTasks.blocked -eq 1) 'H0 implementation done/blocked task markers must be terminal.'
    [IO.File]::WriteAllText($changeTasks, "### Task 1: Implement`n`n- [✓]`n`n### Task 2: Verify`n`n- [ ]`n", [Text.UTF8Encoding]::new($false))
    $pendingTasks = Get-EvolutionImplementationTaskSummary ([pscustomobject]@{worktree=$implementationWorktree}) 'change'
    Assert-True (-not $pendingTasks.terminal -and $pendingTasks.pending -eq 1) 'an H0 pending task marker must prevent implementation acceptance.'
    Remove-Item -LiteralPath $changeTasks
    $mergedWorkflow = Get-EvolutionImplementationTaskSummary ([pscustomobject]@{worktree=$implementationWorktree}) 'renamed-build'
    Assert-True ($mergedWorkflow.terminal -and -not $mergedWorkflow.taskPlanPresent) 'a renamed or merged H1 implementation handler must not require a hard-coded tasks stage.'
}
finally {
    if (Test-Path -LiteralPath $implementationWorktree) { Remove-Item -LiteralPath $implementationWorktree -Recurse -Force }
}

$preflightEvidence = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-preflight-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    [IO.Directory]::CreateDirectory($preflightEvidence) | Out-Null
    function Invoke-MatrixFocusedTests($Context,$Paths,$Commands) {
        @($Commands | ForEach-Object { [pscustomobject]@{command=[string]$_;exitCode=0;timedOut=$false} })
    }
    $preflightContext = [pscustomobject]@{task=[pscustomobject]@{validation=[pscustomobject]@{
        focusedTests=@('acceptance-must-not-run-on-baseline');prepareChecks=@('runtime-preflight')
    }}}
    $preflightPaths = [pscustomobject]@{worktree=$preflightEvidence;evidence=$preflightEvidence}
    $preflight = Invoke-EvolutionFocusedPreflight $preflightContext $preflightPaths
    Assert-True ($preflight.passed -and @($preflight.commands).Count -eq 1 -and [string]$preflight.commands[0] -eq 'runtime-preflight' -and
        (Test-Path -LiteralPath (Join-Path $preflightEvidence 'prepare-focused-preflight.json'))) 'Prepare must run and receipt the declared runtime check instead of baseline acceptance.'
    function Invoke-MatrixFocusedTests($Context,$Paths,$Commands) { @([pscustomobject]@{command=[string]$Commands[0];exitCode=1;timedOut=$false}) }
    Assert-Throws { Invoke-EvolutionFocusedPreflight $preflightContext $preflightPaths } 'focused command preflight failed' 'Prepare must fail closed when the final-worktree runtime check fails.'
}
finally {
    if (Test-Path -LiteralPath $preflightEvidence) { Remove-Item -LiteralPath $preflightEvidence -Recurse -Force }
}

$temporary = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    [IO.Directory]::CreateDirectory($temporary) | Out-Null
    $registryRoot = Join-Path $temporary 'experiment'
    [IO.Directory]::CreateDirectory($registryRoot) | Out-Null
    $entries = @()
    $tasks = @()
    foreach ($index in 1..8) {
        $taskId = "task-$index"
        $packRelative = "packs/$taskId.json"
        $packPath = Join-Path $temporary $packRelative
        $baselineCheckout = "baselines/$taskId"
        $baselineCommit = ('{0:x}' -f $index) * 40
        $task = [pscustomobject]@{id=$taskId;baseline=[pscustomobject]@{checkout=$baselineCheckout;commit=$baselineCommit}}
        Write-EvolutionJson $packPath $task
        $documents = [ordered]@{}
        foreach ($name in @('spec','design')) {
            $relative = "baselines/$taskId/$name.md"
            $path = Join-Path $registryRoot $relative
            [IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
            [IO.File]::WriteAllText($path,"$taskId-$name",[Text.UTF8Encoding]::new($false))
            $documents[$name] = [pscustomobject]@{path=$relative;sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}
        }
        $entries += [pscustomobject]@{
            taskId=$taskId;taskPack=$packRelative;codeBaseline=[pscustomobject]@{checkout=$baselineCheckout;commit=$baselineCommit}
            documents=[pscustomobject]$documents;bootstrap=[pscustomobject]@{model='gpt-5.6-luna';reasoningEffort='xhigh'}
            humanReview=[pscustomobject]@{status='approved';approvedBy='selftest';approvedAtUtc='2026-08-08T00:00:00Z'}
        }
        $tasks += $task
    }
    $registryPath = Join-Path $registryRoot 'full-baselines.json'
    $registry = [pscustomobject]@{schemaVersion=1;expectedTaskCount=8;tasks=$entries}
    Write-EvolutionJson $registryPath $registry
    $context = [pscustomobject]@{workspace=$temporary;registryPath=$registryPath;registry=$registry;task=$tasks[0]}
    Assert-True ((Assert-EvolutionBaselineRegistry $context).taskId -eq 'task-1') 'all-eight approved baseline registry must verify.'
    $entries[7].documents.design.sha256 = ('0' * 64)
    Assert-Throws { Assert-EvolutionBaselineRegistry $context } 'hash mismatch for task-8' 'a non-current task baseline hash must block formal validation.'

    $campaign = Join-Path $temporary 'campaign'
    foreach ($record in @($attempt1,$attempt2)) {
        Write-EvolutionJson (Join-Path $campaign "runs/$($record.physicalRunId)/state.json") $record.state
    }
    $attemptContext = [pscustomobject]@{campaign=$campaign;plan=[pscustomobject]@{rows=@([pscustomobject]@{runId='cell'})}}
    $found = @(Get-EvolutionAttemptRecords $attemptContext 'cell')
    Assert-True ($found.Count -eq 2 -and $found[1].physicalRunId -eq 'cell-attempt-02') 'attempt discovery must preserve independent physical evidence roots.'
    $frozenStatePath = Join-Path $campaign 'runs/cell-attempt-02/state.json'
    $beforeAuditHash = (Get-FileHash -LiteralPath $frozenStatePath -Algorithm SHA256).Hash
    Write-EvolutionJson (Join-Path $campaign 'audit/attempts/cell-attempt-02.json') ([ordered]@{validity='infrastructure_invalid';findings=@('manifest-hash-mismatch:x')})
    $effective = Get-EvolutionEffectiveAttempt $attemptContext $found[1]
    $afterAuditHash = (Get-FileHash -LiteralPath $frozenStatePath -Algorithm SHA256).Hash
    Assert-True ([string]$effective.validity -eq 'infrastructure_invalid' -and $beforeAuditHash -eq $afterAuditHash) 'Audit must override effective validity outside frozen attempt evidence.'
    $replacementAfterAudit = Get-EvolutionAttemptDecision @($found | ForEach-Object { Get-EvolutionEffectiveAttempt $attemptContext $_ }) $true
    Assert-True ([string]$replacementAfterAudit.action -eq 'new' -and [int]$replacementAfterAudit.attempt -eq 3) 'Resume must replace an attempt invalidated by Audit without rewriting its frozen state.'

    $manifestRoot = Join-Path $temporary 'manifest-fixture'
    [IO.Directory]::CreateDirectory($manifestRoot) | Out-Null
    [IO.File]::WriteAllText((Join-Path $manifestRoot 'evidence.txt'),'frozen',[Text.UTF8Encoding]::new($false))
    Write-MatrixEvidenceManifest $manifestRoot
    Assert-True ((Test-EvolutionEvidenceManifest $manifestRoot).ok) 'a newly frozen evidence manifest must verify.'
    [IO.File]::WriteAllText((Join-Path $manifestRoot 'late.txt'),'late',[Text.UTF8Encoding]::new($false))
    $lateEvidence = Test-EvolutionEvidenceManifest $manifestRoot
    Assert-True (-not $lateEvidence.ok -and @($lateEvidence.findings | Where-Object { $_ -eq 'manifest-unlisted-file:late.txt' }).Count -eq 1) 'Audit must reject evidence files added after Freeze.'
    Assert-Throws {
        Get-EvolutionFrozenAttemptDisposition $lateEvidence $null 'cell-attempt-02'
    } 'Existing frozen attempt evidence drifted' 'Freeze must fail closed for drift in an uncorrected valid attempt.'
    $driftCorrection = [pscustomobject]@{
        physicalRunId='cell-attempt-02';validity='infrastructure_invalid';reason='post-completion-controller-write'
    }
    Assert-True ((Get-EvolutionFrozenAttemptDisposition $lateEvidence $driftCorrection 'cell-attempt-02') -eq 'quarantined') 'Freeze may quarantine drift only after an explicit external infrastructure-invalid correction.'

    $blindCampaign = Join-Path $temporary 'blind-map-replacement'
    $blindContext = [pscustomobject]@{
        campaign=$blindCampaign
        plan=[pscustomobject]@{rows=@(
            [pscustomobject]@{runId='cell-a-attempt-01';cellId='cell-a';attempt=1},
            [pscustomobject]@{runId='cell-b-attempt-01';cellId='cell-b';attempt=1},
            [pscustomobject]@{runId='cell-c-attempt-02';cellId='cell-c';attempt=2}
        )}
    }
    Write-EvolutionJson (Join-Path $blindCampaign 'runs/cell-c-attempt-01/state.json') ([ordered]@{
        cellId='cell-c';physicalRunId='cell-c-attempt-01';attempt=1;validity='valid_behavior'
    })
    Write-EvolutionJson (Join-Path $blindCampaign 'state/blind-map.json') ([ordered]@{
        schemaVersion=1;generatedAtUtc='2026-08-08T00:00:00Z';updatedAtUtc='2026-08-08T00:00:00Z'
        candidates=@(
            [ordered]@{candidate='Candidate-A';runId='cell-a-attempt-01'},
            [ordered]@{candidate='Candidate-B';runId='cell-b-attempt-01'},
            [ordered]@{candidate='Candidate-C';runId='cell-c-attempt-01'}
        )
    })
    Assert-Throws { Get-EvolutionBlindMap $blindContext } 'previously blinded valid attempt is no longer selected' 'A stale blind map without an external correction must fail closed.'
    Write-EvolutionJson (Join-Path $blindCampaign 'state/classification-corrections/cell-c-attempt-01.json') ([ordered]@{
        schemaVersion=1;physicalRunId='cell-c-attempt-01';validity='infrastructure_invalid';reason='post-completion-controller-write'
    })
    $blindContext.plan.rows[2].cellId = 'different-cell'
    Assert-Throws { Get-EvolutionBlindMap $blindContext } 'previously blinded valid attempt is no longer selected' 'A correction must not transfer a blind label across logical cells.'
    $blindContext.plan.rows[2].cellId = 'cell-c'
    $replacementMap = Get-EvolutionBlindMap $blindContext
    Assert-True (@($replacementMap.candidates).Count -eq 3 -and
        [string]$replacementMap.candidates[0].runId -eq 'cell-a-attempt-01' -and
        [string]$replacementMap.candidates[1].runId -eq 'cell-b-attempt-01' -and
        [string]$replacementMap.candidates[2].candidate -eq 'Candidate-C' -and
        [string]$replacementMap.candidates[2].runId -eq 'cell-c-attempt-02') 'A corrected stale attempt must preserve unrelated labels and transfer only its own label to the later valid replacement in the same logical cell.'
}
finally {
    if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Recurse -Force }
}

$gitTemporary = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-surface-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    [IO.Directory]::CreateDirectory((Join-Path $gitTemporary 'workflow-packs/matspec')) | Out-Null
    [IO.Directory]::CreateDirectory((Join-Path $gitTemporary 'src')) | Out-Null
    [IO.File]::WriteAllText((Join-Path $gitTemporary 'workflow-packs/matspec/workflow.yaml'),'version: 1',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $gitTemporary 'src/state.js'),'export const state = 1;',[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $gitTemporary 'README.md'),'root',[Text.UTF8Encoding]::new($false))
    & git -C $gitTemporary init -q
    & git -C $gitTemporary config user.email selftest@example.invalid
    & git -C $gitTemporary config user.name selftest
    & git -C $gitTemporary add .
    & git -C $gitTemporary commit -q -m parent
    $parentCommit = ([string](& git -C $gitTemporary rev-parse HEAD)).Trim()
    [IO.File]::AppendAllText((Join-Path $gitTemporary 'workflow-packs/matspec/workflow.yaml'),"`nstages: []",[Text.UTF8Encoding]::new($false))
    & git -C $gitTemporary add .
    & git -C $gitTemporary commit -q -m allowed
    $allowedCommit = ([string](& git -C $gitTemporary rev-parse HEAD)).Trim()
    $allowedTree = ([string](& git -C $gitTemporary rev-parse 'HEAD^{tree}')).Trim()
    $h1Descriptor = New-TestDescriptor $fourStages @('matspec/specs/spec.md')
    $h1Descriptor.generationId = 'H1'
    $h1Descriptor.source.commit = $allowedCommit
    $h1Descriptor.source.tree = $allowedTree
    $h1Descriptor | Add-Member -NotePropertyName parent -NotePropertyValue ([pscustomobject]@{generationId='H0';commit=$parentCommit})
    $h1Descriptor | Add-Member -NotePropertyName evolutionSurface -NotePropertyValue ([pscustomobject]@{
        allowedPaths=@('workflow-packs/matspec/**');deniedPaths=@('src/cli.js','src/state.js')
    })
    $h1Contract = Compile-EvolutionWorkflowContract $h1Descriptor
    Assert-EvolutionSurface ([pscustomobject]@{contract=$h1Contract;matrixRoot=$gitTemporary})

    [IO.File]::AppendAllText((Join-Path $gitTemporary 'src/state.js'),"`nexport const changed = true;",[Text.UTF8Encoding]::new($false))
    & git -C $gitTemporary add .
    & git -C $gitTemporary commit -q -m denied
    $deniedCommit = ([string](& git -C $gitTemporary rev-parse HEAD)).Trim()
    $deniedDescriptor = $h1Descriptor | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $deniedDescriptor.source.commit = $deniedCommit
    $deniedDescriptor.source.tree = ([string](& git -C $gitTemporary rev-parse 'HEAD^{tree}')).Trim()
    $deniedDescriptor.evolutionSurface.allowedPaths = @('workflow-packs/matspec/**','src/*')
    Assert-Throws { Assert-EvolutionSurface ([pscustomobject]@{contract=(Compile-EvolutionWorkflowContract $deniedDescriptor);matrixRoot=$gitTemporary}) } 'denied paths' 'fixed CLI/state-machine paths must remain outside the evolution surface.'

    [IO.File]::AppendAllText((Join-Path $gitTemporary 'README.md'),"`noutside",[Text.UTF8Encoding]::new($false))
    & git -C $gitTemporary add .
    & git -C $gitTemporary commit -q -m outside
    $outsideDescriptor = $h1Descriptor | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $outsideDescriptor.parent.commit = $deniedCommit
    $outsideDescriptor.source.commit = ([string](& git -C $gitTemporary rev-parse HEAD)).Trim()
    $outsideDescriptor.source.tree = ([string](& git -C $gitTemporary rev-parse 'HEAD^{tree}')).Trim()
    Assert-Throws { Assert-EvolutionSurface ([pscustomobject]@{contract=(Compile-EvolutionWorkflowContract $outsideDescriptor);matrixRoot=$gitTemporary}) } 'outside the evolution surface' 'H1 changes outside allowed paths must fail closed.'
}
finally {
    if (Test-Path -LiteralPath $gitTemporary) { Remove-Item -LiteralPath $gitTemporary -Recurse -Force }
}

$operatorEvidence = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-operator-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    [IO.Directory]::CreateDirectory($operatorEvidence) | Out-Null
    $script:capturedOperatorPermissions = ''
    function New-EvolutionStagePrompt { 'stage prompt' }
    function Invoke-MatrixStageTurn {
        [pscustomobject]@{summary=[pscustomobject]@{threadId='thread-1';finalMessage='OPERATOR_QUESTION: confirm'}}
    }
    function Get-EvolutionExactArtifact {
        [pscustomobject]@{relativePath='matspec/changes/change/proposal.md';content='# Proposal'}
    }
    function Copy-EvolutionContextWithModel { param($Context) $Context }
    function Invoke-MatrixOperatorAnswer {
        param($Context,$Paths,[string]$CandidateTurn,[string]$Phase,[string]$Stage,$Artifact=$null,[string]$Permissions=':workspace')
        $script:capturedOperatorPermissions = $Permissions
        [pscustomobject]@{answer='OPERATOR_ANSWER: confirmed';decision='CONFIRM';raw='confirmed'}
    }
    $operatorContext = [pscustomobject]@{
        experiment=[pscustomobject]@{driverConfig=[pscustomobject]@{maxStageTurns=1;candidateTimeoutMinutes=120;operatorTimeoutMinutes=60;operatorModel='operator-model';operatorReasoningEffort='high'}}
    }
    $operatorPaths = [pscustomobject]@{evidence=$operatorEvidence}
    $stagePayload = [pscustomobject]@{key='proposal';allowedWritePath='matspec/changes/change/proposal.md'}
    $null = Invoke-EvolutionOperatorGatedStage $operatorContext $operatorPaths $stagePayload 'document' 'task' 'change'
    Assert-True ($script:capturedOperatorPermissions -eq ':read-only') 'evolution Operator must invoke Codex with read-only permissions.'
}
finally {
    if (Test-Path -LiteralPath $operatorEvidence) { Remove-Item -LiteralPath $operatorEvidence -Recurse -Force }
}

$homeBefore = $HOME
function Invoke-MatrixCli {
    [pscustomobject]@{payload=[pscustomobject]@{ok=$true;change='change';flowId='flow';stage=[pscustomobject]@{key='proposal'}}}
}
$null = Get-EvolutionCurrentStage ([pscustomobject]@{}) ([pscustomobject]@{worktree='.';homeRoot='.';evidence='.'}) 'change' 'flow' 'proposal' 0
Assert-True ($HOME -eq $homeBefore) 'Stage lookup must not assign PowerShell reserved HOME through a case-insensitive local variable.'

$summaryRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-summary-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $summaryContext = [pscustomobject]@{
        campaign=$summaryRoot
        plan=[pscustomobject]@{rows=@([pscustomobject]@{runId='cell'})}
        contract=[pscustomobject]@{generationId='H0';billableActors=@('candidate')}
        task=[pscustomobject]@{id='task'}
        experiment=[pscustomobject]@{driverConfig=[pscustomobject]@{judgeReplicates=2}}
    }
    Write-EvolutionJson (Join-Path $summaryRoot 'runs/cell-attempt-01/state.json') ([ordered]@{
        cellId='cell';attempt=1;validity='valid_behavior';behaviorOutcome='workflow_failed';workflowCompleted=$false
    })
    Write-EvolutionJson (Join-Path $summaryRoot 'state/classification-corrections/cell-attempt-01.json') ([ordered]@{
        schemaVersion=1;physicalRunId='cell-attempt-01';validity='infrastructure_invalid';reason='pre-candidate-controller-failure'
    })
    Write-EvolutionJson (Join-Path $summaryRoot 'audit/attempts/cell-attempt-01.json') ([ordered]@{
        validity='infrastructure_invalid';focusedTestsPassed=$false
    })
    Write-EvolutionJson (Join-Path $summaryRoot 'runs/cell-attempt-02/state.json') ([ordered]@{
        cellId='cell';attempt=2;validity='valid_behavior';behaviorOutcome='completed';workflowCompleted=$true
    })
    Write-EvolutionJson (Join-Path $summaryRoot 'audit/attempts/cell-attempt-02.json') ([ordered]@{
        validity='valid_behavior';focusedTestsPassed=$true
    })
    Write-EvolutionJson (Join-Path $summaryRoot 'state/blind-map.json') ([ordered]@{
        candidates=@([ordered]@{candidate='Candidate-A';runId='cell-attempt-02'})
    })
    Write-EvolutionJson (Join-Path $summaryRoot 'evaluation/results/judge-01/Candidate-A/judge.final.json') ([ordered]@{totalScore=91})
    Write-EvolutionJson (Join-Path $summaryRoot 'evaluation/results/judge-02/Candidate-A/judge.final.json') ([ordered]@{totalScore=93})
    Write-EvolutionJson (Join-Path $summaryRoot 'pricing.json') ([ordered]@{input=1;cachedInput=0.5;output=2})
    $candidateSession = Join-Path $summaryRoot 'runs/cell-attempt-02/raw-sessions/candidate/session.jsonl'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $candidateSession)) | Out-Null
    $usageEvent = [ordered]@{
        type='event_msg';payload=[ordered]@{
            type='token_count';info=[ordered]@{total_token_usage=[ordered]@{
                input_tokens=80;cached_input_tokens=20;output_tokens=20;reasoning_output_tokens=10;total_tokens=100
            }}
        }
    }
    [IO.File]::WriteAllText($candidateSession, (($usageEvent | ConvertTo-Json -Depth 10 -Compress) + "`n"), [Text.UTF8Encoding]::new($false))

    $summaryResult = & {
        function Get-EvolutionContext { $summaryContext }
        Invoke-MatrixEvolutionSummarize 'fixture-experiment.json' 'fixture-plan.json' $null $null 0 $false ''
    }
    $summary = Read-EvolutionJson ([string]$summaryResult.path)
    $correctedAttempt = @($summary.runs | Where-Object physicalRunId -eq 'cell-attempt-01')
    $selectedAttempt = @($summary.runs | Where-Object physicalRunId -eq 'cell-attempt-02')
    Assert-True ([string]$summary.status -eq 'complete' -and [int]$summary.validCells -eq 1 -and
        $correctedAttempt.Count -eq 1 -and -not [bool]$correctedAttempt[0].selected -and
        [string]$correctedAttempt[0].validity -eq 'infrastructure_invalid' -and $null -eq $correctedAttempt[0].candidateCost -and
        @($correctedAttempt[0].judgeScores).Count -eq 0) 'Summarize must retain but not select, bill, or Judge a corrected infrastructure-invalid attempt.'
    Assert-True ($selectedAttempt.Count -eq 1 -and [bool]$selectedAttempt[0].selected -and [int]$selectedAttempt[0].attempt -eq 2 -and
        [long]$selectedAttempt[0].candidateCost.totalTokens -eq 100 -and
        (@($selectedAttempt[0].judgeScores) -join ',') -eq '91,93') 'Summarize must select only the valid replacement attempt with its Candidate cost and Judge results.'
}
finally {
    if (Test-Path -LiteralPath $summaryRoot) { Remove-Item -LiteralPath $summaryRoot -Recurse -Force }
}

[pscustomobject]@{status='passed';tests=40;modelCalls=0}
