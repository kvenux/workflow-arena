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

function New-TestV2Descriptor($Stages,[string[]]$Finalization=@('matspec/specs/spec.md','matspec/specs/design.md')) {
    [pscustomobject][ordered]@{
        schemaVersion=2;generationId='H1';adapterProtocol='matrixspec-start-go-accept-back-done-v2'
        source=[pscustomobject][ordered]@{checkout='tools/matrixspec';commit=('c' * 40);tree=('d' * 40)}
        parent=[pscustomobject][ordered]@{generationId='H0';commit=('a' * 40);tree=('b' * 40)}
        evolutionSurface=[pscustomobject][ordered]@{allowedPaths=@('src/state.js')}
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

$v2Stages = @(
    [pscustomobject]@{key='proposal';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='delta-spec';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='delta-design';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='tasks';handler='document';requiredForDone=$true},
    [pscustomobject]@{
        key='validation';handler='validation';requiredForDone=$true
        checker=[pscustomobject]@{evidenceInputs=@(
            [pscustomobject]@{kind='stage-artifact';stageKey='delta-spec'},
            [pscustomobject]@{kind='full-document';path='matspec/specs/spec.md'}
        )}
    },
    [pscustomobject]@{key='implementation';handler='implementation';requiredForDone=$true},
    [pscustomobject]@{
        key='review';handler='review';requiredForDone=$true
        checker=[pscustomobject]@{evidenceInputs=@(
            [pscustomobject]@{kind='stage-artifact';stageKey='validation'},
            [pscustomobject]@{kind='product-projection'},
            [pscustomobject]@{kind='evidence-receipt';path='matspec/changes/{change}/focused-verification.json'}
        )}
    }
)
$v2Contract = Compile-EvolutionWorkflowContract (New-TestV2Descriptor $v2Stages)
Assert-True ([int]$v2Contract.schemaVersion -eq 2 -and [string]$v2Contract.adapterProtocol -eq 'matrixspec-start-go-accept-back-done-v2' -and
    @($v2Contract.workflow.stages[4].checker.evidenceInputs).Count -eq 2) 'v2 must compile the exact back-capable protocol and frozen checker evidence projection.'
$checkerPromptContext = [pscustomobject]@{contract=$v2Contract}
$validationCheckerPrompt = New-EvolutionV2CheckerPrompt $checkerPromptContext ([pscustomobject]@{key='validation';allowedWritePath='matspec/changes/test/validation.md'}) 'validation' 'feature' $changeId
$reviewCheckerPrompt = New-EvolutionV2CheckerPrompt $checkerPromptContext ([pscustomobject]@{key='review';allowedWritePath='matspec/changes/test/review.md'}) 'review' 'feature' $changeId
$verdictCorrectionPrompt = New-EvolutionV2VerdictCorrectionPrompt $checkerPromptContext ([pscustomobject]@{key='review';allowedWritePath='matspec/changes/test/review.md'}) $v2Contract.workflow.stages[6] ([pscustomobject]@{ok=$false;code='STAGE_VERDICT_REPAIR_TARGET_INVALID';repairTarget='implement'}) $changeId
Assert-True ((Test-EvolutionV2CorrectableVerdict $v2Contract.workflow.stages[4] 'STAGE_VERDICT_INVALID') -and
    (Test-EvolutionV2CorrectableVerdict $v2Contract.workflow.stages[6] 'STAGE_VERDICT_REPAIR_TARGET_INVALID') -and
    -not (Test-EvolutionV2CorrectableVerdict $v2Contract.workflow.stages[6] 'STAGE_VERDICT_BLOCKED') -and
    -not (Test-EvolutionV2CorrectableVerdict $v2Contract.workflow.stages[0] 'STAGE_VERDICT_INVALID')) 'Only validation/review schema-invalid verdicts may enter the metadata correction loop.'
Assert-True ($verdictCorrectionPrompt -match 'STAGE_VERDICT_REPAIR_TARGET_INVALID' -and $verdictCorrectionPrompt -match 'matspec/changes/test/review.md' -and
    $verdictCorrectionPrompt -match "'implementation'" -and $verdictCorrectionPrompt -match 'Preserve the substantive findings' -and
    $verdictCorrectionPrompt -match 'MATSPEC_STAGE_READY') 'Verdict correction must return the exact error and frozen stage keys to the original checker without guessing semantics.'
Assert-True ($verdictCorrectionPrompt.Contains("current 'review' verdict metadata") -and
    $verdictCorrectionPrompt.Contains("front matter in 'matspec/changes/test/review.md'") -and
    -not $verdictCorrectionPrompt.Contains('$stageKey') -and -not $verdictCorrectionPrompt.Contains('$(')) 'Verdict correction must render the exact stage and write path instead of PowerShell source text.'
$validationVerdictExample = @"
---
matspec:
  stage: validation
  verdict: allow
  blockers: []
  reviseStages: []
  repairTarget: null
---
"@
$reviewVerdictExample = @"
---
matspec:
  stage: review
  verdict: approved
  blockers: []
  reviseStages: []
  repairTarget: null
---
"@
$formalRequirementMarker = 'Formal controller requirement:'
$validationFormalRequirement = $validationCheckerPrompt.Substring($validationCheckerPrompt.IndexOf($formalRequirementMarker))
$reviewFormalRequirement = $reviewCheckerPrompt.Substring($reviewCheckerPrompt.IndexOf($formalRequirementMarker))
Assert-True ($validationFormalRequirement.Contains($validationVerdictExample) -and $validationFormalRequirement -match 'allow.*revise' -and
    $validationFormalRequirement -notmatch '(?m)^matspec\.(stage|verdict):' -and
    $validationFormalRequirement -notmatch '\$allowed' -and
    $validationFormalRequirement -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') 'validation checker prompt must render the runtime-compatible nested YAML schema and exact verdict enum.'
Assert-True ($reviewFormalRequirement.Contains($reviewVerdictExample) -and $reviewFormalRequirement -match 'approved.*changes-required' -and
    $reviewFormalRequirement -notmatch '(?m)^matspec\.(stage|verdict):' -and
    $reviewFormalRequirement -notmatch '\$allowed' -and
    $reviewFormalRequirement -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') 'review checker prompt must render the runtime-compatible nested YAML schema and exact verdict enum.'
$emptyV2Projection = Get-EvolutionStageEventProjection $v2Contract $null $changeId $flowId
Assert-True ($emptyV2Projection.ok -and [int]$emptyV2Projection.nextStageIndex -eq 0 -and
    [string]$emptyV2Projection.nextStageKey -eq 'proposal' -and [int]$emptyV2Projection.revisionEpoch -eq 0 -and
    @($emptyV2Projection.activeConfirmations).Count -eq 0) 'v2 must project a missing stage event log as an empty event set.'
$firstEventRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-v2-first-event-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $firstEventPaths = [pscustomobject]@{evidence=$firstEventRoot}
    $firstEventContext = [pscustomobject]@{contract=$v2Contract}
    $firstEvent = [pscustomobject][ordered]@{
        schemaVersion=2;event='stage-accepted';revisionEpoch=0;stageIndex=0;stageKey='proposal'
        evidenceSha256=('e' * 64);changeId=$changeId;flowId=$flowId;contractSha256=[string]$v2Contract.canonicalSha256
    }
    $firstEventProjection = Add-EvolutionV2ProjectedEvent $firstEventContext $firstEventPaths $firstEvent $changeId $flowId
    $persistedFirstEvents = @(Read-EvolutionStageEvents (Join-Path $firstEventRoot 'stage-events.jsonl'))
    Assert-True ($persistedFirstEvents.Count -eq 1 -and $firstEventProjection.ok -and
        [string]$firstEventProjection.nextStageKey -eq 'delta-spec' -and
        @($firstEventProjection.activeConfirmations).Count -eq 1) 'v2 must append and project the first legal stage event when no event log exists.'
}
finally {
    if (Test-Path -LiteralPath $firstEventRoot) { Remove-Item -LiteralPath $firstEventRoot -Recurse -Force }
}
$invalidFirstEventRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-v2-invalid-first-event-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    [IO.Directory]::CreateDirectory($invalidFirstEventRoot) | Out-Null
    $invalidFirstEventPath = Join-Path $invalidFirstEventRoot 'stage-events.jsonl'
    $invalidFirstEventPaths = [pscustomobject]@{evidence=$invalidFirstEventRoot}
    [IO.File]::WriteAllText($invalidFirstEventPath, "null`n", [Text.UTF8Encoding]::new($false))
    Assert-Throws {
        Add-EvolutionV2ProjectedEvent $firstEventContext $invalidFirstEventPaths $firstEvent $changeId $flowId
    } 'null record' 'v2 must not reinterpret a persisted null event record as a missing event log.'
    Assert-True ([IO.File]::ReadAllText($invalidFirstEventPath) -eq "null`n") 'a rejected null event log must remain unchanged.'
    [IO.File]::WriteAllText($invalidFirstEventPath, '', [Text.UTF8Encoding]::new($false))
    Assert-Throws {
        Add-EvolutionV2ProjectedEvent $firstEventContext $invalidFirstEventPaths $firstEvent $changeId $flowId
    } 'event log is empty' 'v2 must not reinterpret an existing empty event log as a missing event log.'
    Assert-True ((Get-Item -LiteralPath $invalidFirstEventPath).Length -eq 0) 'a rejected empty event log must remain unchanged.'
}
finally {
    if (Test-Path -LiteralPath $invalidFirstEventRoot) { Remove-Item -LiteralPath $invalidFirstEventRoot -Recurse -Force }
}
$missingCheckerInputs = $v2Stages | ConvertTo-Json -Depth 20 | ConvertFrom-Json
$missingCheckerInputs[4].checker.evidenceInputs = @()
Assert-Throws { Compile-EvolutionWorkflowContract (New-TestV2Descriptor $missingCheckerInputs) } 'must declare non-empty checker.evidenceInputs' 'v2 checker stages must not infer evidence scope from actor prose.'

$missingRecord = New-EvolutionCanonicalSourceRecord -Path 'matspec/specs/spec.md' -State missing -Kind full-document -Sha256 $null
$emptyRecord = New-EvolutionCanonicalSourceRecord -Path 'matspec/specs/spec.md' -State present -Kind full-document -Sha256 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'
Assert-True ($null -eq $missingRecord.sha256 -and [string]$missingRecord.state -eq 'missing') 'missing evidence must remain an explicit canonical record with a null digest.'
Assert-True ((Get-EvolutionCanonicalEvidenceSet @($missingRecord)).sha256 -ne (Get-EvolutionCanonicalEvidenceSet @($emptyRecord)).sha256) 'missing and present-empty evidence must have different set digests.'

$v2EvidenceSha = 'e' * 64
$v2Accepted = for ($index=0;$index -le 5;$index++) {
    [pscustomobject][ordered]@{
        schemaVersion=2;event='stage-accepted';revisionEpoch=0;stageIndex=$index;stageKey=[string]$v2Stages[$index].key
        evidenceSha256=$v2EvidenceSha;changeId=$changeId;flowId=$flowId;contractSha256=[string]$v2Contract.canonicalSha256
    }
}
$v2BeforeBack = Get-EvolutionStageEventProjection $v2Contract $v2Accepted $changeId $flowId
Assert-True ($v2BeforeBack.ok -and [string]$v2BeforeBack.nextStageKey -eq 'review' -and -not $v2BeforeBack.complete) 'v2 fold must project the checker stage from current active confirmations.'
$notEarlierBack = [pscustomobject][ordered]@{
    schemaVersion=2;event='backtrack-consumed';receiptIdentity=('1' * 64);revisionEpoch=1
    fromStageKey='review';targetStageKey='review';invalidatedStageKeys=@('review')
    changeId=$changeId;flowId=$flowId;contractSha256=[string]$v2Contract.canonicalSha256
}
Assert-True (-not (Get-EvolutionStageEventProjection $v2Contract @($v2Accepted + $notEarlierBack) $changeId $flowId).ok) 'v2 fold must reject a back receipt whose target is not earlier than the blocked checker.'
$backEvent = [pscustomobject][ordered]@{
    schemaVersion=2;event='backtrack-consumed';receiptIdentity=('2' * 64);revisionEpoch=1
    fromStageKey='review';targetStageKey='implementation';invalidatedStageKeys=@('implementation','review')
    changeId=$changeId;flowId=$flowId;contractSha256=[string]$v2Contract.canonicalSha256
}
$v2Reaccepted = @(
    [pscustomobject][ordered]@{
        schemaVersion=2;event='stage-accepted';revisionEpoch=1;stageIndex=5;stageKey='implementation'
        evidenceSha256=('f' * 64);changeId=$changeId;flowId=$flowId;contractSha256=[string]$v2Contract.canonicalSha256
    },
    [pscustomobject][ordered]@{
        schemaVersion=2;event='stage-accepted';revisionEpoch=1;stageIndex=6;stageKey='review'
        evidenceSha256=('0' * 64);changeId=$changeId;flowId=$flowId;contractSha256=[string]$v2Contract.canonicalSha256
    }
)
$v2Events = @($v2Accepted + $backEvent + $v2Reaccepted)
$v2Projection = Get-EvolutionStageEventProjection $v2Contract $v2Events $changeId $flowId
Assert-True ($v2Projection.ok -and $v2Projection.complete -and [int]$v2Projection.revisionEpoch -eq 1 -and
    @($v2Projection.supersededConfirmations).Count -eq 1) 'v2 fold must supersede invalidated confirmation and accept the repaired epoch.'
$idempotentProjection = Get-EvolutionStageEventProjection $v2Contract @($v2Events + $backEvent) $changeId $flowId
Assert-True ($idempotentProjection.ok -and $idempotentProjection.complete -and @($idempotentProjection.consumedBacktracks).Count -eq 1) 'an identical persisted back receipt must be idempotent on resume.'
$conflictingBack = $backEvent | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$conflictingBack.targetStageKey = 'tasks'
$conflictingBack.invalidatedStageKeys = @('tasks','validation','implementation','review')
Assert-True (-not (Get-EvolutionStageEventProjection $v2Contract @($v2Events + $conflictingBack) $changeId $flowId).ok) 'a reused back receipt identity with conflicting semantics must fail closed.'
$missingEvidenceEvent = $v2Accepted[0] | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$missingEvidenceEvent.PSObject.Properties.Remove('evidenceSha256')
Assert-True (-not (Get-EvolutionStageEventProjection $v2Contract @($missingEvidenceEvent) $changeId $flowId).ok) 'v2 stage acceptance must include a canonical evidence digest.'

$runtimeV2 = [pscustomobject]@{
    stages=@($v2Stages | ForEach-Object { [pscustomobject]@{key=$_.key;required_for_done=$_.requiredForDone} })
    finalization=[pscustomobject]@{require_updated=@('matspec/specs/spec.md','matspec/specs/design.md')}
}
$v2StageState = [ordered]@{}
foreach ($stage in $v2Stages) { $v2StageState[[string]$stage.key] = [pscustomobject]@{confirmed=$true} }
$v2Archived = [pscustomobject]@{change=$changeId;flowId=$flowId;workflow=$runtimeV2;stages=[pscustomobject]$v2StageState}
$v2ActiveProjection = @($v2Projection.activeConfirmations | ForEach-Object {
    [pscustomobject][ordered]@{
        stageIndex=[int]$_.stageIndex;stageKey=[string]$_.stageKey;revisionEpoch=[int]$_.revisionEpoch
        evidenceSha256=$_.evidenceSha256;confirmationSha256=[string]$_.confirmationSha256
    }
})
$v2Receipt = $receipt | ConvertTo-Json -Depth 10 | ConvertFrom-Json
$v2Completion = New-EvolutionCompletionRecord -Contract $v2Contract -Events $v2Events -RunId 'run-v2' -ChangeId $changeId -FlowId $flowId -ArchivePath "matspec/changes/archives/2026-08-09-$changeId" -ArchivedState $v2Archived -DoneReceipt $v2Receipt
Assert-True ($v2Completion.workflowCompleted -and [int]$v2Completion.revisionEpoch -eq 1 -and @($v2Completion.activeConfirmations).Count -eq 7) 'v2 completion must use only the final active confirmations after recovery.'

$h02Stages = @(
    [pscustomobject]@{key='proposal';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='delta-spec';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='delta-design';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='tasks';handler='document';requiredForDone=$true},
    [pscustomobject]@{key='implementation';handler='implementation';requiredForDone=$true},
    [pscustomobject]@{
        key='review';handler='review';requiredForDone=$true
        checker=[pscustomobject]@{evidenceInputs=@(
            [pscustomobject]@{kind='stage-artifact';stageKey='proposal'},
            [pscustomobject]@{kind='stage-artifact';stageKey='delta-spec'},
            [pscustomobject]@{kind='stage-artifact';stageKey='delta-design'},
            [pscustomobject]@{kind='stage-artifact';stageKey='tasks'},
            [pscustomobject]@{kind='full-document';path='matspec/specs/spec.md'},
            [pscustomobject]@{kind='full-document';path='matspec/specs/design.md'},
            [pscustomobject]@{kind='product-projection'},
            [pscustomobject]@{kind='evidence-receipt';path='matspec/changes/{change}/focused-verification.json'}
        )}
    }
)
$h02Descriptor = New-TestV2Descriptor $h02Stages
$h02Descriptor.generationId = 'H02'
$h02Descriptor.parent.generationId = 'H1'
$h02Contract = Compile-EvolutionWorkflowContract $h02Descriptor
$h02Runtime = [pscustomobject]@{
    stages=@($h02Stages | ForEach-Object { [pscustomobject]@{key=$_.key;required_for_done=$_.requiredForDone} })
    finalization=[pscustomobject]@{require_updated=@('matspec/specs/spec.md','matspec/specs/design.md')}
}
$h02ReviewInputs = @($h02Contract.workflow.stages[5].checker.evidenceInputs)
Assert-True (@($h02Contract.workflow.stages).Count -eq 6 -and
    (@($h02Contract.workflow.stages | ForEach-Object key) -join ',') -eq 'proposal,delta-spec,delta-design,tasks,implementation,review' -and
    -not ($h02ReviewInputs | ConvertTo-Json -Depth 10 -Compress).Contains('validation') -and
    (Assert-EvolutionRuntimeWorkflow $h02Runtime $h02Contract) -eq [string]$h02Contract.workflowSha256) 'H02 must compile and verify the exact six-stage runtime and Review evidence projection.'
$h04Stages = @($h02Stages | ForEach-Object { $_ | ConvertTo-Json -Depth 20 | ConvertFrom-Json })
$h04Stages[5].checker | Add-Member -NotePropertyName positiveGate -NotePropertyValue 'current-passed-focused-verification'
$h04Descriptor = New-TestV2Descriptor $h04Stages
$h04Descriptor.generationId = 'H04'
$h04Descriptor.parent.generationId = 'H03'
$h04Contract = Compile-EvolutionWorkflowContract $h04Descriptor
Assert-True ([string]$h04Contract.workflow.stages[5].checker.positiveGate -eq 'current-passed-focused-verification' -and
    $null -eq (Get-EvolutionProperty $h02Contract.workflow.stages[5].checker 'positiveGate')) 'H04 must opt into the Review gate without changing H02/H03 checker shape.'
$invalidGateStages = @($h04Stages | ForEach-Object { $_ | ConvertTo-Json -Depth 20 | ConvertFrom-Json })
$invalidGateStages[5].checker.positiveGate = 'generic-cas-gate'
Assert-Throws { Compile-EvolutionWorkflowContract (New-TestV2Descriptor $invalidGateStages) } 'Unknown evolution checker positiveGate' 'the descriptor must not silently broaden the controller gate contract.'
$readinessContext = [pscustomobject]@{contract=$h02Contract}
$doneTasks = [pscustomobject]@{taskPlanPresent=$true;taskCount=2;pending=0;inProgress=0;done=2;blocked=0;terminal=$true}
$pendingTasks = [pscustomobject]@{taskPlanPresent=$true;taskCount=2;pending=1;inProgress=0;done=1;blocked=0;terminal=$false}
$blockedTasks = [pscustomobject]@{taskPlanPresent=$true;taskCount=2;pending=0;inProgress=0;done=1;blocked=1;terminal=$true}
$readyDecision = Get-EvolutionImplementationReadinessDecision $readinessContext $doneTasks @"
IMPLEMENTATION_READINESS:
- public contract -> src/feature.ps1 -> focused test passed
MATSPEC_READINESS_READY
MATSPEC_STAGE_READY
"@
$sentinelOnlyDecision = Get-EvolutionImplementationReadinessDecision $readinessContext $doneTasks 'MATSPEC_STAGE_READY'
$pendingDecision = Get-EvolutionImplementationReadinessDecision $readinessContext $pendingTasks @"
IMPLEMENTATION_READINESS:
- public contract -> incomplete implementation -> no evidence
MATSPEC_READINESS_READY
MATSPEC_STAGE_READY
"@
$blockedDecision = Get-EvolutionImplementationReadinessDecision $readinessContext $blockedTasks @"
IMPLEMENTATION_READINESS:
- public contract -> src/feature.ps1 -> focused test passed
MATSPEC_READINESS_READY
MATSPEC_STAGE_READY
"@
$backDecision = Get-EvolutionImplementationReadinessDecision $readinessContext $pendingTasks @"
IMPLEMENTATION_READINESS:
- delta-spec conflicts with the confirmed public default
MATSPEC_READINESS_BACK: delta-spec
"@
Assert-True ([string]$readyDecision.action -eq 'ready') 'closed readiness with all tasks done must allow the existing implementation confirmation path.'
Assert-True ([string]$sentinelOnlyDecision.action -eq 'behavior-failure' -and
    [string]$pendingDecision.action -eq 'behavior-failure' -and
    [string]$blockedDecision.action -eq 'behavior-failure') 'a generic sentinel, unfinished implementation, or blocked task must not confirm implementation or enter Review.'
Assert-True ([string]$backDecision.action -eq 'back' -and [string]$backDecision.repairTarget -eq 'delta-spec') 'a documented contract gap must reuse the earlier-stage back route instead of a same-stage retry.'
$h02Accepted = for ($index=0;$index -le 4;$index++) {
    [pscustomobject][ordered]@{
        schemaVersion=2;event='stage-accepted';revisionEpoch=0;stageIndex=$index;stageKey=[string]$h02Stages[$index].key
        evidenceSha256=('6' * 64);changeId=$changeId;flowId=$flowId;contractSha256=[string]$h02Contract.canonicalSha256
    }
}
$h02BeforeBack = Get-EvolutionStageEventProjection $h02Contract $h02Accepted $changeId $flowId
$h02Back = [pscustomobject][ordered]@{
    schemaVersion=2;event='backtrack-consumed';receiptIdentity=('7' * 64);revisionEpoch=1
    fromStageKey='review';targetStageKey='implementation';invalidatedStageKeys=@('implementation','review')
    changeId=$changeId;flowId=$flowId;contractSha256=[string]$h02Contract.canonicalSha256
}
$h02Reaccepted = @(
    [pscustomobject][ordered]@{
        schemaVersion=2;event='stage-accepted';revisionEpoch=1;stageIndex=4;stageKey='implementation'
        evidenceSha256=('8' * 64);changeId=$changeId;flowId=$flowId;contractSha256=[string]$h02Contract.canonicalSha256
    },
    [pscustomobject][ordered]@{
        schemaVersion=2;event='stage-accepted';revisionEpoch=1;stageIndex=5;stageKey='review'
        evidenceSha256=('9' * 64);changeId=$changeId;flowId=$flowId;contractSha256=[string]$h02Contract.canonicalSha256
    }
)
$h02Events = @($h02Accepted + $h02Back + $h02Reaccepted)
$h02Projection = Get-EvolutionStageEventProjection $h02Contract $h02Events $changeId $flowId
$h02ResumeProjection = Get-EvolutionStageEventProjection $h02Contract @($h02Events + $h02Back) $changeId $flowId
Assert-True ([string]$h02BeforeBack.nextStageKey -eq 'review' -and $h02Projection.ok -and $h02Projection.complete -and
    [int]$h02Projection.revisionEpoch -eq 1 -and @($h02Projection.activeConfirmations).Count -eq 6 -and
    @($h02Projection.supersededConfirmations).Count -eq 1 -and $h02ResumeProjection.ok -and
    @($h02ResumeProjection.consumedBacktracks).Count -eq 1) 'H02 event fold must consume the implementation/review suffix once and resume idempotently.'
$h02StageState = [ordered]@{}
foreach ($stage in $h02Stages) { $h02StageState[[string]$stage.key] = [pscustomobject]@{confirmed=$true} }
$h02Archived = [pscustomobject]@{change=$changeId;flowId=$flowId;workflow=$h02Runtime;stages=[pscustomobject]$h02StageState}
$h02Completion = New-EvolutionCompletionRecord -Contract $h02Contract -Events $h02Events -RunId 'run-h02' -ChangeId $changeId -FlowId $flowId -ArchivePath "matspec/changes/archives/2026-08-10-$changeId" -ArchivedState $h02Archived -DoneReceipt $v2Receipt
Assert-True ($h02Completion.workflowCompleted -and [int]$h02Completion.revisionEpoch -eq 1 -and
    @($h02Completion.activeConfirmations).Count -eq 6) 'H02 completion must bind the six final active confirmations after recovery.'
$gateReceiptSha256 = 'a' * 64
$h04Events = for ($index=0;$index -lt $h04Stages.Count;$index++) {
    $event = [ordered]@{
        schemaVersion=2;event='stage-accepted';revisionEpoch=0;stageIndex=$index;stageKey=[string]$h04Stages[$index].key
        evidenceSha256=$(if($index -eq 4){'b' * 64}else{'c' * 64});changeId=$changeId;flowId=$flowId;contractSha256=[string]$h04Contract.canonicalSha256
    }
    if ($index -in @(4,5)) { $event.focusedVerificationReceiptSha256 = $gateReceiptSha256 }
    [pscustomobject]$event
}
$h04Projection = Get-EvolutionStageEventProjection $h04Contract $h04Events $changeId $flowId
Assert-True ($h04Projection.complete -and (Test-EvolutionPositiveGateProof $h04Contract $h04Projection).ok -and
    (Test-EvolutionStageEvents $h04Contract $h04Events $changeId $flowId).ok) 'H04 completion evidence must bind implementation and Review to the same focused receipt.'
$h04Runtime = [pscustomobject]@{
    stages=@($h04Stages | ForEach-Object { [pscustomobject]@{key=$_.key;required_for_done=$_.requiredForDone} })
    finalization=[pscustomobject]@{require_updated=@('matspec/specs/spec.md','matspec/specs/design.md')}
}
$h04StageState = [ordered]@{}
foreach ($stage in $h04Stages) { $h04StageState[[string]$stage.key] = [pscustomobject]@{confirmed=$true} }
$h04Archived = [pscustomobject]@{change=$changeId;flowId=$flowId;workflow=$h04Runtime;stages=[pscustomobject]$h04StageState}
$h04Completion = New-EvolutionCompletionRecord -Contract $h04Contract -Events $h04Events -RunId 'run-h04' -ChangeId $changeId -FlowId $flowId -ArchivePath "matspec/changes/archives/2026-08-12-$changeId" -ArchivedState $h04Archived -DoneReceipt $v2Receipt
Assert-True (@($h04Completion.activeConfirmations | Where-Object { [string](Get-EvolutionProperty $_ 'focusedVerificationReceiptSha256' '') -eq $gateReceiptSha256 }).Count -eq 2) 'H04 completion must preserve the focused receipt proof in both active confirmations.'
$mismatchedGateEvents = @($h04Events | ForEach-Object { $_ | ConvertTo-Json -Depth 20 | ConvertFrom-Json })
$mismatchedGateEvents[5].focusedVerificationReceiptSha256 = 'd' * 64
Assert-True (-not (Test-EvolutionStageEvents $h04Contract $mismatchedGateEvents $changeId $flowId).ok) 'H04 must reject a completed event stream whose Review consumed a different focused receipt.'
$postAcceptRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-v2-post-accept-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $postAcceptWorktree = Join-Path $postAcceptRoot 'worktree'
    $postAcceptEvidence = Join-Path $postAcceptRoot 'evidence'
    [IO.Directory]::CreateDirectory($postAcceptEvidence) | Out-Null
    $runtimeStages = @($v2Stages | ForEach-Object {
        [pscustomobject]@{key=$_.key;required_for_done=$_.requiredForDone;file=$(if([string]$_.handler -eq 'implementation'){''}else{"$($_.key).md"})}
    })
    $runtimeStateStages = [ordered]@{}
    foreach ($stage in $v2Stages) {
        $runtimeStateStages[[string]$stage.key] = [pscustomobject]@{confirmed=$true}
        if ([string]$stage.handler -ne 'implementation') {
            $artifactPath = Join-Path $postAcceptWorktree "matspec/changes/$changeId/$($stage.key).md"
            [IO.Directory]::CreateDirectory((Split-Path -Parent $artifactPath)) | Out-Null
            [IO.File]::WriteAllText($artifactPath,"current $($stage.key) content`n",[Text.UTF8Encoding]::new($false))
        }
    }
    $productPath = Join-Path $postAcceptWorktree 'src/product.js'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $productPath)) | Out-Null
    [IO.File]::WriteAllText($productPath,"current product content`n",[Text.UTF8Encoding]::new($false))
    $activeStatePath = Join-Path $postAcceptWorktree "matspec/changes/$changeId/.matspec-state.json"
    Write-EvolutionJson $activeStatePath ([ordered]@{
        change=$changeId;flowId=$flowId;currentStage='completed';history=@()
        workflow=[ordered]@{stages=$runtimeStages;finalization=[ordered]@{require_updated=@($v2Contract.workflow.finalizationFiles)}}
        stages=[pscustomobject]$runtimeStateStages
    })
    $postAcceptEvents = for ($index=0;$index -lt $v2Stages.Count;$index++) {
        [pscustomobject][ordered]@{
            schemaVersion=2;event='stage-accepted';revisionEpoch=0;stageIndex=$index;stageKey=[string]$v2Stages[$index].key
            evidenceSha256=('9' * 64);changeId=$changeId;flowId=$flowId;contractSha256=[string]$v2Contract.canonicalSha256
        }
    }
    $postAcceptEventPath = Join-Path $postAcceptEvidence 'stage-events.jsonl'
    foreach ($event in $postAcceptEvents) { Add-EvolutionStageEvent $postAcceptEventPath $event }
    $eventLogBefore = (Get-FileHash -LiteralPath $postAcceptEventPath -Algorithm SHA256).Hash
    $postAcceptContext = [pscustomobject]@{
        contract=$v2Contract
        task=[pscustomobject]@{validation=[pscustomobject]@{productDiffPaths=@('src/product.js')}}
    }
    $postAcceptPaths = [pscustomobject]@{worktree=$postAcceptWorktree;evidence=$postAcceptEvidence}
    $postAcceptSnapshot = Sync-EvolutionV2BacktrackReceipts $postAcceptContext $postAcceptPaths $changeId $flowId
    Assert-True ([string]$postAcceptSnapshot.currentStage -eq 'completed' -and
        (Get-FileHash -LiteralPath $postAcceptEventPath -Algorithm SHA256).Hash -eq $eventLogBefore) 'v2 structural resume reconciliation must not reinterpret accepted artifact content as a later immutability invariant.'

    $runtimeStateStages.implementation.confirmed = $false
    $runtimeStateStages.review.confirmed = $false
    $runtimeBacktrack = [ordered]@{
        action='backtrack';change=$changeId;flowId=$flowId;backtrackOrdinal=1
        from='review';to='implementation';reason='arena:selftest'
        invalidated=@('implementation','review');timestamp='2026-08-10T10:31:42.140Z'
    }
    $runtimeBacktrack.backtrackRecordDigest = Get-EvolutionObjectSha256 ([pscustomobject]$runtimeBacktrack)
    Remove-Item -LiteralPath $postAcceptEventPath
    foreach ($event in @($postAcceptEvents | Select-Object -First 6)) { Add-EvolutionStageEvent $postAcceptEventPath $event }
    Write-EvolutionJson $activeStatePath ([ordered]@{
        change=$changeId;flowId=$flowId;currentStage='implementation';history=@([pscustomobject]$runtimeBacktrack)
        workflow=[ordered]@{stages=$runtimeStages;finalization=[ordered]@{require_updated=@($v2Contract.workflow.finalizationFiles)}}
        stages=[pscustomobject]$runtimeStateStages
    })
    $timestampParsed = (Read-EvolutionJson $activeStatePath).history[0].timestamp
    Assert-True ($timestampParsed -is [string] -and [string]$timestampParsed -eq '2026-08-10T10:31:42.140Z') 'Evolution JSON reads must preserve the exact ISO timestamp string used by runtime receipt digests.'
    $backtrackSnapshot = Sync-EvolutionV2BacktrackReceipts $postAcceptContext $postAcceptPaths $changeId $flowId
    $backtrackEvents = @(Read-EvolutionStageEvents $postAcceptEventPath | Where-Object event -eq 'backtrack-consumed')
    Assert-True ([string]$backtrackSnapshot.currentStage -eq 'implementation' -and $backtrackEvents.Count -eq 1 -and
        [string]$backtrackEvents[0].receiptIdentity -eq [string]$runtimeBacktrack.backtrackRecordDigest) 'v2 backtrack reconciliation must preserve timestamp strings while verifying the runtime receipt digest.'
}
finally {
    if (Test-Path -LiteralPath $postAcceptRoot) { Remove-Item -LiteralPath $postAcceptRoot -Recurse -Force }
}

$completed = Get-EvolutionOutcomeClassification 'completed' $true
$failed = Get-EvolutionOutcomeClassification 'workflow_failed'
$timedOut = Get-EvolutionOutcomeClassification 'workflow_timed_out'
$invalid = Get-EvolutionOutcomeClassification 'infrastructure_invalid'
Assert-True ($completed.occupiesCell -and $failed.occupiesCell -and $timedOut.occupiesCell) 'all behavior outcomes must occupy a cell.'
Assert-True (-not $invalid.occupiesCell -and $null -eq $invalid.behaviorOutcome) 'infrastructure invalid must not occupy a cell or become behavior.'
Assert-True (-not (Test-MatrixFocusedTestsPassed $null)) 'A missing focused-test result must be false instead of entering the strict-mode null pipeline.'
Assert-True (Test-MatrixFocusedTestsPassed ([pscustomobject]@{exitCode=0;timedOut=$false})) 'A single passing focused-test result must remain accepted.'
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

$blockedVerdict = [pscustomobject]@{
    change='change';flowId='flow';stage='validation';repairTarget='tasks'
    blockers=@([pscustomobject]@{id='B-1'})
}
$decisionRuntimeStages = @($v2Stages | ForEach-Object {
    [pscustomobject]@{key=[string]$_.key;file=$(if([string]$_.handler -eq 'implementation'){''}else{"$($_.key).md"})}
})
$decisionContext = [pscustomobject]@{
    contract=$v2Contract
    task=[pscustomobject]@{validation=[pscustomobject]@{productDiffPaths=@('src/product.js')}}
}
$decisionSnapshot = [pscustomobject]@{currentStage='validation';active=[pscustomobject]@{workflow=[pscustomobject]@{stages=$decisionRuntimeStages}}}
$recoveryA = Get-EvolutionV2NormalizedBlockedVerdict $decisionContext $blockedVerdict $decisionSnapshot 'change' 'flow'
$recoveryB = Get-EvolutionV2NormalizedBlockedVerdict $decisionContext $blockedVerdict $decisionSnapshot 'change' 'flow'
Assert-True ([string]$recoveryA.blockerFingerprint -eq [string]$recoveryB.blockerFingerprint -and
    @($recoveryA.PSObject.Properties.Name | Where-Object { $_ -in @('sourceDigest','repairScopeDigest','controllerStateDigest','decisionInputDigest') }).Count -eq 0) 'v2 recovery identity must not depend on artifact or controller content digests.'
Assert-Throws { Get-EvolutionV2NormalizedBlockedVerdict $decisionContext ([pscustomobject]@{change='change';flowId='flow';stage='validation';repairTarget='review';blockers=@([pscustomobject]@{id='B-1'})}) $decisionSnapshot 'change' 'flow' } 'repairTarget is not an earlier stage' 'v2 recovery must still enforce structural backtrack ordering.'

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

$verificationRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-v2-verification-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $verificationWorktree = Join-Path $verificationRoot 'worktree'
    $verificationEvidence = Join-Path $verificationRoot 'evidence'
    [IO.Directory]::CreateDirectory($verificationWorktree) | Out-Null
    [IO.Directory]::CreateDirectory($verificationEvidence) | Out-Null
    function Invoke-MatrixFocusedTests($Context,$Paths,$Commands) {
        [IO.File]::WriteAllText((Join-Path $Paths.evidence 'tests.log'),"focused-pass`n",[Text.UTF8Encoding]::new($false))
        @($Commands | ForEach-Object { [pscustomobject]@{command=[string]$_;exitCode=0;timedOut=$false} })
    }
    $verificationContext = [pscustomobject]@{task=[pscustomobject]@{validation=[pscustomobject]@{focusedTests=@('focused-one')}}}
    $verificationPaths = [pscustomobject]@{worktree=$verificationWorktree;evidence=$verificationEvidence}
    $verification = Write-EvolutionV2FocusedVerification $verificationContext $verificationPaths 'change'
    $verificationPath = Join-Path $verificationWorktree 'matspec/changes/change/focused-verification.json'
    Assert-True ($verification.passed -and (Test-Path -LiteralPath $verificationPath -PathType Leaf) -and
        [string](Read-EvolutionJson $verificationPath).testsLogSha256 -match '^[a-f0-9]{64}$') 'v2 implementation must produce a controller-owned focused verification receipt for Review evidence.'
}
finally {
    if (Test-Path -LiteralPath $verificationRoot) { Remove-Item -LiteralPath $verificationRoot -Recurse -Force }
}

$verdictProbeRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-verdict-probe-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    [IO.Directory]::CreateDirectory($verdictProbeRoot) | Out-Null
    $verdictStatePath = Join-Path $verdictProbeRoot 'state.json'
    $verdictArtifactPath = Join-Path $verdictProbeRoot 'review.md'
    Write-EvolutionJson $verdictStatePath ([pscustomobject]@{workflow=[pscustomobject]@{stages=@($h04Stages)}})
    [IO.File]::WriteAllText($verdictArtifactPath,@"
---
matspec:
  stage: review
  verdict: approved
  blockers: []
  reviseStages: []
  repairTarget: null
---
Approved from the evidence reviewed.
"@,[Text.UTF8Encoding]::new($false))
    $verdictStdout = Join-Path $verdictProbeRoot 'stdout.txt'
    $verdictStderr = Join-Path $verdictProbeRoot 'stderr.txt'
    $matrixRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../../tools/matrixspec'))
    $verdictProcess = Invoke-MatrixProcess -Executable (Get-Command node -ErrorAction Stop).Source `
        -Arguments @((Join-Path $PSScriptRoot 'read-stage-verdict.mjs'),$matrixRoot,$verdictStatePath,$verdictArtifactPath,'review') `
        -WorkingDirectory $verdictProbeRoot -StdoutPath $verdictStdout -StderrPath $verdictStderr -TimeoutMinutes 2
    $parsedVerdict = ConvertFrom-EvolutionJsonText $verdictProcess.stdout
    Assert-True ($verdictProcess.exitCode -eq 0 -and $parsedVerdict.ok -and -not $parsedVerdict.blocked -and [string]$parsedVerdict.verdict -eq 'approved') 'the controller must reuse the pinned MatrixSpec formal verdict parser before a mutating Review confirm.'
}
finally {
    if (Test-Path -LiteralPath $verdictProbeRoot) { Remove-Item -LiteralPath $verdictProbeRoot -Recurse -Force }
}

$reviewGateRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-h04-review-gate-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $reviewGateWorktree = Join-Path $reviewGateRoot 'worktree'
    $reviewGateEvidence = Join-Path $reviewGateRoot 'evidence'
    $reviewGatePaths = [pscustomobject]@{worktree=$reviewGateWorktree;evidence=$reviewGateEvidence}
    [IO.Directory]::CreateDirectory((Join-Path $reviewGateWorktree "matspec/changes/$changeId")) | Out-Null
    [IO.Directory]::CreateDirectory((Join-Path $reviewGateWorktree 'src')) | Out-Null
    [IO.Directory]::CreateDirectory($reviewGateEvidence) | Out-Null
    [IO.File]::WriteAllText((Join-Path $reviewGateWorktree 'src/product.txt'),"current-product`n",[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $reviewGateEvidence 'tests.log'),"focused-result`n",[Text.UTF8Encoding]::new($false))
    $reviewGateContext = [pscustomobject]@{
        contract=$h04Contract
        task=[pscustomobject]@{validation=[pscustomobject]@{focusedTests=@('focused-one');productDiffPaths=@('src/product.txt')}}
    }
    $script:reviewGateSnapshot = [pscustomobject]@{revisionEpoch=0;active=[pscustomobject]@{}}
    function Get-EvolutionV2Snapshot($Context,$Paths,[string]$ChangeId,[string]$FlowId) { $script:reviewGateSnapshot }
    $script:reviewGateVerdict = [pscustomobject]@{ok=$true;required=$true;verdict='approved';blocked=$false}
    function Get-EvolutionV2FormalStageVerdict($Context,$Paths,$ContractStage,$Snapshot,[string]$ChangeId,[int]$Sequence) { $script:reviewGateVerdict }
    $productSha256 = [string](Get-EvolutionV2ProductProjection $reviewGateContext $reviewGatePaths).sha256
    $testsLogSha256 = (Get-FileHash -LiteralPath (Join-Path $reviewGateEvidence 'tests.log') -Algorithm SHA256).Hash.ToLowerInvariant()
    $focusedReceiptPath = Join-Path $reviewGateWorktree "matspec/changes/$changeId/focused-verification.json"
    $focusedReceipt = [pscustomobject][ordered]@{
        schemaVersion=2;changeId=$changeId;commands=@('focused-one')
        results=@([pscustomobject]@{command='focused-one';exitCode=0;timedOut=$false});passed=$true
        testsLogSha256=$testsLogSha256;flowId=$flowId;contractSha256=[string]$h04Contract.canonicalSha256
        revisionEpoch=0;productProjectionSha256=$productSha256
    }
    Write-EvolutionJson $focusedReceiptPath $focusedReceipt
    $focusedReceiptSha256 = (Get-FileHash -LiteralPath $focusedReceiptPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $reviewGateEvents = for ($index=0;$index -le 4;$index++) {
        $event = [ordered]@{
            schemaVersion=2;event='stage-accepted';revisionEpoch=0;stageIndex=$index;stageKey=[string]$h04Stages[$index].key
            evidenceSha256=$(if($index -eq 4){$productSha256}else{'e' * 64});changeId=$changeId;flowId=$flowId;contractSha256=[string]$h04Contract.canonicalSha256
        }
        if ($index -eq 4) { $event.focusedVerificationReceiptSha256 = $focusedReceiptSha256 }
        [pscustomobject]$event
    }
    [IO.File]::WriteAllLines((Join-Path $reviewGateEvidence 'stage-events.jsonl'),@($reviewGateEvents | ForEach-Object { $_ | ConvertTo-Json -Depth 20 -Compress }),[Text.UTF8Encoding]::new($false))
    $greenGate = Get-EvolutionV2ReviewPositiveGate $reviewGateContext $reviewGatePaths $h04Contract.workflow.stages[5] $changeId $flowId 1
    Assert-True ([string]$greenGate.action -eq 'allow' -and [string]$greenGate.focusedVerificationReceiptSha256 -eq $focusedReceiptSha256) 'H04 must allow an approved Review only with the exact current green receipt.'
    $script:reviewGateVerdict = [pscustomobject]@{ok=$true;required=$true;verdict='changes-required';blocked=$true}
    Assert-True ([string](Get-EvolutionV2ReviewPositiveGate $reviewGateContext $reviewGatePaths $h04Contract.workflow.stages[5] $changeId $flowId 2).action -eq 'bypass') 'Reviewer changes-required must retain the existing MatrixSpec negative-verdict back path.'
    $script:reviewGateVerdict = [pscustomobject]@{ok=$true;required=$true;verdict='approved';blocked=$false}

    $focusedReceipt.results = @([pscustomobject]@{command='focused-one';exitCode=1;timedOut=$false})
    $focusedReceipt.passed = $false
    Write-EvolutionJson $focusedReceiptPath $focusedReceipt
    $redReceiptSha256 = (Get-FileHash -LiteralPath $focusedReceiptPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $reviewGateEvents[4].focusedVerificationReceiptSha256 = $redReceiptSha256
    [IO.File]::WriteAllLines((Join-Path $reviewGateEvidence 'stage-events.jsonl'),@($reviewGateEvents | ForEach-Object { $_ | ConvertTo-Json -Depth 20 -Compress }),[Text.UTF8Encoding]::new($false))
    $redGate = Get-EvolutionV2ReviewPositiveGate $reviewGateContext $reviewGatePaths $h04Contract.workflow.stages[5] $changeId $flowId 2
    Assert-True ([string]$redGate.action -eq 'block' -and [string]$redGate.payload.code -eq 'STAGE_CONTROLLER_EVIDENCE_BLOCKED' -and
        [string]$redGate.payload.repairTarget -eq 'implementation') 'a trustworthy red focused receipt must use the existing implementation back route instead of positive confirmation.'

    $focusedReceipt.results = @([pscustomobject]@{command='focused-one';exitCode=0;timedOut=$true})
    Write-EvolutionJson $focusedReceiptPath $focusedReceipt
    $timeoutReceiptSha256 = (Get-FileHash -LiteralPath $focusedReceiptPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $reviewGateEvents[4].focusedVerificationReceiptSha256 = $timeoutReceiptSha256
    [IO.File]::WriteAllLines((Join-Path $reviewGateEvidence 'stage-events.jsonl'),@($reviewGateEvents | ForEach-Object { $_ | ConvertTo-Json -Depth 20 -Compress }),[Text.UTF8Encoding]::new($false))
    $timeoutGate = Get-EvolutionV2ReviewPositiveGate $reviewGateContext $reviewGatePaths $h04Contract.workflow.stages[5] $changeId $flowId 3
    Assert-True ([string]$timeoutGate.action -eq 'block') 'a trustworthy focused timeout must remain behavioral red and use the implementation back route.'

    $script:reviewGateSnapshot.revisionEpoch = 1
    Assert-Throws { Get-EvolutionV2ReviewPositiveGate $reviewGateContext $reviewGatePaths $h04Contract.workflow.stages[5] $changeId $flowId 4 } 'stale for the current change revision' 'a receipt from an earlier revision epoch must not authorize positive Review confirmation.'
    $script:reviewGateSnapshot.revisionEpoch = 0
    $focusedReceipt.changeId = 'tampered-after-anchor'
    Write-EvolutionJson $focusedReceiptPath $focusedReceipt
    $tamperWasInfrastructure = $true
    try { $null = Get-EvolutionV2ReviewPositiveGate $reviewGateContext $reviewGatePaths $h04Contract.workflow.stages[5] $changeId $flowId 5 }
    catch { $tamperWasInfrastructure = Test-EvolutionInfrastructureError $_.Exception }
    Assert-True (-not $tamperWasInfrastructure) 'a receipt modified after controller anchoring must be a workflow evidence-integrity failure, not infrastructure_invalid.'

    [IO.File]::WriteAllText((Join-Path $reviewGateWorktree 'src/product.txt'),"post-review-drift`n",[Text.UTF8Encoding]::new($false))
    Assert-Throws { Assert-EvolutionV2FinalizationProductProjection $reviewGateContext $reviewGatePaths $changeId $flowId $productSha256 } 'Post-Review product projection drifted' 'finalization must stop before done when the accepted product projection changes.'
    Assert-True ([string](Read-EvolutionJson (Join-Path $reviewGateEvidence 'terminal-receipt.json')).failureKind -eq 'post_review_product_drift') 'finalization product drift must leave a typed controller terminal receipt.'
}
finally {
    if (Test-Path -LiteralPath $reviewGateRoot) { Remove-Item -LiteralPath $reviewGateRoot -Recurse -Force }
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
    $script:capturedAllowClarification = $false
    $script:capturedAllowMissingSentinel = $false
    $script:capturedStagePrompts = [Collections.Generic.List[string]]::new()
    $script:testOperatorRevisionHandoff = $false
    $script:testOperatorCalls = 0
    $script:operatorArtifact = [pscustomobject]@{relativePath='matspec/changes/change/proposal.md';content='# Proposal'}
    function New-EvolutionStagePrompt { 'stage prompt' }
    function Invoke-MatrixStageTurn {
        param($Context,$Paths,[string]$Actor,[string]$HomeName,[string]$Prompt,[string]$ThreadId='',[bool]$AllowClarification=$false,[bool]$AllowMissingSentinel=$false)
        $script:capturedAllowClarification = $AllowClarification
        $script:capturedAllowMissingSentinel = $AllowMissingSentinel
        $script:capturedStagePrompts.Add($Prompt)
        if (-not $AllowMissingSentinel) { throw "$Actor did not finish with an accepted MatrixSpec stage sentinel." }
        [pscustomobject]@{sentinelAccepted=$false;summary=[pscustomobject]@{threadId='thread-1';finalMessage='Created the requested artifact.'}}
    }
    function Get-EvolutionExactArtifact {
        $script:operatorArtifact
    }
    function Copy-EvolutionContextWithModel { param($Context) $Context }
    function Invoke-MatrixOperatorAnswer {
        param($Context,$Paths,[string]$CandidateTurn,[string]$Phase,[string]$Stage,$Artifact=$null,[string]$Permissions=':workspace')
        $script:capturedOperatorPermissions = $Permissions
        $script:testOperatorCalls++
        if ($script:testOperatorRevisionHandoff -and $script:testOperatorCalls -eq 1) {
            return [pscustomobject]@{answer='OPERATOR_ANSWER: replace the conflicting rule';decision='CONTINUE';raw='continue'}
        }
        [pscustomobject]@{answer='OPERATOR_ANSWER: confirmed';decision='CONFIRM';raw='confirmed'}
    }
    $operatorContext = [pscustomobject]@{
        contract=[pscustomobject]@{schemaVersion=2}
        experiment=[pscustomobject]@{driverConfig=[pscustomobject]@{maxStageTurns=1;candidateTimeoutMinutes=120;operatorTimeoutMinutes=60;operatorModel='operator-model';operatorReasoningEffort='high'}}
    }
    $operatorPaths = [pscustomobject]@{evidence=$operatorEvidence}
    $stagePayload = [pscustomobject]@{key='proposal';allowedWritePath='matspec/changes/change/proposal.md'}
    $null = Invoke-EvolutionOperatorGatedStage $operatorContext $operatorPaths $stagePayload 'document' 'task' 'change'
    Assert-True ($script:capturedOperatorPermissions -eq ':read-only') 'evolution Operator must invoke Codex with read-only permissions.'
    Assert-True $script:capturedAllowClarification 'evolution document stages must retain clarification sentinel handling.'
    Assert-True $script:capturedAllowMissingSentinel 'evolution document stages must allow an exact artifact to reach the Operator without a chat sentinel.'
    $script:testOperatorRevisionHandoff = $true
    $script:testOperatorCalls = 0
    $script:capturedStagePrompts.Clear()
    $operatorContext.experiment.driverConfig.maxStageTurns = 2
    $null = Invoke-EvolutionOperatorGatedStage $operatorContext $operatorPaths $stagePayload 'document' 'task' 'change'
    Assert-True ($script:capturedStagePrompts.Count -eq 2) 'an Operator correction for an existing artifact must continue to a revision turn.'
    Assert-True ($script:capturedStagePrompts[1] -match 'authorized revision turn' -and $script:capturedStagePrompts[1] -match 'Do not ask for generation authorization again') 'the revision turn must authorize editing the existing artifact without another generation-approval loop.'
    $script:testOperatorRevisionHandoff = $false
    $script:testOperatorCalls = 0
    $operatorContext.experiment.driverConfig.maxStageTurns = 1
    $null = Invoke-EvolutionOperatorGatedStage $operatorContext $operatorPaths $stagePayload 'validation' 'task' 'change'
    Assert-True $script:capturedAllowMissingSentinel 'evolution validation stages must allow an exact artifact to reach the Operator without a chat sentinel.'
    $script:operatorArtifact = $null
    Assert-Throws {
        $null = Invoke-EvolutionOperatorGatedStage $operatorContext $operatorPaths $stagePayload 'document' 'task' 'change'
    } 'required proposal artifact' 'evolution document stages must still reject a response with neither a sentinel nor the required artifact.'
    $script:operatorArtifact = [pscustomobject]@{relativePath='matspec/changes/change/proposal.md';content='# Proposal'}
    $operatorContext.contract.schemaVersion = 1
    Assert-Throws {
        $null = Invoke-EvolutionOperatorGatedStage $operatorContext $operatorPaths $stagePayload 'document' 'task' 'change'
    } 'accepted MatrixSpec stage sentinel' 'H0 document stages must retain the existing chat sentinel gate.'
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

$missingRustRoot = Join-Path ([IO.Path]::GetTempPath()) ("matrixspec-evolution-missing-rust-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $missingRustCampaign = Join-Path $missingRustRoot 'campaign'
    $missingRustBaseline = Join-Path $missingRustRoot 'baseline'
    $missingRustReference = Join-Path $missingRustRoot 'reference'
    [IO.Directory]::CreateDirectory($missingRustBaseline) | Out-Null
    [IO.Directory]::CreateDirectory($missingRustReference) | Out-Null
    [IO.File]::WriteAllText((Join-Path $missingRustBaseline 'Cargo.lock'),'fixture',[Text.UTF8Encoding]::new($false))
    $missingRustContext = [pscustomobject]@{
        workspace=$missingRustRoot;campaign=$missingRustCampaign;referenceRoot=$missingRustReference
        task=[pscustomobject]@{
            id='rust-fixture';baseline=[pscustomobject]@{checkout='baseline';commit=('a' * 40)}
            runtime=[pscustomobject]@{rust=[pscustomobject]@{
                version='1.88.0';target='.scratch/missing-rust';receipt='.scratch/missing-rust/runtime-receipt.json'
                cargoLockSha256=((Get-FileHash -LiteralPath (Join-Path $missingRustBaseline 'Cargo.lock') -Algorithm SHA256).Hash.ToLowerInvariant())
            }}
            validation=[pscustomobject]@{prepareChecks=@('cargo test --locked --offline --no-run')}
        }
        plan=[pscustomobject]@{rows=@([pscustomobject]@{runId='rust-fixture-r1'})}
    }
    $script:missingRustContext = $missingRustContext
    $script:missingRustAssetCopies = 0
    $script:missingRustModelCalls = 0
    function Invoke-MatrixEvolutionValidate { [pscustomobject]@{valid=$true} }
    function Get-EvolutionContext { $script:missingRustContext }
    function Assert-MatrixFrozenGit { 'fixture' }
    function Copy-MatrixTaskAssets { $script:missingRustAssetCopies++ }
    Assert-Throws {
        $null = Invoke-MatrixEvolutionPrepare 'fixture-experiment.json' 'fixture-plan.json' $null $null 0 $false ''
    } 'prepared Rust 1\.88\.0 cargo executable is missing' 'formal Prepare must reject a missing Rust runtime before allocating an attempt.'
    Assert-True ($script:missingRustAssetCopies -eq 0 -and $script:missingRustModelCalls -eq 0 -and
        -not (Test-Path -LiteralPath (Join-Path $missingRustCampaign 'runs'))) 'missing Rust readiness must leave zero attempt roots and zero model calls.'
}
finally {
    if (Test-Path -LiteralPath $missingRustRoot) { Remove-Item -LiteralPath $missingRustRoot -Recurse -Force }
}

[pscustomobject]@{status='passed';tests=73;modelCalls=0}
