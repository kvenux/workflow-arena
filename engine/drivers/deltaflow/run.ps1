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

. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\campaigns\critical-skills-ablation-v1\scripts\harness-lib.ps1')))

function Get-Context {
    $resolvedExperiment = (Resolve-Path -LiteralPath $ExperimentPath).Path
    $experimentDirectory = Split-Path -Parent $resolvedExperiment
    $experiment = Read-JsonFile $resolvedExperiment
    $workspace = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.workspaceRoot)))
    $taskPath = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.taskPack)))
    [pscustomobject]@{
        experiment = $experiment
        workspace = $workspace
        task = Read-JsonFile $taskPath
        plan = Read-JsonFile $PlanPath
    }
}

function Get-OperatorQuestion([string]$Text) {
    $match = [regex]::Match($Text, '(?s)OPERATOR_QUESTION:\s*(.+?)\s*$')
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    return $null
}

function Initialize-DeltaFlowCodexHome([string]$CodexHome, [string]$AuthSource) {
    $lastError = $null
    foreach ($attempt in 1..3) {
        try {
            Initialize-CodexHome $CodexHome $AuthSource
            return
        }
        catch {
            $lastError = $_
            if ($attempt -lt 3) { Start-Sleep -Seconds $attempt }
        }
    }
    throw $lastError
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
    foreach ($line in @(Invoke-Git $Worktree @diffArguments)) { $lines.Add([string]$line) }
    foreach ($relative in @(Invoke-Git $Worktree @untrackedArguments)) {
        Push-Location $Worktree
        try {
            $newFileDiff = @(& git diff --no-index --binary -- /dev/null ([string]$relative) 2>&1)
            $exitCode = $LASTEXITCODE
        }
        finally { Pop-Location }
        if ($exitCode -notin @(0, 1)) { throw "Could not capture untracked product file '$relative'." }
        foreach ($line in $newFileDiff) { $lines.Add([string]$line) }
    }
    $lines
}

function Get-OperatorMaterials($Context) {
    $parts = [Collections.Generic.List[string]]::new()
    foreach ($name in @('operatorGuide','contract','rubric')) {
        $path = Join-Path $Context.workspace ([string]$Context.task.assets.$name)
        $parts.Add("# $name`n`n$(Get-Content -Raw -LiteralPath $path)")
    }
    $oracleAssets = @(Get-Value $Context.experiment.driverConfig @('operatorOracleAssets') @())
    for ($index = 0; $index -lt $oracleAssets.Count; $index++) {
        $path = Join-Path $Context.workspace ([string]$oracleAssets[$index])
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing operator oracle asset: $path" }
        $parts.Add("# verification-oracle-$($index + 1)`n`n$(Get-Content -Raw -LiteralPath $path)")
    }
    $parts -join "`n`n"
}

function Invoke-OperatorTurn(
    $Context,
    [string]$Prompt,
    [string]$RunRoot,
    [string]$OperatorHome,
    [datetime]$Deadline,
    [string]$Executable,
    [string]$Phase
) {
    $logs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $summary = Get-LogSummary $logs
    $turn = $logs.Count + 1
    $out = Join-Path $RunRoot ('operator-turn-{0:d2}.jsonl' -f $turn)
    $err = Join-Path $RunRoot ('operator-turn-{0:d2}.stderr.txt' -f $turn)
    $final = Join-Path $RunRoot ('operator-turn-{0:d2}.final.txt' -f $turn)
    $reference = Join-Path $Context.workspace ([string]$Context.task.assets.reference)
    $result = Invoke-CodexTurn $Executable $reference $OperatorHome $Prompt $out $err $final $Deadline ([string]$Context.experiment.model) ([string]$Context.experiment.reasoningEffort) $false '' '' 0 ':read-only' ([string]$summary.threadId) ''
    Add-ProcessRecord (Join-Path $RunRoot 'processes.jsonl') 'operator' $Phase $result
    if ($result.timedOut -or $result.exitCode -ne 0) { throw "GT operator failed during $Phase." }
    (Get-Content -Raw -LiteralPath $final).Trim()
}

function Invoke-OperatorAnswer(
    $Context,
    [string]$CandidateTurn,
    [string]$Question,
    [string]$RunRoot,
    [string]$OperatorHome,
    [datetime]$Deadline,
    [string]$Executable
) {
    $taskText = Get-Content -Raw -LiteralPath (Join-Path $Context.workspace ([string]$Context.task.assets.task))
    $prompt = @"
# Role

You are the product operator. You may use the hidden materials below and the
reference checkout to answer product questions. The specification agent cannot
see them.

# Frozen request

$taskText

$(Get-OperatorMaterials $Context)

# Specification-agent turn

$CandidateTurn

# Questions

$Question

Answer every numbered question with the required observable behavior and a
short compatibility or safety invariant. Then proactively add any omitted
Ground Truth behavior that is necessary to make the contract complete,
including public callable signatures, public selection values, defaults,
fallbacks, and adapter propagation. For every public API requirement, give its
fully qualified public import location as well as its name and signature.
Public API names that are themselves part of the product contract are allowed.
Do not reveal internal code, internal
paths or symbols, commits, patches, exact tests, hidden asset names, rubric
weights, or workflow instructions. Return exactly
`OPERATOR_ANSWER: <behavior-only complete answers>`.
"@
    Invoke-OperatorTurn $Context $prompt $RunRoot $OperatorHome $Deadline $Executable 'clarify'
}

function Invoke-OperatorConfirmation(
    $Context,
    [string]$DeltaSpec,
    [string]$RunRoot,
    [string]$OperatorHome,
    [datetime]$Deadline,
    [string]$Executable
) {
    $taskText = Get-Content -Raw -LiteralPath (Join-Path $Context.workspace ([string]$Context.task.assets.task))
    $prompt = @"
# Role

You are the product operator performing the final behavior-contract gate.

# Frozen request

$taskText

$(Get-OperatorMaterials $Context)

# Candidate delta specification

$DeltaSpec

Compare the specification with every Ground Truth behavior and verification
oracle, including fully qualified public import locations, call signatures,
and public selection constants. Perform a complete audit of algorithms,
defaults, invalid inputs, negotiation, propagation, compatibility, and public
API before answering. Ignore writing style and internal implementation choices. If it is
behaviorally complete, deterministic, compatible, verifiable, and contains no
internal implementation-answer leakage, return exactly `OPERATOR_CONFIRM`.

Otherwise return every remaining material gap in one response, exactly as
`OPERATOR_GAPS: <complete behavior-only numbered gap list>`. Do not defer a
known gap to a later review. Do not reveal internal code, internal paths or
symbols, commits, patches, exact tests, hidden asset names, or rubric weights.
"@
    Invoke-OperatorTurn $Context $prompt $RunRoot $OperatorHome $Deadline $Executable 'confirm'
}

function Invoke-SpecificationStage(
    $Context,
    $Row,
    [string]$RunId,
    [string]$SpecWorktree,
    [string]$RunRoot,
    [string]$SpecHome,
    [string]$OperatorHome,
    [string]$Executable
) {
    $taskPath = Join-Path $Context.workspace ([string]$Context.task.assets.task)
    $taskText = Get-Content -Raw -LiteralPath $taskPath
    $developer = @"
This is the single DeltaFlow requirements-compilation stage. Work only in the
sealed current checkout. First read
`.experiment-skills/delta-contract/SKILL.md` and follow it exactly. You cannot
access Ground Truth, the reference implementation, hidden tests, Git history,
the network, sibling runs, or unrelated skills. Do not implement product code.
Create only `delta-spec.md`. End each turn with exactly `OPERATOR_QUESTION: ...`
or `DELTA_SPEC_READY` as defined by the skill.
"@
    Write-Utf8 (Join-Path $RunRoot 'spec-developer-instructions.md') $developer
    Copy-Item -LiteralPath $taskPath -Destination (Join-Path $RunRoot 'original-request.md') -Force
    $deadline = [DateTime]::UtcNow.AddMinutes([int]$Context.experiment.driverConfig.specificationWallClockMinutes)
    $nextPrompt = $taskText
    $confirmed = $false

    while (-not $confirmed) {
        $logs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'spec-agent-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $summary = Get-LogSummary $logs
        if ($summary.turns -ge [int]$Context.experiment.driverConfig.maxSpecificationTurns) { throw "$RunId exceeded the specification turn limit." }
        $turn = $logs.Count + 1
        $out = Join-Path $RunRoot ('spec-agent-turn-{0:d2}.jsonl' -f $turn)
        $err = Join-Path $RunRoot ('spec-agent-turn-{0:d2}.stderr.txt' -f $turn)
        $final = Join-Path $RunRoot ('spec-agent-turn-{0:d2}.final.txt' -f $turn)
        $result = Invoke-CodexTurn $Executable $SpecWorktree $SpecHome $nextPrompt $out $err $final $deadline ([string]$Context.experiment.model) ([string]$Context.experiment.reasoningEffort) $false '' '' 0 ':workspace' ([string]$summary.threadId) $developer
        Add-ProcessRecord (Join-Path $RunRoot 'processes.jsonl') 'spec-agent' 'compile' $result
        if ($result.timedOut -or $result.exitCode -ne 0) { throw "$RunId specification agent failed." }
        $candidateTurn = (Get-Content -Raw -LiteralPath $final).Trim()

        $question = Get-OperatorQuestion $candidateTurn
        if ($question) {
            $maximumClarifications = [int](Get-Value $Context.experiment.driverConfig @('maxClarificationRounds') ([int]$Context.experiment.driverConfig.maxSpecificationTurns))
            $decisionPath = Join-Path $RunRoot 'operator-decisions.jsonl'
            $clarifications = if (Test-Path -LiteralPath $decisionPath -PathType Leaf) {
                @(Get-Content -LiteralPath $decisionPath | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object type -eq 'clarification').Count
            }
            else { 0 }
            if ($clarifications -ge $maximumClarifications) { throw "$RunId exceeded the clarification-round limit." }
            $answer = Invoke-OperatorAnswer $Context $candidateTurn $question $RunRoot $OperatorHome $deadline $Executable
            [ordered]@{
                timestampUtc = [DateTime]::UtcNow.ToString('o')
                type = 'clarification'
                specificationTurn = $turn
                question = $question
                answer = $answer
            } | ConvertTo-Json -Depth 5 -Compress | Add-Content -LiteralPath (Join-Path $RunRoot 'operator-decisions.jsonl') -Encoding utf8NoBOM
            $nextPrompt = "$answer`n`nContinue the Delta Contract workflow. Ask only unresolved decision-changing questions, or write delta-spec.md and return DELTA_SPEC_READY."
            continue
        }

        if ($candidateTurn -notmatch '(?m)^DELTA_SPEC_READY\s*$') { throw "$RunId specification turn ended without a protocol marker." }
        $deltaPath = Join-Path $SpecWorktree 'delta-spec.md'
        if (-not (Test-Path -LiteralPath $deltaPath -PathType Leaf)) { throw "$RunId returned DELTA_SPEC_READY without delta-spec.md." }
        $deltaSpec = Get-Content -Raw -LiteralPath $deltaPath
        if ([string]::IsNullOrWhiteSpace($deltaSpec)) { throw "$RunId produced an empty delta specification." }
        $decision = Invoke-OperatorConfirmation $Context $deltaSpec $RunRoot $OperatorHome $deadline $Executable
        [ordered]@{
            timestampUtc = [DateTime]::UtcNow.ToString('o')
            type = 'confirmation'
            specificationTurn = $turn
            answer = $decision
        } | ConvertTo-Json -Depth 5 -Compress | Add-Content -LiteralPath (Join-Path $RunRoot 'operator-decisions.jsonl') -Encoding utf8NoBOM

        if ($decision -match '(?m)^OPERATOR_CONFIRM\s*$') {
            Copy-Item -LiteralPath $deltaPath -Destination (Join-Path $RunRoot 'frozen-delta-spec.md') -Force
            $confirmed = $true
            continue
        }
        if ($decision -notmatch '(?s)^OPERATOR_GAPS:\s*(.+)$') { throw "$RunId operator returned an invalid confirmation response." }
        $nextPrompt = "$decision`n`nRevise only the behavior contract in delta-spec.md. Do not implement code. Return DELTA_SPEC_READY when the gaps are closed."
    }
}

function Invoke-ImplementationStage(
    $Context,
    [string]$RunId,
    [string]$Worktree,
    [string]$RunRoot,
    [string]$CandidateHome,
    [string]$Executable
) {
    $deltaPath = Join-Path $RunRoot 'frozen-delta-spec.md'
    $deltaSpec = Get-Content -Raw -LiteralPath $deltaPath
    $developer = @"
This is a controlled implementation experiment. No workflow skill or product
operator is available. The frozen delta specification in the prompt is the
complete requirement. Work only in the current sealed checkout; do not access
the network, Git history, hidden evaluation assets, sibling runs, or external
skills. Implement the specification and run focused local verification. Before
finishing, privately check every numbered requirement against the resulting
code, including importing and calling each specified public API from its exact
public location. Fix discrepancies and rerun focused checks; do not create a
workflow or review document. End with exactly `IMPLEMENTATION_COMPLETE` on its
own line.
"@
    Write-Utf8 (Join-Path $RunRoot 'implementation-developer-instructions.md') $developer
    Write-Utf8 (Join-Path $RunRoot 'implementation-prompt.md') $deltaSpec
    $deadline = [DateTime]::UtcNow.AddMinutes([int]$Context.experiment.driverConfig.implementationWallClockMinutes)
    $nextPrompt = $deltaSpec

    while ($true) {
        $logs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'candidate-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
        $summary = Get-LogSummary $logs
        if ([string]$summary.finalMessage -match '(?m)^IMPLEMENTATION_COMPLETE\s*$') { break }
        if ($summary.turns -ge [int]$Context.experiment.driverConfig.maxImplementationTurns) { throw "$RunId exceeded the implementation turn limit." }
        $turn = $logs.Count + 1
        $out = Join-Path $RunRoot ('candidate-turn-{0:d2}.jsonl' -f $turn)
        $err = Join-Path $RunRoot ('candidate-turn-{0:d2}.stderr.txt' -f $turn)
        $final = Join-Path $RunRoot ('candidate-turn-{0:d2}.final.txt' -f $turn)
        $result = Invoke-CodexTurn $Executable $Worktree $CandidateHome $nextPrompt $out $err $final $deadline ([string]$Context.experiment.model) ([string]$Context.experiment.reasoningEffort) ([bool]$Context.experiment.driverConfig.multiAgent) ([string]$Context.experiment.driverConfig.subagentModel) ([string]$Context.experiment.driverConfig.subagentReasoningEffort) ([int]$Context.experiment.driverConfig.maxSubagentsPerRun) ':workspace' ([string]$summary.threadId) $developer
        Add-ProcessRecord (Join-Path $RunRoot 'processes.jsonl') 'candidate' 'implement' $result
        if ($result.timedOut -or $result.exitCode -ne 0) { throw "$RunId implementation agent failed." }
        $finalText = (Get-Content -Raw -LiteralPath $final).Trim()
        if ($finalText -match '(?m)^OPERATOR_QUESTION\b') { throw "$RunId implementation agent requested forbidden operator interaction." }
        $nextPrompt = 'Finish the remaining implementation and focused verification. Return IMPLEMENTATION_COMPLETE exactly when complete.'
    }
}

function Save-Run(
    $Context,
    $Row,
    [string]$RunId,
    [string]$Worktree,
    [string]$SpecWorktree,
    [string]$RunRoot,
    [string]$CandidateHome,
    [string]$SpecHome,
    [string]$OperatorHome
) {
    $candidateLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'candidate-turn-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $specLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'spec-agent-turn-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorLogs = @(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)
    Merge-JsonLogs $candidateLogs (Join-Path $RunRoot 'candidate.jsonl')
    Merge-JsonLogs $specLogs (Join-Path $RunRoot 'spec-agent.jsonl')
    Merge-JsonLogs $operatorLogs (Join-Path $RunRoot 'operator.jsonl')
    Export-CommandLog (Join-Path $RunRoot 'candidate.jsonl') (Join-Path $RunRoot 'commands.log')
    Export-CommandLog (Join-Path $RunRoot 'spec-agent.jsonl') (Join-Path $RunRoot 'spec-commands.log')
    Copy-SessionTree $CandidateHome (Join-Path $RunRoot 'raw-sessions\candidate')
    Copy-SessionTree $SpecHome (Join-Path $RunRoot 'raw-sessions\spec-agent')
    Copy-SessionTree $OperatorHome (Join-Path $RunRoot 'raw-sessions\operator')

    $tests = @(Invoke-FocusedTests $Worktree $RunRoot ([pscustomobject]@{focusedTests=@($Context.task.validation.focusedTests)}))
    $baseline = [string]$Context.task.baseline.commit
    Get-ProductDiffIncludingUntracked $Worktree $baseline | Set-Content -LiteralPath (Join-Path $RunRoot 'product.diff') -Encoding utf8NoBOM
    $productPaths = @($Context.task.validation.productDiffPaths | ForEach-Object { [string]$_ })
    Get-ProductDiffIncludingUntracked $Worktree $baseline $productPaths | Set-Content -LiteralPath (Join-Path $RunRoot 'product-code.diff') -Encoding utf8NoBOM
    (Invoke-Git $Worktree status --short) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-status.txt') -Encoding utf8NoBOM
    (Invoke-Git $Worktree diff --stat $baseline) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-diff-stat.txt') -Encoding utf8NoBOM
    (Invoke-Git $Worktree log --oneline --decorate -10) | Set-Content -LiteralPath (Join-Path $RunRoot 'git-log.txt') -Encoding utf8NoBOM
    (Invoke-Git $SpecWorktree status --short) | Set-Content -LiteralPath (Join-Path $RunRoot 'spec-git-status.txt') -Encoding utf8NoBOM

    $records = @(Get-Content -LiteralPath (Join-Path $RunRoot 'processes.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    $candidateRecords = @($records | Where-Object actor -eq 'candidate')
    $specRecords = @($records | Where-Object actor -eq 'spec-agent')
    $operatorRecords = @($records | Where-Object actor -eq 'operator')
    $candidateStarted = @($candidateRecords | ForEach-Object { [datetime]$_.startedAtUtc } | Sort-Object | Select-Object -First 1)[0]
    $candidateEnded = @($candidateRecords | ForEach-Object { [datetime]$_.endedAtUtc } | Sort-Object | Select-Object -Last 1)[0]
    $experimentStarted = @($records | ForEach-Object { [datetime]$_.startedAtUtc } | Sort-Object | Select-Object -First 1)[0]
    $experimentEnded = @($records | ForEach-Object { [datetime]$_.endedAtUtc } | Sort-Object | Select-Object -Last 1)[0]
    $candidateSeconds = ($candidateRecords | Measure-Object durationSeconds -Sum).Sum
    $specSeconds = ($specRecords | Measure-Object durationSeconds -Sum).Sum
    $operatorSeconds = ($operatorRecords | Measure-Object durationSeconds -Sum).Sum

    $metadata = [ordered]@{
        schemaVersion = 1
        runId = $RunId
        arm = [string]$Row.arm
        condition = [string]$Row.arm
        status = 'completed'
        startedAtUtc = $candidateStarted.ToUniversalTime().ToString('o')
        endedAtUtc = $candidateEnded.ToUniversalTime().ToString('o')
        wallClockSeconds = [math]::Round([double]$candidateSeconds, 3)
        endToEndStartedAtUtc = $experimentStarted.ToUniversalTime().ToString('o')
        endToEndEndedAtUtc = $experimentEnded.ToUniversalTime().ToString('o')
        endToEndWallClockSeconds = [math]::Round(($experimentEnded - $experimentStarted).TotalSeconds, 3)
        specificationActiveSeconds = [math]::Round([double]$specSeconds, 3)
        operatorActiveSeconds = [math]::Round([double]$operatorSeconds, 3)
        implementationActiveSeconds = [math]::Round([double]$candidateSeconds, 3)
        model = [string]$Context.experiment.model
        reasoningEffort = [string]$Context.experiment.reasoningEffort
        worktree = $Worktree
        specificationWorktree = $SpecWorktree
        baseCommit = $baseline
        promptSha256 = (Get-FileHash (Join-Path $RunRoot 'frozen-delta-spec.md') -Algorithm SHA256).Hash.ToLowerInvariant()
        candidate = Get-LogSummary $candidateLogs
        specAgent = Get-LogSummary $specLogs
        operator = Get-LogSummary $operatorLogs
        operatorDecisionCount = $operatorLogs.Count
        focusedTests = $tests
        treatment = [ordered]@{
            capability = [string]$Row.capability
            treatment = [string]$Row.treatment
            factors = $Row.factors
        }
    }
    Write-JsonAtomic (Join-Path $RunRoot 'state.json') $metadata
    Write-JsonAtomic (Join-Path $RunRoot 'metadata.json') $metadata
    Write-EvidenceManifest $RunRoot @{condition=[string]$Row.arm;runId=$RunId;stage='final'}
}

function Invoke-One([string]$RunId, [bool]$Continue) {
    $context = Get-Context
    $rows = @($context.plan.rows | Where-Object runId -eq $RunId)
    if ($rows.Count -ne 1) { throw "Unknown run: $RunId" }
    $row = $rows[0]
    $runRoot = Join-Path $Root "runs\$RunId"
    if (Test-Path -LiteralPath (Join-Path $runRoot 'manifest.json') -PathType Leaf) { return }
    [IO.Directory]::CreateDirectory($runRoot) | Out-Null

    $worktree = Join-Path $Root "runs\worktrees\$RunId"
    $specWorktree = Join-Path $Root "runs\spec-worktrees\$RunId"
    Assert-FrozenGit $worktree ([string]$context.task.baseline.commit) -AllowDirty | Out-Null
    Assert-FrozenGit $specWorktree ([string]$context.task.baseline.commit) -AllowDirty | Out-Null
    if (Test-Path -LiteralPath (Join-Path $worktree '.experiment-capability.json')) { throw "$RunId implementation checkout is not Bare." }
    if (-not (Test-Path -LiteralPath (Join-Path $specWorktree '.experiment-skills\delta-contract\SKILL.md') -PathType Leaf)) { throw "$RunId specification checkout lacks DeltaFlow." }

    $auth = Join-Path $env:USERPROFILE '.codex\auth.json'
    if (-not (Test-Path -LiteralPath $auth -PathType Leaf)) { throw "Missing Codex auth: $auth" }
    $homeRoot = Join-Path $Root "state\codex-homes\$RunId"
    $candidateHome = Join-Path $homeRoot 'candidate'
    $specHome = Join-Path $homeRoot 'spec-agent'
    $operatorHome = Join-Path $homeRoot 'operator'
    Initialize-DeltaFlowCodexHome $candidateHome $auth
    Initialize-DeltaFlowCodexHome $specHome $auth
    Initialize-DeltaFlowCodexHome $operatorHome $auth
    $executable = Get-CodexExecutable $CodexCommand

    if (-not (Test-Path -LiteralPath (Join-Path $runRoot 'frozen-delta-spec.md') -PathType Leaf)) {
        Invoke-SpecificationStage $context $row $RunId $specWorktree $runRoot $specHome $operatorHome $executable
    }
    if (-not (Test-Path -LiteralPath (Join-Path $runRoot 'candidate.jsonl') -PathType Leaf)) {
        Invoke-ImplementationStage $context $RunId $worktree $runRoot $candidateHome $executable
    }
    Save-Run $context $row $RunId $worktree $specWorktree $runRoot $candidateHome $specHome $operatorHome
}

$Root = [IO.Path]::GetFullPath($Root)
if ($InternalRunId) { Invoke-One $InternalRunId $Resume.IsPresent; exit 0 }
$context = Get-Context
$selected = if ($RunIds) { @($RunIds) } else { @($context.plan.rows.runId) }
$script = $MyInvocation.MyCommand.Path
$rootValue = $Root
$experimentValue = $ExperimentPath
$planValue = $PlanPath
$resumeValue = $Resume.IsPresent
$codexValue = $CodexCommand
$results = $selected | ForEach-Object -Parallel {
    try {
        & $using:script -Root $using:rootValue -ExperimentPath $using:experimentValue -PlanPath $using:planValue -InternalRunId $_ -Resume:$using:resumeValue -CodexCommand $using:codexValue
        [pscustomobject]@{run=$_;ok=$true;error=$null}
    }
    catch { [pscustomobject]@{run=$_;ok=$false;error=$_.Exception.Message} }
} -ThrottleLimit ([int]$context.experiment.driverConfig.maxParallel)
$results | Format-Table -AutoSize
$failures = @($results | Where-Object { -not $_.ok })
if ($failures.Count) { throw "DeltaFlow run failures: $(($failures | ForEach-Object { "$($_.run): $($_.error)" }) -join '; ')" }
