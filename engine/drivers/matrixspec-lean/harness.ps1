Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\..\..\packs\capabilities\matrixspec-lean-v1\overlays\validate-lean-change-spec.ps1') -LibraryOnly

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

Only when you believe the Change Spec is complete and are ready to request its
final Operator confirmation, run this Candidate-visible structural self-check:

pwsh -NoProfile -File ./.agents/skills/matspec/scripts/validate-lean-change-spec.ps1 -SpecPath <the exact stage.allowedWritePath returned by matspec go> -ChangeId $ChangeId -BaseRevision $BaseRevision

Do not run it during preliminary product exploration or before an ordinary
clarification question. If it exits nonzero, read its public structural
findings, repair your own Change Spec, and rerun it. Request final Operator
confirmation only after it exits zero. A zero exit proves machine structure
only; it does not confirm product semantics.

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
    $required = @('.matspec-cli/workflows/project.yaml','matspec/templates/delta-spec.md','.agents/skills/matspec/scripts/validate-lean-change-spec.ps1')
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

function Get-LeanVerificationExecutable([string]$Value,[string]$WorkingDirectory,$Paths=$null) {
    if ($Value -ceq 'python' -and $null -ne $Paths) {
        $venvPython = Get-ArenaVenvPython (Join-Path ([string]$Paths.worktree) '.venv')
        if (Test-Path -LiteralPath $venvPython -PathType Leaf) {
            return [IO.Path]::GetFullPath($venvPython)
        }
    }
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
    if (-not $environment.ContainsKey('GOTOOLCHAIN')) {
        $environment.GOTOOLCHAIN = 'local'
    }
    if (-not $environment.ContainsKey('GOSUMDB')) {
        $environment.GOSUMDB = 'off'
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
        $arguments = @($declaration.argv | Select-Object -Skip 1 | ForEach-Object { [string]$_ })
        $stdoutName = 'lean-visible-{0}-{1:d2}.stdout.txt' -f $ExecutionId,$ordinal
        $stderrName = 'lean-visible-{0}-{1:d2}.stderr.txt' -f $ExecutionId,$ordinal
        $stdoutPath = Join-Path $Paths.evidence $stdoutName
        $stderrPath = Join-Path $Paths.evidence $stderrName
        $processStarted = $true
        $startError = $null
        try {
            $executable = Get-LeanVerificationExecutable ([string]$declaration.argv[0]) $workingDirectory $Paths
            $result = Invoke-MatrixProcess -Executable $executable -Arguments $arguments -WorkingDirectory $workingDirectory `
                -StdoutPath $stdoutPath -StderrPath $stderrPath -TimeoutSeconds ([int]$declaration.timeoutSeconds) `
                -Environment (Get-LeanVerificationEnvironment $Context $Paths $declaration)
        }
        catch {
            $baseError = $_.Exception.GetBaseException()
            $isStartFailure = $baseError -is [ComponentModel.Win32Exception] -or
                $_.Exception.Message -match '^Lean verification executable does not exist:|^Failed to start:'
            if (-not $isStartFailure) { throw }
            $processStarted = $false
            $startError = $baseError.Message
            $failedAt = [DateTime]::UtcNow
            Write-MatrixText $stdoutPath ''
            Write-MatrixText $stderrPath ($startError + "`n")
            $result = [pscustomobject]@{
                exitCode=127;timedOut=$false
                startedAtUtc=$failedAt.ToString('o');endedAtUtc=$failedAt.ToString('o')
                durationSeconds=0
            }
        }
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
            started=$processStarted
            startError=$startError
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
    $passed = $results.Count -gt 0 -and @($results | Where-Object { -not $_.started -or $_.timedOut -or $_.exitCode -ne 0 }).Count -eq 0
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
    $passed = $results.Count -gt 0 -and @($results | Where-Object {
        ($null -ne $_.PSObject.Properties['started'] -and -not [bool]$_.started) -or
        [bool]$_.timedOut -or [int]$_.exitCode -ne 0
    }).Count -eq 0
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
