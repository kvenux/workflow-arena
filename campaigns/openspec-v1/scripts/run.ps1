[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string[]]$RunIds,
    [int]$MaxParallel,
    [switch]$Resume,
    [switch]$SelfTest,
    [string]$InternalRunId,
    [string]$CodexCommand
)

. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\critical-skills-ablation-v1\scripts\harness-lib.ps1')))

function Get-OperatorQuestion([string]$Text) {
    $match = [regex]::Match($Text, '(?m)^OPERATOR_QUESTION:\s*(.+?)\s*$')
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    return $null
}

function New-OpenSpecInstructions([string]$Worktree) {
    $propose = Get-Content -Raw -LiteralPath (Join-Path $Worktree '.codex\skills\openspec-propose\SKILL.md')
    $apply = Get-Content -Raw -LiteralPath (Join-Path $Worktree '.codex\skills\openspec-apply-change\SKILL.md')
    @"
<openspec_experiment>
This is a controlled official OpenSpec core treatment. OpenSpec is initialized
and the pinned `openspec` CLI is on PATH. The only skills you may read or use
are `.codex/skills/openspec-propose/SKILL.md` and
`.codex/skills/openspec-apply-change/SKILL.md`. Do not use subagents.

In the proposal phase, your first action must read `openspec-propose/SKILL.md`
and then follow it faithfully for change `project-item-list-field-columns`.
Research repository facts yourself. If a product decision is genuinely
unresolved, ask exactly one question and end the turn with one single-line
marker: `OPERATOR_QUESTION: <question and recommended answer>`. Otherwise make
the reasonable decisions allowed by the official workflow. Do not edit product
code during proposal. When every required OpenSpec artifact is ready, end with
`OPENSPEC_PROPOSAL_COMPLETE` on its own line.

The harness will then start the apply phase. Its first action must read
`openspec-apply-change/SKILL.md`; follow the artifact and task workflow, make
the product changes, mark tasks complete, and verify the implementation. Ask a
single product question with the same marker only if implementation is blocked
by a genuine decision. End only with `IMPLEMENTATION_COMPLETE` on its own line.

Pinned propose skill:
$propose

Pinned apply skill:
$apply
</openspec_experiment>
"@
}

function Invoke-OpenSpecCheck([string]$Worktree, [string]$ChangeName, [string]$OutputPath) {
    Push-Location $Worktree
    try {
        $output = & openspec validate $ChangeName --strict --no-interactive 2>&1
        $code = $LASTEXITCODE
    }
    finally { Pop-Location }
    @("COMMAND: openspec validate $ChangeName --strict --no-interactive") + @($output) + @("EXIT_CODE: $code") |
        Set-Content -LiteralPath $OutputPath -Encoding utf8NoBOM
    return $code
}

function Invoke-OperatorAnswer($Experiment, [string]$CandidateTurn, [string]$Question, [string]$RunRoot, [string]$OperatorHome, [datetime]$Deadline, [string]$Executable) {
    $logs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $summary = Get-LogSummary $logs
    $task = Get-Content -Raw -LiteralPath (Join-Path $Root 'task.md')
    $materials = @('operator-guide.md','contract.md','rubric.md') | ForEach-Object { "# $_`n`n$(Get-Content -Raw -LiteralPath (Join-Path $Root "ground-truth\$_"))" }
    $prompt = @"
# Frozen task

$task

$($materials -join "`n`n")

# Complete candidate turn

$CandidateTurn

# Parsed OpenSpec question

$Question

Answer this one product decision from the hidden Ground Truth. Evaluate the
candidate's recommended answer when present.
Do not reveal code, paths, symbols, patches, exact tests, oracle, rubric, or arm
identity. Return exactly `OPERATOR_ANSWER: <answer>`.
"@
    $turn = $logs.Count + 1
    $out = Join-Path $RunRoot ('operator-turn-{0:d2}.jsonl' -f $turn)
    $err = Join-Path $RunRoot ('operator-turn-{0:d2}.stderr.txt' -f $turn)
    $final = Join-Path $RunRoot ('operator-turn-{0:d2}.final.txt' -f $turn)
    $result = Invoke-CodexTurn $Executable (Join-Path $Root 'ground-truth\reference') $OperatorHome $prompt $out $err $final $Deadline ([string]$Experiment.operatorModel) ([string]$Experiment.operatorReasoningEffort) $false '' '' 0 ':read-only' ([string]$summary.threadId) ''
    Add-ProcessRecord (Join-Path $RunRoot 'processes.jsonl') 'operator' 'openspec-answer' $result
    if ($result.timedOut -or $result.exitCode -ne 0) { throw "GT operator failed for $RunRoot." }
    return (Get-Content -Raw -LiteralPath $final).Trim()
}

function Save-Run($Experiment, [string]$RunId, [string]$Worktree, [string]$CandidateHome, [string]$OperatorHome, [string]$RunRoot, [string]$Baseline, [string]$PromptPath) {
    $candidateLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'candidate-turn-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
    Merge-JsonLogs $candidateLogs (Join-Path $RunRoot 'candidate.jsonl')
    Merge-JsonLogs $operatorLogs (Join-Path $RunRoot 'operator.jsonl')
    Copy-SessionTree $CandidateHome (Join-Path $RunRoot 'raw-sessions\candidate')
    Copy-SessionTree $OperatorHome (Join-Path $RunRoot 'raw-sessions\operator')
    $changeName = [string]$Experiment.openSpec.changeName
    $validationExit = Invoke-OpenSpecCheck $Worktree $changeName (Join-Path $RunRoot 'openspec-validation-final.log')
    if ($validationExit -ne 0) { throw "$RunId failed final strict OpenSpec validation." }
    Push-Location $Worktree
    try {
        $statusOutput = & openspec status --change $changeName --json 2>&1
        $statusExit = $LASTEXITCODE
    }
    finally { Pop-Location }
    @($statusOutput) | Set-Content -LiteralPath (Join-Path $RunRoot 'openspec-status-final.json') -Encoding utf8NoBOM
    if ($statusExit -ne 0) { throw "$RunId failed final OpenSpec status inspection." }
    $artifactSource = Join-Path $Worktree "openspec\changes\$changeName"
    if (-not (Test-Path -LiteralPath $artifactSource -PathType Container)) { throw "$RunId is missing OpenSpec change artifacts." }
    $artifactDestination = Join-Path $RunRoot 'openspec-artifacts'
    New-Item -ItemType Directory -Force -Path $artifactDestination | Out-Null
    Get-ChildItem -LiteralPath $artifactSource -Force | Copy-Item -Destination $artifactDestination -Recurse -Force
    $tasks = Get-Content -Raw -LiteralPath (Join-Path $artifactDestination 'tasks.md')
    if ($tasks -match '(?m)^\s*- \[ \]') { throw "$RunId has incomplete OpenSpec tasks." }
    $tests = @(Invoke-FocusedTests $Worktree $RunRoot $Experiment)
    foreach ($item in @(
        @{name='product.diff';args=@('diff','--binary',$Baseline)}, @{name='git-status.txt';args=@('status','--short')},
        @{name='git-diff-stat.txt';args=@('diff','--stat',$Baseline)}, @{name='git-log.txt';args=@('log','--oneline','--decorate','-10')}
    )) { (Invoke-Git $Worktree @($item.args)) | Set-Content -LiteralPath (Join-Path $RunRoot $item.name) -Encoding utf8NoBOM }
    Export-CommandLog (Join-Path $RunRoot 'candidate.jsonl') (Join-Path $RunRoot 'commands.log')
    $records = @(Get-Content -LiteralPath (Join-Path $RunRoot 'processes.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    $started = @($records | ForEach-Object { [datetime]$_.startedAtUtc } | Sort-Object | Select-Object -First 1)[0]
    $ended = @($records | ForEach-Object { [datetime]$_.endedAtUtc } | Sort-Object | Select-Object -Last 1)[0]
    $metadata = [ordered]@{
        schemaVersion=1;runId=$RunId;condition='openspec-core';status='completed';startedAtUtc=$started.ToUniversalTime().ToString('o');endedAtUtc=$ended.ToUniversalTime().ToString('o')
        wallClockSeconds=[math]::Round(($ended-$started).TotalSeconds,3);model=$Experiment.model;reasoningEffort=$Experiment.reasoningEffort;worktree=$Worktree;baseCommit=$Baseline
        promptSha256=(Get-FileHash $PromptPath -Algorithm SHA256).Hash.ToLowerInvariant();candidate=(Get-LogSummary $candidateLogs);operator=(Get-LogSummary $operatorLogs)
        operatorDecisionCount=$operatorLogs.Count;focusedTests=$tests;openSpecValidationExitCode=$validationExit;openSpecChangeName=$changeName
        treatment=[ordered]@{capability='fission-openspec';sourceCommit=$Experiment.openSpec.commit;version=$Experiment.openSpec.version;profile=$Experiment.openSpec.profile;skills=@('openspec-propose','openspec-apply-change')}
    }
    Write-JsonAtomic (Join-Path $RunRoot 'state.json') $metadata
    Write-JsonAtomic (Join-Path $RunRoot 'metadata.json') $metadata
    Write-EvidenceManifest $RunRoot @{condition='openspec-core';runId=$RunId;stage='final'}
}

function Invoke-One([string]$RunId, [bool]$Continue) {
    $experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
    if ($RunId -notin @($experiment.runIds)) { throw "Unknown run: $RunId" }
    $runRoot = Join-Path $Root "runs\$RunId"
    if (Test-Path -LiteralPath (Join-Path $runRoot 'manifest.json')) { return }
    if (-not $Continue -and (Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.jsonl' -ErrorAction SilentlyContinue)) { throw "$RunId has partial evidence; pass -Resume." }
    $worktree = Join-Path $Root "runs\worktrees\$RunId"
    $homeRoot = Join-Path $Root "state\codex-homes\$RunId"
    $candidateHome = Join-Path $homeRoot 'candidate'; $operatorHome = Join-Path $homeRoot 'operator'
    $env:PATH = "$(Join-Path $Root 'state\bin');$env:PATH"
    $runtimeHome = Join-Path $Root "state\openspec-homes\$RunId"
    New-Item -ItemType Directory -Force -Path $runtimeHome | Out-Null
    $env:APPDATA = $runtimeHome
    $env:LOCALAPPDATA = $runtimeHome
    $env:OPENSPEC_TELEMETRY = '0'
    $openSpecCommand = Get-Command openspec -ErrorAction Stop
    $openSpecVersion = (& openspec --version).Trim()
    if ($LASTEXITCODE -ne 0 -or $openSpecVersion -ne [string]$experiment.openSpec.version) { throw "Unexpected OpenSpec CLI version: $openSpecVersion" }
    $baseline = ([string](Invoke-Git $worktree rev-list --max-parents=0 HEAD)).Trim()
    Assert-FrozenGit $worktree $baseline | Out-Null
    $promptPath = Join-Path $Root ([string]$experiment.candidatePrompt)
    $initial = Get-Content -Raw -LiteralPath $promptPath
    $developer = New-OpenSpecInstructions $worktree
    Write-Utf8 (Join-Path $runRoot 'developer-instructions.md') $developer
    Copy-Item -LiteralPath $promptPath -Destination (Join-Path $runRoot 'initial-prompt.md') -Force
    $deadline = [DateTime]::UtcNow.AddMinutes([int]$experiment.wallClockMinutes)
    $executable = Get-CodexExecutable $CodexCommand
    $proposalState = Join-Path $runRoot 'proposal-complete.json'
    while ($true) {
        $candidateLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $operatorLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $candidate = Get-LogSummary $candidateLogs
        $operator = Get-LogSummary $operatorLogs
        if ([string]$candidate.finalMessage -match '(?m)^IMPLEMENTATION_COMPLETE\s*$') { break }
        if ($candidate.turns -ge [int]$experiment.maxTurns) { throw "$RunId exceeded $($experiment.maxTurns) candidate turns." }
        if ($candidate.turns -eq 0) { $prompt = $initial }
        else {
            $question = Get-OperatorQuestion ([string]$candidate.finalMessage)
            if ($question) {
                $questionCount = @(
                    Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.final.txt' -File |
                        Where-Object { Get-OperatorQuestion (Get-Content -Raw -LiteralPath $_.FullName) }
                ).Count
                if ($operatorLogs.Count -lt $questionCount) {
                    $answer = Invoke-OperatorAnswer $experiment ([string]$candidate.finalMessage) $question $runRoot $operatorHome $deadline $executable
                    [ordered]@{timestampUtc=[DateTime]::UtcNow.ToString('o');candidateTurn=$candidate.turns;question=$question;answer=$answer} | ConvertTo-Json -Compress | Add-Content -LiteralPath (Join-Path $runRoot 'operator-decisions.jsonl') -Encoding utf8NoBOM
                }
                else { $answer = [string]$operator.finalMessage }
                $prompt = "$answer`n`nContinue the current official OpenSpec workflow. Ask only if another genuine product decision blocks progress."
            }
            elseif (-not (Test-Path -LiteralPath $proposalState) -and [string]$candidate.finalMessage -match '(?m)^OPENSPEC_PROPOSAL_COMPLETE\s*$') {
                $validationLog = Join-Path $runRoot 'openspec-validation-proposal.log'
                $validationExit = Invoke-OpenSpecCheck $worktree ([string]$experiment.openSpec.changeName) $validationLog
                if ($validationExit -ne 0) { throw "$RunId proposal failed strict OpenSpec validation." }
                Write-JsonAtomic $proposalState ([ordered]@{completedAtUtc=[DateTime]::UtcNow.ToString('o');changeName=$experiment.openSpec.changeName;strictValidationExitCode=$validationExit})
                $prompt = @"
The proposal artifacts passed strict OpenSpec validation. Begin the apply phase
for change $($experiment.openSpec.changeName). Your first action must read
`.codex/skills/openspec-apply-change/SKILL.md`. Follow the artifact tasks,
implement and verify all product changes, and mark every task complete. Ask the
operator only if a genuine product decision blocks implementation. End with
`IMPLEMENTATION_COMPLETE` on its own line.
"@
            }
            else { throw "$RunId stopped without OPERATOR_QUESTION, OPENSPEC_PROPOSAL_COMPLETE, or IMPLEMENTATION_COMPLETE." }
        }
        $turn = $candidateLogs.Count + 1
        $out = Join-Path $runRoot ('candidate-turn-{0:d2}.jsonl' -f $turn); $err = Join-Path $runRoot ('candidate-turn-{0:d2}.stderr.txt' -f $turn); $final = Join-Path $runRoot ('candidate-turn-{0:d2}.final.txt' -f $turn)
        $result = Invoke-CodexTurn $executable $worktree $candidateHome $prompt $out $err $final $deadline ([string]$experiment.model) ([string]$experiment.reasoningEffort) $false '' '' 0 ':workspace' ([string]$candidate.threadId) $developer
        $phase = if (Test-Path -LiteralPath $proposalState) { 'openspec-apply' } else { 'openspec-propose' }
        Add-ProcessRecord (Join-Path $runRoot 'processes.jsonl') 'candidate' $phase $result
        if ($result.timedOut -or $result.exitCode -ne 0) { throw "$RunId candidate failed." }
    }
    Save-Run $experiment $RunId $worktree $candidateHome $operatorHome $runRoot $baseline $promptPath
}

$Root = [IO.Path]::GetFullPath($Root)
if ($SelfTest) {
    if ((Get-OperatorQuestion 'OPERATOR_QUESTION: Choice? Recommended: A') -notmatch 'Recommended') { throw 'Question parser self-test failed.' }
    if (Get-OperatorQuestion 'IMPLEMENTATION_COMPLETE') { throw 'Completion parser self-test failed.' }
    if ('OPENSPEC_PROPOSAL_COMPLETE' -notmatch '(?m)^OPENSPEC_PROPOSAL_COMPLETE\s*$') { throw 'Proposal parser self-test failed.' }
    'openspec runner self-test passed'; exit 0
}
if ($InternalRunId) { Invoke-One $InternalRunId $Resume.IsPresent; exit 0 }
$experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
$selected = if ($RunIds) { @($RunIds) } else { @($experiment.runIds) }
if (-not $MaxParallel) { $MaxParallel = [int]$experiment.maxParallel }
$script = $MyInvocation.MyCommand.Path; $rootValue=$Root; $resumeValue=$Resume.IsPresent; $codexValue=$CodexCommand
$results = $selected | ForEach-Object -Parallel {
    try { & $using:script -Root $using:rootValue -InternalRunId $_ -Resume:$using:resumeValue -CodexCommand $using:codexValue; [pscustomobject]@{run=$_;ok=$true;error=$null} }
    catch { [pscustomobject]@{run=$_;ok=$false;error=$_.Exception.Message} }
} -ThrottleLimit $MaxParallel
$results | Format-Table -AutoSize
$failures = @($results | Where-Object { -not $_.ok })
if ($failures.Count) { throw "OpenSpec run failures: $(($failures | ForEach-Object { "$($_.run): $($_.error)" }) -join '; ')" }
