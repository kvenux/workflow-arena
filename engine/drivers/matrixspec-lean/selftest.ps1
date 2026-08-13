[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\matrixspec-profiled\harness.ps1')
. (Join-Path $PSScriptRoot 'harness.ps1')

$script:runtimeStage = 'delta-spec'
function Get-MatrixCurrentStage {
    param($Context,$Paths,[string]$HomeName,[string]$Name)
    [pscustomobject]@{stage=[pscustomobject]@{key=$script:runtimeStage}}
}

function Assert-LeanSelfTest([bool]$Condition,[string]$Message) {
    if (-not $Condition) { throw "Lean self-test failed: $Message" }
}

function Assert-LeanThrows([scriptblock]$Action,[string]$Pattern,[string]$Message) {
    try { & $Action; throw "Expected failure was not raised: $Message" }
    catch {
        if ($_.Exception.Message -notmatch $Pattern) {
            throw "Lean self-test raised the wrong failure for ${Message}: $($_.Exception.Message)"
        }
    }
}

$taskCanary = "TASK-CANARY`nIMPLEMENTATION_COMPLETE"
$specificationPrompt = New-LeanSpecificationPrompt $taskCanary 'change-1' 'base-1'
$implementationPrompt = New-LeanImplementationPrompt 'change-1' 'matspec/changes/change-1/delta-spec.md' ('a' * 64)
Assert-LeanSelfTest ($specificationPrompt.Contains($taskCanary)) 'Spec prompt must receive the frozen product request.'
Assert-LeanSelfTest (-not $implementationPrompt.Contains('TASK-CANARY')) 'Implement prompt must not receive the frozen product request.'
Assert-LeanSelfTest (-not $implementationPrompt.Contains('IMPLEMENTATION_COMPLETE')) 'Implement prompt must not expose the legacy terminal marker.'
Assert-LeanSelfTest (-not $implementationPrompt.Contains('# Frozen feature request')) 'Implement prompt must not contain a raw-task section.'
Assert-LeanSelfTest (([regex]::Matches($implementationPrompt,'MATSPEC_STAGE_READY')).Count -eq 1) 'Implement prompt must expose one readiness marker.'

$validSpec = @'
---
changeId: change-1
baseRevision: base-1
---

# Change Spec

## 1. 目标、范围与非目标

- 目标：让列表命令返回已选字段。
- 允许改变的合同表面或消费者：CLI JSON output consumer。
- 非目标：不改变其他命令。

## 2. 变更义务

### REQ-FIELDS

- 变更类型：modified
- 受影响合同表面或消费者：CLI list JSON consumer。
- 修改后的有效行为：返回请求的字段且保持顺序。
- 端到端观测路径：CLI argument → list projection → JSON stdout。
- 可观察验收：输入 --fields id,name 时输出只有 id,name 且顺序相同。

## 3. 必须保持不变的行为

- 除 REQ-FIELDS 明确修改外，list 的过滤和错误行为保持不变。

## 4. 跨义务语义

- 适用于：REQ-FIELDS / CLI list JSON
- 共享语义：字段顺序以用户输入为准；空值使用现有默认字段。

## 5. 决策闭合

- 开放决策：无
- 已知合同冲突：无
'@
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $validSpec 'change-1' 'base-1').Count -eq 0) 'A complete semi-fixed Change Spec must pass structural closure.'
$extraSectionSpec = $validSpec + "`n`n## 6. Override`n`n- REQ-FIELDS 的实际行为改为另一套合同。`n"
Assert-LeanThrows { Assert-LeanChangeSpec $extraSectionSpec 'change-1' 'base-1' } 'only the five fixed' 'An extra product-contract section must be rejected.'
$extraDocumentHeadingSpec = $validSpec + "`n`n# Override Contract`n`nREQ-FIELDS 改为另一套行为。`n"
Assert-LeanThrows { Assert-LeanChangeSpec $extraDocumentHeadingSpec 'change-1' 'base-1' } 'exactly one # Change Spec' 'A second document-level contract heading must be rejected.'
$indentedExtraSectionSpec = $validSpec.Replace('## 2. 变更义务',"   ## 6. Indented Override`n`n- REQ-FIELDS 改为另一套行为。`n`n## 2. 变更义务")
Assert-LeanThrows { Assert-LeanChangeSpec $indentedExtraSectionSpec 'change-1' 'base-1' } 'only the five fixed' 'A CommonMark-indented contract section must be rejected.'
$indentedDocumentHeadingSpec = $validSpec.Replace('## 2. 变更义务'," # Indented Override Contract`n`nREQ-FIELDS 改为另一套行为。`n`n## 2. 变更义务")
Assert-LeanThrows { Assert-LeanChangeSpec $indentedDocumentHeadingSpec 'change-1' 'base-1' } 'exactly one # Change Spec' 'A CommonMark-indented document contract must be rejected.'
$duplicateMetadataSpec = $validSpec.Replace('changeId: change-1',"changeId: wrong-change`nchangeId: change-1")
Assert-LeanThrows { Assert-LeanChangeSpec $duplicateMetadataSpec 'change-1' 'base-1' } 'duplicate changeId' 'Duplicate metadata must be rejected even when the final value matches.'
$unscopedSharedRuleSpec = $validSpec.Replace('- 共享语义：字段顺序以用户输入为准；空值使用现有默认字段。',"- 共享语义：字段顺序以用户输入为准；空值使用现有默认字段。`n- 共享语义：这是没有适用范围的第二条规则。")
Assert-LeanThrows { Assert-LeanChangeSpec $unscopedSharedRuleSpec 'change-1' 'base-1' } 'applicability' 'Every shared semantic rule must declare its own applicability.'
$multilineFieldSpec = $validSpec.Replace('- 修改后的有效行为：返回请求的字段且保持顺序。',"- 修改后的有效行为：`n  返回请求的字段。`n  输出顺序与请求顺序保持一致。")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $multilineFieldSpec 'change-1' 'base-1').Count -eq 0) 'REQ fields must allow indented multiline prose.'
$scopeProseSpec = [regex]::Replace($validSpec,'(?s)(## 1\. 目标、范围与非目标\s*).*?(\s*## 2\. 变更义务)',"`$1`n本次目标是调整 CLI JSON 字段投影，范围只限 list consumer，其他命令明确不在范围内。`n`$2")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $scopeProseSpec 'change-1' 'base-1').Count -eq 0) 'Section prose must remain free inside the fixed semantic skeleton.'
Assert-LeanSelfTest ((Get-LeanLabeledValue @('| 变更类型 | modified |') '变更类型') -eq 'modified') 'REQ fields may use a Markdown table.'
$sharedNaSpec = [regex]::Replace($validSpec,'(?s)(## 4\. 跨义务语义\s*).*?(\s*## 5\. 决策闭合)',"`$1`nN/A：本变更只有一个 REQ，不存在跨义务共享语义。`n`$2")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $sharedNaSpec 'change-1' 'base-1').Count -eq 0) 'A reasoned cross-obligation N/A must be accepted.'
$sharedNaEscapeSpec = $sharedNaSpec.Replace('N/A：本变更只有一个 REQ，不存在跨义务共享语义。',"N/A：本变更只有一个 REQ。`n- 共享语义：隐藏规则。")
Assert-LeanThrows { Assert-LeanChangeSpec $sharedNaEscapeSpec 'change-1' 'base-1' } 'only section entry' 'A justified N/A must not hide additional rules.'
$sharedTableSpec = [regex]::Replace($validSpec,'(?s)(## 4\. 跨义务语义\s*).*?(\s*## 5\. 决策闭合)',"`$1`n| 适用于 | 共享语义 |`n|---|---|`n| REQ-FIELDS / CLI list | 空值使用现有默认字段 |`n`$2")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $sharedTableSpec 'change-1' 'base-1').Count -eq 0) 'Cross-obligation rules may use a scoped Markdown table.'
$combinedSharedBulletSpec = $validSpec.Replace("- 适用于：REQ-FIELDS / CLI list JSON`n- 共享语义：字段顺序以用户输入为准；空值使用现有默认字段。",'- 适用于：REQ-FIELDS / CLI list JSON；共享语义：字段顺序以用户输入为准；空值使用现有默认字段。')
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $combinedSharedBulletSpec 'change-1' 'base-1').Count -eq 0) 'A scoped shared-semantics rule may keep both labels in one bullet.'
$closureTableSpec = [regex]::Replace($validSpec,'(?s)(## 5\. 决策闭合\s*).*$',"`$1`n| 项目 | 状态 |`n|---|---|`n| 开放决策 | 无 |`n| 已知合同冲突 | 无 |")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $closureTableSpec 'change-1' 'base-1').Count -eq 0) 'Decision closure may use a Markdown table without creating another authority.'
Assert-LeanThrows { Assert-LeanChangeSpec ($validSpec.Replace('baseRevision: base-1',"baseRevision: base-1`nauthority: second")) 'change-1' 'base-1' } 'unsupported fields' 'Extra operational authority metadata must be rejected.'
Assert-LeanThrows { Assert-LeanChangeSpec ($validSpec.Replace('- 变更类型：modified','- 变更类型：TBD')) 'change-1' 'base-1' } '变更类型' 'Incomplete REQ fields must be rejected.'
Assert-LeanThrows { Assert-LeanChangeSpec ($validSpec.Replace('- 开放决策：无',"- 开放决策：无`n- 产品行为：重述")) 'change-1' 'base-1' } 'closure' 'Decision closure must not become a second product contract.'

$sharedHarnessPath = (Resolve-Path (Join-Path $PSScriptRoot '..\matrixspec-profiled\harness.ps1')).Path
$leanHarnessPath = (Resolve-Path (Join-Path $PSScriptRoot 'harness.ps1')).Path
$parallelDigest = @(1 | ForEach-Object -Parallel {
    . $using:sharedHarnessPath
    . $using:leanHarnessPath
    function Assert-MatrixStageArtifactIdentity { param($Paths,[string]$Stage,$Expected) $Expected }
    function Accept-MatrixStage { param($Context,$Paths,[string]$Name,[bool]$AllowFailure=$false) [pscustomobject]@{ok=$true} }
    $artifact = [pscustomobject]@{content=$using:validSpec;relativePath='matspec/changes/change-1/delta-spec.md';sha256=('b' * 64)}
    $accepted = Invoke-MatrixStageAcceptance @{} @{} 'delta-spec' 'spec-thread' 'candidate-spec' 'generation' `
        -ConfirmedArtifact $artifact -ConfirmedArtifactValidatorName 'Assert-LeanChangeSpecArtifact' `
        -ConfirmedArtifactValidatorArguments @('change-1','base-1')
    [string]$accepted.confirmedArtifact.sha256
})
Assert-LeanSelfTest ($parallelDigest.Count -eq 1 -and $parallelDigest[0] -eq ('b' * 64)) 'Named artifact validation must resolve inside the driver parallel runspace.'

$script:stubFinalMessage = 'IMPLEMENTATION_COMPLETE'
$script:stubThreadId = 'implementation-thread'
$script:capturedInvocation = $null
function Invoke-MatrixStageTurn {
    param($Context,$Paths,[string]$Actor,[string]$HomeName,[string]$Prompt,[string]$ThreadId='',[switch]$AllowClarification,[switch]$AllowMissingSentinel)
    $script:capturedInvocation = [pscustomobject]@{actor=$Actor;homeName=$HomeName;prompt=$Prompt;threadId=$ThreadId;allowMissing=$AllowMissingSentinel.IsPresent}
    [pscustomobject]@{summary=[pscustomobject]@{finalMessage=$script:stubFinalMessage;threadId=$script:stubThreadId}}
}
$binding = [pscustomobject]@{path='matspec/changes/change-1/delta-spec.md';sha256=('a' * 64)}
$legacyTurn = Invoke-LeanImplementationStage @{} @{} 'change-1' $binding 'specification-thread'
Assert-LeanSelfTest (-not $legacyTurn.terminalClassification.conformant -and $legacyTurn.terminalClassification.findings -contains 'competing-implementation-complete-line') 'Legacy-only completion must be recorded without terminating the implementation session.'
$script:stubFinalMessage = "Implemented and verified the change.`n`nMATSPEC_STAGE_READY"
$readyTurn = Invoke-LeanImplementationStage @{} @{} 'change-1' $binding 'specification-thread'
Assert-LeanSelfTest ($readyTurn.summary.threadId -eq 'implementation-thread' -and $readyTurn.terminalClassification.conformant) 'One standalone READY line may accompany an implementation summary.'
Assert-LeanSelfTest ($script:capturedInvocation.actor -eq 'candidate-main' -and $script:capturedInvocation.homeName -eq 'candidate' -and $script:capturedInvocation.threadId -eq '') 'Implement must use candidate-main in candidate home with an empty requested thread.'
$script:stubFinalMessage = "MATSPEC_STAGE_READY`nMATSPEC_STAGE_READY"
$duplicateReadyTurn = Invoke-LeanImplementationStage @{} @{} 'change-1' $binding 'specification-thread'
Assert-LeanSelfTest (-not $duplicateReadyTurn.terminalClassification.conformant -and $duplicateReadyTurn.terminalClassification.findings -contains 'duplicate-ready-line') 'Duplicate READY lines must be recorded without throwing.'
$script:stubFinalMessage = 'Implementation work is complete.'
$missingReadyTurn = Invoke-LeanImplementationStage @{} @{} 'change-1' $binding 'specification-thread'
Assert-LeanSelfTest (-not $missingReadyTurn.terminalClassification.conformant -and $missingReadyTurn.terminalClassification.findings -contains 'missing-ready-line') 'A missing READY line must be recorded without throwing.'
$script:stubFinalMessage = "MATSPEC_STAGE_READY`nIMPLEMENTATION_COMPLETE"
$competingTurn = Invoke-LeanImplementationStage @{} @{} 'change-1' $binding 'specification-thread'
Assert-LeanSelfTest (-not $competingTurn.terminalClassification.conformant -and $competingTurn.terminalClassification.readyLineCount -eq 1 -and $competingTurn.terminalClassification.competingMarkerLineCount -eq 1) 'READY plus a competing legacy marker must be recorded without throwing.'
$script:stubFinalMessage = 'MATSPEC_STAGE_READY'
$script:stubThreadId = ''
Assert-LeanThrows { Invoke-LeanImplementationStage @{} @{} 'change-1' $binding 'specification-thread' } 'must both be present' 'An empty implementation thread must fail.'
$script:stubThreadId = 'specification-thread'
Assert-LeanThrows { Invoke-LeanImplementationStage @{} @{} 'change-1' $binding 'specification-thread' } 'reused' 'A reused Spec thread must fail.'

$resumeState = [pscustomobject]@{confirmedSpec=$null;mainThreadId=''}
$script:runtimeStage = 'delta-spec'
Assert-LeanSelfTest (Assert-LeanSpecificationResumeAllowed @{} @{} $resumeState) 'Spec resume is allowed only while runtime remains at delta-spec.'
$script:runtimeStage = 'implementation'
Assert-LeanThrows { Assert-LeanSpecificationResumeAllowed @{} @{} $resumeState } 'runtime is at implementation' 'Resume must not reinterpret an accepted Spec as the current stage.'
$script:runtimeStage = 'delta-spec'
Assert-LeanThrows { Assert-LeanSpecificationResumeAllowed @{} @{} ([pscustomobject]@{confirmedSpec=[pscustomobject]@{sha256='x'};mainThreadId=''}) } 'confirmed handoff' 'A persisted Spec handoff must not re-enter the Spec session.'

$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ("workarean-h052-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $worktree = Join-Path $temporaryRoot 'worktree'
    $evidence = Join-Path $temporaryRoot 'evidence'
    $changeRoot = Join-Path $worktree 'matspec/changes/change-1'
    [IO.Directory]::CreateDirectory($changeRoot) | Out-Null
    [IO.Directory]::CreateDirectory($evidence) | Out-Null
    $paths = [pscustomobject]@{worktree=$worktree;evidence=$evidence}
    $specPath = Join-Path $changeRoot 'delta-spec.md'
    Write-MatrixText $specPath $validSpec
    $artifact = Get-MatrixStageArtifact $paths 'delta-spec'

    $exhaustedLog = Join-Path $evidence 'candidate-spec-turn-01.jsonl'
    Write-MatrixText $exhaustedLog "{`"type`":`"thread.started`",`"thread_id`":`"exhausted-spec-thread`"}`n"
    $exhaustedContext = [pscustomobject]@{experiment=[pscustomobject]@{driverConfig=[pscustomobject]@{maxTurns=1}}}
    $exhausted = Invoke-LeanSpecificationStage $exhaustedContext $paths 'unused prompt'
    Assert-LeanSelfTest ($exhausted.threadId -eq 'exhausted-spec-thread' -and $exhausted.operator.decision -eq 'EXHAUSTED') 'Spec turn exhaustion must hand off the current artifact without fabricating CONFIRM.'
    $exhaustedRecord = (Get-Content -LiteralPath (Join-Path $evidence 'operator-decisions.jsonl') | Select-Object -Last 1) | ConvertFrom-Json
    Assert-LeanSelfTest ([string]$exhaustedRecord.artifactSha256 -eq [string]$artifact.sha256 -and -not [bool]$exhaustedRecord.workflowBlocking) 'Exhausted Spec handoff must bind the current digest and remain non-blocking.'

    $script:acceptCalls = 0
    function Accept-MatrixStage {
        param($Context,$Paths,[string]$Name,[bool]$AllowFailure=$false)
        $script:acceptCalls++
        [pscustomobject]@{ok=$true;completed=$false}
    }
    $script:runtimeStage = 'implementation'
    $script:acceptCalls = 0
    Assert-LeanThrows { Invoke-LeanChangeSpecAcceptance @{} $paths 'specification-thread' $artifact 'change-1' 'base-1' } 'runtime is at implementation' 'Spec acceptance must check the actual runtime stage.'
    Assert-LeanSelfTest ($script:acceptCalls -eq 0) 'A stage mismatch must fail before invoking accept.'
    $script:runtimeStage = 'delta-spec'
    $accepted = Invoke-MatrixStageAcceptance @{} $paths 'delta-spec' 'specification-thread' 'candidate-spec' 'generation' 2 $artifact
    Assert-LeanSelfTest ($script:acceptCalls -eq 1 -and $accepted.confirmedArtifact.sha256 -eq $artifact.sha256) 'Unchanged Operator-confirmed bytes must be accepted with the same digest.'
    Write-MatrixText $specPath ($validSpec.Replace('列表命令','另一命令'))
    $script:acceptCalls = 0
    Assert-LeanThrows { Invoke-MatrixStageAcceptance @{} $paths 'delta-spec' 'specification-thread' 'candidate-spec' 'generation' 2 $artifact } 'changed after Operator confirmation' 'Spec mutation after confirmation must fail before accept.'
    Assert-LeanSelfTest ($script:acceptCalls -eq 0) 'Mutated confirmed bytes must not reach MatrixSpec accept.'

    Write-MatrixText $specPath ($validSpec.Replace('- 变更类型：modified','- 变更类型：TBD'))
    $artifact = Get-MatrixStageArtifact $paths 'delta-spec'
    $script:acceptCalls = 0
    $script:runtimeStage = 'delta-spec'
    function Accept-MatrixStage {
        param($Context,$Paths,[string]$Name,[bool]$AllowFailure=$false)
        $script:acceptCalls++
        [pscustomobject]@{ok=$true;completed=$false}
    }
    $acceptedWithFinding = Invoke-LeanChangeSpecAcceptance @{} $paths 'specification-thread' $artifact 'change-1' 'base-1'
    Assert-LeanSelfTest ($script:acceptCalls -eq 1) 'A Controller structure finding must not stop the Spec handoff.'
    Assert-LeanSelfTest (@($acceptedWithFinding.structureFindings | Where-Object { $_ -match '变更类型' }).Count -eq 1) 'A non-blocking Spec structure finding must remain recorded.'

    $specBinding = New-LeanConfirmedSpecBinding $paths $acceptedWithFinding.confirmedArtifact 'change-1' 'base-1'
    $repairedSpec = Get-Content -Raw -LiteralPath $specPath
    $productRoot = Join-Path $worktree 'src'
    [IO.Directory]::CreateDirectory($productRoot) | Out-Null
    $productFile = Join-Path $productRoot 'feature.txt'
    Write-MatrixText $productFile "green`n"
    $context = [pscustomobject]@{
        workspace=$temporaryRoot
        task=[pscustomobject]@{validation=[pscustomobject]@{focusedTests=@('exit 0');productDiffPaths=@('src')}}
    }
    $checkpoint = Write-LeanFocusedVerificationReceipt $context $paths 'logical-change-id' $specBinding
    Assert-LeanSelfTest ($checkpoint.status -eq 'green') 'Controller focused verification must produce a green checkpoint for passing commands.'
    Assert-LeanSelfTest ($checkpoint.receiptPath -eq 'matspec/changes/change-1/focused-verification.json') 'Receipt storage must follow the active Spec directory rather than the logical change ID.'
    Assert-LeanSelfTest (Test-LeanLoggedFileRead '/bin/zsh -lc "sed -n ''1,240p'' .agents/skills/matspec/SKILL.md"' '\.agents[/\\]+skills[/\\]+matspec[/\\]+SKILL\.md') 'Audit must recognize a sed-based skill read.'
    Assert-LeanSelfTest (Test-LeanLoggedFileRead '/bin/zsh -lc "sed -n ''1,260p'' matspec/changes/change-1/delta-spec.md"' 'delta-spec\.md') 'Audit must recognize a sed-based Change Spec read.'
    Assert-LeanSelfTest (Test-LeanLoggedFileRead '/bin/zsh -lc ''tee /private/tmp/spec.md < matspec/changes/change-1/delta-spec.md''' 'delta-spec\.md') 'Audit must recognize an input-redirection Change Spec read.'
    Assert-LeanSelfTest (-not (Test-LeanLoggedFileRead '/bin/zsh -lc "printf delta-spec.md"' 'delta-spec\.md')) 'Audit must not treat a path mention as a file read.'
    Assert-LeanSelfTest ([bool](Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint).passed) 'Current receipt and product projection must pass the terminal gate.'
    Write-MatrixText (Join-Path $worktree 'outside-declared-projection.txt') "unrelated`n"
    Assert-LeanSelfTest ([bool](Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint).passed) 'Files outside declared productDiffPaths must not stale focused evidence.'
    $implementationLogPath = Join-Path $evidence 'implementation-focused-tests.log'
    $implementationLog = Get-Content -Raw -LiteralPath $implementationLogPath
    Write-MatrixText $implementationLogPath 'tampered log'
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'test log' 'Focused test log mutation must invalidate the receipt.'
    Write-MatrixText $implementationLogPath $implementationLog
    $changedCommandContext = [pscustomobject]@{
        workspace=$temporaryRoot
        task=[pscustomobject]@{validation=[pscustomobject]@{focusedTests=@('exit 0','exit 0');productDiffPaths=@('src')}}
    }
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $changedCommandContext $paths 'logical-change-id' $specBinding $checkpoint } 'command set' 'A changed focused command contract must invalidate old evidence.'
    Write-MatrixText $productFile "drift`n"
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'product projection' 'Product drift must stale focused evidence.'
    Write-MatrixText $productFile "green`n"
    Write-MatrixText $specPath ($repairedSpec + "`n")
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'Change Spec changed' 'Spec drift must stale implementation and focused evidence.'
    Write-MatrixText $specPath $repairedSpec
    Add-Content -LiteralPath (Join-Path $worktree $checkpoint.receiptPath) -Value ' ' -Encoding utf8NoBOM
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'receipt changed' 'Receipt mutation must invalidate the controller checkpoint.'
    $redContext = [pscustomobject]@{
        workspace=$temporaryRoot
        task=[pscustomobject]@{validation=[pscustomobject]@{focusedTests=@('exit 7');productDiffPaths=@('src')}}
    }
    $redCheckpoint = Write-LeanFocusedVerificationReceipt $redContext $paths 'logical-change-id' $specBinding
    Assert-LeanSelfTest ($redCheckpoint.status -eq 'red') 'A failed controller test command must produce a red checkpoint.'
    $redReceipt = Assert-LeanCurrentFocusedVerification $redContext $paths 'logical-change-id' $specBinding $redCheckpoint
    Assert-LeanSelfTest (-not [bool]$redReceipt.passed) 'A current red receipt must pass evidence-integrity checks while preserving passed=false.'

    $overlayRecords = @()
    foreach ($entry in @(
        @{source='overlays/workflow.lean.yaml';destination='.matspec-cli/workflows/project.yaml'},
        @{source='overlays/delta-spec.md';destination='matspec/templates/delta-spec.md'}
    )) {
        $source = Join-Path (Join-Path $PSScriptRoot '..\..\..\packs\capabilities\matrixspec-lean-v1') $entry.source
        $destination = Join-Path $worktree $entry.destination
        [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
        Copy-Item -LiteralPath $source -Destination $destination
        $overlayRecords += [ordered]@{source=$entry.source;destination=$entry.destination;sha256=(Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash.ToLowerInvariant()}
    }
    Write-MatrixJson (Join-Path $worktree '.experiment-capability.json') ([ordered]@{overlays=$overlayRecords})
    Assert-LeanSelfTest (Assert-LeanInstalledOverlays $paths) 'Installed workflow and Change Spec overlays must match their recorded hashes.'
    Write-MatrixText (Join-Path $worktree '.matspec-cli/workflows/project.yaml') 'drift'
    Assert-LeanThrows { Assert-LeanInstalledOverlays $paths } 'overlay changed' 'Overlay drift must fail before workflow start.'
}
finally {
    if (Test-Path -LiteralPath $temporaryRoot) { Remove-Item -LiteralPath $temporaryRoot -Recurse -Force }
}

[pscustomobject]@{passed=$true;tests='prompt,change-spec,digest,thread,readiness,focused-receipt,overlay'}
