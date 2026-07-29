[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath,
    [string[]]$RunIds,
    [switch]$Resume,
    [string]$InternalRunId,
    [string]$CodexCommand
)

. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..\..\campaigns\critical-skills-ablation-v1\scripts\harness-lib.ps1')))

function Get-OperatorQuestion([string]$Text) {
    $match = [regex]::Match($Text, '(?s)OPERATOR_QUESTION:\s*(.+?)\s*$')
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    $null
}

function Get-Context {
    $resolvedExperiment = (Resolve-Path -LiteralPath $ExperimentPath).Path
    $experimentDirectory = Split-Path -Parent $resolvedExperiment
    $experiment = Read-JsonFile $resolvedExperiment
    $workspace = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.workspaceRoot)))
    $taskPath = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.taskPack)))
    [pscustomobject]@{ experiment=$experiment; workspace=$workspace; task=(Read-JsonFile $taskPath); plan=(Read-JsonFile $PlanPath) }
}

function New-PonytailInstructions([string]$Worktree) {
    $skill = Get-Content -Raw -LiteralPath (Join-Path $Worktree '.experiment-skills\ponytail\SKILL.md')
    @"
<ponytail_experiment>
PONYTAIL MODE ACTIVE — level: full

This is a controlled Ponytail treatment. Your first action must read
`.experiment-skills/ponytail/SKILL.md`. Follow it faithfully for the entire
task. Do not load any other skill. Subagents, if used, must follow the same
Ponytail rules. Preserve validation, error handling, security, accessibility,
and every explicit requirement. Finish with exactly `OPERATOR_QUESTION: ...`
when product-owner input is required or `IMPLEMENTATION_COMPLETE` when the
implementation is complete and verified.

Pinned Ponytail instructions:
$skill
</ponytail_experiment>
"@
}

function Invoke-OperatorAnswer($Context, [string]$CandidateTurn, [string]$Question, [string]$RunRoot, [string]$OperatorHome, [datetime]$Deadline, [string]$Executable) {
    $logs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $summary = Get-LogSummary $logs
    $taskText = Get-Content -Raw -LiteralPath (Join-Path $Context.workspace ([string]$Context.task.assets.task))
    $materials = foreach ($name in @('operatorGuide','contract','rubric')) {
        $path = Join-Path $Context.workspace ([string]$Context.task.assets.$name)
        "# $name`n`n$(Get-Content -Raw -LiteralPath $path)"
    }
    $prompt = @"
# Frozen task

$taskText

$($materials -join "`n`n")

# Complete candidate turn

$CandidateTurn

# Candidate question

$Question

Answer only from the hidden Ground Truth. Do not reveal code, paths, symbols,
patches, exact tests, oracle, rubric, or treatment identity. Return exactly
`OPERATOR_ANSWER: <answer>`.
"@
    $turn = $logs.Count + 1
    $out = Join-Path $RunRoot ('operator-turn-{0:d2}.jsonl' -f $turn)
    $err = Join-Path $RunRoot ('operator-turn-{0:d2}.stderr.txt' -f $turn)
    $final = Join-Path $RunRoot ('operator-turn-{0:d2}.final.txt' -f $turn)
    $reference = Join-Path $Context.workspace ([string]$Context.task.assets.reference)
    $result = Invoke-CodexTurn $Executable $reference $OperatorHome $prompt $out $err $final $Deadline ([string]$Context.experiment.model) ([string]$Context.experiment.reasoningEffort) $false '' '' 0 ':read-only' ([string]$summary.threadId) ''
    Add-ProcessRecord (Join-Path $RunRoot 'processes.jsonl') 'operator' 'answer' $result
    if ($result.timedOut -or $result.exitCode -ne 0) { throw "GT operator failed for $RunRoot." }
    (Get-Content -Raw -LiteralPath $final).Trim()
}

function Save-Run($Context, [string]$RunId, [string]$Worktree, [string]$CandidateHome, [string]$OperatorHome, [string]$RunRoot, [string]$Baseline, [string]$PromptPath) {
    $candidateLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'candidate-turn-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    Merge-JsonLogs $candidateLogs (Join-Path $RunRoot 'candidate.jsonl')
    Merge-JsonLogs $operatorLogs (Join-Path $RunRoot 'operator.jsonl')
    Copy-SessionTree $CandidateHome (Join-Path $RunRoot 'raw-sessions\candidate')
    Copy-SessionTree $OperatorHome (Join-Path $RunRoot 'raw-sessions\operator')
    $tests = @(Invoke-FocusedTests $Worktree $RunRoot ([pscustomobject]@{focusedTests=@($Context.task.validation.focusedTests)}))
    (Invoke-Git $Worktree diff --binary $Baseline) | Set-Content -LiteralPath (Join-Path $RunRoot 'product.diff') -Encoding utf8NoBOM
    $productPaths = @($Context.task.validation.productDiffPaths | ForEach-Object { [string]$_ })
    (Invoke-Git $Worktree diff --binary $Baseline -- @productPaths) | Set-Content -LiteralPath (Join-Path $RunRoot 'product-code.diff') -Encoding utf8NoBOM
    (Invoke-Git $Worktree status --short) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-status.txt') -Encoding utf8NoBOM
    (Invoke-Git $Worktree diff --stat $Baseline) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-diff-stat.txt') -Encoding utf8NoBOM
    (Invoke-Git $Worktree log --oneline --decorate -10) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-log.txt') -Encoding utf8NoBOM
    Export-CommandLog (Join-Path $RunRoot 'candidate.jsonl') (Join-Path $RunRoot 'commands.log')
    $records = @(Get-Content -LiteralPath (Join-Path $RunRoot 'processes.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    $started = @($records | ForEach-Object { [datetime]$_.startedAtUtc } | Sort-Object | Select-Object -First 1)[0]
    $ended = @($records | ForEach-Object { [datetime]$_.endedAtUtc } | Sort-Object | Select-Object -Last 1)[0]
    $metadata = [ordered]@{
        schemaVersion=1; runId=$RunId; condition='ponytail-full'; status='completed'
        startedAtUtc=$started.ToUniversalTime().ToString('o'); endedAtUtc=$ended.ToUniversalTime().ToString('o')
        wallClockSeconds=[math]::Round(($ended-$started).TotalSeconds,3); model=$Context.experiment.model; reasoningEffort=$Context.experiment.reasoningEffort
        worktree=$Worktree; baseCommit=$Baseline; promptSha256=(Get-FileHash $PromptPath -Algorithm SHA256).Hash.ToLowerInvariant()
        candidate=(Get-LogSummary $candidateLogs); operator=(Get-LogSummary $operatorLogs); operatorDecisionCount=$operatorLogs.Count
        focusedTests=$tests
        treatment=[ordered]@{capability='ponytail-16f2980';treatment='full';sourceCommit='16f29800fd2681bdf24f3eb4ccffe38be3baec6b';skills=@('ponytail')}
    }
    Write-JsonAtomic (Join-Path $RunRoot 'state.json') $metadata
    Write-JsonAtomic (Join-Path $RunRoot 'metadata.json') $metadata
    Write-EvidenceManifest $RunRoot @{condition='ponytail-full';runId=$RunId;stage='final'}
}

function Invoke-One([string]$RunId, [bool]$Continue) {
    $context = Get-Context
    $row = @($context.plan.rows | Where-Object runId -eq $RunId)
    if ($row.Count -ne 1) { throw "Unknown run: $RunId" }
    $runRoot = Join-Path $Root "runs\$RunId"
    if (Test-Path -LiteralPath (Join-Path $runRoot 'manifest.json')) { return }
    if (-not $Continue -and (Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.jsonl' -ErrorAction SilentlyContinue)) { throw "$RunId has partial evidence; pass -Resume." }
    [IO.Directory]::CreateDirectory($runRoot) | Out-Null
    $worktree = Join-Path $Root "runs\worktrees\$RunId"
    $baseline = [string]$context.task.baseline.commit
    Assert-FrozenGit $worktree $baseline | Out-Null
    $homeRoot = Join-Path $Root "state\codex-homes\$RunId"
    $candidateHome = Join-Path $homeRoot 'candidate'
    $operatorHome = Join-Path $homeRoot 'operator'
    $auth = Join-Path $env:USERPROFILE '.codex\auth.json'
    if (-not (Test-Path -LiteralPath $auth -PathType Leaf)) { throw "Missing Codex auth: $auth" }
    Initialize-CodexHome $candidateHome $auth
    Initialize-CodexHome $operatorHome $auth
    $promptPath = Join-Path $context.workspace ([string]$context.task.assets.task)
    $initial = Get-Content -Raw -LiteralPath $promptPath
    $developer = New-PonytailInstructions $worktree
    Write-Utf8 (Join-Path $runRoot 'developer-instructions.md') $developer
    Copy-Item -LiteralPath $promptPath -Destination (Join-Path $runRoot 'initial-prompt.md') -Force
    $deadline = [DateTime]::UtcNow.AddMinutes([int]$context.experiment.driverConfig.wallClockMinutes)
    $executable = Get-CodexExecutable $CodexCommand
    while ($true) {
        $candidateLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $operatorLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $candidate = Get-LogSummary $candidateLogs
        $operator = Get-LogSummary $operatorLogs
        if ([string]$candidate.finalMessage -match '(?m)^IMPLEMENTATION_COMPLETE\s*$') { break }
        if ($candidate.turns -ge [int]$context.experiment.driverConfig.maxTurns) { throw "$RunId exceeded the candidate turn limit." }
        if ([long]$candidate.usage.totalTokens -ge [long]$context.experiment.driverConfig.softTokenCap) { throw "$RunId reached the soft token cap." }
        if ($candidate.turns -eq 0) { $prompt = $initial }
        else {
            $question = Get-OperatorQuestion ([string]$candidate.finalMessage)
            if (-not $question) { throw "$RunId stopped without OPERATOR_QUESTION or IMPLEMENTATION_COMPLETE." }
            if ($operator.turns -lt $candidate.turns) {
                $answer = Invoke-OperatorAnswer $context ([string]$candidate.finalMessage) $question $runRoot $operatorHome $deadline $executable
                [ordered]@{timestampUtc=[DateTime]::UtcNow.ToString('o');candidateTurn=$candidate.turns;question=$question;answer=$answer} | ConvertTo-Json -Compress | Add-Content -LiteralPath (Join-Path $runRoot 'operator-decisions.jsonl') -Encoding utf8NoBOM
            } else { $answer = [string]$operator.finalMessage }
            $prompt = "$answer`n`nContinue the task. End with OPERATOR_QUESTION or IMPLEMENTATION_COMPLETE exactly as specified."
        }
        $turn = $candidateLogs.Count + 1
        $out = Join-Path $runRoot ('candidate-turn-{0:d2}.jsonl' -f $turn)
        $err = Join-Path $runRoot ('candidate-turn-{0:d2}.stderr.txt' -f $turn)
        $final = Join-Path $runRoot ('candidate-turn-{0:d2}.final.txt' -f $turn)
        $result = Invoke-CodexTurn $executable $worktree $candidateHome $prompt $out $err $final $deadline ([string]$context.experiment.model) ([string]$context.experiment.reasoningEffort) $true ([string]$context.experiment.driverConfig.subagentModel) ([string]$context.experiment.driverConfig.subagentReasoningEffort) ([int]$context.experiment.driverConfig.maxSubagentsPerRun) ':workspace' ([string]$candidate.threadId) $developer
        Add-ProcessRecord (Join-Path $runRoot 'processes.jsonl') 'candidate' 'implement' $result
        if ($result.timedOut -or $result.exitCode -ne 0) { throw "$RunId candidate failed." }
    }
    Save-Run $context $RunId $worktree $candidateHome $operatorHome $runRoot $baseline $promptPath
}

$Root = [IO.Path]::GetFullPath($Root)
if ($InternalRunId) { Invoke-One $InternalRunId $Resume.IsPresent; exit 0 }
$context = Get-Context
$selected = if ($RunIds) { @($RunIds) } else { @($context.plan.rows.runId) }
$script = $MyInvocation.MyCommand.Path
$rootValue=$Root; $experimentValue=$ExperimentPath; $planValue=$PlanPath; $resumeValue=$Resume.IsPresent; $codexValue=$CodexCommand
$results = $selected | ForEach-Object -Parallel {
    try { & $using:script -Root $using:rootValue -ExperimentPath $using:experimentValue -PlanPath $using:planValue -InternalRunId $_ -Resume:$using:resumeValue -CodexCommand $using:codexValue; [pscustomobject]@{run=$_;ok=$true;error=$null} }
    catch { [pscustomobject]@{run=$_;ok=$false;error=$_.Exception.Message} }
} -ThrottleLimit ([int]$context.experiment.driverConfig.maxParallel)
$results | Format-Table -AutoSize
$failures = @($results | Where-Object { -not $_.ok })
if ($failures.Count) { throw "Ponytail run failures: $(($failures | ForEach-Object { "$($_.run): $($_.error)" }) -join '; ')" }
