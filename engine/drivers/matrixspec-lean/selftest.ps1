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
$operatorCriteria = Get-LeanOperatorConfirmationCriteria
Assert-LeanSelfTest ($specificationPrompt.Contains($taskCanary)) 'Spec prompt must receive the frozen product request.'
Assert-LeanSelfTest (-not $implementationPrompt.Contains('TASK-CANARY')) 'Implement prompt must not receive the frozen product request.'
Assert-LeanSelfTest (-not $implementationPrompt.Contains('IMPLEMENTATION_COMPLETE')) 'Implement prompt must not expose the legacy terminal marker.'
Assert-LeanSelfTest (-not $implementationPrompt.Contains('# Frozen feature request')) 'Implement prompt must not contain a raw-task section.'
Assert-LeanSelfTest (([regex]::Matches($implementationPrompt,'MATSPEC_STAGE_READY')).Count -eq 1) 'Implement prompt must expose one readiness marker.'
Assert-LeanSelfTest ($specificationPrompt -match 'not-product-contract' -and $specificationPrompt -match 'authorized product-owner input' -and $specificationPrompt -match 'Hidden evaluator cases' -and $specificationPrompt -match 'structured JSON') 'Spec prompt must require public identity, visible verification, authorized Operator decisions, and evaluator isolation.'
Assert-LeanSelfTest ($specificationPrompt -match 'Only when you believe the Change Spec is complete' -and $specificationPrompt -match 'validate-lean-change-spec\.ps1' -and $specificationPrompt -match 'repair your own Change Spec' -and $specificationPrompt -match 'zero exit proves machine structure\s+only') 'Spec Agent must own the completion-time structural self-check and understand that it is not semantic confirmation.'
Assert-LeanSelfTest ($specificationPrompt -match 'Do not run it during preliminary product exploration') 'The structural self-check must not push preliminary Spec work toward early closure.'
Assert-LeanSelfTest ($operatorCriteria -match 'authorized private or public' -and $operatorCriteria -match 'test/evaluator failures' -and $operatorCriteria -match 'changelog decisions' -and $operatorCriteria -match 'structured verification') 'Operator criteria must allow private product authority while preserving semantic and hidden-evaluator boundaries.'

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
- 受影响合同表面或消费者：公开 CLI `list --fields` 及其 JSON stdout consumer。
- 公开名称/签名：`list --fields <field,...>`
- 修改后的有效行为：返回请求的字段且保持顺序。
- 端到端观测路径：CLI argument → list projection → JSON stdout。
- 可观察验收：输入 --fields id,name 时输出只有 id,name 且顺序相同。
- 验证：{"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":".","timeoutSeconds":10}

## 3. 必须保持不变的行为

- 除 REQ-FIELDS 明确修改外，list 的过滤和错误行为保持不变。

## 4. 跨义务语义

- REQ-FIELDS 的字段顺序以用户输入为准；未传参数时保持现有默认值。
- `show-all` 与 `cat` 的 precedence 和输出保持不变。
- CLI reference 与 changelog 都必须记录本次用户可见行为。

## 5. 决策闭合

- 开放决策：无
- 已知合同冲突：无
'@
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $validSpec 'change-1' 'base-1').Count -eq 0) 'A complete semi-fixed Change Spec must pass structural closure.'
$genericIdentitySpec = $validSpec.Replace('`list --fields <field,...>`','generic submission method')
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $genericIdentitySpec 'change-1' 'base-1').Count -eq 0) 'Controller structure checks must not pretend to decide whether a generic identity is semantically sufficient.'
$internalIdentitySpec = $validSpec.Replace('`list --fields <field,...>`','not-product-contract：the internal helper name is not public; the affected public surface is the documented CLI consumer above。')
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $internalIdentitySpec 'change-1' 'base-1').Count -eq 0) 'A concrete reason may establish that an internal name is not a product contract.'
$missingIdentityReasonSpec = $validSpec.Replace('`list --fields <field,...>`','not-product-contract：TBD')
Assert-LeanThrows { Assert-LeanChangeSpec $missingIdentityReasonSpec 'change-1' 'base-1' } '公开名称/签名' 'not-product-contract must include a real reason.'
$openDecisionSpec = $validSpec.Replace('- 开放决策：无','- 开放决策：公开提交方法名称会改变调用合同，现有公开输入无法决定。')
Assert-LeanThrows { Assert-LeanChangeSpec $openDecisionSpec 'change-1' 'base-1' } 'open decisions remain unconfirmed' 'Open product decisions may remain in the artifact but must block confirmation.'
foreach ($field in @(
    '- 受影响合同表面或消费者：公开 CLI `list --fields` 及其 JSON stdout consumer。',
    '- 公开名称/签名：`list --fields <field,...>`',
    '- 修改后的有效行为：返回请求的字段且保持顺序。',
    '- 端到端观测路径：CLI argument → list projection → JSON stdout。',
    '- 可观察验收：输入 --fields id,name 时输出只有 id,name 且顺序相同。',
    '- 验证：{"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":".","timeoutSeconds":10}'
)) {
    Assert-LeanThrows { Assert-LeanChangeSpec ($validSpec.Replace($field,'')) 'change-1' 'base-1' } 'missing|verification|公开名称/签名' "REQ field must be present: $field"
}
$invalidVerificationCases = @(
    @('- 验证：not-json','inline JSON'),
    @('- 验证：{"category":"runtime-api","argv":[],"env":{},"cwd":".","timeoutSeconds":10}','argv'),
    @('- 验证：{"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":"../outside","timeoutSeconds":10}','Unsafe'),
    @('- 验证：{"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":".","timeoutSeconds":0}','positive integer'),
    @('- 验证：{"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":".","timeoutSeconds":"10"}','positive integer'),
    @('- 验证：{"category":"runtime-api","argv":["/bin/sh","-c","false || true"],"env":{},"cwd":".","timeoutSeconds":10}','shell command-string'),
    @('- 验证：{"category":"runtime-api","argv":["cmd","/c","exit 0"],"env":{},"cwd":".","timeoutSeconds":10}','shell command-string'),
    @('- 验证：{"category":"runtime-api","argv":["pwsh","-Command","exit 0"],"env":{},"cwd":".","timeoutSeconds":10}','shell command-string')
)
foreach ($case in $invalidVerificationCases) {
    $spec = $validSpec.Replace('- 验证：{"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":".","timeoutSeconds":10}',[string]$case[0])
    Assert-LeanThrows { Assert-LeanChangeSpec $spec 'change-1' 'base-1' } ([string]$case[1]) "Invalid verification must fail before execution: $($case[0])"
}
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
$multilineFieldSpec = $validSpec.Replace('- 修改后的有效行为：返回请求的字段且保持顺序。',"- 修改后的有效行为：`n  返回请求的字段。`n  输出顺序与请求顺序保持一致。")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $multilineFieldSpec 'change-1' 'base-1').Count -eq 0) 'REQ fields must allow indented multiline prose.'
$scopeProseSpec = [regex]::Replace($validSpec,'(?s)(## 1\. 目标、范围与非目标\s*).*?(\s*## 2\. 变更义务)',"`$1`n本次目标是调整 CLI JSON 字段投影，范围只限 list consumer，其他命令明确不在范围内。`n`$2")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $scopeProseSpec 'change-1' 'base-1').Count -eq 0) 'Section prose must remain free inside the fixed semantic skeleton.'
Assert-LeanSelfTest ((Get-LeanLabeledValue @('| 变更类型 | modified |') '变更类型') -eq 'modified') 'REQ fields may use a Markdown table.'
$sharedNaSpec = [regex]::Replace($validSpec,'(?s)(## 4\. 跨义务语义\s*).*?(\s*## 5\. 决策闭合)',"`$1`nN/A：本变更只有一个 REQ，不存在跨义务共享语义。`n`$2")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $sharedNaSpec 'change-1' 'base-1').Count -eq 0) 'A reasoned cross-obligation N/A must be accepted.'
$closureTableSpec = [regex]::Replace($validSpec,'(?s)(## 5\. 决策闭合\s*).*$',"`$1`n| 项目 | 状态 |`n|---|---|`n| 开放决策 | 无 |`n| 已知合同冲突 | 无 |")
Assert-LeanSelfTest (@(Get-LeanChangeSpecFindings $closureTableSpec 'change-1' 'base-1').Count -eq 0) 'Decision closure may use a Markdown table without creating another authority.'
Assert-LeanThrows { Assert-LeanChangeSpec ($validSpec.Replace('baseRevision: base-1',"baseRevision: base-1`nauthority: second")) 'change-1' 'base-1' } 'unsupported fields' 'Extra operational authority metadata must be rejected.'
Assert-LeanThrows { Assert-LeanChangeSpec ($validSpec.Replace('- 变更类型：modified','- 变更类型：TBD')) 'change-1' 'base-1' } '变更类型' 'Incomplete REQ fields must be rejected.'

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

$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ("workarean-h0601-selftest-" + [guid]::NewGuid().ToString('N'))
try {
    $worktree = Join-Path $temporaryRoot 'worktree'
    $evidence = Join-Path $temporaryRoot 'evidence'
    $changeRoot = Join-Path $worktree 'matspec/changes/change-1'
    [IO.Directory]::CreateDirectory($changeRoot) | Out-Null
    [IO.Directory]::CreateDirectory($evidence) | Out-Null
    $paths = [pscustomobject]@{worktree=$worktree;evidence=$evidence}
    $checksRoot = Join-Path $worktree 'checks'
    [IO.Directory]::CreateDirectory($checksRoot) | Out-Null
    Write-MatrixText (Join-Path $checksRoot 'typecheck-red.ps1') "[Console]::Out.WriteLine('typecheck-out')`n[Console]::Error.WriteLine('typecheck-err')`nexit 7`n"
    $runtimeGreenScript = @'
[Console]::Out.WriteLine('runtime-out')
[Console]::Out.WriteLine("GOTOOLCHAIN=$env:GOTOOLCHAIN")
[Console]::Out.WriteLine("GOSUMDB=$env:GOSUMDB")
[Console]::Error.WriteLine('runtime-err')
exit 0
'@
    Write-MatrixText (Join-Path $checksRoot 'runtime-green.ps1') $runtimeGreenScript
    Write-MatrixText (Join-Path $checksRoot 'timeout.ps1') "Start-Sleep -Seconds 3`nexit 0`n"
    $pwshPath = (Get-Command pwsh -ErrorAction Stop).Source
    if (-not $IsWindows) {
        $preparedPython = Get-ArenaVenvPython (Join-Path $worktree '.venv')
        [IO.Directory]::CreateDirectory((Split-Path -Parent $preparedPython)) | Out-Null
        $null = New-Item -ItemType SymbolicLink -Path $preparedPython -Target $pwshPath
        Assert-LeanSelfTest ((Get-LeanVerificationExecutable 'python' $worktree $paths) -eq [IO.Path]::GetFullPath($preparedPython)) 'Bare python verification must resolve to the run-prepared virtualenv interpreter.'
    }
    $capabilityRoot = Join-Path $PSScriptRoot '..\..\..\packs\capabilities\matrixspec-lean-v1'
    $validatorSource = Join-Path $capabilityRoot 'overlays/validate-lean-change-spec.ps1'
    $validatorPath = Join-Path $worktree '.agents/skills/matspec/scripts/validate-lean-change-spec.ps1'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $validatorPath)) | Out-Null
    Copy-Item -LiteralPath $validatorSource -Destination $validatorPath
    $validSelfCheckSpec = Join-Path $changeRoot 'delta-spec-selfcheck-valid.md'
    Write-MatrixText $validSelfCheckSpec $validSpec
    $validSelfCheck = Invoke-MatrixProcess -Executable $pwshPath -Arguments @(
        '-NoProfile','-File',$validatorPath,'-SpecPath',$validSelfCheckSpec,'-ChangeId','change-1','-BaseRevision','base-1'
    ) -WorkingDirectory $worktree -StdoutPath (Join-Path $evidence 'selfcheck-valid.stdout.txt') -StderrPath (Join-Path $evidence 'selfcheck-valid.stderr.txt') -TimeoutSeconds 10
    Assert-LeanSelfTest ([int]$validSelfCheck.exitCode -eq 0 -and -not [bool]$validSelfCheck.timedOut) 'The Candidate-visible self-check must accept the fixed-label valid Change Spec.'
    $englishLabelSpec = $validSpec.
        Replace('- 变更类型：modified','- Change type: modified').
        Replace('- 受影响合同表面或消费者：公开 CLI `list --fields` 及其 JSON stdout consumer。','- Affected contract surface or consumer: public CLI `list --fields` and its JSON stdout consumer.').
        Replace('- 公开名称/签名：`list --fields <field,...>`','- Public name/signature: `list --fields <field,...>`').
        Replace('- 修改后的有效行为：返回请求的字段且保持顺序。','- Effective behavior after modification: return the requested fields in order.').
        Replace('- 端到端观测路径：CLI argument → list projection → JSON stdout。','- End-to-end observation path: CLI argument → list projection → JSON stdout.').
        Replace('- 可观察验收：输入 --fields id,name 时输出只有 id,name 且顺序相同。','- Observable acceptance: --fields id,name returns only id,name in that order.').
        Replace('- 验证：{"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":".","timeoutSeconds":10}','- Verification: {"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":".","timeoutSeconds":10}').
        Replace('- 开放决策：无','- Open decisions: none.').
        Replace('- 已知合同冲突：无','- Known contract conflicts: none.')
    $englishSelfCheckSpec = Join-Path $changeRoot 'delta-spec-selfcheck-english-labels.md'
    Write-MatrixText $englishSelfCheckSpec $englishLabelSpec
    $englishSelfCheck = Invoke-MatrixProcess -Executable $pwshPath -Arguments @(
        '-NoProfile','-File',$validatorPath,'-SpecPath',$englishSelfCheckSpec,'-ChangeId','change-1','-BaseRevision','base-1'
    ) -WorkingDirectory $worktree -StdoutPath (Join-Path $evidence 'selfcheck-english.stdout.txt') -StderrPath (Join-Path $evidence 'selfcheck-english.stderr.txt') -TimeoutSeconds 10
    $englishSelfCheckErrors = Get-Content -Raw -LiteralPath (Join-Path $evidence 'selfcheck-english.stderr.txt')
    Assert-LeanSelfTest ([int]$englishSelfCheck.exitCode -eq 1 -and -not [bool]$englishSelfCheck.timedOut) 'The Candidate-visible self-check must reject translated machine labels before Operator confirmation.'
    Assert-LeanSelfTest ($englishSelfCheckErrors -match '变更类型' -and $englishSelfCheckErrors -match '受影响合同表面或消费者' -and $englishSelfCheckErrors -match '公开名称/签名' -and $englishSelfCheckErrors -match 'verification' -and $englishSelfCheckErrors -match 'open decisions') 'The self-check must return the public structural findings needed for the Spec Agent to repair its own artifact.'
    Assert-LeanSelfTest ($englishSelfCheckErrors -notmatch 'PRIVATE-.*-CANARY') 'The Candidate-visible self-check must not expose private product material.'
    $redTypecheckJson = ([ordered]@{
        category='static-typing';argv=@($pwshPath,'-NoProfile','-File','checks/typecheck-red.ps1')
        env=[ordered]@{VISIBLE_KIND='typing'};cwd='.';timeoutSeconds=10
    } | ConvertTo-Json -Compress -Depth 8)
    $greenRuntimeJson = ([ordered]@{
        category='runtime-api';argv=@($pwshPath,'-NoProfile','-File','checks/runtime-green.ps1')
        env=[ordered]@{};cwd='.';timeoutSeconds=10
    } | ConvertTo-Json -Compress -Depth 8)
    $greenTypecheckJson = ([ordered]@{
        category='static-typing';argv=@($pwshPath,'-NoProfile','-File','checks/runtime-green.ps1')
        env=[ordered]@{VISIBLE_KIND='typing'};cwd='.';timeoutSeconds=10
    } | ConvertTo-Json -Compress -Depth 8)
    $timeoutJson = ([ordered]@{
        category='runtime-timeout';argv=@($pwshPath,'-NoProfile','-File','checks/timeout.ps1')
        env=[ordered]@{};cwd='.';timeoutSeconds=1
    } | ConvertTo-Json -Compress -Depth 8)
    $missingExecutableJson = ([ordered]@{
        category='runtime-missing';argv=@('lean-selftest-missing-executable')
        env=[ordered]@{};cwd='.';timeoutSeconds=10
    } | ConvertTo-Json -Compress -Depth 8)
    $defaultVerification = '- 验证：{"category":"runtime-api","argv":["/usr/bin/true"],"env":{},"cwd":".","timeoutSeconds":10}'
    $visibleSpec = $validSpec.Replace($defaultVerification,"- 验证：$redTypecheckJson`n- 验证：$greenRuntimeJson")
    $specPath = Join-Path $changeRoot 'delta-spec.md'
    Write-MatrixText $specPath $visibleSpec
    $artifact = Get-MatrixStageArtifact $paths 'delta-spec'

    $operatorCampaign = Join-Path $temporaryRoot 'operator-campaign'
    [IO.Directory]::CreateDirectory((Join-Path $operatorCampaign 'ground-truth')) | Out-Null
    Write-MatrixText (Join-Path $operatorCampaign 'task.md') 'PUBLIC-TASK-CANARY'
    Write-MatrixText (Join-Path $operatorCampaign 'ground-truth/operator-guide.md') 'PRIVATE-OPERATOR-GUIDE-CANARY'
    Write-MatrixText (Join-Path $operatorCampaign 'ground-truth/contract.md') 'PRIVATE-CONTRACT-CANARY'
    Write-MatrixText (Join-Path $operatorCampaign 'ground-truth/rubric.md') 'PRIVATE-RUBRIC-CANARY'
    $referenceRoot = Join-Path $temporaryRoot 'operator-reference'
    [IO.Directory]::CreateDirectory($referenceRoot) | Out-Null
    $script:capturedOperatorInvocation = $null
    function Invoke-MatrixCodexTurn {
        param(
            [string]$Worktree,[string]$CodexHome,[string]$Prompt,[string]$LogRoot,
            [string]$Actor,[int]$Turn,[string]$Model,[string]$Effort,
            [int]$TimeoutMinutes,[string]$ThreadId='',[string]$Permissions=':workspace',
            [hashtable]$RuntimeEnvironment=@{}
        )
        $script:capturedOperatorInvocation = [pscustomobject]@{worktree=$Worktree;prompt=$Prompt}
        $stdout = Join-Path $LogRoot 'operator-turn-01.jsonl'
        $events = @(
            ([ordered]@{type='thread.started';thread_id='operator-thread'} | ConvertTo-Json -Compress),
            ([ordered]@{type='item.completed';item=[ordered]@{type='agent_message';text="OPERATOR_ANSWER: Confirmed exact artifact digest.`nOPERATOR_DECISION: CONFIRM"}} | ConvertTo-Json -Compress -Depth 5)
        )
        Write-MatrixText $stdout (($events -join "`n") + "`n")
        [pscustomobject]@{
            stdoutPath=$stdout;stderrPath=(Join-Path $LogRoot 'operator-turn-01.stderr.txt')
            startedAtUtc=[DateTime]::UtcNow.ToString('o');endedAtUtc=[DateTime]::UtcNow.ToString('o')
            durationSeconds=0;exitCode=0;timedOut=$false
        }
    }
    $operatorContext = [pscustomobject]@{
        campaign=$operatorCampaign;referenceRoot=$referenceRoot
        experiment=[pscustomobject]@{model='test';reasoningEffort='low';driverConfig=[pscustomobject]@{candidateTimeoutMinutes=1}}
    }
    $operatorPaths = [pscustomobject]@{worktree=$worktree;evidence=$evidence;homeRoot=(Join-Path $temporaryRoot 'homes')}
    $script:stubFinalMessage = 'OPERATOR_QUESTION: Please confirm the completed Lean Change Spec artifact.'
    $script:stubThreadId = 'private-authority-spec-thread'
    $privateSpecification = Invoke-LeanSpecificationStage $operatorContext $operatorPaths 'CANDIDATE-PROMPT-CANARY' '' $operatorCriteria
    Assert-LeanSelfTest ($privateSpecification.operator.decision -eq 'CONFIRM' -and $privateSpecification.threadId -eq 'private-authority-spec-thread' -and $script:capturedOperatorInvocation.worktree -eq $referenceRoot) 'Lean stage must preserve the historical automatic Operator in the configured reference checkout.'
    Assert-LeanSelfTest ($script:capturedInvocation.prompt -match 'CANDIDATE-PROMPT-CANARY' -and $script:capturedInvocation.prompt -notmatch 'PRIVATE-.*-CANARY') 'Private product materials must not enter the Candidate prompt.'
    Assert-LeanSelfTest ($script:capturedOperatorInvocation.prompt -match 'PUBLIC-TASK-CANARY' -and $script:capturedOperatorInvocation.prompt -match 'PRIVATE-OPERATOR-GUIDE-CANARY' -and $script:capturedOperatorInvocation.prompt -match 'PRIVATE-CONTRACT-CANARY' -and $script:capturedOperatorInvocation.prompt -match 'PRIVATE-RUBRIC-CANARY' -and $script:capturedOperatorInvocation.prompt -match 'using the hidden\s+Ground Truth as the authority' -and $script:capturedOperatorInvocation.prompt -match 'Do not reveal code, paths, symbols' -and $script:capturedOperatorInvocation.prompt -match 'test/evaluator failures are terminal measurement') 'Lean Operator must retain historical private product authority while receiving the H0601 no-raw-hidden/evaluator boundary.'
    Assert-LeanSelfTest ([string]$privateSpecification.operator.raw -notmatch 'PRIVATE-.*-CANARY') 'Only the sanitized behavior-level Operator answer may return to the Candidate session.'

    $exhaustedLog = Join-Path $evidence 'candidate-spec-turn-01.jsonl'
    Write-MatrixText $exhaustedLog "{`"type`":`"thread.started`",`"thread_id`":`"exhausted-spec-thread`"}`n"
    $exhaustedContext = [pscustomobject]@{experiment=[pscustomobject]@{driverConfig=[pscustomobject]@{maxTurns=1}}}
    $exhausted = Invoke-LeanSpecificationStage $exhaustedContext $paths 'unused prompt'
    Assert-LeanSelfTest ($exhausted.threadId -eq 'exhausted-spec-thread' -and $exhausted.operator.decision -eq 'EXHAUSTED') 'Spec turn exhaustion must hand off the current artifact without fabricating CONFIRM.'
    $exhaustedOutcome = Get-LeanSpecificationOutcome $exhausted
    Assert-LeanSelfTest ($exhaustedOutcome.status -eq 'exhausted' -and -not $exhaustedOutcome.confirmed -and $exhaustedOutcome.workflowBlocking) 'Exhausted Spec must remain honestly unconfirmed and workflow-blocking.'
    $exhaustedRecord = (Get-Content -LiteralPath (Join-Path $evidence 'operator-decisions.jsonl') | Select-Object -Last 1) | ConvertFrom-Json
    Assert-LeanSelfTest ([string]$exhaustedRecord.artifactSha256 -eq [string]$artifact.sha256 -and [bool]$exhaustedRecord.workflowBlocking) 'Exhausted Spec evidence must bind the current digest without authorizing acceptance.'
    $continueOutcome = Get-LeanSpecificationOutcome ([pscustomobject]@{
        artifact=$artifact;operator=[pscustomobject]@{decision='CONTINUE';normalizedReason='open-decisions'}
    })
    Assert-LeanSelfTest ($continueOutcome.status -eq 'unconfirmed' -and $continueOutcome.workflowBlocking) 'CONTINUE must remain an unconfirmed workflow blocker.'
    Assert-LeanThrows { Assert-LeanRunTerminalized ([pscustomobject]@{status='specification-unconfirmed'}) } 'workflow-blocking' 'An unconfirmed Spec must fail the Run action instead of masquerading as workflow completion.'
    $confirmedOutcome = Get-LeanSpecificationOutcome ([pscustomobject]@{
        artifact=$artifact;operator=[pscustomobject]@{decision='CONFIRM'}
    })
    Assert-LeanSelfTest ($confirmedOutcome.status -eq 'confirmed' -and $confirmedOutcome.confirmed -and -not $confirmedOutcome.workflowBlocking) 'Only CONFIRM may authorize Change Spec acceptance.'
    Assert-LeanSelfTest ([string](Assert-LeanRunTerminalized ([pscustomobject]@{status='completed'})).status -eq 'completed') 'Only a completed run may pass the outer lifecycle terminalization gate.'
    $resumeCampaign = Join-Path $temporaryRoot 'resume-campaign'
    $resumeContext = [pscustomobject]@{
        campaign=$resumeCampaign
        plan=[pscustomobject]@{rows=@([pscustomobject]@{runId='run-exhausted'})}
    }
    $resumePaths = Get-MatrixRunPaths $resumeContext 'run-exhausted'
    [IO.Directory]::CreateDirectory($resumePaths.evidence) | Out-Null
    Write-MatrixJson (Join-Path $resumePaths.evidence 'state.json') ([ordered]@{status='specification-exhausted'})
    Assert-LeanThrows { Assert-LeanCampaignResumeIntent $resumeContext $false } 'partial workflow-blocking state' 'A second non-Resume Run must not skip an exhausted row and report false success.'
    Assert-LeanSelfTest (Assert-LeanCampaignResumeIntent $resumeContext $true) 'Resume may explicitly re-enter a partial workflow at its actual MatrixSpec stage.'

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
    Write-MatrixText $specPath ($visibleSpec.Replace('列表命令','另一命令'))
    $script:acceptCalls = 0
    Assert-LeanThrows { Invoke-MatrixStageAcceptance @{} $paths 'delta-spec' 'specification-thread' 'candidate-spec' 'generation' 2 $artifact } 'changed after Operator confirmation' 'Spec mutation after confirmation must fail before accept.'
    Assert-LeanSelfTest ($script:acceptCalls -eq 0) 'Mutated confirmed bytes must not reach MatrixSpec accept.'

    Write-MatrixText $specPath ($visibleSpec.Replace('- 变更类型：modified','- 变更类型：TBD'))
    $artifact = Get-MatrixStageArtifact $paths 'delta-spec'
    $script:acceptCalls = 0
    $script:runtimeStage = 'delta-spec'
    function Accept-MatrixStage {
        param($Context,$Paths,[string]$Name,[bool]$AllowFailure=$false)
        $script:acceptCalls++
        [pscustomobject]@{ok=$true;completed=$false}
    }
    Assert-LeanThrows { Invoke-LeanChangeSpecAcceptance @{} $paths 'specification-thread' $artifact 'change-1' 'base-1' } 'semantic closure is incomplete' 'A structurally incomplete Spec must not reach acceptance.'
    Assert-LeanSelfTest ($script:acceptCalls -eq 0) 'A semantic closure finding must fail before MatrixSpec accept.'

    Write-MatrixText $specPath $visibleSpec
    $artifact = Get-MatrixStageArtifact $paths 'delta-spec'
    $acceptedSpec = Invoke-LeanChangeSpecAcceptance @{} $paths 'specification-thread' $artifact 'change-1' 'base-1'
    Assert-LeanSelfTest ($script:acceptCalls -eq 1 -and @($acceptedSpec.structureFindings).Count -eq 0) 'Only a semantically closed exact artifact may be accepted.'
    $specBinding = New-LeanConfirmedSpecBinding $paths $acceptedSpec.confirmedArtifact 'change-1' 'base-1'
    $repairedSpec = Get-Content -Raw -LiteralPath $specPath
    $productRoot = Join-Path $worktree 'src'
    [IO.Directory]::CreateDirectory($productRoot) | Out-Null
    $productFile = Join-Path $productRoot 'feature.txt'
    Write-MatrixText $productFile "green`n"
    $context = [pscustomobject]@{
        workspace=$temporaryRoot
        task=[pscustomobject]@{validation=[pscustomobject]@{focusedTests=@("throw 'HIDDEN-CANARY'");productDiffPaths=@('src')}}
    }
    $checkpoint = Write-LeanFocusedVerificationReceipt $context $paths 'logical-change-id' $specBinding
    Assert-LeanSelfTest ($checkpoint.status -eq 'red') 'A failing typing command plus a passing runtime command must preserve a red visible checkpoint.'
    Assert-LeanSelfTest ($checkpoint.receiptPath -eq 'matspec/changes/change-1/focused-verification.json') 'Receipt storage must follow the active Spec directory rather than the logical change ID.'
    $receiptPath = Join-Path $worktree $checkpoint.receiptPath
    $visibleReceipt = Read-MatrixJson $receiptPath
    Assert-LeanSelfTest (@($visibleReceipt.results).Count -eq 2) 'Every Spec verification declaration must have one ordered result.'
    Assert-LeanSelfTest ([string]$visibleReceipt.results[0].category -eq 'static-typing' -and [int]$visibleReceipt.results[0].exitCode -eq 7 -and -not [bool]$visibleReceipt.results[0].timedOut) 'Typing evidence must retain its own real failure.'
    Assert-LeanSelfTest ([string]$visibleReceipt.results[1].category -eq 'runtime-api' -and [int]$visibleReceipt.results[1].exitCode -eq 0) 'A later runtime success must not mask an earlier typing failure.'
    $receiptText = Get-Content -Raw -LiteralPath $receiptPath
    Assert-LeanSelfTest ($receiptText -notmatch 'HIDDEN-CANARY') 'task.validation.focusedTests must not enter Candidate-visible verification evidence.'
    $typingStdoutPath = Join-Path $evidence ([string]$visibleReceipt.results[0].stdout.path)
    $typingStderrPath = Join-Path $evidence ([string]$visibleReceipt.results[0].stderr.path)
    $runtimeStdoutPath = Join-Path $evidence ([string]$visibleReceipt.results[1].stdout.path)
    Assert-LeanSelfTest ((Get-Content -Raw -LiteralPath $typingStdoutPath) -match 'typecheck-out' -and (Get-Content -Raw -LiteralPath $typingStderrPath) -match 'typecheck-err') 'stdout and stderr must be captured independently.'
    Assert-LeanSelfTest ((Get-Content -Raw -LiteralPath $runtimeStdoutPath) -match '(?m)^GOTOOLCHAIN=local$' -and (Get-Content -Raw -LiteralPath $runtimeStdoutPath) -match '(?m)^GOSUMDB=off$') 'Visible verification must reuse the prepared host Go runtime and caches without network-dependent toolchain or sumdb resolution.'
    Assert-LeanSelfTest ([long]$visibleReceipt.results[0].stdout.bytes -eq (Get-Item -LiteralPath $typingStdoutPath).Length -and [string]$visibleReceipt.results[0].stdout.sha256 -eq (Get-FileHash -LiteralPath $typingStdoutPath -Algorithm SHA256).Hash.ToLowerInvariant()) 'Per-item stdout bytes and hash must be auditable.'
    Assert-LeanSelfTest (Test-LeanLoggedFileRead '/bin/zsh -lc "sed -n ''1,240p'' .agents/skills/matspec/SKILL.md"' '\.agents[/\\]+skills[/\\]+matspec[/\\]+SKILL\.md') 'Audit must recognize a sed-based skill read.'
    Assert-LeanSelfTest (Test-LeanLoggedFileRead '/bin/zsh -lc "sed -n ''1,260p'' matspec/changes/change-1/delta-spec.md"' 'delta-spec\.md') 'Audit must recognize a sed-based Change Spec read.'
    Assert-LeanSelfTest (Test-LeanLoggedFileRead '/bin/zsh -lc ''tee /private/tmp/spec.md < matspec/changes/change-1/delta-spec.md''' 'delta-spec\.md') 'Audit must recognize an input-redirection Change Spec read.'
    Assert-LeanSelfTest (-not (Test-LeanLoggedFileRead '/bin/zsh -lc "printf delta-spec.md"' 'delta-spec\.md')) 'Audit must not treat a path mention as a file read.'
    $currentRedReceipt = Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint
    Assert-LeanSelfTest (-not [bool]$currentRedReceipt.passed) 'A complete current red receipt must pass integrity checks while preserving productVerification=failed.'
    Write-MatrixText (Join-Path $worktree 'outside-declared-projection.txt') "unrelated`n"
    Assert-LeanSelfTest (-not [bool](Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint).passed) 'Files outside productDiffPaths must not stale visible evidence.'
    $typingStdout = Get-Content -Raw -LiteralPath $typingStdoutPath
    Write-MatrixText $typingStdoutPath 'tampered stdout'
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'stdout evidence' 'Per-item stdout mutation must invalidate the receipt.'
    Write-MatrixText $typingStdoutPath $typingStdout
    $typingStderr = Get-Content -Raw -LiteralPath $typingStderrPath
    Write-MatrixText $typingStderrPath 'tampered stderr'
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'stderr evidence' 'Per-item stderr mutation must invalidate the receipt.'
    Write-MatrixText $typingStderrPath $typingStderr
    Write-MatrixText $productFile "drift`n"
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'product projection' 'Product drift must stale focused evidence.'
    Write-MatrixText $productFile "green`n"
    Write-MatrixText $specPath ($repairedSpec + "`n")
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'Change Spec changed' 'Spec drift must stale implementation and focused evidence.'
    Write-MatrixText $specPath $repairedSpec
    Add-Content -LiteralPath $receiptPath -Value ' ' -Encoding utf8NoBOM
    Assert-LeanThrows { Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $specBinding $checkpoint } 'receipt changed' 'Receipt mutation must invalidate the controller checkpoint.'

    $greenSpec = $validSpec.Replace($defaultVerification,"- 验证：$greenTypecheckJson`n- 验证：$greenRuntimeJson")
    Write-MatrixText $specPath $greenSpec
    $greenArtifact = Get-MatrixStageArtifact $paths 'delta-spec'
    $greenBinding = New-LeanConfirmedSpecBinding $paths $greenArtifact 'change-1' 'base-1'
    $greenCheckpoint = Write-LeanFocusedVerificationReceipt $context $paths 'logical-change-id' $greenBinding
    Assert-LeanSelfTest ($greenCheckpoint.status -eq 'green' -and [bool](Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $greenBinding $greenCheckpoint).passed) 'All independent visible commands green must produce current productVerification=passed evidence.'

    $startFailureSpec = $validSpec.Replace($defaultVerification,"- 验证：$missingExecutableJson`n- 验证：$greenRuntimeJson")
    Write-MatrixText $specPath $startFailureSpec
    $startFailureArtifact = Get-MatrixStageArtifact $paths 'delta-spec'
    $startFailureBinding = New-LeanConfirmedSpecBinding $paths $startFailureArtifact 'change-1' 'base-1'
    $startFailureCheckpoint = Write-LeanFocusedVerificationReceipt $context $paths 'logical-change-id' $startFailureBinding
    $startFailureReceipt = Read-MatrixJson (Join-Path $worktree ([string]$startFailureCheckpoint.receiptPath))
    Assert-LeanSelfTest ($startFailureCheckpoint.status -eq 'red' -and @($startFailureReceipt.results).Count -eq 2 -and
        -not [bool]$startFailureReceipt.results[0].started -and [int]$startFailureReceipt.results[0].exitCode -eq 127 -and
        -not [string]::IsNullOrWhiteSpace([string]$startFailureReceipt.results[0].startError) -and
        [bool]$startFailureReceipt.results[1].started -and [int]$startFailureReceipt.results[1].exitCode -eq 0) 'A missing executable must become one auditable red result without preventing later declarations from running.'
    Assert-LeanSelfTest (-not [bool](Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $startFailureBinding $startFailureCheckpoint).passed) 'A complete current process-start failure receipt must remain valid and product-red.'

    $timeoutSpec = $validSpec.Replace($defaultVerification,"- 验证：$timeoutJson")
    Write-MatrixText $specPath $timeoutSpec
    $timeoutArtifact = Get-MatrixStageArtifact $paths 'delta-spec'
    $timeoutBinding = New-LeanConfirmedSpecBinding $paths $timeoutArtifact 'change-1' 'base-1'
    $timeoutCheckpoint = Write-LeanFocusedVerificationReceipt $context $paths 'logical-change-id' $timeoutBinding
    $timeoutReceipt = Assert-LeanCurrentFocusedVerification $context $paths 'logical-change-id' $timeoutBinding $timeoutCheckpoint
    Assert-LeanSelfTest ($timeoutCheckpoint.status -eq 'red' -and [bool]$timeoutReceipt.results[0].timedOut -and -not [bool]$timeoutReceipt.passed) 'Declared timeoutSeconds must be enforced and recorded as honest red evidence.'

    $overlayRecords = @()
    foreach ($entry in @(
        @{source='overlays/workflow.lean.yaml';destination='.matspec-cli/workflows/project.yaml'},
        @{source='overlays/delta-spec.md';destination='matspec/templates/delta-spec.md'},
        @{source='overlays/validate-lean-change-spec.ps1';destination='.agents/skills/matspec/scripts/validate-lean-change-spec.ps1'}
    )) {
        $source = Join-Path $capabilityRoot $entry.source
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
