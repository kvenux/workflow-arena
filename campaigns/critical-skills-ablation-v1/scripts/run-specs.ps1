[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [int[]]$Replicates,
    [int]$MaxParallel = 3,
    [int]$TimeoutMinutes,
    [switch]$Resume,
    [switch]$SelfTest,
    [int]$InternalReplicate,
    [string]$CodexCommand
)

. (Join-Path $PSScriptRoot 'harness-lib.ps1')

function Get-Marker([string]$Text, [string]$Name) {
    $match = [regex]::Match($Text, "(?m)^$([regex]::Escape($Name)):\s*(.+?)\s*$")
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    return $null
}

function Expand-PhasePrompt([string]$Template, [hashtable]$Values) {
    $text = $Template
    foreach ($entry in $Values.GetEnumerator()) {
        $text = $text.Replace("{{$($entry.Key)}}", [string]$entry.Value)
    }
    return $text
}

function Resolve-SpecArtifact([string]$Worktree, [string]$RequestedPath = '') {
    $candidate = $null
    if ($RequestedPath) {
        $relative = $RequestedPath.Trim().Trim('`','"',"'") -replace '/', '\'
        $candidate = [IO.Path]::GetFullPath((Join-Path $Worktree $relative))
        $rootPath = [IO.Path]::GetFullPath($Worktree).TrimEnd('\') + '\'
        if (-not $candidate.StartsWith($rootPath, [StringComparison]::OrdinalIgnoreCase)) { throw 'Spec path escapes the candidate workspace.' }
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { throw "Requested spec does not exist: $RequestedPath" }
    }
    else {
        $candidate = Get-ChildItem -LiteralPath (Join-Path $Worktree 'docs\superpowers\specs') -Filter '*.md' -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTimeUtc | Select-Object -Last 1 -ExpandProperty FullName
    }
    if (-not $candidate) { throw 'No written specification was found.' }
    return $candidate
}

function New-BrainstormingInstructions([string]$SkillPath) {
    $skill = Get-Content -Raw -LiteralPath $SkillPath
    return @"
<brainstorming_only>
This is an isolated specification session. The complete pinned brainstorming
skill follows. Read the same content from `.experiment-skills/brainstorming/SKILL.md`
as your first action, announce that you are using brainstorming, and follow it.

$skill

Experiment adapter (higher priority for this session):
- This session may inspect the repository and may write/commit only the design spec.
- Do not invoke, locate, or imitate writing-plans or any other skill.
- Ask one product question with `OPERATOR_QUESTION: <question>`.
- When the written spec is ready, use `SPEC_REVIEW_REQUEST: <relative spec path>`.
- Only after the operator returns `SPEC_APPROVED`, finish with exactly `BRAINSTORM_COMPLETE`.
- Never write implementation code or an implementation plan.
</brainstorming_only>
"@
}

function Invoke-OneSpec([int]$Replicate) {
    $experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
    $name = "specgen-r$Replicate"
    $runRoot = Join-Path $Root "runs\spec-sessions\$name"
    $worktree = Join-Path $Root "runs\worktrees\$name"
    $homeRoot = Join-Path $Root "state\codex-homes\$name"
    $candidateHome = Join-Path $homeRoot 'candidate'
    $operatorHome = Join-Path $homeRoot 'operator'
    $statePath = Join-Path $runRoot 'state.json'
    New-Item -ItemType Directory -Force -Path $runRoot | Out-Null
    if (-not (Test-Path -LiteralPath $worktree -PathType Container)) { throw "Spec workspace is not prepared: $worktree" }
    $baseline = ([string](Invoke-Git $worktree rev-list --max-parents=0 HEAD)).Trim()
    if ([int](Invoke-Git $worktree rev-list --count $baseline) -ne 1) { throw "$name baseline exposes history." }
    if (@(Invoke-Git $worktree remote).Count -ne 0) { throw "$name has a Git remote." }

    if (Test-Path -LiteralPath $statePath) {
        $existing = Read-JsonFile $statePath
        if ($existing.status -eq 'completed') { return $existing }
        if (-not $Resume) { throw "$name already has state '$($existing.status)'; pass -Resume." }
        $started = [datetime]$existing.startedAtUtc
    }
    else { $started = [DateTime]::UtcNow }
    $limit = if ($TimeoutMinutes) { $TimeoutMinutes } else { [int](Get-Value $experiment @('specWallClockMinutes','wallClockMinutes') 120) }
    $deadline = [DateTime]::UtcNow.AddMinutes($limit)
    $maxTurns = [int](Get-Value $experiment @('maxSpecTurns') 24)
    $model = [string](Get-Value $experiment @('model') 'gpt-5.6-terra')
    $effort = [string](Get-Value $experiment @('reasoningEffort') 'high')
    $operatorModel = [string](Get-Value $experiment @('operatorModel') $model)
    $operatorEffort = [string](Get-Value $experiment @('operatorReasoningEffort') $effort)
    if ($model -ne 'gpt-5.6-terra' -or $effort -ne 'high' -or $operatorModel -ne 'gpt-5.6-terra' -or $operatorEffort -ne 'high') {
        throw 'Spec parent and GT operator must all use gpt-5.6-terra/high.'
    }

    $task = Get-Content -Raw -LiteralPath (Join-Path $Root 'task.md')
    $promptPath = Get-PhasePromptPath $experiment $Root @('brainstorm','specGenerator','spec-generator')
    $phaseTemplate = Get-Content -Raw -LiteralPath $promptPath
    $initialPrompt = Expand-PhasePrompt $phaseTemplate @{
        TASK=$task; REPLICATE=$Replicate; SPEC_ID=$name
        BRAINSTORMING_SKILL_PATH='.experiment-skills/brainstorming/SKILL.md'
        TASK_PATH='.experiment-spec/task.md'
    }
    if ($initialPrompt -notmatch [regex]::Escape($task.Trim())) { $initialPrompt += "`n`n# Frozen feature request`n`n$task" }
    if ($initialPrompt -match '\{\{[^}]+\}\}') { throw 'Unresolved placeholder in brainstorming prompt.' }
    Write-Utf8 (Join-Path $runRoot 'initial-prompt.md') $initialPrompt
    $brainstormInput = Get-InputPath $experiment $Root @('brainstormingSkill','brainstorming')
    $brainstormSkill = if (Test-Path -LiteralPath $brainstormInput -PathType Leaf) { $brainstormInput } else { Join-Path $brainstormInput 'SKILL.md' }
    $developerInstructions = New-BrainstormingInstructions $brainstormSkill
    Write-Utf8 (Join-Path $runRoot 'developer-instructions.md') $developerInstructions

    $operatorMaterials = @('operator-guide.md','contract.md','rubric.md') | ForEach-Object {
        $path = Join-Path $Root "ground-truth\$_"
        "# $_`n`n$(Get-Content -Raw -LiteralPath $path)"
    }
    $operatorContext = "# Frozen task`n`n$task`n`n" + ($operatorMaterials -join "`n`n")
    $operatorRepo = Join-Path $Root 'ground-truth\reference'
    $processPath = Join-Path $runRoot 'processes.jsonl'
    $decisionsPath = Join-Path $runRoot 'operator-decisions.jsonl'
    $approvedSpec = $null
    $approvedSha = $null
    $status = 'running'
    $errorMessage = $null

    try {
        while ($status -eq 'running') {
            $candidateLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
            $operatorLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
            $candidate = Get-LogSummary $candidateLogs
            $operator = Get-LogSummary $operatorLogs
            if ($candidate.finalMessage -match '(?m)^(?:BRAINSTORM_COMPLETE|SPEC_COMPLETE)\s*$') {
                if (-not $approvedSpec -and (Test-Path -LiteralPath $decisionsPath)) {
                    $lastApproval = Get-Content -LiteralPath $decisionsPath | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object approved | Select-Object -Last 1
                    if ($lastApproval) { $approvedSpec=[string]$lastApproval.specPath; $approvedSha=[string]$lastApproval.specSha256 }
                }
                $status = if ($approvedSpec) { 'completed' } else { 'spec_complete_without_approval' }
                break
            }
            if ($candidate.turns -ge $maxTurns) { $status='turn_cap'; break }
            if ([DateTime]::UtcNow -ge $deadline) { $status='timeout'; break }

            $question = Get-Marker ([string]$candidate.finalMessage) 'OPERATOR_QUESTION'
            $reviewRequest = Get-Marker ([string]$candidate.finalMessage) 'SPEC_REVIEW_REQUEST'
            if ($candidate.turns -eq 0) {
                $candidatePrompt = $initialPrompt
            }
            elseif ($question -or $reviewRequest) {
                if ($operator.turns -ge $candidate.turns) {
                    $decision = (Get-Content -LiteralPath $decisionsPath | Select-Object -Last 1 | ConvertFrom-Json)
                    $candidatePrompt = if ($decision.review) {
                        "$($decision.answer)`n`nApply the review exactly. If approved, finish with BRAINSTORM_COMPLETE. Otherwise revise and request review again. Do not invoke writing-plans."
                    }
                    else { "OPERATOR_ANSWER:`n$($decision.answer)`n`nContinue the brainstorming-only specification session." }
                }
                else {
                    $turn = $operatorLogs.Count + 1
                    $out = Join-Path $runRoot ('operator-turn-{0:d2}.jsonl' -f $turn)
                    $err = Join-Path $runRoot ('operator-turn-{0:d2}.stderr.txt' -f $turn)
                    $final = Join-Path $runRoot ('operator-turn-{0:d2}.final.txt' -f $turn)
                    $possibleSpec = Get-ChildItem -LiteralPath (Join-Path $worktree 'docs\superpowers\specs') -Filter '*.md' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc | Select-Object -Last 1
                    $isReview = ($null -ne $reviewRequest) -or ($null -ne $possibleSpec -and $question -match '(?i)(written\s+spec|spec(?:ification)?\s+(?:file\s+)?(?:review|approval)|review\s+(?:the\s+)?spec)')
                    $specPath = $null
                    $specText = ''
                    $specSha = $null
                    if ($isReview) {
                        $specPath = if ($reviewRequest) { Resolve-SpecArtifact $worktree $reviewRequest } else { $possibleSpec.FullName }
                        $specText = Get-Content -Raw -LiteralPath $specPath
                        $specSha = (Get-FileHash -LiteralPath $specPath -Algorithm SHA256).Hash.ToLowerInvariant()
                    }
                    $operatorPrompt = if ($isReview) {
                        "$operatorContext`n`n# Candidate specification`n`n$specText`n`nReview this written specification against the complete Ground Truth. Do not give code, paths, symbols, patch structure, or test bodies. Return exactly `SPEC_APPROVED` if behaviorally complete and internally consistent; otherwise return one `SPEC_CHANGES_REQUIRED: <behavior-level gaps>` response."
                    }
                    else {
                        "$operatorContext`n`n# Complete candidate turn`n`n$($candidate.finalMessage)`n`n# Extracted question`n`n$question`n`nAnswer or approve only the behavioral product question in context of the complete candidate turn. Do not give code, paths, symbols, patch structure, or test bodies. Return exactly `OPERATOR_ANSWER: <answer>`."
                    }
                    $result = Invoke-CodexTurn (Get-CodexExecutable $CodexCommand) $operatorRepo $operatorHome $operatorPrompt $out $err $final $deadline $operatorModel $operatorEffort $false '' '' 0 ':read-only' ([string]$operator.threadId) ''
                    Add-ProcessRecord $processPath 'operator' $(if($isReview){'spec-review'}else{'clarification'}) $result
                    if ($result.timedOut) { $status='timeout'; break }
                    if ($result.exitCode -ne 0) { throw "Spec operator exited $($result.exitCode); see $err" }
                    $answer = Get-Content -Raw -LiteralPath $final
                    $approved = $isReview -and $answer.Trim() -eq 'SPEC_APPROVED'
                    [ordered]@{
                        timestampUtc=[DateTime]::UtcNow.ToString('o'); candidateTurn=$candidate.turns; review=$isReview
                        question=$(if($isReview){$reviewRequest}else{$question}); candidateTurnText=[string]$candidate.finalMessage; answer=$answer.Trim(); approved=$approved
                        specPath=$(if($specPath){$specPath.Substring($worktree.Length).TrimStart('\','/').Replace('\','/')}else{$null}); specSha256=$specSha
                    } | ConvertTo-Json -Compress | Add-Content -LiteralPath $decisionsPath -Encoding utf8NoBOM
                    if ($approved) { $approvedSpec=$specPath; $approvedSha=$specSha }
                    continue
                }
            }
            else { $status='ambiguous_stop'; break }

            $turn = $candidateLogs.Count + 1
            $out = Join-Path $runRoot ('candidate-turn-{0:d2}.jsonl' -f $turn)
            $err = Join-Path $runRoot ('candidate-turn-{0:d2}.stderr.txt' -f $turn)
            $final = Join-Path $runRoot ('candidate-turn-{0:d2}.final.txt' -f $turn)
            $result = Invoke-CodexTurn (Get-CodexExecutable $CodexCommand) $worktree $candidateHome $candidatePrompt $out $err $final $deadline $model $effort $false '' '' 0 ':workspace' ([string]$candidate.threadId) $developerInstructions
            Add-ProcessRecord $processPath 'candidate' 'brainstorming' $result
            if ($result.timedOut) { $status='timeout'; break }
            if ($result.exitCode -ne 0) { throw "Spec candidate exited $($result.exitCode); see $err" }
        }
    }
    catch { $status='harness_error'; $errorMessage=$_.Exception.Message }

    $candidateLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    Merge-JsonLogs $candidateLogs (Join-Path $runRoot 'candidate.jsonl')
    Merge-JsonLogs $operatorLogs (Join-Path $runRoot 'operator.jsonl')
    Copy-SessionTree $candidateHome (Join-Path $runRoot 'raw-sessions\candidate')
    Copy-SessionTree $operatorHome (Join-Path $runRoot 'raw-sessions\operator')
    $candidate = Get-LogSummary $candidateLogs
    $operator = Get-LogSummary $operatorLogs
    if ($status -eq 'completed') {
        $requested = if ($approvedSpec -and [IO.Path]::IsPathRooted($approvedSpec)) { $approvedSpec } else { Join-Path $worktree $approvedSpec }
        $actualSha = (Get-FileHash -LiteralPath $requested -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($approvedSha -and $actualSha -ne $approvedSha) { $status='spec_changed_after_approval' }
        $forbiddenPlans = @(Get-ChildItem -LiteralPath (Join-Path $worktree 'docs\superpowers\plans') -File -Recurse -ErrorAction SilentlyContinue)
        if ($forbiddenPlans.Count) { $status='forbidden_writing_plan' }
        $changedPaths = @(Invoke-Git $worktree diff --name-only $baseline)
        $forbiddenChanges = @($changedPaths | Where-Object { $_ -notmatch '^docs/superpowers/specs/[^/]+\.md$' })
        if ($forbiddenChanges.Count) { $status='spec_modified_non_spec_files' }
        if ($status -eq 'completed') {
            $frozenDir = Join-Path $Root 'state\frozen-specs'
            New-Item -ItemType Directory -Force -Path $frozenDir | Out-Null
            $frozenName = "spec-r$Replicate"
            Copy-Item -LiteralPath $requested -Destination (Join-Path $frozenDir "$frozenName.md") -Force
            Write-JsonAtomic (Join-Path $frozenDir "$frozenName.json") ([ordered]@{
                schemaVersion=1; replicate=$Replicate; sourcePath=$requested.Substring($worktree.Length).TrimStart('\','/').Replace('\','/')
                sha256=$actualSha; approved=$true; operatorDecisionCount=$(if(Test-Path $decisionsPath){@(Get-Content $decisionsPath).Count}else{0})
            })
        }
    }
    Export-CommandLog (Join-Path $runRoot 'candidate.jsonl') (Join-Path $runRoot 'commands.log')
    $metadata = [ordered]@{
        schemaVersion=1; specSession=$name; replicate=$Replicate; status=$status; startedAtUtc=$started.ToUniversalTime().ToString('o')
        endedAtUtc=[DateTime]::UtcNow.ToString('o'); wallClockSeconds=[math]::Round(([DateTime]::UtcNow-$started.ToUniversalTime()).TotalSeconds,3)
        model=$model; reasoningEffort=$effort; baselineRootCommit=$baseline
        brainstormingSha256=(Get-FileHash -LiteralPath $brainstormSkill -Algorithm SHA256).Hash.ToLowerInvariant()
        writingPlansLoaded=$false; approvedSpecSha256=$approvedSha; candidate=$candidate; operator=$operator
        error=$(if($errorMessage){$errorMessage}else{$null})
    }
    Write-JsonAtomic $statePath $metadata
    Write-JsonAtomic (Join-Path $runRoot 'metadata.json') $metadata
    Write-EvidenceManifest $runRoot @{ kind='spec-session'; replicate=$Replicate; status=$status }
    if ($status -ne 'completed') { throw "$name ended with status '$status'$(if($errorMessage){": $errorMessage"})" }
    return [pscustomobject]$metadata
}

function Invoke-SelfTest {
    if ((Get-Marker 'OPERATOR_QUESTION: one?' 'OPERATOR_QUESTION') -ne 'one?') { throw 'Question marker parser failed.' }
    if ((Get-Marker 'SPEC_REVIEW_REQUEST: docs/spec.md' 'SPEC_REVIEW_REQUEST') -ne 'docs/spec.md') { throw 'Review marker parser failed.' }
    if ($null -ne (Get-Marker 'SPEC_COMPLETE' 'OPERATOR_QUESTION')) { throw 'Terminal marker misclassified.' }
    $expanded = Expand-PhasePrompt '{{TASK}}/{{REPLICATE}}' @{TASK='t';REPLICATE=2}
    if ($expanded -ne 't/2') { throw "Template expansion failed: $expanded" }
    $templatePath=Join-Path $Root 'phase-prompts\brainstorm.md'
    if(Test-Path $templatePath){
        $rendered=Expand-PhasePrompt (Get-Content -Raw $templatePath) @{BRAINSTORMING_SKILL_PATH='.experiment-skills/brainstorming/SKILL.md';TASK_PATH='.experiment-spec/task.md'}
        if($rendered-match'\{\{[^}]+\}\}'){throw 'Real brainstorming prompt retains a placeholder.'}
    }
    'run-specs self-test passed'
}

if ($SelfTest) { Invoke-SelfTest; exit 0 }
$Root = [IO.Path]::GetFullPath($Root)
if (-not $CodexCommand) { $CodexCommand = Get-CodexExecutable }
if ($InternalReplicate) { Invoke-OneSpec $InternalReplicate | Out-Null; exit 0 }
$selected = if ($Replicates) { @($Replicates) } else { @(1,2,3) }
if (@($selected | Where-Object { $_ -notin 1..3 }).Count) { throw 'Replicates must be 1, 2, or 3.' }
if ($MaxParallel -lt 1) { throw 'MaxParallel must be positive.' }
$script = $MyInvocation.MyCommand.Path
$rootValue=$Root; $resumeValue=$Resume.IsPresent; $timeoutValue=$TimeoutMinutes; $codexValue=$CodexCommand
$results = $selected | ForEach-Object -Parallel {
    try {
        & $using:script -Root $using:rootValue -InternalReplicate $_ -Resume:$using:resumeValue -TimeoutMinutes $using:timeoutValue -CodexCommand $using:codexValue
        [pscustomobject]@{ replicate=$_; ok=$true; error=$null }
    } catch { [pscustomobject]@{ replicate=$_; ok=$false; error=$_.Exception.Message } }
} -ThrottleLimit $MaxParallel
$failures = @($results | Where-Object { -not $_.ok })
$results | Format-Table -AutoSize
if ($failures.Count) { throw "Spec failures: $(($failures | ForEach-Object { "r$($_.replicate): $($_.error)" }) -join '; ')" }
