[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'harness.ps1')

if ((Get-MatrixResumeStageKey ([pscustomobject]@{reviewReady=$true;nextAction='review'})) -ne 'review') {
    throw 'Resume stage parser did not recognize MatrixSpec reviewReady response.'
}

$legacyFull = Get-MatrixBaselineConfiguration ([pscustomobject]@{ factors=[pscustomobject]@{ fullBaseline=$true } })
$legacyNone = Get-MatrixBaselineConfiguration ([pscustomobject]@{ factors=[pscustomobject]@{ fullBaseline=$false } })
$specOnly = Get-MatrixBaselineConfiguration ([pscustomobject]@{ factors=[pscustomobject]@{ baselineMode='spec-only' } })
$denseSpecOnly = Get-MatrixBaselineConfiguration ([pscustomobject]@{ factors=[pscustomobject]@{ baselineMode='spec-only';specBaselineSource='task-asset' } })
$newNone = Get-MatrixBaselineConfiguration ([pscustomobject]@{ factors=[pscustomobject]@{ baselineMode='none' } })
if ($legacyFull.mode -ne 'full-docs' -or $legacyFull.specOnlyWorkflow) { throw 'Legacy fullBaseline=true mapping changed.' }
if ($legacyNone.mode -ne 'none' -or $legacyNone.specOnlyWorkflow) { throw 'Legacy fullBaseline=false mapping changed.' }
if (-not $specOnly.specOnlyWorkflow -or -not $specOnly.preImplementationSpec -or $specOnly.preImplementationDesign) { throw 'Spec-only mapping is invalid.' }
if ($denseSpecOnly.source -ne 'task-asset' -or $denseSpecOnly.protocol -ne 'spec-only-dense-v1') { throw 'Dense spec-only mapping is invalid.' }
if (-not $newNone.specOnlyWorkflow -or $newNone.preImplementationSpec) { throw 'New no-baseline mapping is invalid.' }
$pollingPrompt = Add-MatrixControlledPollingRule 'test prompt'
if ($pollingPrompt -notmatch 'yield-time_ms=30000' -or $pollingPrompt -notmatch 'Never select a shorter polling') { throw 'Controlled polling rule is missing.' }

$runOrderRows = @(
    [pscustomobject]@{runId='l0-r1';arm='L0';replicate=1}
    [pscustomobject]@{runId='l0-r2';arm='L0';replicate=2}
    [pscustomobject]@{runId='l0-r3';arm='L0';replicate=3}
    [pscustomobject]@{runId='l1-r1';arm='L1';replicate=1}
    [pscustomobject]@{runId='l1-r2';arm='L1';replicate=2}
    [pscustomobject]@{runId='l1-r3';arm='L1';replicate=3}
)
$runOrderA = @(Get-MatrixDeterministicRunOrder $runOrderRows 73001)
$runOrderB = @(Get-MatrixDeterministicRunOrder $runOrderRows 73001)
if (($runOrderA.runId -join ',') -ne ($runOrderB.runId -join ',')) { throw 'Seeded run order is not deterministic.' }
if (@($runOrderA.runId | Sort-Object -Unique).Count -ne $runOrderRows.Count) { throw 'Seeded run order did not preserve every run exactly once.' }
if (($runOrderA.runId -join ',') -eq ($runOrderRows.runId -join ',')) { throw 'Seeded run order did not change the arm-grouped input.' }
if (-not (Test-MatrixCapacityFailure ([pscustomobject]@{stdout='{"type":"error","message":"Selected model is at capacity. Please try a different model."}';stderr=''}))) { throw 'Capacity failure classifier missed the exact Codex error.' }
if (Test-MatrixCapacityFailure ([pscustomobject]@{stdout='tests failed';stderr='compile error'})) { throw 'Capacity failure classifier matched a product failure.' }
$prematureConfirmation = Resolve-MatrixOperatorDecision ([pscustomobject]@{answer='OPERATOR_ANSWER: Approved.';decision='CONFIRM';raw='raw'}) $null 'proposal'
if ($prematureConfirmation.decision -ne 'CONTINUE' -or $prematureConfirmation.normalizedReason -ne 'artifact-missing') { throw 'Missing-artifact operator confirmation was not normalized.' }
$validConfirmation = Resolve-MatrixOperatorDecision ([pscustomobject]@{answer='OPERATOR_ANSWER: Approved.';decision='CONFIRM';raw='raw'}) ([pscustomobject]@{content='# Proposal'}) 'proposal'
if ($validConfirmation.decision -ne 'CONFIRM') { throw 'Valid artifact confirmation was changed.' }

$scratchRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\.scratch'))
$testRoot = Join-Path $scratchRoot ("matrixspec-spec-only-selftest-" + [guid]::NewGuid().ToString('N'))
if (-not $testRoot.StartsWith($scratchRoot,[StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe self-test path.' }
$paths = [pscustomobject]@{ worktree=(Join-Path $testRoot 'worktree'); evidence=(Join-Path $testRoot 'evidence') }
try {
    [IO.Directory]::CreateDirectory((Join-Path $paths.worktree '.agents\skills\matspec')) | Out-Null
    [IO.Directory]::CreateDirectory((Join-Path $paths.worktree '.agents\skills\matspec-tasks')) | Out-Null
    [IO.Directory]::CreateDirectory((Join-Path $paths.worktree 'matspec\specs')) | Out-Null
    [IO.Directory]::CreateDirectory($paths.evidence) | Out-Null

    if ($IsWindows) {
        $cleanupMarker = Join-Path $paths.worktree 'orphan-marker'
        $orphan = Start-Process -FilePath 'pwsh.exe' -ArgumentList @(
            '-NoProfile'
            '-Command'
            "Start-Sleep -Seconds 60 # $cleanupMarker"
        ) -WindowStyle Hidden -PassThru
        Start-Sleep -Milliseconds 500
        if ((Stop-MatrixWorkingDirectoryProcesses $paths.worktree) -lt 1) { throw 'Worktree process cleanup found no matching process.' }
        if (-not $orphan.WaitForExit(5000)) { throw 'Worktree process cleanup did not terminate the matching process.' }
    }

    Write-MatrixText (Join-Path $paths.worktree '.agents\skills\matspec\SKILL.md') @'
# MatSpec
6. Before `matspec done`, update both full spec/design. Preserve every delta `REQ-*` ID in the full spec.
'@
    Write-MatrixText (Join-Path $paths.worktree '.agents\skills\matspec-tasks\SKILL.md') @'
# MatSpec Tasks
4. Artifact rule: Include an Implementation Approach and include tests plus finalization of full spec/design.
5. Baseline rule: Read stage.inputs.required. In standard/full, block on missing required full docs.
'@
    Initialize-MatrixSpecOnlyWorkflow $paths
    $workflow = Get-Content -Raw -LiteralPath (Join-Path $paths.worktree '.matspec-cli\workflows\project.yaml')
    if ($workflow -match 'design\.md' -or $workflow -notmatch 'matspec/specs/spec\.md') { throw 'Spec-only workflow finalization is invalid.' }
    $skill = Get-Content -Raw -LiteralPath (Join-Path $paths.worktree '.agents\skills\matspec\SKILL.md')
    if ($skill -match 'update both full spec/design' -or $skill -notmatch 'registered spec-only workflow') { throw 'Entry skill was not specialized.' }
    $tasksSkill = Get-Content -Raw -LiteralPath (Join-Path $paths.worktree '.agents\skills\matspec-tasks\SKILL.md')
    if ($tasksSkill -match 'finalization of full spec/design' -or $tasksSkill -notmatch 'controller owns spec-only finalization') { throw 'Tasks skill was not specialized.' }

    $campaign = Join-Path $testRoot 'campaign'
    [IO.Directory]::CreateDirectory((Join-Path $campaign 'inputs')) | Out-Null
    Write-MatrixText (Join-Path $campaign 'inputs\spec-baseline.md') "# Existing behavior`n`n- REQ-BASE-001: Preserve it.`n"
    $context = [pscustomobject]@{
        campaign=$campaign
        task=[pscustomobject]@{specBaselineAudit=[pscustomobject]@{maxBytes=1000;requiredPatterns=@('REQ-BASE-001');forbiddenPatterns=@('with_executor')}}
    }
    Install-MatrixTaskSpecBaseline $context $paths
    $densityAudit = Read-MatrixJson (Join-Path $paths.evidence 'spec-baseline-density-audit.json')
    if (-not $densityAudit.passed -or $densityAudit.requirementCount -ne 1) { throw 'Dense baseline audit failed.' }

    Write-MatrixText (Join-Path $paths.worktree 'matspec\specs\spec.md') "# Baseline`n"
    Write-MatrixText (Join-Path $paths.evidence 'candidate-main-turn-01.jsonl') "{}`n"
    Protect-MatrixFullSpec $paths
    if (Test-Path -LiteralPath (Join-Path $paths.worktree 'matspec\specs\spec.md')) { throw 'Spec was not sealed.' }
    $commandEvent = [ordered]@{type='item.completed';item=[ordered]@{type='command_execution';command='Get-Content matspec/specs/spec.md'}} | ConvertTo-Json -Compress
    Write-MatrixText (Join-Path $paths.evidence 'candidate-main-turn-02.jsonl') ($commandEvent + "`n")
    if (@(Get-MatrixPostDeltaSpecAccesses $paths).Count -ne 1) { throw 'Post-delta spec access audit missed a command.' }
    Restore-MatrixFullSpec $paths
    if (-not (Test-Path -LiteralPath (Join-Path $paths.worktree 'matspec\specs\spec.md') -PathType Leaf)) { throw 'Spec was not restored.' }

    $nestedRuntime = Join-Path $paths.worktree '.matspec-cli\runs\generated\logs\prompts'
    [IO.Directory]::CreateDirectory($nestedRuntime) | Out-Null
    Write-MatrixText (Join-Path $nestedRuntime 'design.md') "# Generator-only design prompt`n"
    Remove-MatrixSpecOnlyGenerationRuntime $paths
    if (Test-Path -LiteralPath (Join-Path $paths.worktree '.matspec-cli\runs')) { throw 'Generator runtime was not fully removed.' }
    Assert-MatrixNoDesignDocument $paths 'self-test'

    $snapshotSource = Join-Path $testRoot 'snapshot-source'
    $snapshotTarget = Join-Path $paths.evidence 'process-artifacts\matspec'
    [IO.Directory]::CreateDirectory((Join-Path $snapshotSource 'specs')) | Out-Null
    Write-MatrixText (Join-Path $snapshotSource 'specs\spec.md') "# First snapshot`n"
    Copy-MatrixDirectorySnapshot $snapshotSource $snapshotTarget
    Write-MatrixText (Join-Path $snapshotSource 'specs\spec.md') "# Second snapshot`n"
    Copy-MatrixDirectorySnapshot $snapshotSource $snapshotTarget
    if (Test-Path -LiteralPath (Join-Path $snapshotTarget 'snapshot-source')) { throw 'Repeated snapshot copy created a nested source directory.' }
    if ((Get-Content -Raw -LiteralPath (Join-Path $snapshotTarget 'specs\spec.md')) -notmatch 'Second snapshot') { throw 'Repeated snapshot copy did not replace stale evidence.' }

    $usageRoot = Join-Path $testRoot 'usage\candidate'
    [IO.Directory]::CreateDirectory($usageRoot) | Out-Null
    $usageEvents = @(
        ([ordered]@{type='response_item';payload=[ordered]@{type='custom_tool_call';call_id='exec-1';name='exec'}} | ConvertTo-Json -Compress)
        ([ordered]@{type='response_item';payload=[ordered]@{type='function_call';call_id='wait-1';name='wait'}} | ConvertTo-Json -Compress)
        ([ordered]@{type='event_msg';payload=[ordered]@{type='token_count';info=[ordered]@{total_token_usage=[ordered]@{input_tokens=100;cached_input_tokens=60;output_tokens=20;reasoning_output_tokens=5;total_tokens=120}}}} | ConvertTo-Json -Depth 8 -Compress)
    )
    Write-MatrixText (Join-Path $usageRoot 'session.jsonl') (($usageEvents -join "`n") + "`n")
    $usage = Get-MatrixRawSessionUsage (Split-Path $usageRoot -Parent)
    if ($usage.toolCalls -ne 2 -or $usage.actionToolCalls -ne 1 -or $usage.waitCalls -ne 1) { throw 'Wait-normalized tool accounting is invalid.' }
    if ($usage.totalTokens -ne 120 -or $usage.novelTokens -ne 60) { throw 'Observed/novel token accounting is invalid.' }

    $pollRoot = Join-Path $testRoot 'polling\candidate'
    [IO.Directory]::CreateDirectory($pollRoot) | Out-Null
    $pollEvents = [Collections.Generic.List[string]]::new()
    foreach ($index in 1..3) {
        $callId = "wait-$index"
        $second = $index - 1
        $total = $index * 10
        $pollEvents.Add(([ordered]@{timestamp="2026-01-01T00:00:0$second.000Z";type='response_item';payload=[ordered]@{type='function_call';call_id=$callId;name='wait';arguments='{"cell_id":"7","yield_time_ms":1000}'}} | ConvertTo-Json -Depth 8 -Compress))
        $pollEvents.Add(([ordered]@{timestamp="2026-01-01T00:00:0$second.500Z";type='response_item';payload=[ordered]@{type='function_call_output';call_id=$callId;output='running'}} | ConvertTo-Json -Depth 8 -Compress))
        $pollEvents.Add(([ordered]@{timestamp="2026-01-01T00:00:0$second.600Z";type='event_msg';payload=[ordered]@{type='token_count';info=[ordered]@{last_token_usage=[ordered]@{input_tokens=$total;cached_input_tokens=($total-2);output_tokens=0;reasoning_output_tokens=0;total_tokens=$total};total_token_usage=[ordered]@{input_tokens=60;cached_input_tokens=54;output_tokens=0;reasoning_output_tokens=0;total_tokens=60}}}} | ConvertTo-Json -Depth 10 -Compress))
    }
    Write-MatrixText (Join-Path $pollRoot 'session.jsonl') (($pollEvents -join "`n") + "`n")
    $polling = Get-MatrixPollingNormalizedUsage (Split-Path $pollRoot -Parent) @() 30
    if ($polling.observedWaitCalls -ne 3 -or $polling.normalizedWaitCalls -ne 1 -or $polling.removedWaitCalls -ne 2) { throw 'Thirty-second wait normalization is invalid.' }
    if ($polling.observedTokens -ne 60 -or $polling.removedTokens -ne 50 -or $polling.adjustedTokens -ne 10) { throw 'Polling token adjustment is invalid.' }
}
finally {
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}

'matrixspec spec-only self-test passed'
