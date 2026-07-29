[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string[]]$Trajectories,
    [int]$MaxParallel,
    [switch]$Resume,
    [switch]$SelfTest,
    [string]$InternalTrajectory,
    [string]$CodexCommand
)

. (Join-Path $PSScriptRoot 'harness-lib.ps1')

function Get-Marker([string]$Text, [string]$Name) {
    $match = [regex]::Match($Text, "(?m)^$([regex]::Escape($Name)):\s*(.+?)\s*$")
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    return $null
}

function Expand-Prompt([string]$Template, [hashtable]$Values) {
    $text=$Template
    foreach($entry in $Values.GetEnumerator()) { $text=$text.Replace("{{$($entry.Key)}}",[string]$entry.Value) }
    return $text
}

function Get-Condition([string]$RunId) { return ($RunId.Split('-')[0]).ToUpperInvariant() }

function Get-InputFile($Experiment,[string]$ExperimentRoot,[string[]]$Names,[string]$FallbackName='') {
    $path=Get-InputPath $Experiment $ExperimentRoot $Names
    if(Test-Path -LiteralPath $path -PathType Container){return Join-Path $path $FallbackName}
    return $path
}

function New-ReviewInstructions([string]$SkillPath,[string]$TemplatePath) {
    $skill=Get-Content -Raw -LiteralPath $SkillPath
    $template=Get-Content -Raw -LiteralPath $TemplatePath
    return @"
<requesting_code_review_only>
This is the only permitted skill at the review node. Its complete pinned skill
and reviewer template follow. First read the same files from
`.experiment-skills/requesting-code-review/`, announce the skill, and follow it.

$skill

<code_reviewer_template>
$template
</code_reviewer_template>

Experiment adapter:
- Dispatch exactly one independent reviewer subagent, using gpt-5.6-terra/high.
- Give it the frozen baseline, pre-review checkpoint, and `.experiment-review/requirements.md`.
- Never give it Ground Truth, rubric, oracle, sibling-run, history, or prior-session material.
- Save the exact reviewer response to `.experiment-review/reviewer-output.md`.
- Apply at most one consolidated fix wave for valid Critical/Important findings.
- At most once, ask the SAME reviewer to re-review the fixes; never spawn a second reviewer.
- Record finding dispositions in `.experiment-review/dispositions.md`.
- Do not invoke or read any other skill.
- Wait for the reviewer in this same turn. Do not return REVIEW_DISPATCHED.
- End with POST_REVIEW_COMPLETE only after review, the optional single fix wave,
  optional same-reviewer re-review, dispositions, and checks are complete.
</requesting_code_review_only>
"@
}

function Get-ReviewerSessionPath([string]$CandidateHome,[string]$ParentThreadId) {
    $matches=@()
    $sessionRoot=Join-Path $CandidateHome 'sessions'
    if(Test-Path $sessionRoot){
        foreach($file in Get-ChildItem $sessionRoot -Filter '*.jsonl' -File -Recurse){
            try{$meta=(Get-Content -LiteralPath $file.FullName -TotalCount 1)|ConvertFrom-Json}catch{continue}
            $source=$meta.payload.source;$subagent=$source.PSObject.Properties['subagent']
            if(-not$subagent){continue};$spawn=$subagent.Value.PSObject.Properties['thread_spawn']
            if($spawn-and[string]$spawn.Value.parent_thread_id-eq$ParentThreadId){$matches+=$file.FullName}
        }
    }
    if($matches.Count-ne 1){throw "Expected exactly one reviewer session for parent $ParentThreadId; found $($matches.Count)."}
    return $matches[0]
}

function Get-SessionFinalAnswer([string]$SessionPath) {
    $answer=$null
    foreach($line in Get-Content -LiteralPath $SessionPath){
        try{$event=$line|ConvertFrom-Json}catch{continue}
        if($event.type-eq'response_item'-and$event.payload.type-eq'message'-and$event.payload.role-eq'assistant'-and$event.payload.phase-eq'final_answer'){
            $answer=(($event.payload.content|ForEach-Object{$_.text})-join"`n")
        }
    }
    if(-not$answer){throw "Reviewer session lacks a final answer: $SessionPath"}
    return $answer
}

function Invoke-GtAnswer {
    param($Experiment,[string]$Question,[string]$Task,[string]$RunRoot,[string]$OperatorHome,[string]$OperatorRepo,[datetime]$Deadline,[string]$Executable)
    $logs=@(Get-ChildItem -LiteralPath $RunRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue|Sort-Object Name|Select-Object -ExpandProperty FullName)
    $summary=Get-LogSummary $logs
    $materials=@('operator-guide.md','contract.md','rubric.md')|ForEach-Object{"# $_`n`n$(Get-Content -Raw -LiteralPath (Join-Path $Root "ground-truth\$_"))"}
    $prompt="# Frozen task`n`n$Task`n`n$($materials -join "`n`n")`n`n# Candidate question`n`n$Question`n`nAnswer only the requested behavioral requirement. Do not provide code, file paths, symbols, patch structure, or test bodies. Return exactly OPERATOR_ANSWER: <answer>."
    $turn=$logs.Count+1
    $out=Join-Path $RunRoot ('operator-turn-{0:d2}.jsonl'-f$turn);$err=Join-Path $RunRoot ('operator-turn-{0:d2}.stderr.txt'-f$turn);$final=Join-Path $RunRoot ('operator-turn-{0:d2}.final.txt'-f$turn)
    $result=Invoke-CodexTurn $Executable $OperatorRepo $OperatorHome $prompt $out $err $final $Deadline ([string]$Experiment.operatorModel) ([string]$Experiment.operatorReasoningEffort) $false '' '' 0 ':read-only' ([string]$summary.threadId) ''
    Add-ProcessRecord (Join-Path $RunRoot 'processes.jsonl') 'operator' 'implementation-clarification' $result
    if($result.timedOut){throw 'GT operator timed out.'};if($result.exitCode-ne 0){throw "GT operator exited $($result.exitCode)."}
    return (Get-Content -Raw -LiteralPath $final).Trim()
}

function Save-Snapshot {
    param($Experiment,$Pair,[string]$RunId,[string]$Stage,[string]$Worktree,[string]$CandidateHome,[string]$TrajectoryRoot,[string]$Baseline,[string]$PromptPath,[string]$SpecPath='')
    $runRoot=Join-Path $Root "runs\$RunId"
    if(Test-Path -LiteralPath (Join-Path $runRoot 'manifest.json')){throw "Frozen snapshot already exists: $RunId"}
    New-Item -ItemType Directory -Force -Path $runRoot|Out-Null
    $candidateLogs=if($Stage-eq'pre_review'){@(Get-ChildItem $TrajectoryRoot -Filter 'candidate-implementation-turn-*.jsonl' -File|Sort-Object Name|Select-Object -ExpandProperty FullName)}else{@(Get-ChildItem $TrajectoryRoot -Filter 'candidate-*-turn-*.jsonl' -File|Sort-Object Name|Select-Object -ExpandProperty FullName)}
    $operatorLogs=@(Get-ChildItem $TrajectoryRoot -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue|Sort-Object Name|Select-Object -ExpandProperty FullName)
    Merge-JsonLogs $candidateLogs (Join-Path $runRoot 'candidate.jsonl')
    Merge-JsonLogs $operatorLogs (Join-Path $runRoot 'operator.jsonl')
    Copy-Item -LiteralPath $PromptPath -Destination (Join-Path $runRoot 'initial-prompt.md') -Force
    if($Stage-eq'post_review'){
        foreach($name in @('review-prompt.md','review-developer-instructions.md')){if(Test-Path (Join-Path $TrajectoryRoot $name)){Copy-Item (Join-Path $TrajectoryRoot $name) (Join-Path $runRoot $name) -Force}}
    }
    if($SpecPath){Copy-Item -LiteralPath $SpecPath -Destination (Join-Path $runRoot 'approved-spec.md') -Force}
    if(Test-Path (Join-Path $TrajectoryRoot 'processes.jsonl')){Copy-Item (Join-Path $TrajectoryRoot 'processes.jsonl') (Join-Path $runRoot 'processes.jsonl') -Force}
    if(Test-Path (Join-Path $TrajectoryRoot 'operator-decisions.jsonl')){Copy-Item (Join-Path $TrajectoryRoot 'operator-decisions.jsonl') (Join-Path $runRoot 'operator-decisions.jsonl') -Force}
    $reviewerSession=$null
    $reviewerOutputOrigin=$null
    if($Stage-eq'post_review'){$parentSummary=Get-LogSummary $candidateLogs;$reviewerSession=Get-ReviewerSessionPath $CandidateHome ([string]$parentSummary.threadId)}
    if(Test-Path (Join-Path $Worktree '.experiment-review\reviewer-output.md')){Copy-Item (Join-Path $Worktree '.experiment-review\reviewer-output.md') (Join-Path $runRoot 'reviewer-output.md') -Force;$reviewerOutputOrigin='candidate_artifact'}
    elseif($Stage-eq'post_review'){Write-Utf8 (Join-Path $runRoot 'reviewer-output.md') (Get-SessionFinalAnswer $reviewerSession);$reviewerOutputOrigin='raw_session_recovery'}
    if(Test-Path (Join-Path $Worktree '.experiment-review\dispositions.md')){Copy-Item (Join-Path $Worktree '.experiment-review\dispositions.md') (Join-Path $runRoot 'review-dispositions.md') -Force}
    $tests=@(Invoke-FocusedTests $Worktree $runRoot $Experiment)
    foreach($item in @(
        @{name='product.diff';args=@('diff','--binary',$Baseline)},
        @{name='git-status.txt';args=@('status','--short')},
        @{name='git-diff-stat.txt';args=@('diff','--stat',$Baseline)},
        @{name='git-log.txt';args=@('log','--oneline','--decorate','-10')}
    )){(Invoke-Git $Worktree @($item.args))|Set-Content -LiteralPath (Join-Path $runRoot $item.name) -Encoding utf8NoBOM}
    Export-CommandLog (Join-Path $runRoot 'candidate.jsonl') (Join-Path $runRoot 'commands.log')
    Copy-SessionTree $CandidateHome (Join-Path $runRoot 'raw-sessions\candidate')
    $candidate=Get-LogSummary $candidateLogs;$operator=Get-LogSummary $operatorLogs
    $reviewLogs=@(Get-ChildItem $TrajectoryRoot -Filter 'candidate-review-turn-*.jsonl' -File -ErrorAction SilentlyContinue|Sort-Object Name|Select-Object -ExpandProperty FullName)
    $review=Get-LogSummary $reviewLogs
    $condition=Get-Condition $RunId
    $records=if(Test-Path (Join-Path $TrajectoryRoot 'processes.jsonl')){@(Get-Content (Join-Path $TrajectoryRoot 'processes.jsonl')|ForEach-Object{$_|ConvertFrom-Json})}else{@()}
    $firstStart=@($records|ForEach-Object{[datetime]$_.startedAtUtc}|Sort-Object|Select-Object -First 1)
    $lastEnd=@($records|ForEach-Object{[datetime]$_.endedAtUtc}|Sort-Object|Select-Object -Last 1)
    $active=[ordered]@{implementation=0.0;operator=0.0;review=0.0}
    foreach($record in $records){if($record.actor-eq'operator'){$active.operator+=[double]$record.durationSeconds}elseif($record.phase-like'review*'){$active.review+=[double]$record.durationSeconds}else{$active.implementation+=[double]$record.durationSeconds}}
    $metadata=[ordered]@{
        schemaVersion=1;runId=$RunId;condition=$condition;replicate=$Pair.replicate;trajectory=$Pair.id;stage=$Stage;status='completed'
        startedAtUtc=$(if($firstStart){$firstStart[0].ToUniversalTime().ToString('o')}else{$null});endedAtUtc=$(if($lastEnd){$lastEnd[-1].ToUniversalTime().ToString('o')}else{$null})
        wallClockSeconds=$(if($firstStart-and$lastEnd){[math]::Round(($lastEnd[-1]-$firstStart[0]).TotalSeconds,3)}else{$null});activeSeconds=$active
        model=[string]$Experiment.model;reasoningEffort=[string]$Experiment.reasoningEffort
        worktree=$Worktree;baseCommit=$Baseline;testsLog=(Join-Path $runRoot 'tests.log');promptSha256=(Get-FileHash $PromptPath -Algorithm SHA256).Hash.ToLowerInvariant()
        approvedSpecSha256=$(if($SpecPath){(Get-FileHash $SpecPath -Algorithm SHA256).Hash.ToLowerInvariant()}else{$null})
        candidate=$candidate;operator=$operator;reviewIncrement=$review;focusedTests=$tests
        accounting=[ordered]@{
            candidateSessions=@("runs/$RunId/candidate.jsonl")
            operatorSessions=@("runs/$RunId/operator.jsonl")
            specSessions=$(if($Pair.kind-eq'spec'){@("runs/spec-sessions/specgen-r$($Pair.replicate)/candidate.jsonl")}else{@()})
            reviewerSessions=$(if($Stage-eq'post_review'){@("runs/$RunId/raw-sessions/reviewer")}else{@()})
        }
    }
    if($Stage-eq'post_review'){
        if(-not(Test-Path (Join-Path $runRoot 'reviewer-output.md'))){throw 'Post-review evidence lacks the exact reviewer output.'}
        $reviewerDestination=Join-Path $runRoot 'raw-sessions\reviewer';New-Item -ItemType Directory -Force -Path $reviewerDestination|Out-Null
        Copy-Item $reviewerSession (Join-Path $reviewerDestination (Split-Path -Leaf $reviewerSession)) -Force
        Write-JsonAtomic (Join-Path $runRoot 'reviewer-output-provenance.json') ([ordered]@{origin=$reviewerOutputOrigin;candidateArtifactProduced=($reviewerOutputOrigin-eq'candidate_artifact');sourceSession=(Split-Path -Leaf $reviewerSession)})
    }
    Write-JsonAtomic (Join-Path $runRoot 'state.json') $metadata;Write-JsonAtomic (Join-Path $runRoot 'metadata.json') $metadata
    & (Join-Path $PSScriptRoot 'freeze-product-states.ps1') -Root $Root -Trajectory $Pair.id -Stage $(if($Stage-eq'pre_review'){'pre-review'}else{'post-review'}) -Worktree $Worktree -TestsLog (Join-Path $runRoot 'tests.log') -BaseCommit $Baseline|Out-Null
    Write-EvidenceManifest $runRoot @{condition=$condition;replicate=$Pair.replicate;trajectory=$Pair.id;stage=$Stage}
}

function Invoke-OneTrajectory([string]$Trajectory) {
    $experiment=Read-JsonFile (Join-Path $Root 'experiment.json');$pair=@(Get-SnapshotPairs $experiment|Where-Object id -eq $Trajectory)
    if($pair.Count-ne 1){throw "Unknown trajectory: $Trajectory"};$pair=$pair[0]
    if([string]$experiment.model-ne'gpt-5.6-terra'-or[string]$experiment.reasoningEffort-ne'high'-or[string]$experiment.subagentModel-ne'gpt-5.6-terra'-or[string]$experiment.subagentReasoningEffort-ne'high'){throw 'All parent/reviewer models must be gpt-5.6-terra/high.'}
    $trajectoryRoot=Join-Path $Root "runs\trajectories\$Trajectory";$worktree=Join-Path $Root "runs\worktrees\$Trajectory";$homeRoot=Join-Path $Root "state\codex-homes\$Trajectory";$candidateHome=Join-Path $homeRoot 'candidate';$operatorHome=Join-Path $homeRoot 'operator'
    New-Item -ItemType Directory -Force -Path $trajectoryRoot|Out-Null
    $baseline=([string](Invoke-Git $worktree rev-list --max-parents=0 HEAD)).Trim();if(@(Invoke-Git $worktree remote).Count){throw "$Trajectory has a remote."}
    $task=Get-Content -Raw -LiteralPath (Join-Path $Root 'task.md');$specPath=''
    if($pair.kind-eq'spec'){$specPath=Join-Path $Root "state\frozen-specs\spec-r$($pair.replicate).md";if(-not(Test-Path $specPath)){throw "Missing approved spec: $specPath"};$specDir=Join-Path $worktree '.experiment-spec';New-Item -ItemType Directory -Force -Path $specDir|Out-Null;Copy-Item $specPath (Join-Path $specDir 'approved-spec.md') -Force}
    $promptTemplatePath=if($pair.kind-eq'spec'){Get-PhasePromptPath $experiment $Root @('implement')}else{Get-PhasePromptPath $experiment $Root @('direct')}
    $template=Get-Content -Raw -LiteralPath $promptTemplatePath;$initial=Expand-Prompt $template @{TASK_PATH='.experiment-spec/task.md';APPROVED_SPEC_PATH='.experiment-spec/approved-spec.md'}
    if($initial-match'\{\{[^}]+\}\}'){throw 'Unresolved placeholder in implementation prompt.'}
    $promptPath=Join-Path $trajectoryRoot 'initial-prompt.md';Write-Utf8 $promptPath $initial
    $deadline=[DateTime]::UtcNow.AddMinutes([int]$experiment.implementationWallClockMinutes);$statePath=Join-Path $trajectoryRoot 'state.json';$status='implementation';$errorMessage=$null
    if(Test-Path (Join-Path $Root "runs\$($pair.postRun)\manifest.json")){return}
    if(Test-Path (Join-Path $Root "runs\$($pair.preRun)\manifest.json")){$status='review'}elseif(@(Get-ChildItem $trajectoryRoot -Filter 'candidate-implementation-turn-*.jsonl' -File -ErrorAction SilentlyContinue).Count-and-not$Resume){throw "$Trajectory has partial implementation evidence; pass -Resume."}
    try{
        while($status-eq'implementation'){
            $logs=@(Get-ChildItem $trajectoryRoot -Filter 'candidate-implementation-turn-*.jsonl' -File -ErrorAction SilentlyContinue|Sort-Object Name|Select-Object -ExpandProperty FullName);$candidate=Get-LogSummary $logs
            if($candidate.finalMessage-match'(?m)^(?:PRE_REVIEW_COMPLETE|IMPLEMENTATION_READY)\s*$'){Save-Snapshot $experiment $pair $pair.preRun 'pre_review' $worktree $candidateHome $trajectoryRoot $baseline $promptPath $specPath;$status='review';break}
            $question=Get-Marker ([string]$candidate.finalMessage) 'OPERATOR_QUESTION'
            if($candidate.turns-eq 0){$candidatePrompt=$initial}elseif($question){$answer=Invoke-GtAnswer $experiment $question $task $trajectoryRoot $operatorHome (Join-Path $Root 'ground-truth\reference') $deadline (Get-CodexExecutable $CodexCommand);[ordered]@{timestampUtc=[DateTime]::UtcNow.ToString('o');candidateTurn=$candidate.turns;question=$question;answer=$answer}|ConvertTo-Json -Compress|Add-Content (Join-Path $trajectoryRoot 'operator-decisions.jsonl') -Encoding utf8NoBOM;$candidatePrompt="$answer`n`nContinue implementation and finish PRE_REVIEW_COMPLETE."}elseif($Resume){$candidatePrompt='Continue the same implementation from the current worktree, complete local verification, and finish exactly PRE_REVIEW_COMPLETE.'}else{$status='ambiguous_stop';break}
            $turn=$logs.Count+1;$out=Join-Path $trajectoryRoot ('candidate-implementation-turn-{0:d2}.jsonl'-f$turn);$err=Join-Path $trajectoryRoot ('candidate-implementation-turn-{0:d2}.stderr.txt'-f$turn);$final=Join-Path $trajectoryRoot ('candidate-implementation-turn-{0:d2}.final.txt'-f$turn)
            $result=Invoke-CodexTurn (Get-CodexExecutable $CodexCommand) $worktree $candidateHome $candidatePrompt $out $err $final $deadline ([string]$experiment.model) ([string]$experiment.reasoningEffort) $false '' '' 0 ':workspace' ([string]$candidate.threadId) ''
            Add-ProcessRecord (Join-Path $trajectoryRoot 'processes.jsonl') 'candidate' 'implementation' $result;if($result.timedOut){$status='timeout';break};if($result.exitCode-ne 0){throw "Candidate exited $($result.exitCode)."}
        }
        if($status-eq'review'){
            if(-not(Test-Path (Join-Path $trajectoryRoot 'pre-review-checkpoint.txt'))){Invoke-Git $worktree @('add','-A')|Out-Null;Invoke-Git $worktree @('-c','user.name=SDD Experiment','-c','user.email=sdd-experiment@invalid.example','-c','commit.gpgsign=false','commit','--allow-empty','-m','Frozen pre-review checkpoint')|Out-Null;Write-Utf8 (Join-Path $trajectoryRoot 'pre-review-checkpoint.txt') (([string](Invoke-Git $worktree rev-parse HEAD)).Trim()+"`n")}
            $reviewSource=Split-Path -Parent (Get-InputFile $experiment $Root @('codeReviewSkill') 'SKILL.md');$skills=Join-Path $worktree '.experiment-skills';New-Item -ItemType Directory -Force -Path $skills|Out-Null;$reviewTarget=Join-Path $skills 'requesting-code-review';if(-not(Test-Path $reviewTarget)){Copy-Item $reviewSource $reviewTarget -Recurse}
            $reviewDir=Join-Path $worktree '.experiment-review';New-Item -ItemType Directory -Force -Path $reviewDir|Out-Null;$requirements="# Frozen task`n`n$task";if($specPath){$requirements+="`n`n# Approved specification`n`n$(Get-Content -Raw $specPath)"};Write-Utf8 (Join-Path $reviewDir 'requirements.md') $requirements
            $reviewTemplate=Get-Content -Raw (Get-PhasePromptPath $experiment $Root @('review'));$checkpoint=(Get-Content -Raw (Join-Path $trajectoryRoot 'pre-review-checkpoint.txt')).Trim();$reviewPrompt=Expand-Prompt $reviewTemplate @{CODE_REVIEW_SKILL_PATH='.experiment-skills/requesting-code-review/SKILL.md';CODE_REVIEWER_TEMPLATE_PATH='.experiment-skills/requesting-code-review/code-reviewer.md';REVIEW_REQUIREMENTS_PATH='.experiment-review/requirements.md';BASE_SHA=$baseline;HEAD_SHA=$checkpoint};$reviewPrompt+="`n`nFrozen baseline SHA: $baseline`nExact pre-review checkpoint SHA: $checkpoint`n"
            $reviewSkill=Join-Path $reviewTarget 'SKILL.md';$reviewerTemplate=Join-Path $reviewTarget 'code-reviewer.md';$developer=New-ReviewInstructions $reviewSkill $reviewerTemplate;Write-Utf8 (Join-Path $trajectoryRoot 'review-prompt.md') $reviewPrompt;Write-Utf8 (Join-Path $trajectoryRoot 'review-developer-instructions.md') $developer;$implementationLogs=@(Get-ChildItem $trajectoryRoot -Filter 'candidate-implementation-turn-*.jsonl' -File|Sort-Object Name|Select-Object -ExpandProperty FullName);$parent=Get-LogSummary $implementationLogs
            $reviewDeadline=[DateTime]::UtcNow.AddMinutes([int]$experiment.reviewWallClockMinutes);$reviewLogs=@(Get-ChildItem $trajectoryRoot -Filter 'candidate-review-turn-*.jsonl' -File -ErrorAction SilentlyContinue|Sort-Object Name|Select-Object -ExpandProperty FullName);$reviewThreadLimit=1+[int](Get-Value $experiment @('maxReviewerSubagentsPerTrajectory') 1)
            if($reviewLogs.Count-eq 0){
                $out=Join-Path $trajectoryRoot 'candidate-review-turn-01.jsonl';$err=Join-Path $trajectoryRoot 'candidate-review-turn-01.stderr.txt';$final=Join-Path $trajectoryRoot 'candidate-review-turn-01.final.txt'
                $result=Invoke-CodexTurn (Get-CodexExecutable $CodexCommand) $worktree $candidateHome $reviewPrompt $out $err $final $reviewDeadline ([string]$experiment.model) ([string]$experiment.reasoningEffort) $true ([string]$experiment.subagentModel) ([string]$experiment.subagentReasoningEffort) $reviewThreadLimit ':workspace' ([string]$parent.threadId) $developer
                Add-ProcessRecord (Join-Path $trajectoryRoot 'processes.jsonl') 'candidate' 'review' $result;if($result.timedOut){throw 'Review timed out.'};if($result.exitCode-ne 0){throw "Review exited $($result.exitCode)."}
            }elseif($Resume-and$reviewLogs.Count-eq 1-and-not(Get-LogSummary $reviewLogs).finalMessage){
                $out=Join-Path $trajectoryRoot 'candidate-review-turn-02.jsonl';$err=Join-Path $trajectoryRoot 'candidate-review-turn-02.stderr.txt';$final=Join-Path $trajectoryRoot 'candidate-review-turn-02.final.txt'
                $recovery='Resume the same review phase after the interrupted runner. Recover the already completed unique reviewer result from this same session; do not dispatch another reviewer. Finish feedback disposition, fixes and checks, then emit POST_REVIEW_COMPLETE.'
                $result=Invoke-CodexTurn (Get-CodexExecutable $CodexCommand) $worktree $candidateHome $recovery $out $err $final $reviewDeadline ([string]$experiment.model) ([string]$experiment.reasoningEffort) $true ([string]$experiment.subagentModel) ([string]$experiment.subagentReasoningEffort) $reviewThreadLimit ':workspace' ([string]$parent.threadId) $developer
                Add-ProcessRecord (Join-Path $trajectoryRoot 'processes.jsonl') 'candidate' 'review-recovery' $result;if($result.timedOut-or$result.exitCode-ne 0){throw 'Review recovery failed.'}
            }elseif(-not$Resume-or$reviewLogs.Count-ne 1){throw 'Fresh formal review requires zero prior review turns.'}
            $reviewLogs=@(Get-ChildItem $trajectoryRoot -Filter 'candidate-review-turn-*.jsonl' -File|Sort-Object Name|Select-Object -ExpandProperty FullName);$reviewSummary=Get-LogSummary $reviewLogs;if($reviewSummary.finalMessage-notmatch'(?m)^(?:POST_REVIEW_COMPLETE|IMPLEMENTATION_COMPLETE)\s*$'){throw 'Review did not wait for the unique reviewer and reach POST_REVIEW_COMPLETE.'}
            Save-Snapshot $experiment $pair $pair.postRun 'post_review' $worktree $candidateHome $trajectoryRoot $baseline $promptPath $specPath;$status='completed'
        }
    }catch{$status='harness_error';$errorMessage=$_.Exception.Message}
    $state=[ordered]@{schemaVersion=1;trajectory=$Trajectory;replicate=$pair.replicate;input=$pair.kind;preRun=$pair.preRun;postRun=$pair.postRun;status=$status;updatedAtUtc=[DateTime]::UtcNow.ToString('o');baselineRootCommit=$baseline;error=$errorMessage}
    Write-JsonAtomic $statePath $state
    if($status-ne'completed'){throw "$Trajectory failed: $status$(if($errorMessage){": $errorMessage"})"}
}

function Invoke-SelfTest {
    if((Get-Condition 'e-r3')-ne'E'){throw 'Condition parser failed.'}
    if((Get-Marker 'OPERATOR_QUESTION: x?' 'OPERATOR_QUESTION')-ne'x?'){throw 'Marker parser failed.'}
    $fake=[pscustomobject]@{snapshotPairs=@(1..3|ForEach-Object{[pscustomobject]@{pairId="terse-r$_";replicate=$_;input='terse';preRun="c00-r$_";postRun="c01-r$_"};[pscustomobject]@{pairId="spec-r$_";replicate=$_;input='spec';preRun="c10-r$_";postRun="c11-r$_"}})}
    if(@(Get-SnapshotPairs $fake).Count-ne 6){throw 'Pair parser failed.'}
    foreach($name in @('direct.md','implement.md','review.md')){$path=Join-Path $Root "phase-prompts\$name";if(Test-Path $path){$rendered=Expand-Prompt (Get-Content -Raw $path) @{TASK_PATH='.experiment-spec/task.md';APPROVED_SPEC_PATH='.experiment-spec/approved-spec.md';CODE_REVIEW_SKILL_PATH='.experiment-skills/requesting-code-review/SKILL.md';CODE_REVIEWER_TEMPLATE_PATH='.experiment-skills/requesting-code-review/code-reviewer.md';REVIEW_REQUIREMENTS_PATH='.experiment-review/requirements.md'};if($rendered-match'\{\{[^}]+\}\}'){throw "$name retains a placeholder."}}}
    'run-candidates self-test passed'
}

if($SelfTest){Invoke-SelfTest;exit 0}
$Root=[IO.Path]::GetFullPath($Root)
if(-not$CodexCommand){$CodexCommand=Get-CodexExecutable}
if($InternalTrajectory){Invoke-OneTrajectory $InternalTrajectory;exit 0}
$experiment=Read-JsonFile (Join-Path $Root 'experiment.json');$allPairs=@(Get-SnapshotPairs $experiment);$selected=if($Trajectories){@($Trajectories)}else{@($experiment.baseExecutionOrder)}
foreach($name in $selected){if($name-notin @($allPairs.id)){throw "Unknown trajectory: $name"}}
if(-not$MaxParallel){$MaxParallel=[int](Get-Value $experiment @('maxParallelBaseTrajectories') 4)}
$script=$MyInvocation.MyCommand.Path;$rootValue=$Root;$resumeValue=$Resume.IsPresent;$codexValue=$CodexCommand
$results=$selected|ForEach-Object -Parallel{try{& $using:script -Root $using:rootValue -InternalTrajectory $_ -Resume:$using:resumeValue -CodexCommand $using:codexValue;[pscustomobject]@{trajectory=$_;ok=$true;error=$null}}catch{[pscustomobject]@{trajectory=$_;ok=$false;error=$_.Exception.Message}}}-ThrottleLimit $MaxParallel
$results|Format-Table -AutoSize;$failures=@($results|Where-Object{-not$_.ok});if($failures.Count){throw "Candidate failures: $(($failures|ForEach-Object{"$($_.trajectory): $($_.error)"})-join'; ')"}
