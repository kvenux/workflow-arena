[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string[]]$Trajectories,
    [int]$MaxParallel,
    [switch]$Resume,
    [string]$InternalTrajectory,
    [string]$CodexCommand
)

. (Join-Path $PSScriptRoot 'harness-lib.ps1')

function Get-Marker([string]$Text, [string]$Name) {
    $match = [regex]::Match($Text, "(?m)^$([regex]::Escape($Name)):\s*(.+?)\s*$")
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    $null
}

function New-FullInstructions([string]$BootstrapPath) {
    $bootstrap = Get-Content -Raw -LiteralPath $BootstrapPath
    @"
<full_superpowers_experiment>
The complete pinned using-superpowers bootstrap follows. First read the same
file at `.experiment-skills/using-superpowers/SKILL.md`, announce it, and obey
it. Every referenced skill is installed under `.experiment-skills`.

$bootstrap

Experiment constraints: use the real applicable workflow, including
brainstorming, writing-plans, test-driven-development,
requesting-code-review, and verification-before-completion. Skills may be
loaded only from `.experiment-skills`. Ask product/approval questions with
`OPERATOR_QUESTION: ...`; finish only with `IMPLEMENTATION_COMPLETE`. Network,
hidden Ground Truth, oracle, rubric, sibling runs, and upstream history are
forbidden. Independent review subagents must use gpt-5.6-terra/high.

Treatment-adoption hard gate: the parent session itself MUST read
`.experiment-skills/test-driven-development/SKILL.md` after planning and before
dispatching any implementer or writing production code. Using
subagent-driven-development does not replace this gate. The resulting execution
must preserve the skill's RED-before-GREEN discipline and its evidence.
</full_superpowers_experiment>
"@
}

function Invoke-OperatorAnswer($Experiment, [string]$CandidateTurn, [string]$RunRoot, [string]$OperatorHome, [datetime]$Deadline, [string]$Executable) {
    $logs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $summary = Get-LogSummary $logs
    $task = Get-Content -Raw -LiteralPath (Join-Path $Root 'task.md')
    $materials = @('operator-guide.md','contract.md','rubric.md') | ForEach-Object { "# $_`n`n$(Get-Content -Raw -LiteralPath (Join-Path $Root "ground-truth\$_"))" }
    $prompt = "# Frozen task`n`n$task`n`n$($materials -join "`n`n")`n`n# Complete candidate turn`n`n$CandidateTurn`n`nAnswer the candidate's product question or approval request accurately against the full reference. Do not disclose code, paths, symbols, patch structure, exact tests, oracle, rubric, or arm identity. Return exactly OPERATOR_ANSWER: <answer>."
    $turn = $logs.Count + 1
    $out = Join-Path $RunRoot ('operator-turn-{0:d2}.jsonl' -f $turn)
    $err = Join-Path $RunRoot ('operator-turn-{0:d2}.stderr.txt' -f $turn)
    $final = Join-Path $RunRoot ('operator-turn-{0:d2}.final.txt' -f $turn)
    $result = Invoke-CodexTurn $Executable (Join-Path $Root 'ground-truth\reference') $OperatorHome $prompt $out $err $final $Deadline ([string]$Experiment.operatorModel) ([string]$Experiment.operatorReasoningEffort) $false '' '' 0 ':read-only' ([string]$summary.threadId) ''
    Add-ProcessRecord (Join-Path $RunRoot 'processes.jsonl') 'operator' 'clarification-or-approval' $result
    if ($result.timedOut -or $result.exitCode -ne 0) { throw 'GT operator failed.' }
    (Get-Content -Raw -LiteralPath $final).Trim()
}

function Save-Final($Experiment, [string]$Trajectory, [string]$RunId, [string]$Condition, [int]$Replicate, [string]$Worktree, [string]$CandidateHome, [string]$OperatorHome, [string]$RunRoot, [string]$Baseline, [string]$PromptPath) {
    $candidateLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'candidate-turn-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    Merge-JsonLogs $candidateLogs (Join-Path $RunRoot 'candidate.jsonl')
    Merge-JsonLogs $operatorLogs (Join-Path $RunRoot 'operator.jsonl')
    Copy-SessionTree $CandidateHome (Join-Path $RunRoot 'raw-sessions\candidate')
    Copy-SessionTree $OperatorHome (Join-Path $RunRoot 'raw-sessions\operator')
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
        schemaVersion=1; runId=$RunId; condition=$Condition; replicate=$Replicate; trajectory=$Trajectory; stage='final'; status='completed'
        startedAtUtc=$started.ToUniversalTime().ToString('o'); endedAtUtc=$ended.ToUniversalTime().ToString('o'); wallClockSeconds=[math]::Round(($ended-$started).TotalSeconds,3)
        model=$Experiment.model; reasoningEffort=$Experiment.reasoningEffort; worktree=$Worktree; baseCommit=$Baseline; testsLog=(Join-Path $RunRoot 'tests.log')
        promptSha256=(Get-FileHash $PromptPath -Algorithm SHA256).Hash.ToLowerInvariant(); candidate=(Get-LogSummary $candidateLogs); operator=(Get-LogSummary $operatorLogs); focusedTests=$tests
    }
    Write-JsonAtomic (Join-Path $RunRoot 'state.json') $metadata
    Write-JsonAtomic (Join-Path $RunRoot 'metadata.json') $metadata
    & (Join-Path $PSScriptRoot 'freeze-product-states.ps1') -Root $Root -Trajectory $Trajectory -Stage final -Worktree $Worktree -TestsLog (Join-Path $RunRoot 'tests.log') -BaseCommit $Baseline | Out-Null
    Write-EvidenceManifest $RunRoot @{ condition=$Condition; replicate=$Replicate; trajectory=$Trajectory; stage='final' }
}

function Invoke-One([string]$Trajectory) {
    $experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
    if ($Trajectory -notmatch '^(detailed|full)-r([1-3])$') { throw "Unknown trajectory: $Trajectory" }
    $kind = $Matches[1]; $replicate = [int]$Matches[2]
    $condition = if ($kind -eq 'detailed') { 'B' } else { 'F' }
    $runId = "$($condition.ToLowerInvariant())-r$replicate"
    $runRoot = Join-Path $Root "runs\$runId"
    if (Test-Path -LiteralPath (Join-Path $runRoot 'manifest.json')) { return }
    [IO.Directory]::CreateDirectory($runRoot) | Out-Null
    $worktree = Join-Path $Root "runs\worktrees\$Trajectory"
    $homeRoot = Join-Path $Root "state\codex-homes\$Trajectory"
    $candidateHome = Join-Path $homeRoot 'candidate'; $operatorHome = Join-Path $homeRoot 'operator'
    $baseline = ([string](Invoke-Git $worktree rev-list --max-parents=0 HEAD)).Trim()
    if (@(Invoke-Git $worktree remote).Count) { throw "$Trajectory has a remote." }
    $promptPath = Join-Path $Root "phase-prompts\$kind.md"
    $initial = Get-Content -Raw -LiteralPath $promptPath
    Copy-Item -LiteralPath $promptPath -Destination (Join-Path $runRoot 'initial-prompt.md') -Force
    $developer = ''
    $multiAgent = $false
    $maxSubagents = 0
    if ($kind -eq 'full') {
        $developer = New-FullInstructions (Join-Path $worktree '.experiment-skills\using-superpowers\SKILL.md')
        Write-Utf8 (Join-Path $runRoot 'developer-instructions.md') $developer
        $multiAgent = $true; $maxSubagents = [int]$experiment.maxFullSubagentsPerTrajectory
    }
    $deadline = [DateTime]::UtcNow.AddMinutes($(if ($kind -eq 'full') { [int]$experiment.fullWallClockMinutes } else { [int]$experiment.implementationWallClockMinutes }))
    $executable = Get-CodexExecutable $CodexCommand
    while ($true) {
        $logs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $summary = Get-LogSummary $logs
        if ($summary.finalMessage -match '(?m)^IMPLEMENTATION_COMPLETE\s*$') { break }
        $question = Get-Marker ([string]$summary.finalMessage) 'OPERATOR_QUESTION'
        if ($summary.turns -eq 0) { $prompt = $initial }
        elseif ($question) {
            $answer = Invoke-OperatorAnswer $experiment ([string]$summary.finalMessage) $runRoot $operatorHome $deadline $executable
            [ordered]@{timestampUtc=[DateTime]::UtcNow.ToString('o');candidateTurn=$summary.turns;question=$question;answer=$answer} | ConvertTo-Json -Compress | Add-Content -LiteralPath (Join-Path $runRoot 'operator-decisions.jsonl') -Encoding utf8NoBOM
            $prompt = "$answer`n`nContinue the same workflow."
        }
        elseif ($kind -eq 'full' -or ($Resume -and -not $summary.finalMessage)) {
            $prompt = if ($kind -eq 'full') {
                'Continue the same Superpowers workflow. If you are awaiting product approval, emit exactly OPERATOR_QUESTION: <approval request>. Otherwise proceed to the next required workflow phase.'
            }
            else { 'Continue the same direct implementation from the current worktree, verify it locally, and finish exactly IMPLEMENTATION_COMPLETE.' }
        }
        else { throw "$Trajectory stopped without a terminal or operator marker." }
        $turn = $logs.Count + 1
        $out = Join-Path $runRoot ('candidate-turn-{0:d2}.jsonl' -f $turn); $err = Join-Path $runRoot ('candidate-turn-{0:d2}.stderr.txt' -f $turn); $final = Join-Path $runRoot ('candidate-turn-{0:d2}.final.txt' -f $turn)
        $result = Invoke-CodexTurn $executable $worktree $candidateHome $prompt $out $err $final $deadline ([string]$experiment.model) ([string]$experiment.reasoningEffort) $multiAgent ([string]$experiment.subagentModel) ([string]$experiment.subagentReasoningEffort) $maxSubagents ':workspace' ([string]$summary.threadId) $developer
        Add-ProcessRecord (Join-Path $runRoot 'processes.jsonl') 'candidate' $kind $result
        if ($result.timedOut -or $result.exitCode -ne 0) { throw "$Trajectory candidate failed." }
    }
    Save-Final $experiment $Trajectory $runId $condition $replicate $worktree $candidateHome $operatorHome $runRoot $baseline $promptPath
}

$Root = [IO.Path]::GetFullPath($Root)
if (-not $CodexCommand) { $CodexCommand = Get-CodexExecutable }
if ($InternalTrajectory) { Invoke-One $InternalTrajectory; exit 0 }
$experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
$selected = if ($Trajectories) { @($Trajectories) } else { @($experiment.independentExecutionOrder) }
if (-not $MaxParallel) { $MaxParallel = [int]$experiment.maxParallelIndependentTrajectories }
$script = $MyInvocation.MyCommand.Path; $rootValue=$Root; $resumeValue=$Resume.IsPresent; $codexValue=$CodexCommand
$results = $selected | ForEach-Object -Parallel {
    try { & $using:script -Root $using:rootValue -InternalTrajectory $_ -Resume:$using:resumeValue -CodexCommand $using:codexValue; [pscustomobject]@{trajectory=$_;ok=$true;error=$null} }
    catch { [pscustomobject]@{trajectory=$_;ok=$false;error=$_.Exception.Message} }
} -ThrottleLimit $MaxParallel
$results | Format-Table -AutoSize
$failures = @($results | Where-Object { -not $_.ok })
if ($failures.Count) { throw "Independent failures: $(($failures | ForEach-Object { "$($_.trajectory): $($_.error)" }) -join '; ')" }
