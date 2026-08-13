Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-LeanSpecificationPrompt([string]$Task,[string]$ChangeId,[string]$BaseRevision) {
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

Write only the delta-spec.md path returned by MatSpec. Use the installed
semi-fixed Change Spec template. The exact metadata values are:

- changeId: $ChangeId
- baseRevision: $BaseRevision

Every changed obligation must use a unique REQ-* block. Identify the affected
public surface or consumer and give its exact public name/signature. If a
specific implementation name is genuinely outside the product contract, write
not-product-contract: <repository-supported reason> while still identifying
the affected public surface or consumer. State the effective behavior,
end-to-end observation path, and observable acceptance.

Every REQ must declare at least one Candidate-visible verification command in
the template's structured JSON form. Use argv/env/cwd/timeoutSeconds, not a
free-form shell command. Do not use shell command-string entry modes such as
sh -c, cmd /c, or pwsh -Command; direct pwsh -File is allowed. Keep
adjacent preserved behavior in its existing section. In the shared semantics section, state the applicable defaults,
ordering, precedence/conflict, failure/fallback, docs, and changelog decisions
that can change implementation; do not manufacture N/A rows or a matrix.

Keep internal design, patch structure, tasks, and development order out of the
product contract. Do not create proposal, design, tasks, validation, review, or
full-spec documents. Do not accept the stage.

Use only the frozen request, authorized product-owner input returned by the
Operator, and public behavior or repository facts visible in this checkout to
close product decisions. The Operator may derive its behavior-level answer from
experiment-authorized private product materials; do not ask for or expose those
raw materials. Hidden evaluator cases, hidden test failures, Judge-only oracles,
and reference-only implementation symbols must never be copied into the Change
Spec. If the authorized product sources do not determine a decision that can
change implementation, record it as open and ask the Operator; do not write
开放决策：无.

When the complete artifact has no open product decision or known contract
conflict, request product-owner confirmation with exactly:
OPERATOR_QUESTION: Please confirm the completed Lean Change Spec artifact.

# Frozen feature request

$Task
"@
}

function New-LeanImplementationPrompt([string]$ChangeId,[string]$DeltaSpecPath,[string]$DeltaSpecSha256) {
    @"
Use `$matspec to execute only the current Lean implementation stage for $ChangeId.

This is a fresh implementation session in a controlled, sealed checkout.
First read `.agents/skills/matspec/SKILL.md`, then run `matspec go --json` and
follow the returned implementation stage contract. Do not browse, use the
network, read Git history, inspect hidden evaluation assets, or access sibling
runs.

The sole operational product contract is the confirmed Change Spec at:
$DeltaSpecPath

Its controller-confirmed SHA-256 is:
$DeltaSpecSha256

Read that file exactly once, derive a compact REQ-* checklist in working memory,
and implement it directly in the current repository. Do not read the frozen
feature request, a full Spec, Proposal, Design, Tasks, Spec/Operator transcripts,
or other change documents. Repository code and tests are current facts and the
implementation surface; they are not a second product contract.

Choose the internal design and work order yourself. Develop and add useful
tests. The Controller will run every Candidate-visible structured verification
declaration from the confirmed Change Spec independently; do not replace those
commands with task validation hooks or hidden checks. You may run the same
visible commands while developing. Do not call `matspec implement`; Lean has no
tasks.md. Do not use subagents or collaboration tools. Do not accept or archive
the change; the controller owns those transitions.

Before finishing, check every REQ-* item against the resulting product code and
tests. End with exactly:
MATSPEC_STAGE_READY
"@
}

function Get-LeanOperatorConfirmationCriteria {
    @"
For this Lean stage, experiment-authorized private product materials may supply
behavior-level product-owner decisions. Answer Candidate clarification from
that authority without revealing raw private text, paths, implementation
symbols, tests, evaluator cases, rubric details, or Judge-only oracles. Hidden
test/evaluator failures are terminal measurement, never Spec or repair input.
A decision is closed by the frozen request, authorized private or public
product-owner input, or public behavior/repository facts. A reference-only
implementation choice is not a product decision unless the product authority
explicitly requires its observable behavior. If these sources do not determine
a decision that can change implementation, return CONTINUE and keep it open.

Evaluate all seven semantic questions against the exact
artifact bytes and SHA-256 shown above:
1. Does every affected public surface or consumer have an exact identity, such
   as a public API name/signature, or a true not-product-contract reason?
2. Does every affected surface state its complete effective behavior?
3. Are affected adjacent behaviors that must remain unchanged explicit rather
   than hidden behind a generic "everything else is unchanged" statement?
4. Are applicable default, ordering, precedence/conflict, failure/fallback,
   docs, and changelog decisions that can change implementation explicit?
5. Does every unique REQ bind a decidable observable result and the necessary
   end-to-end observation path?
6. Does every REQ declare Candidate-visible structured verification whose
   category and command genuinely test its stated acceptance?
7. Is there one internally consistent contract, explicit non-goals, no open
   decision, and no known conflict?

Return CONTINUE with all concrete corrections if any answer is no. Return CONFIRM
only for the exact digest shown above. On CONFIRM, the OPERATOR_ANSWER must only
state `Confirmed exact artifact digest.` and must not restate product behavior.
"@
}

function Get-LeanSectionRange([string[]]$Lines,[string]$HeadingPattern) {
    $matches = @(for ($index = 0; $index -lt $Lines.Count; $index++) {
        if ($Lines[$index] -match $HeadingPattern) { $index }
    })
    if ($matches.Count -ne 1) { return $null }
    $start = [int]$matches[0]
    $end = $Lines.Count
    for ($index = $start + 1; $index -lt $Lines.Count; $index++) {
        if ($Lines[$index] -match '^ {0,3}##\s+') { $end = $index; break }
    }
    $body = if ($start + 1 -lt $end) { @($Lines[($start + 1)..($end - 1)]) } else { @() }
    [pscustomobject]@{start=$start;end=$end;body=$body}
}

function Get-LeanLabeledValue([string[]]$Lines,[string]$Label) {
    $escaped = [regex]::Escape($Label)
    $patterns = @(
        ('^\s*-\s*(?:\*\*)?' + $escaped + '(?:\*\*)?\s*[：:]\s*(.*?)\s*$')
        ('^\s*(?:\*\*)?' + $escaped + '(?:\*\*)?\s*[：:]\s*(.*?)\s*$')
        ('^\s*\|\s*(?:\*\*)?' + $escaped + '(?:\*\*)?\s*\|\s*(.*?)\s*\|\s*$')
    )
    $values = @()
    for ($index = 0; $index -lt $Lines.Count; $index++) {
        foreach ($pattern in $patterns) {
            $match = [regex]::Match($Lines[$index],$pattern)
            if (-not $match.Success) { continue }
            $value = $match.Groups[1].Value.Trim()
            if (-not $value -and $pattern -notmatch '\\\|') {
                $continuation = [Collections.Generic.List[string]]::new()
                for ($next = $index + 1; $next -lt $Lines.Count; $next++) {
                    if ([string]::IsNullOrWhiteSpace($Lines[$next])) { continue }
                    if ($Lines[$next] -notmatch '^\s{2,}\S') { break }
                    $continuation.Add($Lines[$next].Trim())
                }
                $value = ($continuation -join "`n").Trim()
            }
            $values += $value
            break
        }
    }
    if ($values.Count -ne 1) { return $null }
    [string]$values[0]
}

function Test-LeanConcreteValue([string]$Value) {
    -not [string]::IsNullOrWhiteSpace($Value) -and
        $Value -notmatch '^\s*<[^>]+>\s*$|(?i)\b(?:TBD|TODO)\b|待定|待补充'
}

function Test-LeanPublicNameSignature([string]$Value) {
    if (-not (Test-LeanConcreteValue $Value)) { return $false }
    if ($Value -notmatch '^not-product-contract\s*[：:]') { return $true }
    $reason = [regex]::Match($Value,'^not-product-contract\s*[：:]\s*(.+)$').Groups[1].Value
    Test-LeanConcreteValue $reason
}

function Get-LeanRequirementBlocks([string]$Content) {
    $lines = @($Content -split '\r?\n')
    $section = Get-LeanSectionRange $lines '^ {0,3}##\s+2\.\s+变更义务\s*$'
    if ($null -eq $section) { throw 'Lean Change Spec has no unique requirement section.' }
    $requirementLines = @($section.body)
    $headers = @()
    for ($index = 0; $index -lt $requirementLines.Count; $index++) {
        $match = [regex]::Match($requirementLines[$index],'^ {0,3}###\s+(REQ-[A-Za-z0-9][A-Za-z0-9._-]*)\s*$')
        if ($match.Success) { $headers += [pscustomobject]@{id=$match.Groups[1].Value;index=$index} }
    }
    $blocks = for ($headerIndex = 0; $headerIndex -lt $headers.Count; $headerIndex++) {
        $start = [int]$headers[$headerIndex].index + 1
        $end = if ($headerIndex + 1 -lt $headers.Count) { [int]$headers[$headerIndex + 1].index } else { $requirementLines.Count }
        [pscustomobject][ordered]@{
            id=[string]$headers[$headerIndex].id
            body=if ($start -lt $end) { @($requirementLines[$start..($end - 1)]) } else { @() }
        }
    }
    @($blocks)
}

function Assert-LeanVerificationCommandMode([string[]]$Argv,[string]$RequirementId,[int]$Index) {
    $executable = [IO.Path]::GetFileName(([string]$Argv[0]).Replace('\\','/')).ToLowerInvariant()
    $arguments = @($Argv | Select-Object -Skip 1)
    $usesShellCommand =
        ($executable -in @('sh','bash','zsh','fish') -and $arguments.Count -gt 0 -and $arguments[0] -eq '-c') -or
        ($executable -in @('cmd','cmd.exe') -and $arguments.Count -gt 0 -and $arguments[0] -eq '/c') -or
        ($executable -in @('powershell','powershell.exe','pwsh','pwsh.exe') -and
            @($arguments | Where-Object { $_ -in @('-c','-command','-encodedcommand','-enc') }).Count -gt 0)
    if ($usesShellCommand) { throw "$RequirementId verification $Index uses a forbidden shell command-string mode." }
}

function ConvertFrom-LeanVerificationJson([string]$Json,[string]$RequirementId,[int]$Index) {
    try { $declaration = $Json | ConvertFrom-Json -ErrorAction Stop }
    catch { throw "$RequirementId verification $Index is not valid JSON: $($_.Exception.Message)" }
    if ($null -eq $declaration -or $declaration -is [Array] -or $declaration -is [string] -or $declaration -is [ValueType]) {
        throw "$RequirementId verification $Index must be a JSON object."
    }
    $required = @('category','argv','env','cwd','timeoutSeconds')
    $names = @($declaration.PSObject.Properties.Name)
    $missing = @($required | Where-Object { $_ -notin $names })
    $extra = @($names | Where-Object { $_ -notin $required })
    if ($missing.Count -or $extra.Count) {
        throw "$RequirementId verification $Index must contain exactly category, argv, env, cwd, and timeoutSeconds."
    }
    if ($declaration.category -isnot [string]) { throw "$RequirementId verification $Index category must be a string." }
    $category = [string]$declaration.category
    if (-not (Test-LeanConcreteValue $category)) { throw "$RequirementId verification $Index has an empty category." }
    if ($declaration.argv -is [string] -or $declaration.argv -isnot [Collections.IEnumerable]) {
        throw "$RequirementId verification $Index argv must be a JSON string array."
    }
    $argv = @($declaration.argv)
    if (-not $argv.Count -or @($argv | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace([string]$_) }).Count) {
        throw "$RequirementId verification $Index argv must be a non-empty JSON string array."
    }
    if ($null -eq $declaration.env -or $declaration.env -is [Array] -or $declaration.env -is [string] -or $declaration.env -is [ValueType]) {
        throw "$RequirementId verification $Index env must be a JSON object with string values."
    }
    $environment = [ordered]@{}
    foreach ($property in @($declaration.env.PSObject.Properties | Sort-Object Name -CaseSensitive)) {
        if ($property.Value -isnot [string]) { throw "$RequirementId verification $Index env values must be strings." }
        $environment[[string]$property.Name] = [string]$property.Value
    }
    if ($declaration.cwd -isnot [string]) { throw "$RequirementId verification $Index cwd must be a string." }
    $cwd = Get-LeanSafeRelativePath ([string]$declaration.cwd)
    if ($declaration.timeoutSeconds -is [string] -or $declaration.timeoutSeconds -is [bool] -or $declaration.timeoutSeconds -isnot [ValueType]) {
        throw "$RequirementId verification $Index timeoutSeconds must be a positive integer."
    }
    try { $timeoutSeconds = [int]$declaration.timeoutSeconds }
    catch { throw "$RequirementId verification $Index timeoutSeconds must be a positive integer." }
    if ($timeoutSeconds -le 0 -or [double]$declaration.timeoutSeconds -ne [double]$timeoutSeconds) {
        throw "$RequirementId verification $Index timeoutSeconds must be a positive integer."
    }
    Assert-LeanVerificationCommandMode $argv $RequirementId $Index
    [pscustomobject][ordered]@{
        requirementId=$RequirementId
        sequence=$Index
        category=$category
        argv=@($argv | ForEach-Object { [string]$_ })
        env=[pscustomobject]$environment
        cwd=$cwd
        timeoutSeconds=$timeoutSeconds
    }
}

function Get-LeanVerificationDeclarations([string]$Content) {
    $declarations = [Collections.Generic.List[object]]::new()
    foreach ($block in @(Get-LeanRequirementBlocks $Content)) {
        $verificationLines = @($block.body | Where-Object { $_ -match '^\s*-\s*验证\s*[：:]' })
        if (-not $verificationLines.Count) { throw "$($block.id) must declare at least one verification command." }
        for ($index = 0; $index -lt $verificationLines.Count; $index++) {
            $match = [regex]::Match($verificationLines[$index],'^\s*-\s*验证\s*[：:]\s*(\{.*\})\s*$')
            if (-not $match.Success) { throw "$($block.id) verification $($index + 1) must be one inline JSON object." }
            $declarations.Add((ConvertFrom-LeanVerificationJson $match.Groups[1].Value ([string]$block.id) ($index + 1)))
        }
    }
    @($declarations)
}

function Get-LeanChangeSpecFindings([string]$Content,[string]$ChangeId,[string]$BaseRevision) {
    $findings = [Collections.Generic.List[string]]::new()
    $front = [regex]::Match($Content,'(?s)\A---\s*\r?\n(?<body>.*?)\r?\n---\s*(?:\r?\n|$)')
    if (-not $front.Success) {
        $findings.Add('metadata: missing YAML front matter')
    }
    else {
        $metadataLines = @($front.Groups['body'].Value -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $metadata = [ordered]@{}
        $metadataKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($line in $metadataLines) {
            $match = [regex]::Match($line,'^\s*([A-Za-z][A-Za-z0-9]*)\s*:\s*(.+?)\s*$')
            if (-not $match.Success) { $findings.Add("metadata: invalid line '$line'"); continue }
            $key = $match.Groups[1].Value
            if (-not $metadataKeys.Add($key)) { $findings.Add("metadata: duplicate $key"); continue }
            $metadata[$key] = $match.Groups[2].Value
        }
        $unexpected = @($metadata.Keys | Where-Object { $_ -notin @('changeId','baseRevision') })
        if ($unexpected.Count) { $findings.Add("metadata: unsupported fields $($unexpected -join ', ')") }
        if (@($metadata.Keys).Count -ne 2) { $findings.Add('metadata: exactly changeId and baseRevision are required') }
        if ([string]$metadata.changeId -ne $ChangeId) { $findings.Add('metadata: changeId does not match the controller value') }
        if ([string]$metadata.baseRevision -ne $BaseRevision) { $findings.Add('metadata: baseRevision does not match the controller value') }
    }

    $lines = @($Content -split '\r?\n')
    $documentHeadings = @($lines | ForEach-Object {
        $match = [regex]::Match($_,'^ {0,3}#\s+(.+?)\s*$')
        if ($match.Success) { $match.Groups[1].Value }
    })
    if (($documentHeadings | ConvertTo-Json -Compress) -ne (@('Change Spec') | ConvertTo-Json -Compress)) {
        $findings.Add('sections: exactly one # Change Spec document heading is required')
    }
    $patterns = @(
        '^ {0,3}##\s+1\.\s+目标、范围与非目标\s*$',
        '^ {0,3}##\s+2\.\s+变更义务\s*$',
        '^ {0,3}##\s+3\.\s+必须保持不变的行为\s*$',
        '^ {0,3}##\s+4\.\s+跨义务语义\s*$',
        '^ {0,3}##\s+5\.\s+决策闭合\s*$'
    )
    $actualHeadings = @($lines | ForEach-Object {
        $match = [regex]::Match($_,'^ {0,3}##\s+(.+?)\s*$')
        if ($match.Success) { $match.Groups[1].Value }
    })
    $expectedHeadings = @('1. 目标、范围与非目标','2. 变更义务','3. 必须保持不变的行为','4. 跨义务语义','5. 决策闭合')
    if (($actualHeadings | ConvertTo-Json -Compress) -ne ($expectedHeadings | ConvertTo-Json -Compress)) {
        $findings.Add('sections: only the five fixed semantic sections are allowed')
    }
    $sections = @($patterns | ForEach-Object { Get-LeanSectionRange $lines $_ })
    if (@($sections | Where-Object { $null -eq $_ }).Count) {
        $findings.Add('sections: all five fixed semantic sections must appear exactly once')
        return @($findings)
    }
    for ($index = 1; $index -lt $sections.Count; $index++) {
        if ([int]$sections[$index].start -le [int]$sections[$index - 1].start) {
            $findings.Add('sections: semantic sections are out of order')
            break
        }
    }

    $scope = (@($sections[0].body | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n").Trim()
    if (-not $scope) { $findings.Add('scope: goal, affected scope, and non-goals must not be empty') }

    $requirementLines = @($sections[1].body)
    $headers = @()
    for ($index = 0; $index -lt $requirementLines.Count; $index++) {
        $match = [regex]::Match($requirementLines[$index],'^ {0,3}###\s+(REQ-[A-Za-z0-9][A-Za-z0-9._-]*)\s*$')
        if ($match.Success) { $headers += [pscustomobject]@{id=$match.Groups[1].Value;index=$index} }
    }
    if (-not $headers.Count) { $findings.Add('requirements: at least one REQ-* block is required') }
    $duplicates = @($headers | Group-Object id | Where-Object Count -gt 1)
    foreach ($duplicate in $duplicates) { $findings.Add("requirements: duplicate $($duplicate.Name)") }
    for ($headerIndex = 0; $headerIndex -lt $headers.Count; $headerIndex++) {
        $start = [int]$headers[$headerIndex].index + 1
        $end = if ($headerIndex + 1 -lt $headers.Count) { [int]$headers[$headerIndex + 1].index } else { $requirementLines.Count }
        $body = if ($start -lt $end) { @($requirementLines[$start..($end - 1)]) } else { @() }
        $id = [string]$headers[$headerIndex].id
        $kind = Get-LeanLabeledValue $body '变更类型'
        if ($kind -notin @('added','modified','removed')) { $findings.Add("${id}: 变更类型 must be added, modified, or removed") }
        foreach ($label in @('受影响合同表面或消费者','修改后的有效行为','端到端观测路径','可观察验收')) {
            $value = Get-LeanLabeledValue $body $label
            if (-not (Test-LeanConcreteValue $value)) { $findings.Add("${id}: missing concrete $label") }
        }
        $publicNameSignature = Get-LeanLabeledValue $body '公开名称/签名'
        if (-not (Test-LeanPublicNameSignature $publicNameSignature)) {
            $findings.Add("${id}: 公开名称/签名 must be concrete or not-product-contract with a reason")
        }
    }
    try { $null = Get-LeanVerificationDeclarations $Content }
    catch { $findings.Add("verification: $($_.Exception.Message)") }

    $preserved = (@($sections[2].body | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n").Trim()
    if (-not $preserved) { $findings.Add('preserved: section must not be empty') }
    elseif ($preserved -match '^(?i)\s*(?:无|N/A)\s*$') { $findings.Add('preserved: N/A requires a reason') }

    $shared = (@($sections[3].body | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n").Trim()
    if (-not $shared) { $findings.Add('shared-semantics: section must not be empty') }

    $closure = @($sections[4].body | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim() })
    $openDecisions = Get-LeanLabeledValue $closure '开放决策'
    $knownConflicts = Get-LeanLabeledValue $closure '已知合同冲突'
    if ($openDecisions -ne '无') {
        $findings.Add('closure: open decisions remain unconfirmed; keep the artifact but do not accept it')
    }
    if ($knownConflicts -ne '无') {
        $findings.Add('closure: known contract conflicts remain unconfirmed; keep the artifact but do not accept it')
    }
    @($findings)
}

function Assert-LeanChangeSpec([string]$Content,[string]$ChangeId,[string]$BaseRevision) {
    $findings = @(Get-LeanChangeSpecFindings $Content $ChangeId $BaseRevision)
    if ($findings.Count) { throw "Lean Change Spec structure is incomplete:`n- $($findings -join "`n- ")" }
    $true
}

function Assert-LeanChangeSpecArtifact($Artifact,[string]$ChangeId,[string]$BaseRevision) {
    Assert-LeanChangeSpec ([string]$Artifact.content) $ChangeId $BaseRevision
}

function Invoke-LeanSpecificationStage {
    param(
        $Context,$Paths,[string]$Prompt,[string]$ThreadId='',[string]$OperatorCriteria=''
    )
    try {
        return Invoke-MatrixDocumentStage $Context $Paths 'delta-spec' 'candidate-spec' 'generation' $Prompt $ThreadId $OperatorCriteria
    }
    catch {
        if ($_.Exception.Message -notmatch '^MatrixSpec run exceeded \d+ candidate turns\.$') { throw }

        $artifact = Get-MatrixStageArtifact $Paths 'delta-spec'
        if ($null -eq $artifact) { throw 'Lean cannot continue after Spec turn exhaustion without a Change Spec artifact.' }
        $specLogs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-spec-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $summary = Get-MatrixLogSummary $specLogs
        $thread = if ([string]::IsNullOrWhiteSpace($ThreadId)) { [string]$summary.threadId } else { $ThreadId }
        if ([string]::IsNullOrWhiteSpace($thread)) { throw 'Lean cannot continue after Spec turn exhaustion without the Spec thread identity.' }

        $decisionPath = Join-Path $Paths.evidence 'operator-decisions.jsonl'
        $existingHandoff = @()
        if (Test-Path -LiteralPath $decisionPath -PathType Leaf) {
            foreach ($line in Get-Content -LiteralPath $decisionPath) {
                try {
                    $record = $line | ConvertFrom-Json
                    if ([string]$record.stage -eq 'delta-spec' -and [string]$record.decision -eq 'EXHAUSTED' -and
                        [string]$record.artifactSha256 -eq [string]$artifact.sha256) { $existingHandoff += $record }
                }
                catch { }
            }
        }
        if ($existingHandoff.Count -eq 0) {
            ([ordered]@{
                timestampUtc=[DateTime]::UtcNow.ToString('o');stage='delta-spec';actor='candidate-spec'
                candidateTurn=$specLogs.Count;decision='EXHAUSTED';artifactExists=$true
                artifactPath=[string]$artifact.relativePath;artifactSha256=[string]$artifact.sha256
                rawDecision='CONTINUE';normalizedReason='max-turns-exhausted';workflowBlocking=$true
            } | ConvertTo-Json -Compress) | Add-Content -LiteralPath $decisionPath -Encoding utf8NoBOM
        }
        [pscustomobject]@{
            threadId=$thread;artifact=$artifact
            operator=[pscustomobject]@{decision='EXHAUSTED';rawDecision='CONTINUE';normalizedReason='max-turns-exhausted';workflowBlocking=$true}
        }
    }
}

function Get-LeanSpecificationOutcome($Specification) {
    $operator = Get-MatrixValue $Specification 'operator' $null
    $decision = [string](Get-MatrixValue $operator 'decision' '')
    $artifact = Get-MatrixValue $Specification 'artifact' $null
    $confirmed = $decision -eq 'CONFIRM'
    $status = if ($confirmed) { 'confirmed' } elseif ($decision -eq 'EXHAUSTED') { 'exhausted' } else { 'unconfirmed' }
    [pscustomobject]@{
        status=$status
        decision=$decision
        confirmed=$confirmed
        workflowBlocking=(-not $confirmed)
        artifactPath=if ($null -eq $artifact) { $null } else { [string](Get-MatrixValue $artifact 'relativePath' '') }
        artifactSha256=if ($null -eq $artifact) { $null } else { [string](Get-MatrixValue $artifact 'sha256' '') }
        normalizedReason=[string](Get-MatrixValue $operator 'normalizedReason' '')
    }
}

function Assert-LeanRunTerminalized($Run) {
    $status = [string](Get-MatrixValue $Run 'status' '')
    if ($status -ne 'completed') { throw "Lean run remains workflow-blocking at status '$status'." }
    $Run
}

function Assert-LeanCampaignResumeIntent($Context,[bool]$Resume) {
    if ($Resume) { return $true }
    $partialRunIds = [Collections.Generic.List[string]]::new()
    foreach ($row in @($Context.plan.rows)) {
        $paths = Get-MatrixRunPaths $Context ([string]$row.runId)
        $statePath = Join-Path $paths.evidence 'state.json'
        if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { continue }
        $state = Read-MatrixJson $statePath
        if ([string]$state.status -ne 'completed') { $partialRunIds.Add([string]$row.runId) }
    }
    if ($partialRunIds.Count) {
        throw "Lean campaign has partial workflow-blocking state for $($partialRunIds -join ', '); pass -Resume."
    }
    $true
}

function Assert-LeanStageBeforeAccept([string]$ExpectedStage,[int]$Attempt,$Context,$Paths) {
    Assert-LeanRuntimeStage $Context $Paths $ExpectedStage "pre-accept-$ExpectedStage-$Attempt"
}

function Invoke-LeanChangeSpecAcceptance {
    param($Context,$Paths,[string]$ThreadId,$Artifact,[string]$ChangeId,[string]$BaseRevision,[int]$MaxRepairs=2)
    if ($null -eq $Artifact) { throw 'Lean Change Spec is missing after Operator confirmation.' }
    $findings = @(Get-LeanChangeSpecFindings ([string]$Artifact.content) $ChangeId $BaseRevision)
    if ($findings.Count) {
        throw "Lean Change Spec cannot be accepted while semantic closure is incomplete:`n- $($findings -join "`n- ")"
    }
    $accepted = Invoke-MatrixStageAcceptance $Context $Paths 'delta-spec' $ThreadId 'candidate-spec' 'generation' `
        -MaxRepairs 0 -ConfirmedArtifact $Artifact -OperatorCriteria (Get-LeanOperatorConfirmationCriteria) `
        -PreAcceptValidatorName 'Assert-LeanStageBeforeAccept' `
        -PreAcceptValidatorArguments @($Context,$Paths)
    if ($null -eq $accepted.confirmedArtifact) { throw 'Lean Change Spec acceptance lost the Operator-confirmed artifact identity.' }
    $accepted | Add-Member -NotePropertyName structureFindings -NotePropertyValue @() -Force
    $accepted
}

function Assert-LeanRuntimeStage($Context,$Paths,[string]$ExpectedStage,[string]$EvidenceName) {
    $current = Get-MatrixCurrentStage $Context $Paths 'candidate' $EvidenceName
    $stage = Get-MatrixValue $current 'stage' $null
    $actual = [string](Get-MatrixValue $stage 'key' '')
    if ([string]::IsNullOrWhiteSpace($actual)) { throw 'Lean could not determine the current MatrixSpec stage.' }
    if ($actual -ne $ExpectedStage) { throw "Lean expected MatrixSpec stage $ExpectedStage but runtime is at $actual." }
    $current
}

function Assert-LeanSpecificationResumeAllowed($Context,$Paths,$Existing) {
    if ($null -ne (Get-MatrixValue $Existing 'confirmedSpec' $null) -or
        -not [string]::IsNullOrWhiteSpace([string](Get-MatrixValue $Existing 'mainThreadId' ''))) {
        throw 'Lean cannot resume the specification after its confirmed handoff to implementation.'
    }
    $null = Assert-LeanRuntimeStage $Context $Paths 'delta-spec' 'resume-current-stage'
    $true
}

function New-LeanConfirmedSpecBinding($Paths,$Artifact,[string]$ChangeId,[string]$BaseRevision) {
    $current = Assert-MatrixStageArtifactIdentity $Paths 'delta-spec' $Artifact
    $frozenName = 'frozen-delta-spec.md'
    $frozenPath = Join-Path $Paths.evidence $frozenName
    Copy-Item -LiteralPath $current.path -Destination $frozenPath -Force
    $frozenSha256 = (Get-FileHash -LiteralPath $frozenPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($frozenSha256 -ne [string]$current.sha256) { throw 'Frozen Lean Change Spec does not match the accepted artifact.' }
    [pscustomobject][ordered]@{
        changeId=$ChangeId;baseRevision=$BaseRevision
        path=[string]$current.relativePath;sha256=[string]$current.sha256
        frozenEvidencePath=$frozenName
    }
}

function Assert-LeanFreshImplementationThread([string]$SpecificationThreadId,[string]$ImplementationThreadId) {
    if ([string]::IsNullOrWhiteSpace($SpecificationThreadId) -or [string]::IsNullOrWhiteSpace($ImplementationThreadId)) {
        throw 'Lean specification and implementation thread IDs must both be present.'
    }
    if ($SpecificationThreadId -eq $ImplementationThreadId) { throw 'Lean implementation reused the specification thread.' }
    $true
}

function Assert-LeanInstalledOverlays($Paths) {
    $recordPath = Join-Path $Paths.worktree '.experiment-capability.json'
    if (-not (Test-Path -LiteralPath $recordPath -PathType Leaf)) { throw 'Lean capability installation record is missing.' }
    $record = Read-MatrixJson $recordPath
    $overlays = @((Get-MatrixValue $record 'overlays' @()))
    $required = @('.matspec-cli/workflows/project.yaml','matspec/templates/delta-spec.md')
    foreach ($destination in $required) {
        $matches = @($overlays | Where-Object { [string]$_.destination -eq $destination })
        if ($matches.Count -ne 1) { throw "Lean capability does not bind overlay $destination." }
        $relative = Get-LeanSafeRelativePath $destination
        $path = Join-Path $Paths.worktree $relative
        if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or
            (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$matches[0].sha256) {
            throw "Lean capability overlay changed after installation: $destination"
        }
    }
    $true
}

function Get-LeanImplementationTerminalClassification([string]$FinalMessage) {
    $lines = @(([string]$FinalMessage -split '\r?\n') | ForEach-Object { $_.Trim() })
    $readyLineCount = @($lines | Where-Object { $_ -ceq 'MATSPEC_STAGE_READY' }).Count
    $legacyLineCount = @($lines | Where-Object { $_ -ceq 'IMPLEMENTATION_COMPLETE' }).Count
    $findings = [Collections.Generic.List[string]]::new()
    if ($readyLineCount -eq 0) { $findings.Add('missing-ready-line') }
    elseif ($readyLineCount -gt 1) { $findings.Add('duplicate-ready-line') }
    if ($legacyLineCount -gt 0) { $findings.Add('competing-implementation-complete-line') }
    [pscustomobject][ordered]@{
        conformant=($readyLineCount -eq 1 -and $legacyLineCount -eq 0)
        readyLineCount=$readyLineCount
        competingMarkerLineCount=$legacyLineCount
        findings=@($findings)
    }
}

function Invoke-LeanImplementationStage($Context,$Paths,[string]$ChangeId,$SpecBinding,[string]$SpecificationThreadId) {
    $prompt = New-LeanImplementationPrompt $ChangeId ([string]$SpecBinding.path) ([string]$SpecBinding.sha256)
    $turn = Invoke-MatrixStageTurn $Context $Paths 'candidate-main' 'candidate' $prompt '' -AllowMissingSentinel $true
    $null = Assert-LeanFreshImplementationThread $SpecificationThreadId ([string]$turn.summary.threadId)
    $turn | Add-Member -NotePropertyName terminalClassification -NotePropertyValue (Get-LeanImplementationTerminalClassification ([string]$turn.summary.finalMessage)) -Force
    $turn
}

function Get-LeanSafeRelativePath([string]$Path) {
    $value = $Path.Replace('\','/').Trim()
    if (-not $value -or [IO.Path]::IsPathRooted($value) -or @($value -split '/' | Where-Object { $_ -in @('','..') }).Count) {
        throw "Unsafe Lean product projection path: $Path"
    }
    $value
}

function Test-LeanLoggedFileRead([string]$Command,[string]$FilePattern) {
    $pattern = '(?im)(?:(?:Get-Content|\btype\b|\bcat\b|\bsed\b)[^\r\n]*' + $FilePattern + '|<[^\r\n]*' + $FilePattern + '(?=[''"\s]|$))'
    return $Command -match $pattern
}

function Get-LeanDeclaredProductProjection($Context,$Paths) {
    $declared = @((Get-MatrixValue (Get-MatrixValue $Context.task 'validation') 'productDiffPaths' @()) | ForEach-Object { [string]$_ })
    if (-not $declared.Count) { throw 'Lean controller evidence requires validation.productDiffPaths.' }
    $records = foreach ($item in $declared) {
        $relative = Get-LeanSafeRelativePath $item
        $absolute = Join-Path $Paths.worktree $relative
        if (-not (Test-Path -LiteralPath $absolute)) {
            [pscustomobject][ordered]@{path=$relative;state='missing';sha256=$null}
            continue
        }
        if (Test-Path -LiteralPath $absolute -PathType Container) {
            $files = @(Get-ChildItem -LiteralPath $absolute -File -Recurse | ForEach-Object {
                [pscustomobject][ordered]@{
                    path=[IO.Path]::GetRelativePath($Paths.worktree,$_.FullName).Replace('\','/')
                    sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                }
            } | Sort-Object path -CaseSensitive)
            $directorySha = Get-MatrixTextSha256 ($files | ConvertTo-Json -Compress -Depth 8)
            [pscustomobject][ordered]@{path=$relative;state='present';kind='directory';sha256=$directorySha}
            continue
        }
        [pscustomobject][ordered]@{
            path=$relative;state='present';kind='file'
            sha256=(Get-FileHash -LiteralPath $absolute -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    $ordered = @($records | Sort-Object path -CaseSensitive)
    [pscustomobject][ordered]@{
        records=$ordered
        sha256=Get-MatrixTextSha256 ($ordered | ConvertTo-Json -Compress -Depth 8)
    }
}

function Get-LeanVerificationWorkingDirectory($Paths,[string]$RelativePath) {
    $relative = Get-LeanSafeRelativePath $RelativePath
    $root = [IO.Path]::GetFullPath([string]$Paths.worktree)
    $workingDirectory = [IO.Path]::GetFullPath((Join-Path $root $relative))
    $rootPrefix = $root.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if ($workingDirectory -ne $root -and -not $workingDirectory.StartsWith($rootPrefix,[StringComparison]::Ordinal)) {
        throw "Lean verification cwd escapes the worktree: $RelativePath"
    }
    if (-not (Test-Path -LiteralPath $workingDirectory -PathType Container)) {
        throw "Lean verification cwd does not exist: $RelativePath"
    }
    $workingDirectory
}

function Get-LeanVerificationExecutable([string]$Value,[string]$WorkingDirectory) {
    if ([IO.Path]::IsPathRooted($Value)) {
        if (-not (Test-Path -LiteralPath $Value -PathType Leaf)) { throw "Lean verification executable does not exist: $Value" }
        return [IO.Path]::GetFullPath($Value)
    }
    if ($Value -match '[/\\]') {
        $path = [IO.Path]::GetFullPath((Join-Path $WorkingDirectory $Value))
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Lean verification executable does not exist: $Value" }
        return $path
    }
    $Value
}

function Get-LeanVerificationEnvironment($Context,$Paths,$Declaration) {
    $environment = @{}
    foreach ($entry in (Get-MatrixTaskRuntimeEnvironment $Context $Paths.worktree).GetEnumerator()) {
        $environment[[string]$entry.Key] = [string]$entry.Value
    }
    foreach ($property in @($Declaration.env.PSObject.Properties)) {
        $environment[[string]$property.Name] = [string]$property.Value
    }
    foreach ($entry in @{
        GOPROXY='off';HTTP_PROXY='http://127.0.0.1:9';HTTPS_PROXY='http://127.0.0.1:9'
        ALL_PROXY='http://127.0.0.1:9';NO_PROXY=''
    }.GetEnumerator()) {
        $environment[[string]$entry.Key] = [string]$entry.Value
    }
    $environment
}

function Get-LeanEvidenceFileIdentity([string]$Path,[string]$RelativePath) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Lean verification evidence file is missing: $RelativePath" }
    [pscustomobject][ordered]@{
        path=$RelativePath
        bytes=(Get-Item -LiteralPath $Path).Length
        sha256=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    }
}

function Get-LeanResultDeclaration($Result) {
    $environment = [ordered]@{}
    foreach ($property in @((Get-MatrixValue $Result 'env' ([pscustomobject]@{})).PSObject.Properties | Sort-Object Name -CaseSensitive)) {
        $environment[[string]$property.Name] = [string]$property.Value
    }
    [pscustomobject][ordered]@{
        requirementId=[string]$Result.requirementId
        sequence=[int]$Result.sequence
        category=[string]$Result.category
        argv=@($Result.argv | ForEach-Object { [string]$_ })
        env=[pscustomobject]$environment
        cwd=[string]$Result.cwd
        timeoutSeconds=[int]$Result.timeoutSeconds
    }
}

function Invoke-LeanVerificationDeclarations($Context,$Paths,$Declarations,[string]$ExecutionId) {
    $results = [Collections.Generic.List[object]]::new()
    $ordinal = 0
    foreach ($declaration in @($Declarations)) {
        $ordinal++
        $workingDirectory = Get-LeanVerificationWorkingDirectory $Paths ([string]$declaration.cwd)
        $executable = Get-LeanVerificationExecutable ([string]$declaration.argv[0]) $workingDirectory
        $arguments = @($declaration.argv | Select-Object -Skip 1 | ForEach-Object { [string]$_ })
        $stdoutName = 'lean-visible-{0}-{1:d2}.stdout.txt' -f $ExecutionId,$ordinal
        $stderrName = 'lean-visible-{0}-{1:d2}.stderr.txt' -f $ExecutionId,$ordinal
        $stdoutPath = Join-Path $Paths.evidence $stdoutName
        $stderrPath = Join-Path $Paths.evidence $stderrName
        $result = Invoke-MatrixProcess -Executable $executable -Arguments $arguments -WorkingDirectory $workingDirectory `
            -StdoutPath $stdoutPath -StderrPath $stderrPath -TimeoutSeconds ([int]$declaration.timeoutSeconds) `
            -Environment (Get-LeanVerificationEnvironment $Context $Paths $declaration)
        $static = Get-LeanResultDeclaration $declaration
        $results.Add([pscustomobject][ordered]@{
            requirementId=$static.requirementId
            sequence=$static.sequence
            category=$static.category
            argv=@($static.argv)
            env=$static.env
            cwd=$static.cwd
            timeoutSeconds=$static.timeoutSeconds
            startedAtUtc=[string]$result.startedAtUtc
            finishedAtUtc=[string]$result.endedAtUtc
            durationSeconds=[double]$result.durationSeconds
            exitCode=[int]$result.exitCode
            timedOut=[bool]$result.timedOut
            stdout=Get-LeanEvidenceFileIdentity $stdoutPath $stdoutName
            stderr=Get-LeanEvidenceFileIdentity $stderrPath $stderrName
        })
    }
    @($results)
}

function Write-LeanFocusedVerificationReceipt($Context,$Paths,[string]$ChangeId,$SpecBinding) {
    $specRelative = Get-LeanSafeRelativePath ([string]$SpecBinding.path)
    if ($specRelative -notmatch '^matspec/changes/[^/]+/delta-spec\.md$') {
        throw 'Lean confirmed Change Spec is outside the active MatrixSpec change directory.'
    }
    $liveSpec = Get-MatrixStageArtifact $Paths 'delta-spec'
    if ($null -eq $liveSpec -or [string]$liveSpec.relativePath -ne [string]$SpecBinding.path -or
        [string]$liveSpec.sha256 -ne [string]$SpecBinding.sha256) {
        throw 'Lean Change Spec changed before visible verification.'
    }
    $declarations = @(Get-LeanVerificationDeclarations ([string]$liveSpec.content))
    if (-not $declarations.Count) { throw 'Lean confirmed Change Spec contains no visible verification declarations.' }
    $executionId = [guid]::NewGuid().ToString('N')
    $results = @(Invoke-LeanVerificationDeclarations $Context $Paths $declarations $executionId)
    $projection = Get-LeanDeclaredProductProjection $Context $Paths
    $passed = $results.Count -gt 0 -and @($results | Where-Object { $_.timedOut -or $_.exitCode -ne 0 }).Count -eq 0
    $receipt = [pscustomobject][ordered]@{
        schemaVersion=1
        changeId=$ChangeId
        executionId=$executionId
        deltaSpecPath=[string]$SpecBinding.path
        deltaSpecSha256=[string]$SpecBinding.sha256
        productProjectionSha256=[string]$projection.sha256
        results=@($results)
        passed=$passed
    }
    $relative = (Split-Path -Parent $specRelative).Replace('\','/') + '/focused-verification.json'
    $absolute = Join-Path $Paths.worktree $relative
    Write-MatrixJson $absolute $receipt
    $status = if ($receipt.passed) { 'green' } else { 'red' }
    [pscustomobject][ordered]@{
        status=$status
        receiptPath=$relative
        receiptSha256=(Get-FileHash -LiteralPath $absolute -Algorithm SHA256).Hash.ToLowerInvariant()
        deltaSpecSha256=[string]$SpecBinding.sha256
        productProjectionSha256=[string]$projection.sha256
    }
}

function Assert-LeanCurrentFocusedVerification($Context,$Paths,[string]$ChangeId,$SpecBinding,$Checkpoint) {
    if ($null -eq $Checkpoint) { throw 'Lean implementation has no controller-owned focused verification checkpoint.' }
    $checkpointStatus = [string](Get-MatrixValue $Checkpoint 'status' '')
    if ($checkpointStatus -notin @('green','red')) { throw 'Lean focused verification checkpoint has an invalid status.' }
    $receiptRelative = Get-LeanSafeRelativePath ([string](Get-MatrixValue $Checkpoint 'receiptPath' ''))
    $receiptPath = Join-Path $Paths.worktree $receiptRelative
    if (-not (Test-Path -LiteralPath $receiptPath -PathType Leaf)) { throw 'Lean focused verification receipt is missing.' }
    $receiptSha256 = (Get-FileHash -LiteralPath $receiptPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($receiptSha256 -ne [string](Get-MatrixValue $Checkpoint 'receiptSha256' '')) { throw 'Lean focused verification receipt changed after checkpoint.' }
    $receipt = Read-MatrixJson $receiptPath
    if ([string]$receipt.changeId -ne $ChangeId -or [string]$receipt.deltaSpecPath -ne [string]$SpecBinding.path -or
        [string]$receipt.deltaSpecSha256 -ne [string]$SpecBinding.sha256 -or
        [string](Get-MatrixValue $Checkpoint 'deltaSpecSha256' '') -ne [string]$SpecBinding.sha256) {
        throw 'Lean focused verification receipt is stale for the confirmed Change Spec.'
    }
    $liveSpec = Get-MatrixStageArtifact $Paths 'delta-spec'
    $frozenSpec = Join-Path $Paths.evidence ([string]$SpecBinding.frozenEvidencePath)
    if ($null -eq $liveSpec -or [string]$liveSpec.relativePath -ne [string]$SpecBinding.path -or
        [string]$liveSpec.sha256 -ne [string]$SpecBinding.sha256 -or
        -not (Test-Path -LiteralPath $frozenSpec -PathType Leaf) -or
        (Get-FileHash -LiteralPath $frozenSpec -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string]$SpecBinding.sha256) {
        throw 'Lean Change Spec changed after Operator confirmation.'
    }
    $declarations = @(Get-LeanVerificationDeclarations ([string]$liveSpec.content))
    $results = @($receipt.results)
    if ($results.Count -ne $declarations.Count) {
        throw 'Lean focused verification receipt does not have exactly one result for each Spec declaration.'
    }
    $declaredProjection = @($declarations | ForEach-Object { Get-LeanResultDeclaration $_ })
    $resultProjection = @($results | ForEach-Object { Get-LeanResultDeclaration $_ })
    if (($declaredProjection | ConvertTo-Json -Compress -Depth 12) -cne ($resultProjection | ConvertTo-Json -Compress -Depth 12)) {
        throw 'Lean focused verification receipt declarations do not match the confirmed Change Spec.'
    }
    foreach ($result in $results) {
        foreach ($streamName in @('stdout','stderr')) {
            $stream = Get-MatrixValue $result $streamName $null
            if ($null -eq $stream) { throw "Lean focused verification result is missing $streamName evidence." }
            $relative = Get-LeanSafeRelativePath ([string](Get-MatrixValue $stream 'path' ''))
            $path = Join-Path $Paths.evidence $relative
            if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or
                (Get-Item -LiteralPath $path).Length -ne [long](Get-MatrixValue $stream 'bytes' -1) -or
                (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -ne [string](Get-MatrixValue $stream 'sha256' '')) {
                throw "Lean focused verification $streamName evidence does not match its receipt."
            }
        }
    }
    $passed = $results.Count -gt 0 -and @($results | Where-Object { [bool]$_.timedOut -or [int]$_.exitCode -ne 0 }).Count -eq 0
    if ([bool]$receipt.passed -ne $passed) { throw 'Lean focused verification receipt has an inconsistent passed result.' }
    $expectedStatus = if ($passed) { 'green' } else { 'red' }
    if ($checkpointStatus -ne $expectedStatus) { throw 'Lean focused verification checkpoint status does not match its receipt.' }
    $projection = Get-LeanDeclaredProductProjection $Context $Paths
    if ([string]$projection.sha256 -ne [string]$receipt.productProjectionSha256 -or
        [string]$projection.sha256 -ne [string](Get-MatrixValue $Checkpoint 'productProjectionSha256' '')) {
        throw 'Lean focused verification is stale for the current product projection.'
    }
    $receipt
}
