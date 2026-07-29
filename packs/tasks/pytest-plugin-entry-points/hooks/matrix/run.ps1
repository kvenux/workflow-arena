[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath,
    [string[]]$RunIds,
    [switch]$Resume,
    [switch]$FinalizeTimedOut,
    [string]$InternalRunId,
    [string]$CodexCommand
)

. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..\..\campaigns\critical-skills-ablation-v1\scripts\harness-lib.ps1')))

function Get-OperatorQuestion([string]$Text) {
    $match = [regex]::Match($Text, '(?s)OPERATOR_QUESTION:\s*(.+?)\s*$')
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    # Preserve a usable run when a treatment asks a clear product question but
    # omits the experiment marker. The complete turn is still retained as
    # evidence and supplied to the hidden operator.
    $trimmed = $Text.Trim()
    if ($trimmed.EndsWith('?')) { return $trimmed }
    # Workflow skills sometimes render a clear approval gate as an imperative
    # sentence ending in a period (for example, "review and confirm whether to
    # proceed"). Treat only that narrow review/approval shape as a question;
    # the complete candidate turn remains the evidence supplied to the hidden
    # operator, and the harness does not manufacture an approval itself.
    $approvalGate = [regex]::Match(
        $trimmed,
        '(?im)^(?<question>.*\b(?:review|approve|confirm)\b.*\b(?:proceed|continue|implementation plan|specification|design)\b.*[.!]?)\s*$'
    )
    if ($approvalGate.Success) { return $approvalGate.Groups['question'].Value.Trim() }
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

function New-TreatmentInstructions($Row) {
    $common = @"
This is a controlled workflow experiment. Work only in the current checkout.
Do not use the network, sibling runs, hidden evaluation assets, or skills that
are not installed in this checkout. Preserve every explicit requirement and
verify the implementation. End with exactly `OPERATOR_QUESTION: ...` when
product-owner input is required or `IMPLEMENTATION_COMPLETE` when complete.
"@
    switch ([string]$Row.arm) {
        'B' { return "$common`nNo workflow skill is available. Implement the task directly." }
        'S' { return "$common`nSUPERPOWERS FULL MODE. First read `.experiment-skills/using-superpowers/SKILL.md`, then faithfully follow the relevant installed Superpowers skills, including design clarification, planning, test-driven development, review, and verification." }
        'O' { return "$common`nOPENSPEC MODE. First read `.codex/skills/openspec-propose/SKILL.md`. Complete the proposal workflow, then read `.codex/skills/openspec-apply-change/SKILL.md` and complete the apply workflow. Do not read other OpenSpec skills." }
        'G' { return "$common`nGRILL ME MODE. First read `.experiment-skills/grill-me/SKILL.md`, follow it faithfully, and read `.experiment-skills/grilling/SKILL.md` when directed. Ask each required product question through OPERATOR_QUESTION before implementation." }
        'P' { return "$common`nPONYTAIL FULL MODE. First read `.experiment-skills/ponytail/SKILL.md` and follow it faithfully for the entire task." }
        'D' { return "$common`nSUPERPOWERS BRAINSTORMING-ONLY MODE. First read `.experiment-skills/brainstorming/SKILL.md` and follow it faithfully to clarify the design with the product operator one question at a time and obtain design approval. No other workflow skill is available. After approval, implement the approved design directly, run focused verification, and finish without dispatching review subagents." }
        'E' { return "$common`nSUPERPOWERS BRAINSTORMING PLUS TARGETED REVIEW MODE. First read `.experiment-skills/brainstorming/SKILL.md` and follow it faithfully to clarify the design with the product operator one question at a time and obtain design approval. Then implement the approved design directly and verify it. After implementation, read `.experiment-skills/requesting-code-review/SKILL.md`, dispatch exactly one independent reviewer focused on correctness and contract gaps, address actionable findings, rerun focused verification, and finish. Do not use any other workflow skill." }
        'M0' { return "$common`nMATRIXSPEC NO-FULL-BASELINE MODE. First add `$PWD\.experiment-bin` to PATH and read `.agents/skills/matspec/SKILL.md`. Follow the seven-stage MatrixSpec workflow using the documented delta-only override because no full baseline exists. Do not create a retrospective full baseline." }
        'M1' { return "$common`nMATRIXSPEC FULL-BASELINE MODE. First add `$PWD\.experiment-bin` to PATH and read `.agents/skills/matspec/SKILL.md`. Before feature work, generate and validate a full repository baseline, then faithfully complete all seven MatrixSpec change stages through implementation, review, and done." }
        default { throw "Unknown experiment arm: $($Row.arm)" }
    }
}

function Get-ProductDiffIncludingUntracked(
    [string]$Worktree,
    [string]$Baseline,
    [string[]]$Paths = @()
) {
    $diffArguments = @('diff', '--binary', $Baseline)
    $untrackedArguments = @('ls-files', '--others', '--exclude-standard')
    if ($Paths.Count) {
        $diffArguments += '--'
        $diffArguments += $Paths
        $untrackedArguments += '--'
        $untrackedArguments += $Paths
    }

    $lines = [Collections.Generic.List[string]]::new()
    foreach ($line in @(Invoke-Git $Worktree @diffArguments)) {
        $lines.Add([string]$line)
    }
    foreach ($relative in @(Invoke-Git $Worktree @untrackedArguments)) {
        Push-Location $Worktree
        try {
            $newFileDiff = @(& git diff --no-index --binary -- /dev/null ([string]$relative) 2>&1)
            $exitCode = $LASTEXITCODE
        }
        finally {
            Pop-Location
        }
        if ($exitCode -notin @(0, 1)) {
            throw "Could not capture untracked product file '$relative'."
        }
        foreach ($line in $newFileDiff) {
            $lines.Add([string]$line)
        }
    }
    $lines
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

function Save-Run($Context, $Row, [string]$RunId, [string]$Worktree, [string]$CandidateHome, [string]$OperatorHome, [string]$RunRoot, [string]$Baseline, [string]$PromptPath, [string]$Status = 'completed') {
    $candidateLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'candidate-turn-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    Merge-JsonLogs $candidateLogs (Join-Path $RunRoot 'candidate.jsonl')
    Merge-JsonLogs $operatorLogs (Join-Path $RunRoot 'operator.jsonl')
    Copy-SessionTree $CandidateHome (Join-Path $RunRoot 'raw-sessions\candidate')
    Copy-SessionTree $OperatorHome (Join-Path $RunRoot 'raw-sessions\operator')
    $tests = @(Invoke-FocusedTests $Worktree $RunRoot ([pscustomobject]@{focusedTests=@($Context.task.validation.focusedTests)}))
    Get-ProductDiffIncludingUntracked $Worktree $Baseline | Set-Content -LiteralPath (Join-Path $RunRoot 'product.diff') -Encoding utf8NoBOM
    $productPaths = @($Context.task.validation.productDiffPaths | ForEach-Object { [string]$_ })
    Get-ProductDiffIncludingUntracked $Worktree $Baseline $productPaths | Set-Content -LiteralPath (Join-Path $RunRoot 'product-code.diff') -Encoding utf8NoBOM
    (Invoke-Git $Worktree status --short) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-status.txt') -Encoding utf8NoBOM
    (Invoke-Git $Worktree diff --stat $Baseline) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-diff-stat.txt') -Encoding utf8NoBOM
    (Invoke-Git $Worktree log --oneline --decorate -10) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-log.txt') -Encoding utf8NoBOM
    Export-CommandLog (Join-Path $RunRoot 'candidate.jsonl') (Join-Path $RunRoot 'commands.log')
    $records = @(Get-Content -LiteralPath (Join-Path $RunRoot 'processes.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    $started = @($records | ForEach-Object { [datetime]$_.startedAtUtc } | Sort-Object | Select-Object -First 1)[0]
    $ended = @($records | ForEach-Object { [datetime]$_.endedAtUtc } | Sort-Object | Select-Object -Last 1)[0]
    $metadata = [ordered]@{
        schemaVersion=1; runId=$RunId; arm=[string]$Row.arm; condition=[string]$Row.arm; status=$Status
        startedAtUtc=$started.ToUniversalTime().ToString('o'); endedAtUtc=$ended.ToUniversalTime().ToString('o')
        wallClockSeconds=[math]::Round(($ended-$started).TotalSeconds,3); model=$Context.experiment.model; reasoningEffort=$Context.experiment.reasoningEffort
        worktree=$Worktree; baseCommit=$Baseline; promptSha256=(Get-FileHash $PromptPath -Algorithm SHA256).Hash.ToLowerInvariant()
        candidate=(Get-LogSummary $candidateLogs); operator=(Get-LogSummary $operatorLogs); operatorDecisionCount=$operatorLogs.Count
        focusedTests=$tests
        treatment=[ordered]@{capability=[string]$Row.capability;treatment=[string]$Row.treatment;factors=$Row.factors}
    }
    Write-JsonAtomic (Join-Path $RunRoot 'state.json') $metadata
    Write-JsonAtomic (Join-Path $RunRoot 'metadata.json') $metadata
    Write-EvidenceManifest $RunRoot @{condition=[string]$Row.arm;runId=$RunId;stage='final'}
}

function Invoke-One([string]$RunId, [bool]$Continue, [bool]$Finalize = $false) {
    $context = Get-Context
    $rows = @($context.plan.rows | Where-Object runId -eq $RunId)
    if ($rows.Count -ne 1) { throw "Unknown run: $RunId" }
    $row = $rows[0]
    $runRoot = Join-Path $Root "runs\$RunId"
    if (Test-Path -LiteralPath (Join-Path $runRoot 'manifest.json')) { return }
    $partialLogs = @(Get-ChildItem -LiteralPath $runRoot -Filter 'candidate-turn-*.jsonl' -ErrorAction SilentlyContinue)
    if (-not $Continue -and $partialLogs.Count) { throw "$RunId has partial evidence; pass -Resume." }
    [IO.Directory]::CreateDirectory($runRoot) | Out-Null
    $worktree = Join-Path $Root "runs\worktrees\$RunId"
    $baseline = [string]$context.task.baseline.commit
    if ($Continue -and $partialLogs.Count) {
        $roots = @(& git -C $worktree rev-list --max-parents=0 HEAD 2>$null)
        & git -C $worktree merge-base --is-ancestor $baseline HEAD 2>$null
        $baselineIsAncestor = $LASTEXITCODE -eq 0
        $remotes = @(& git -C $worktree remote 2>$null)
        # A treatment may legitimately commit plans or implementation while a
        # multi-turn run is in progress. Preserve the isolation invariant by
        # requiring the frozen baseline to remain the sole history root and an
        # ancestor of HEAD, instead of requiring HEAD itself to remain frozen.
        if (-not $baselineIsAncestor -or $roots.Count -ne 1 -or ([string]$roots[0]).Trim() -ne $baseline -or $remotes.Count) {
            throw "$RunId lost its sealed Git boundary while resuming."
        }
    }
    else { Assert-FrozenGit $worktree $baseline | Out-Null }
    $homeRoot = Join-Path $Root "state\codex-homes\$RunId"
    $candidateHome = Join-Path $homeRoot 'candidate'
    $operatorHome = Join-Path $homeRoot 'operator'
    $auth = Join-Path $env:USERPROFILE '.codex\auth.json'
    if (-not (Test-Path -LiteralPath $auth -PathType Leaf)) { throw "Missing Codex auth: $auth" }
    Initialize-CodexHome $candidateHome $auth
    Initialize-CodexHome $operatorHome $auth
    $promptPath = Join-Path $context.workspace ([string]$context.task.assets.task)
    if ($Finalize) {
        $processPath = Join-Path $runRoot 'processes.jsonl'
        $lastProcess = Get-Content -LiteralPath $processPath -Tail 1 | ConvertFrom-Json
        if ([string]$lastProcess.actor -ne 'candidate' -or -not [bool]$lastProcess.timedOut) {
            throw "$RunId cannot be finalized as timed out because its last process record is not a candidate timeout."
        }
        Save-Run $context $row $RunId $worktree $candidateHome $operatorHome $runRoot $baseline $promptPath 'timed_out'
        return
    }
    $initial = Get-Content -Raw -LiteralPath $promptPath
    $developer = New-TreatmentInstructions $row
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
        if ($candidate.turns -eq 0 -or -not [string]$candidate.finalMessage) { $prompt = $initial }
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
    Save-Run $context $row $RunId $worktree $candidateHome $operatorHome $runRoot $baseline $promptPath
}

$Root = [IO.Path]::GetFullPath($Root)
if ($InternalRunId) { Invoke-One $InternalRunId $Resume.IsPresent $FinalizeTimedOut.IsPresent; exit 0 }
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
if ($failures.Count) { throw "Matrix run failures: $(($failures | ForEach-Object { "$($_.run): $($_.error)" }) -join '; ')" }
