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

function New-GrillInstructions([string]$Worktree) {
    $wrapper = Get-Content -Raw -LiteralPath (Join-Path $Worktree '.experiment-skills\grill-me\SKILL.md')
    $primitive = Get-Content -Raw -LiteralPath (Join-Path $Worktree '.experiment-skills\grilling\SKILL.md')
    @"
<grill_me_experiment>
This is a controlled Grill Me treatment. The only permitted skills are the
project-local `grill-me` wrapper and its `grilling` primitive. Your first two
actions must read, in order:

1. `.experiment-skills/grill-me/SKILL.md`
2. `.experiment-skills/grilling/SKILL.md`

Then follow them faithfully. Ask exactly one product decision per turn and
include your recommended answer. End every interview turn with exactly one
single-line marker: `OPERATOR_QUESTION: <question and recommended answer>`.
Look up repository facts yourself; ask the operator only for product decisions.
Do not edit code before the operator confirms shared understanding. When you
believe the decision tree is resolved, use the same marker to request explicit
confirmation and authorization to implement. After confirmation, implement and
verify the frozen task without loading any other skill or using subagents. End
only with `IMPLEMENTATION_COMPLETE` on its own line.

Pinned wrapper:
$wrapper

Pinned primitive:
$primitive
</grill_me_experiment>
"@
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

# Parsed Grill Me question

$Question

Answer this one product decision from the hidden Ground Truth. Evaluate the
candidate's recommended answer when present. If the candidate asks whether
shared understanding is complete, approve only when its stated understanding
covers the required behavior; otherwise name the unresolved behavioral area.
Do not reveal code, paths, symbols, patches, exact tests, oracle, rubric, or arm
identity. Return exactly `OPERATOR_ANSWER: <answer>`.
"@
    $turn = $logs.Count + 1
    $out = Join-Path $RunRoot ('operator-turn-{0:d2}.jsonl' -f $turn)
    $err = Join-Path $RunRoot ('operator-turn-{0:d2}.stderr.txt' -f $turn)
    $final = Join-Path $RunRoot ('operator-turn-{0:d2}.final.txt' -f $turn)
    $result = Invoke-CodexTurn $Executable (Join-Path $Root 'ground-truth\reference') $OperatorHome $prompt $out $err $final $Deadline ([string]$Experiment.operatorModel) ([string]$Experiment.operatorReasoningEffort) $false '' '' 0 ':read-only' ([string]$summary.threadId) ''
    Add-ProcessRecord (Join-Path $RunRoot 'processes.jsonl') 'operator' 'grill-answer' $result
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
    $tests = @(Invoke-FocusedTests $Worktree $RunRoot $Experiment)
    foreach ($item in @(
        @{name='product.diff';args=@('diff','--binary',$Baseline)}, @{name='git-status.txt';args=@('status','--short')},
        @{name='git-diff-stat.txt';args=@('diff','--stat',$Baseline)}, @{name='git-log.txt';args=@('log','--oneline','--decorate','-10')}
    )) { (Invoke-Git $Worktree @($item.args)) | Set-Content -LiteralPath (Join-Path $RunRoot $item.name) -Encoding utf8NoBOM }
    $scopeArgs = @('diff','--binary',$Baseline,'--') + @($Experiment.productScope | ForEach-Object { [string]$_ })
    (Invoke-Git $Worktree @scopeArgs) | Set-Content -LiteralPath (Join-Path $RunRoot 'product-code.diff') -Encoding utf8NoBOM
    Export-CommandLog (Join-Path $RunRoot 'candidate.jsonl') (Join-Path $RunRoot 'commands.log')
    $records = @(Get-Content -LiteralPath (Join-Path $RunRoot 'processes.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    $started = @($records | ForEach-Object { [datetime]$_.startedAtUtc } | Sort-Object | Select-Object -First 1)[0]
    $ended = @($records | ForEach-Object { [datetime]$_.endedAtUtc } | Sort-Object | Select-Object -Last 1)[0]
    $metadata = [ordered]@{
        schemaVersion=1;runId=$RunId;condition='grill-me';status='completed';startedAtUtc=$started.ToUniversalTime().ToString('o');endedAtUtc=$ended.ToUniversalTime().ToString('o')
        wallClockSeconds=[math]::Round(($ended-$started).TotalSeconds,3);model=$Experiment.model;reasoningEffort=$Experiment.reasoningEffort;worktree=$Worktree;baseCommit=$Baseline
        promptSha256=(Get-FileHash $PromptPath -Algorithm SHA256).Hash.ToLowerInvariant();candidate=(Get-LogSummary $candidateLogs);operator=(Get-LogSummary $operatorLogs)
        operatorDecisionCount=$operatorLogs.Count;focusedTests=$tests;treatment=[ordered]@{capability='mattpocock-grill-me';sourceCommit=$Experiment.grillMe.commit;skills=@('grill-me','grilling')}
    }
    Write-JsonAtomic (Join-Path $RunRoot 'state.json') $metadata
    Write-JsonAtomic (Join-Path $RunRoot 'metadata.json') $metadata
    Write-EvidenceManifest $RunRoot @{condition='grill-me';runId=$RunId;stage='final'}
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
    $baseline = ([string](Invoke-Git $worktree rev-list --max-parents=0 HEAD)).Trim()
    Assert-FrozenGit $worktree $baseline | Out-Null
    $promptPath = Join-Path $Root ([string]$experiment.candidatePrompt)
    $initial = Get-Content -Raw -LiteralPath $promptPath
    $developer = New-GrillInstructions $worktree
    Write-Utf8 (Join-Path $runRoot 'developer-instructions.md') $developer
    Copy-Item -LiteralPath $promptPath -Destination (Join-Path $runRoot 'initial-prompt.md') -Force
    $deadline = [DateTime]::UtcNow.AddMinutes([int]$experiment.wallClockMinutes)
    $executable = Get-CodexExecutable $CodexCommand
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
            if (-not $question) { throw "$RunId stopped without OPERATOR_QUESTION or IMPLEMENTATION_COMPLETE." }
            if ($operator.turns -lt $candidate.turns) {
                $answer = Invoke-OperatorAnswer $experiment ([string]$candidate.finalMessage) $question $runRoot $operatorHome $deadline $executable
                [ordered]@{timestampUtc=[DateTime]::UtcNow.ToString('o');candidateTurn=$candidate.turns;question=$question;answer=$answer} | ConvertTo-Json -Compress | Add-Content -LiteralPath (Join-Path $runRoot 'operator-decisions.jsonl') -Encoding utf8NoBOM
            }
            else { $answer = [string]$operator.finalMessage }
            $prompt = "$answer`n`nContinue the same Grill Me workflow. Ask one decision at a time, or implement after explicit confirmation."
        }
        $turn = $candidateLogs.Count + 1
        $out = Join-Path $runRoot ('candidate-turn-{0:d2}.jsonl' -f $turn); $err = Join-Path $runRoot ('candidate-turn-{0:d2}.stderr.txt' -f $turn); $final = Join-Path $runRoot ('candidate-turn-{0:d2}.final.txt' -f $turn)
        $result = Invoke-CodexTurn $executable $worktree $candidateHome $prompt $out $err $final $deadline ([string]$experiment.model) ([string]$experiment.reasoningEffort) $false '' '' 0 ':workspace' ([string]$candidate.threadId) $developer
        Add-ProcessRecord (Join-Path $runRoot 'processes.jsonl') 'candidate' 'grill-or-implement' $result
        if ($result.timedOut -or $result.exitCode -ne 0) { throw "$RunId candidate failed." }
    }
    Save-Run $experiment $RunId $worktree $candidateHome $operatorHome $runRoot $baseline $promptPath
}

$Root = [IO.Path]::GetFullPath($Root)
if ($SelfTest) {
    if ((Get-OperatorQuestion 'OPERATOR_QUESTION: Choice? Recommended: A') -notmatch 'Recommended') { throw 'Question parser self-test failed.' }
    if (Get-OperatorQuestion 'IMPLEMENTATION_COMPLETE') { throw 'Completion parser self-test failed.' }
    'grill-me runner self-test passed'; exit 0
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
if ($failures.Count) { throw "Grill Me run failures: $(($failures | ForEach-Object { "$($_.run): $($_.error)" }) -join '; ')" }
