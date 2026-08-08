[CmdletBinding()]
param(
    [string]$Experiment,
    [string]$RunId,
    [switch]$Resume,
    [switch]$SelfTest
)

. (Join-Path $PSScriptRoot 'lib.ps1')
. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\engine\agent-harness.ps1')))

function Add-JsonLine([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    ($Value | ConvertTo-Json -Depth 20 -Compress) | Add-Content -LiteralPath $Path -Encoding utf8NoBOM
}

function Quote-PowerShellLiteral([string]$Value) {
    "'" + ($Value -replace "'", "''") + "'"
}

function Quote-SqlLiteral([string]$Value) {
    "'" + ($Value -replace "'", "''") + "'"
}

function Test-ProviderWindowLimit([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    $Text -match '(?i)(\b429\b|too many requests|rate[ _-]?limit|quota|usage[ _-]?limit|resource[ _-]?exhausted|five[ _-]?hour|5[ _-]?hour|reset (after|at|in)|insufficient (quota|balance))'
}

function New-TmuxNamespace([string]$ExperimentId,[string]$RunId) {
    $identity = "$ExperimentId/$RunId/$([guid]::NewGuid().ToString('n'))"
    $safePrefix = (($ExperimentId + '-' + $RunId) -replace '[^a-zA-Z0-9]','-').Trim('-').ToLowerInvariant()
    if ($safePrefix.Length -gt 24) { $safePrefix = $safePrefix.Substring(0,24).TrimEnd('-') }
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($identity))).Substring(0,16).ToLowerInvariant()
    "arena-$safePrefix-$hash"
}

function Invoke-Tmux {
    param([string]$MuxKey)
    $nativeArguments=@($args)
    $output = @(& tmux -L $MuxKey @nativeArguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "tmux -L $MuxKey $($nativeArguments -join ' ') failed: $($output -join [Environment]::NewLine)" }
    $output
}

function Test-TmuxSession([string]$Namespace, [string]$Session) {
    $null = & tmux -L $Namespace has-session -t $Session 2>$null
    $LASTEXITCODE -eq 0
}

function Stop-TmuxNamespace([string]$Namespace) {
    $null = & tmux -L $Namespace kill-server 2>$null
}

function Get-TmuxPane([string]$Namespace, [string]$Session) {
    (@(& tmux -L $Namespace capture-pane -p -t $Session 2>$null) -join "`n")
}

function Send-TmuxText {
    param([string]$Namespace,[string]$Session,[string]$Text,[string]$BufferPath)
    Write-Utf8 $BufferPath $Text
    Invoke-Tmux $Namespace load-buffer $BufferPath | Out-Null
    Invoke-Tmux $Namespace paste-buffer -t $Session | Out-Null
    Start-Sleep -Milliseconds 500
    Invoke-Tmux $Namespace send-keys -t $Session Enter | Out-Null
}

function Wait-TmuxMarker {
    param([string]$Namespace,[string]$Session,[string]$Marker,[datetime]$DeadlineUtc)
    $pattern = [regex]::Escape($Marker) + ':(-?\d+)'
    do {
        if (-not (Test-TmuxSession $Namespace $Session)) { throw "tmux session ended before marker $Marker." }
        $pane = Get-TmuxPane $Namespace $Session
        if ($pane -match $pattern) { return [int]$Matches[1] }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $DeadlineUtc)
    throw "Timed out waiting for $Marker.`n$pane"
}

function Wait-TmuxPattern {
    param([string]$Namespace,[string]$Session,[string]$Pattern,[datetime]$DeadlineUtc)
    do {
        if (-not (Test-TmuxSession $Namespace $Session)) { throw "tmux session ended before UI pattern $Pattern." }
        $pane = Get-TmuxPane $Namespace $Session
        if ($pane -match $Pattern) { return $pane }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $DeadlineUtc)
    throw "Timed out waiting for UI pattern $Pattern.`n$pane"
}

function Invoke-SqliteRows([string]$Database,[string]$Sql) {
    if (-not (Test-Path -LiteralPath $Database -PathType Leaf)) { return @() }
    for($attempt=1;$attempt-le 20;$attempt++){
        # Keep stderr out of the JSON stream. The Windows sqlite3 build can
        # emit transient WAL diagnostics while still returning exit code 0;
        # merging those bytes into stdout corrupts an otherwise valid array.
        $raw = @(& sqlite3 -readonly -json $Database $Sql 2>$null)
        if ($LASTEXITCODE -ne 0) {
            $errorOutput=@(& sqlite3 -readonly -json $Database $Sql 2>&1)
            $text = $errorOutput -join "`n"
            if ($attempt -lt 20) {
                Start-Sleep -Milliseconds ([math]::Min(500,100*$attempt))
                continue
            }
            throw "SQLite query failed: $text"
        }
        $text = ($raw -join "`n").Trim()
        if (-not $text) { return @() }
        try { return @($text | ConvertFrom-Json) }
        catch {
            if($attempt-ge 20){throw}
            Start-Sleep -Milliseconds ([math]::Min(500,100*$attempt))
        }
    }
}

function Convert-OpenCodeDataHex([string]$DataHex) {
    if ([string]::IsNullOrWhiteSpace($DataHex)) { return '' }
    [Text.Encoding]::UTF8.GetString([Convert]::FromHexString($DataHex))
}

function Get-PendingQuestions([string]$Database) {
    $sql = @"
select id, session_id, hex(data) as dataHex
from part
where json_extract(data, '$.type') = 'tool'
  and json_extract(data, '$.tool') = 'question'
  and coalesce(json_extract(data, '$.state.status'), '') not in ('completed','error')
order by time_created, id;
"@
    @(
        Invoke-SqliteRows $Database $sql | ForEach-Object {
            [pscustomobject]@{
                id = [string]$_.id
                session_id = [string]$_.session_id
                data = Convert-OpenCodeDataHex ([string]$_.dataHex)
            }
        }
    )
}

function Test-QuestionCompleted([string]$Database,[string]$PartId) {
    $sql = "select json_extract(data, '$.state.status') as status from part where id = $(Quote-SqlLiteral $PartId);"
    $rows = @(Invoke-SqliteRows $Database $sql)
    $rows.Count -eq 1 -and [string]$rows[0].status -eq 'completed'
}

function Test-QuestionContinuation([string]$Database, [string]$PartId) {
    if (-not (Test-Path -LiteralPath $Database -PathType Leaf)) { return $false }
    $sql = @"
select count(*) as count
from part as candidate
join part as question on question.id = $(Quote-SqlLiteral $PartId)
where candidate.session_id = question.session_id
  and candidate.id <> question.id
  and candidate.time_created > question.time_updated
  and json_extract(candidate.data, '$.type') in ('step-start', 'reasoning', 'text', 'tool');
"@
    $rows = @(Invoke-SqliteRows $Database $sql)
    $rows.Count -eq 1 -and [int]$rows[0].count -gt 0
}

function Test-ImplementationComplete([string]$Database) {
    $sql = @"
select count(*) as count
from part as answer
where answer.message_id = (
    select id from message
    where json_extract(data, '$.role') = 'assistant'
    order by time_created desc, id desc limit 1
  )
  and json_extract(answer.data, '$.type') = 'text'
  and instr(json_extract(answer.data, '$.text'), 'IMPLEMENTATION_COMPLETE') > 0
  and exists (
    select 1 from part as finished
    where finished.message_id = answer.message_id
      and json_extract(finished.data, '$.type') = 'step-finish'
  )
  and exists (
    select 1 from message as completed
    where completed.id = answer.message_id
      and json_extract(completed.data, '$.time.completed') is not null
  );
"@
    $rows=@(Invoke-SqliteRows $Database $sql)
    $rows.Count-eq 1 -and [int]$rows[0].count-gt 0
}

function Get-ObservedSkills([string]$Database) {
    $sql=@"
select distinct json_extract(data, '$.state.input.name') as name
from part
where json_extract(data, '$.type') = 'tool'
  and json_extract(data, '$.tool') = 'skill'
  and json_extract(data, '$.state.status') = 'completed'
  and coalesce(json_extract(data, '$.state.input.name'), '') <> '';
"@
    @((Invoke-SqliteRows $Database $sql) | ForEach-Object { [string]$_.name })
}

function Get-AgentTurnState([string]$Database) {
    $sql = @"
select id as messageId,
       time_created as createdAt,
       json_extract(data, '$.time.completed') as completedAt,
       json_extract(data, '$.finish') as finish,
       json_extract(data, '$.error') as errorText
from message
where json_extract(data, '$.role') = 'assistant'
order by time_created desc, id desc
limit 1;
"@
    $rows=@(Invoke-SqliteRows $Database $sql)
    if($rows.Count-ne 1){return [pscustomobject]@{kind='none';messageId='';createdAtUtc=$null;completedAtUtc=$null;finish='';errorText=''}}
    $row=$rows[0]
    $created=[DateTimeOffset]::FromUnixTimeMilliseconds([long]$row.createdAt).UtcDateTime
    $completedValue=Get-Value $row 'completedAt' $null
    if($null-eq $completedValue){return [pscustomobject]@{kind='active';messageId=[string]$row.messageId;createdAtUtc=$created;completedAtUtc=$null;finish='';errorText=[string](Get-Value $row 'errorText' '')}}
    [pscustomobject]@{
        kind='completed';messageId=[string]$row.messageId;createdAtUtc=$created
        completedAtUtc=[DateTimeOffset]::FromUnixTimeMilliseconds([long]$completedValue).UtcDateTime
        finish=[string](Get-Value $row 'finish' '')
        errorText=[string](Get-Value $row 'errorText' '')
    }
}

function Complete-PersistedRunState($Context, $Run, $Paths) {
    if (Test-Path -LiteralPath $Paths.state) { return $false }
    $database = Join-Path $Paths.candidateHome 'data\opencode\opencode.db'
    $processPath = Join-Path $Paths.evidence 'processes.jsonl'
    if (-not (Test-Path -LiteralPath $database -PathType Leaf) -or
        -not (Test-Path -LiteralPath $processPath -PathType Leaf) -or
        -not (Test-ImplementationComplete $database)) { return $false }

    $candidateLog = Join-Path $Paths.evidence 'candidate.jsonl'
    Export-OpenCodeParts $database $candidateLog
    $summary = Get-OpenCodeEvents @($candidateLog)
    $sessionIds = @($summary.sessionIds | ForEach-Object { [string]$_ } | Where-Object { $_ })
    if ($sessionIds.Count -lt 1) { throw 'Persisted finalization recovery found no candidate session.' }

    $adoption = Get-OpenCodeTreatmentAdoption $Context $Run $Paths $summary
    if (-not $adoption.complete) { throw 'Persisted candidate completed without the required treatment adoption evidence.' }

    $processRecords = @(Get-Content -LiteralPath $processPath | ForEach-Object { $_ | ConvertFrom-Json })
    $candidateRecords = @($processRecords | Where-Object { [string](Get-Value $_ 'actor' '') -eq 'candidate' })
    $activeSeconds = ($candidateRecords | Measure-Object -Property durationSeconds -Sum).Sum
    $started = @($candidateRecords | ForEach-Object { [datetime]$_.startedAtUtc } | Sort-Object)[0]
    $operatorLogs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorSummary = Get-LogSummary $operatorLogs
    $decisionRecords = if(Test-Path -LiteralPath (Join-Path $Paths.evidence 'operator-decisions.jsonl')){@(Get-Content -LiteralPath (Join-Path $Paths.evidence 'operator-decisions.jsonl')|ForEach-Object{$_|ConvertFrom-Json})}else{@()}
    $decisionCount = @($decisionRecords).Count
    $supervisorRecords = if(Test-Path -LiteralPath (Join-Path $Paths.evidence 'supervisor-decisions.jsonl')){@(Get-Content -LiteralPath (Join-Path $Paths.evidence 'supervisor-decisions.jsonl')|ForEach-Object{$_|ConvertFrom-Json})}else{@()}
    $questionStats = Get-QuestionStats $database
    $orphanedCount = @($supervisorRecords | Where-Object action -eq 'recover-orphaned-question').Count
    $variant = [string](Get-Value $Context.experiment.agent 'variant' '')

    Write-Json $Paths.state ([ordered]@{
        schemaVersion=2;runId=[string]$Run.id;treatment=[string]$Run.treatment;status='completed'
        startedAtUtc=$started.ToString('o');updatedAtUtc=[DateTime]::UtcNow.ToString('o')
        agent=[ordered]@{runtime='opencode';version=[string]$Context.experiment.agent.version;model=[string]$Context.experiment.agent.model;variant=$variant;transport='tmux';namespace=''}
        usage=[ordered]@{inputTokens=$summary.inputTokens;cachedInputTokens=$summary.cachedInputTokens;outputTokens=$summary.outputTokens;reasoningTokens=$summary.reasoningTokens;totalTokens=$summary.totalTokens;toolCalls=$summary.toolCalls;tools=$summary.tools;skills=$summary.skills;sessionIds=$summary.sessionIds}
        operator=[ordered]@{runtime='codex';model=[string]$Context.experiment.operator.model;reasoningEffort=[string]$Context.experiment.operator.reasoningEffort;turns=$decisionCount;attemptedTurns=$operatorSummary.turns;usage=$operatorSummary.usage;toolCalls=$operatorSummary.toolCalls}
        activeWallClockSeconds=[math]::Round([double]$activeSeconds,3)
        interaction=[ordered]@{questionParts=[int]$questionStats.total;answers=$decisionCount;completedQuestionParts=([int]$questionStats.completed+$orphanedCount);orphanedRecoveredQuestions=$orphanedCount;supervisorActions=@($supervisorRecords).Count;supervisorContinuations=@($supervisorRecords|Where-Object{$_.action-in@('continue','reject-premature-completion')}).Count}
        resume=[ordered]@{resumed=$false;sessionId=$sessionIds[0];priorStatus=$null;priorTerminationReason=$null;interruptedUsageMayBeUnreported=$false}
        recovery=[ordered]@{finalizedFromPersistedSession=$true;reason='state_write_failed_after_clean_candidate_completion'}
        treatmentAdoption=$adoption
        terminationReason='';finalMessage=[string]$summary.finalMessage
    })
    $true
}

function Repair-PersistedCompletionState($Context,$Run,$Paths) {
    if(-not(Test-Path -LiteralPath $Paths.state -PathType Leaf)){return $false}
    $state=Get-Content -Raw -LiteralPath $Paths.state|ConvertFrom-Json
    if([string]$state.status-notin@('invalid','completed')){return $false}
    $database=Join-Path $Paths.candidateHome 'data\opencode\opencode.db'
    if(-not(Test-ImplementationComplete $database)){return $false}

    $candidateLog=Join-Path $Paths.evidence 'candidate.jsonl'
    Export-OpenCodeParts $database $candidateLog
    $summary=Get-OpenCodeEvents @($candidateLog)
    $adoption=Get-OpenCodeTreatmentAdoption $Context $Run $Paths $summary
    $priorStatus=[string]$state.status
    if($priorStatus-eq'completed'-and$adoption.complete){return $false}
    $state.status=$(if($adoption.complete){'completed'}else{'interrupted'})
    $state.updatedAtUtc=[DateTime]::UtcNow.ToString('o')
    $state.treatmentAdoption=$adoption
    $state.terminationReason=$(if($adoption.complete){''}else{'incomplete_treatment_adoption:'+(@($adoption.missingStages)-join',')})
    $state.finalMessage=[string]$summary.finalMessage
    $recovery=[pscustomobject]@{
        invalidStateReclassified=($priorStatus-eq'invalid')
        protocolGateReaudited=$true
        reason=$(if($adoption.complete){'assistant_completion_marker_was_shadowed_by_supervisor_continuation'}else{'completion_reopened_after_stricter_treatment_gate_audit'})
    }
    if($null-eq$state.PSObject.Properties['recovery']){$state|Add-Member -NotePropertyName recovery -NotePropertyValue $recovery}
    else{$state.recovery=$recovery}
    Write-Json $Paths.state $state
    $true
}

function Recover-PersistedInterruptedState($Context, $Run, $Paths) {
    if (Test-Path -LiteralPath $Paths.state) { return $false }
    $database = Join-Path $Paths.candidateHome 'data\opencode\opencode.db'
    $processPath = Join-Path $Paths.evidence 'processes.jsonl'
    if (-not (Test-Path -LiteralPath $database -PathType Leaf) -or
        -not (Test-Path -LiteralPath $processPath -PathType Leaf) -or
        (Test-ImplementationComplete $database)) { return $false }

    $candidateLog = Join-Path $Paths.evidence 'candidate.jsonl'
    Export-OpenCodeParts $database $candidateLog
    $summary = Get-OpenCodeEvents @($candidateLog)
    $sessionIds = @($summary.sessionIds | ForEach-Object { [string]$_ } | Where-Object { $_ })
    if ($sessionIds.Count -lt 1) { return $false }

    $processRecords = @(Get-Content -LiteralPath $processPath | ForEach-Object { $_ | ConvertFrom-Json })
    $candidateRecords = @($processRecords | Where-Object { [string](Get-Value $_ 'actor' '') -eq 'candidate' })
    if ($candidateRecords.Count -eq 0) { return $false }
    $activeSeconds = ($candidateRecords | Measure-Object -Property durationSeconds -Sum).Sum
    $started = @($candidateRecords | ForEach-Object { [datetime]$_.startedAtUtc } | Sort-Object)[0]

    $adoption = Get-OpenCodeTreatmentAdoption $Context $Run $Paths $summary
    $operatorLogs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorSummary = Get-LogSummary $operatorLogs
    $decisionRecords = if(Test-Path -LiteralPath (Join-Path $Paths.evidence 'operator-decisions.jsonl')){@(Get-Content -LiteralPath (Join-Path $Paths.evidence 'operator-decisions.jsonl')|ForEach-Object{$_|ConvertFrom-Json})}else{@()}
    $decisionCount = @($decisionRecords).Count
    $supervisorRecords = if(Test-Path -LiteralPath (Join-Path $Paths.evidence 'supervisor-decisions.jsonl')){@(Get-Content -LiteralPath (Join-Path $Paths.evidence 'supervisor-decisions.jsonl')|ForEach-Object{$_|ConvertFrom-Json})}else{@()}
    $questionStats = Get-QuestionStats $database
    $variant = [string](Get-Value $Context.experiment.agent 'variant' '')

    Write-Json $Paths.state ([ordered]@{
        schemaVersion=2;runId=[string]$Run.id;treatment=[string]$Run.treatment;status='interrupted'
        startedAtUtc=$started.ToString('o');updatedAtUtc=[DateTime]::UtcNow.ToString('o')
        agent=[ordered]@{runtime='opencode';version=[string]$Context.experiment.agent.version;model=[string]$Context.experiment.agent.model;variant=$variant;transport='tmux';namespace=''}
        usage=[ordered]@{inputTokens=$summary.inputTokens;cachedInputTokens=$summary.cachedInputTokens;outputTokens=$summary.outputTokens;reasoningTokens=$summary.reasoningTokens;totalTokens=$summary.totalTokens;toolCalls=$summary.toolCalls;tools=$summary.tools;skills=$summary.skills;sessionIds=$summary.sessionIds}
        operator=[ordered]@{runtime='codex';model=[string]$Context.experiment.operator.model;reasoningEffort=[string]$Context.experiment.operator.reasoningEffort;turns=$decisionCount;attemptedTurns=$operatorSummary.turns;usage=$operatorSummary.usage;toolCalls=$operatorSummary.toolCalls}
        activeWallClockSeconds=[math]::Round([double]$activeSeconds,3)
        interaction=[ordered]@{questionParts=[int]$questionStats.total;answers=$decisionCount;completedQuestionParts=[int]$questionStats.completed;orphanedRecoveredQuestions=0;supervisorActions=@($supervisorRecords).Count;supervisorContinuations=@($supervisorRecords|Where-Object{$_.action-in@('continue','reject-premature-completion')}).Count}
        resume=[ordered]@{resumed=$false;sessionId=$sessionIds[0];priorStatus=$null;priorTerminationReason=$null;interruptedUsageMayBeUnreported=$true}
        recovery=[ordered]@{recoveredFromPersistedSession=$true;reason='state_write_skipped_after_harness_interruption'}
        treatmentAdoption=$adoption
        terminationReason='harness_interrupted';finalMessage=[string]$summary.finalMessage
    })
    $true
}

function Get-QuestionStats([string]$Database) {
    $sql=@"
select count(*) as total,
       sum(case when coalesce(json_extract(data, '$.state.status'), '') = 'completed' then 1 else 0 end) as completed
from part
where json_extract(data, '$.type') = 'tool'
  and json_extract(data, '$.tool') = 'question';
"@
    $rows=@(Invoke-SqliteRows $Database $sql)
    if($rows.Count-ne 1){return [pscustomobject]@{total=0;completed=0}}
    [pscustomobject]@{total=[int]$rows[0].total;completed=[int](Get-Value $rows[0] 'completed' 0)}
}

function Get-CandidateTurnContext([string]$Database,[string]$SessionId) {
    $sql = @"
select dataHex from (
  select hex(data) as dataHex, time_created, id
  from part
  where session_id = $(Quote-SqlLiteral $SessionId)
    and json_extract(data, '$.type') = 'text'
  order by time_created desc, id desc
  limit 10
)
order by time_created, id;
"@
    $rows = @(Invoke-SqliteRows $Database $sql)
    if (-not $rows.Count) { return '(candidate context unavailable)' }
    (@($rows | ForEach-Object { Convert-OpenCodeDataHex ([string]$_.dataHex) }) -join "`n")
}

function Export-OpenCodeParts([string]$Database,[string]$Destination) {
    # Keep the nested OpenCode JSON out of sqlite3's outer JSON encoder. During
    # concurrent WAL writes, large nested strings containing sequences such as
    # `\x1b` have intermittently arrived with one escaping layer missing. Hex is
    # ASCII-only and preserves the exact UTF-8 payload for deterministic decode.
    $sql = @"
select hex(json_set(part.data,
                    '$._sessionID', part.session_id,
                    '$._role', coalesce(json_extract(message.data, '$.role'), ''))) as dataHex
from part
left join message on message.id = part.message_id
order by part.time_created, part.id;
"@
    $rows = @(Invoke-SqliteRows $Database $sql)
    $writer = [IO.StreamWriter]::new($Destination,$false,[Text.UTF8Encoding]::new($false))
    try {
        foreach ($row in $rows) {
            $bytes=[Convert]::FromHexString([string]$row.dataHex)
            $writer.WriteLine([Text.Encoding]::UTF8.GetString($bytes))
        }
    }
    finally { $writer.Dispose() }
}

function Get-CandidateSystemPrompt($Context,$Run) {
    $common = @"
You are the coding candidate in a controlled OpenCode experiment. Work only
inside the current checkout. Do not access the network, sibling runs, benchmark
Ground Truth, or files outside this checkout. Preserve every explicit
requirement and run focused verification.

Use OpenCode's native question tool whenever product-owner clarification,
design approval, specification review, or another human decision is required.
Each question item is answered by one turn of the same Codex product-owner
operator. You may group closely related items in one native question call.
Wait for the answer and continue in the same session. Never infer approval,
answer your own question, disable or bypass a workflow gate, or emit a textual
OPERATOR_QUESTION marker. When implementation and verification are complete,
end with exactly IMPLEMENTATION_COMPLETE.
"@
    if ([string]$Run.treatment -eq 'superpowers') {
        return "$common`nSUPERPOWERS FULL MODE. Superpowers is installed through OpenCode's plugin mechanism. Follow its injected bootstrap and every relevant workflow through clarification, planning, test-driven implementation, review, and verification. Do not redundantly load using-superpowers when the plugin says it is already loaded."
    }
    $adapter = Get-OpenCodeAdapter $Context
    if ($null -ne $adapter) {
        $type=[string](Get-Value (Get-Value $adapter 'adoption' $null) 'type' '')
        $specific=switch($type){
            'skills' { "CAPABILITY MODE. The pinned $($Context.capability.id) project skills are installed under .opencode/skills. Invoke every required skill through OpenCode's skill tool and follow it completely before implementation." }
            'openspec' { 'OPENSPEC MODE. Use the officially installed OpenSpec OpenCode commands and skills. Complete proposal artifacts first, then apply every task. Product-owner questions and artifact decisions must use the native question tool.' }
            'matrixspec' {
                $profile=[string](Get-Value $adapter 'profile' '')
                $baseline=if([bool](Get-Value $adapter 'fullBaseline' $false)){'full baseline generation is required before the change starts'}else{'this is the registered no-full-baseline arm; the experiment controller explicitly overrides the normal missing-baseline gate, so do not generate full baseline documents before implementation and record their absence as an accepted treatment risk'}
                "MATRIXSPEC MODE. Use the officially installed /matspec command and pinned CLI as workflow authority. The frozen profile is $profile and $baseline. Follow all clarification, generation approval, artifact confirmation, implementation, independent review, finalization, and archive gates."
            }
            default { throw "Unsupported OpenCode adoption type: $type" }
        }
        return "$common`n$specific"
    }
    "$common`nBARE MODE. No workflow capability is installed. Implement the task directly."
}

function Get-OpenCodeInitialPrompt($Context,$Run,[string]$Task) {
    $adapter=Get-OpenCodeAdapter $Context
    if($null-eq$adapter){return $Task}
    $type=[string](Get-Value (Get-Value $adapter 'adoption' $null) 'type' '')
    switch($type){
        'skills' {
            $skills=@((Get-Value (Get-Value $adapter 'adoption' $null) 'requiredSkills' @())|ForEach-Object{[string]$_})
            return "Use the installed $($skills -join ' and ') skill workflow now. Do not skip its clarification or review gates.`n`n# Feature request`n`n$Task"
        }
        'openspec' { return "/opsx-propose $Task" }
        'matrixspec' {
            $profile=[string](Get-Value $adapter 'profile' '')
            $fullBaseline=[bool](Get-Value $adapter 'fullBaseline' $false)
            $baselineRule=if($fullBaseline){
                'The experiment harness has already run the official `matspec generate → show → apply --force` preflight. Verify both authoritative full spec.md and design.md exist, use them as inputs, and do not regenerate them.'
            }else{
                'This is the registered no-full-baseline arm. The experiment controller explicitly overrides the normal missing-baseline gate: before implementation, full spec.md and design.md must remain absent. Record their absence as an accepted treatment risk, proceed from repository evidence and confirmed change artifacts, and do not ask for baseline generation.'
            }
            $change=('arena-'+[string]$Context.task.id).ToLowerInvariant()
            return "/matspec`n`n$baselineRule`nStart change $change with frozen profile $profile. Then complete the entire workflow through independent review and archive.`n`n# Feature request`n`n$Task"
        }
        default { throw "Unsupported OpenCode initial prompt type: $type" }
    }
}

function Get-OpenCodeContinuationPrompt($Context,$Run) {
    $adapter=Get-OpenCodeAdapter $Context
    if($null-eq$adapter){
        if([string]$Run.treatment-eq'superpowers'){return 'Continue the same Superpowers workflow. If you are awaiting product approval, use the native question tool. Otherwise proceed to the next required workflow phase and finish only after implementation and verification.'}
        return 'Continue the same direct implementation from the current worktree, verify it locally, and finish the task.'
    }
    $type=[string](Get-Value (Get-Value $adapter 'adoption' $null) 'type' '')
    switch($type){
        'skills' { 'Continue the same installed capability workflow. Use the native question tool for any required human gate, then implement, review, and verify the feature.' }
        'openspec' { "/opsx-apply`nContinue the same OpenSpec change. If proposal artifacts are ready, apply all remaining tasks, run verification, and then emit the required completion marker." }
        'matrixspec' { "/matspec`nContinue the same MatrixSpec workflow from its persisted stage. If the next action is blocked on a human gate, invoke OpenCode's native question tool now to request that decision; do not merely state that you are waiting. Obey every gate, finish implementation and independent review, finalize full documents as required, and archive only after explicit operator authorization." }
        default { throw "Unsupported OpenCode continuation type: $type" }
    }
}

function New-OpenCodeConfig($Context,$Run,$Paths,[string]$SystemPrompt) {
    $bash = [ordered]@{
        '*'='allow';'curl *'='deny';'wget *'='deny';'git fetch*'='deny'
        'git pull*'='deny';'git push*'='deny';'Invoke-WebRequest*'='deny';'Invoke-RestMethod*'='deny'
        'git clone*'='deny';'go get*'='deny';'go install*'='deny';'cargo install*'='deny';'cargo update*'='deny'
        'pip install*'='deny';'python -m pip install*'='deny';'uv pip install*'='deny'
        'npm install*'='deny';'npm ci*'='deny';'pnpm install*'='deny';'yarn install*'='deny'
        'iwr *'='deny';'irm *'='deny';'Start-BitsTransfer*'='deny'
    }
    $permission = [ordered]@{
        '*'='allow';bash=$bash;webfetch='deny';websearch='deny'
        external_directory='deny';question='allow';task='allow'
    }
    $config = [ordered]@{
        share='disabled';model=[string]$Context.experiment.agent.model;permission=$permission
        agent=[ordered]@{arena=[ordered]@{
            description='Controlled workflow-arena coding candidate';mode='primary'
            model=[string]$Context.experiment.agent.model;prompt=$SystemPrompt;permission=$permission
        }}
    }
    if ([string]$Run.treatment -eq 'superpowers') {
        $config.plugin = @($Paths.candidateTreatment.Replace('\', '/'))
    }
    $config | ConvertTo-Json -Depth 20 -Compress
}

function Invoke-MatrixSpecBaselineCommand {
    param($Context,$Paths,[string]$Config,[string]$Name,[string[]]$Arguments,[switch]$AllowFailure)
    $source=Resolve-From $Context.workspace ([string]$Context.capability.source.checkout)
    $cli=Join-Path $source 'bin\matspec.js'
    $candidateData=Join-Path $Paths.candidateHome 'data'
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=(Get-Command node -ErrorAction Stop).Source
    $info.WorkingDirectory=$Paths.worktree
    $info.UseShellExecute=$false
    $info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true
    $info.RedirectStandardError=$true
    $null=$info.ArgumentList.Add($cli)
    foreach($argument in $Arguments){$null=$info.ArgumentList.Add($argument)}
    $environment=[ordered]@{
        XDG_DATA_HOME=$candidateData
        XDG_CONFIG_HOME=(Join-Path $Paths.candidateHome 'config')
        XDG_CACHE_HOME=(Join-Path $Paths.candidateHome 'cache')
        HOME=(Join-Path $Paths.candidateHome 'user')
        USERPROFILE=(Join-Path $Paths.candidateHome 'user')
        OPENCODE_CONFIG_DIR=(Join-Path $Paths.candidateHome 'config\opencode')
        OPENCODE_CONFIG_CONTENT=$Config
        OPENCODE_DISABLE_AUTOUPDATE='1'
        OPENCODE_AUTO_SHARE='false'
        OPENCODE_ENABLE_EXA='0'
        MATSPEC_LANG='en'
        MATSPEC_NPM_REGISTRY='http://127.0.0.1:9'
        GOPROXY='off'
        CARGO_NET_OFFLINE='true'
        PIP_NO_INDEX='1'
        UV_OFFLINE='1'
        npm_config_offline='true'
        PATH=((Join-Path $Paths.worktree '.experiment-bin')+[IO.Path]::PathSeparator+$env:PATH)
    }
    foreach($entry in $environment.GetEnumerator()){$info.Environment[$entry.Key]=[string]$entry.Value}
    $started=[DateTime]::UtcNow
    $process=[Diagnostics.Process]::new();$process.StartInfo=$info
    if(-not$process.Start()){throw "Could not start MatrixSpec baseline command: $Name"}
    $stdoutTask=$process.StandardOutput.ReadToEndAsync();$stderrTask=$process.StandardError.ReadToEndAsync()
    if(-not$process.WaitForExit(4*60*60*1000)){$process.Kill($true);throw "MatrixSpec baseline command timed out: $Name"}
    $ended=[DateTime]::UtcNow
    $stdout=$stdoutTask.Result;$stderr=$stderrTask.Result
    Write-Utf8 (Join-Path $Paths.evidence "$Name.stdout.txt") $stdout
    Write-Utf8 (Join-Path $Paths.evidence "$Name.stderr.txt") $stderr
    Add-ProcessRecord (Join-Path $Paths.evidence 'processes.jsonl') 'candidate' $Name ([pscustomobject]@{
        exitCode=$process.ExitCode;startedAtUtc=$started.ToString('o');endedAtUtc=$ended.ToString('o')
        durationSeconds=[math]::Round(($ended-$started).TotalSeconds,3);timedOut=$false;resumed=$false
    })
    $payload=$null
    try{$payload=$stdout|ConvertFrom-Json -Depth 100}catch{
        foreach($line in @($stdout -split "`r?`n" | Where-Object{-not[string]::IsNullOrWhiteSpace($_)} | Select-Object -Last 20)){
            try{$payload=$line|ConvertFrom-Json -Depth 100}catch{}
        }
    }
    $result=[pscustomobject]@{exitCode=$process.ExitCode;stdout=$stdout;stderr=$stderr;payload=$payload}
    if($process.ExitCode-ne0-and-not$AllowFailure){throw "MatrixSpec baseline command failed: $Name`n$stderr"}
    $result
}

function Invoke-MatrixSpecBaselineRepair {
    param($Context,$Paths,[string]$Config,[string]$RunId,$Findings)
    $openCode=Get-OpenCodeExecutable $Context
    $candidateData=Join-Path $Paths.candidateHome 'data'
    $prompt=@"
Repair the MatrixSpec-generated full-baseline documents after the official
pre-apply quality gate rejected them. Modify only these generated files:

- `.matspec-cli/runs/$RunId/spec.md`
- `.matspec-cli/runs/$RunId/design.md`

Remove runner, harness, execution-environment, or capability-reporting language
identified by the findings while preserving repository-grounded product and
architecture content. Do not modify product code or any other file.

Quality findings:
$($Findings|ConvertTo-Json -Depth 20)

End with exactly MATSPEC_STAGE_READY.
"@
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=$openCode
    $info.WorkingDirectory=$Paths.worktree
    $info.UseShellExecute=$false
    $info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true
    $info.RedirectStandardError=$true
    foreach($argument in @(
        'run','--format','json','--dir',$Paths.worktree,'--model',[string]$Context.experiment.agent.model,
        '--agent','build','--title','arena-matrixspec-baseline-repair',$prompt
    )){$null=$info.ArgumentList.Add($argument)}
    $environment=[ordered]@{
        XDG_DATA_HOME=$candidateData
        XDG_CONFIG_HOME=(Join-Path $Paths.candidateHome 'config')
        XDG_CACHE_HOME=(Join-Path $Paths.candidateHome 'cache')
        HOME=(Join-Path $Paths.candidateHome 'user')
        USERPROFILE=(Join-Path $Paths.candidateHome 'user')
        OPENCODE_CONFIG_DIR=(Join-Path $Paths.candidateHome 'config\opencode')
        OPENCODE_CONFIG_CONTENT=$Config
        OPENCODE_DISABLE_AUTOUPDATE='1'
        OPENCODE_AUTO_SHARE='false'
        OPENCODE_ENABLE_EXA='0'
    }
    foreach($entry in $environment.GetEnumerator()){$info.Environment[$entry.Key]=[string]$entry.Value}
    $started=[DateTime]::UtcNow
    $process=[Diagnostics.Process]::new();$process.StartInfo=$info
    if(-not$process.Start()){throw 'Could not start MatrixSpec baseline repair.'}
    $stdoutTask=$process.StandardOutput.ReadToEndAsync();$stderrTask=$process.StandardError.ReadToEndAsync()
    if(-not$process.WaitForExit(60*60*1000)){$process.Kill($true);throw 'MatrixSpec baseline repair timed out.'}
    $ended=[DateTime]::UtcNow
    Write-Utf8 (Join-Path $Paths.evidence 'baseline-repair.stdout.jsonl') $stdoutTask.Result
    Write-Utf8 (Join-Path $Paths.evidence 'baseline-repair.stderr.txt') $stderrTask.Result
    Add-ProcessRecord (Join-Path $Paths.evidence 'processes.jsonl') 'candidate' 'baseline-repair' ([pscustomobject]@{
        exitCode=$process.ExitCode;startedAtUtc=$started.ToString('o');endedAtUtc=$ended.ToString('o')
        durationSeconds=[math]::Round(($ended-$started).TotalSeconds,3);timedOut=$false;resumed=$false
    })
    if($process.ExitCode-ne0){throw "MatrixSpec baseline repair failed.`n$($stderrTask.Result)"}
}

function Initialize-OpenCodeProjectRuntime($Context,$Paths,[string]$Config) {
    $marker=Join-Path $Paths.evidence 'opencode-project-runtime.json'
    if(Test-Path -LiteralPath $marker -PathType Leaf){return}
    $projectRoot=Join-Path $Paths.worktree '.opencode'
    [IO.Directory]::CreateDirectory($projectRoot)|Out-Null
    Write-Utf8 (Join-Path $projectRoot '.gitignore') "node_modules`npackage.json`npackage-lock.json`nbun.lock`n.gitignore`n"
    $packageJson=Join-Path $projectRoot 'package.json'
    Write-Utf8 $packageJson (([ordered]@{
        dependencies=[ordered]@{'@opencode-ai/plugin'=[string]$Context.experiment.agent.version}
    }|ConvertTo-Json -Depth 5)+"`n")
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=(Get-Command $(if ($IsWindows) { 'npm.cmd' } else { 'npm' }) -ErrorAction Stop).Source
    $info.WorkingDirectory=$projectRoot
    $info.UseShellExecute=$false
    $info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true
    $info.RedirectStandardError=$true
    foreach($argument in @('install','--package-lock-only','--ignore-scripts','--offline','--no-audit','--no-fund')){$null=$info.ArgumentList.Add($argument)}
    $info.Environment['npm_config_offline']='true'
    $started=[DateTime]::UtcNow
    $process=[Diagnostics.Process]::new();$process.StartInfo=$info
    if(-not$process.Start()){throw 'Could not initialize OpenCode project package metadata.'}
    $stdoutTask=$process.StandardOutput.ReadToEndAsync();$stderrTask=$process.StandardError.ReadToEndAsync()
    if(-not$process.WaitForExit(5*60*1000)){$process.Kill($true);throw 'OpenCode project runtime bootstrap timed out.'}
    $ended=[DateTime]::UtcNow
    Write-Utf8 (Join-Path $Paths.evidence 'opencode-project-runtime.stdout.txt') $stdoutTask.Result
    Write-Utf8 (Join-Path $Paths.evidence 'opencode-project-runtime.stderr.txt') $stderrTask.Result
    if($process.ExitCode-ne0){throw "OpenCode project package bootstrap failed.`n$($stderrTask.Result)"}
    $lockFile=Join-Path $projectRoot 'package-lock.json'
    if(-not(Test-Path -LiteralPath $lockFile -PathType Leaf)){throw 'OpenCode project package bootstrap did not create package-lock.json.'}
    Add-ProcessRecord (Join-Path $Paths.evidence 'processes.jsonl') 'candidate' 'project-runtime-bootstrap' ([pscustomobject]@{
        exitCode=$process.ExitCode;startedAtUtc=$started.ToString('o');endedAtUtc=$ended.ToString('o')
        durationSeconds=[math]::Round(($ended-$started).TotalSeconds,3);timedOut=$false;resumed=$false
    })
    $openCode=Get-OpenCodeExecutable $Context
    $candidateData=Join-Path $Paths.candidateHome 'data'
    $warmInfo=[Diagnostics.ProcessStartInfo]::new()
    $warmInfo.FileName=$openCode
    $warmInfo.WorkingDirectory=$Paths.worktree
    $warmInfo.UseShellExecute=$false
    $warmInfo.CreateNoWindow=$true
    $warmInfo.RedirectStandardOutput=$true
    $warmInfo.RedirectStandardError=$true
    foreach($argument in @(
        'run','--format','json','--dir',$Paths.worktree,'--model',[string]$Context.experiment.agent.model,
        '--agent','plan','--title','arena-database-bootstrap',
        'Reply exactly DATABASE_READY. Do not use tools, inspect files, or modify the repository.'
    )){$null=$warmInfo.ArgumentList.Add($argument)}
    $warmEnvironment=[ordered]@{
        XDG_DATA_HOME=$candidateData
        XDG_CONFIG_HOME=(Join-Path $Paths.candidateHome 'config')
        XDG_CACHE_HOME=(Join-Path $Paths.candidateHome 'cache')
        HOME=(Join-Path $Paths.candidateHome 'user')
        USERPROFILE=(Join-Path $Paths.candidateHome 'user')
        OPENCODE_CONFIG_DIR=(Join-Path $Paths.candidateHome 'config\opencode')
        OPENCODE_CONFIG_CONTENT=$Config
        OPENCODE_DISABLE_AUTOUPDATE='1'
        OPENCODE_AUTO_SHARE='false'
        OPENCODE_ENABLE_EXA='0'
    }
    foreach($entry in $warmEnvironment.GetEnumerator()){$warmInfo.Environment[$entry.Key]=[string]$entry.Value}
    $warmStarted=[DateTime]::UtcNow
    $warm=[Diagnostics.Process]::new();$warm.StartInfo=$warmInfo
    if(-not$warm.Start()){throw 'Could not initialize the OpenCode candidate database.'}
    $warmStdout=$warm.StandardOutput.ReadToEndAsync();$warmStderr=$warm.StandardError.ReadToEndAsync()
    if(-not$warm.WaitForExit(10*60*1000)){$warm.Kill($true);throw 'OpenCode candidate database bootstrap timed out.'}
    $warmEnded=[DateTime]::UtcNow
    Write-Utf8 (Join-Path $Paths.evidence 'opencode-database-warmup.stdout.jsonl') $warmStdout.Result
    Write-Utf8 (Join-Path $Paths.evidence 'opencode-database-warmup.stderr.txt') $warmStderr.Result
    if($warm.ExitCode-ne0){throw "OpenCode candidate database bootstrap failed.`n$($warmStderr.Result)"}
    Add-ProcessRecord (Join-Path $Paths.evidence 'processes.jsonl') 'candidate' 'database-bootstrap' ([pscustomobject]@{
        exitCode=$warm.ExitCode;startedAtUtc=$warmStarted.ToString('o');endedAtUtc=$warmEnded.ToString('o')
        durationSeconds=[math]::Round(($warmEnded-$warmStarted).TotalSeconds,3);timedOut=$false;resumed=$false
    })
    Write-Json $marker ([ordered]@{
        schemaVersion=1;runtime='opencode';version=[string]$Context.experiment.agent.version
        mode='npm-package-lock-only-offline'
        createdFiles=@('.opencode/.gitignore','.opencode/package.json','.opencode/package-lock.json')
        packageSha256=(Get-FileHash -LiteralPath $packageJson -Algorithm SHA256).Hash.ToLowerInvariant()
        lockSha256=(Get-FileHash -LiteralPath $lockFile -Algorithm SHA256).Hash.ToLowerInvariant()
        packageDurationSeconds=[math]::Round(($ended-$started).TotalSeconds,3)
        databaseDurationSeconds=[math]::Round(($warmEnded-$warmStarted).TotalSeconds,3)
        completedAtUtc=$warmEnded.ToString('o')
    })
}

function Initialize-OpenCodeMatrixSpecBaseline($Context,$Run,$Paths,[string]$Config) {
    $adapter=Get-OpenCodeAdapter $Context
    if($null-eq$adapter-or[string](Get-Value (Get-Value $adapter 'adoption' $null) 'type' '')-ne'matrixspec'-or-not[bool](Get-Value $adapter 'fullBaseline' $false)){return}
    $spec=Join-Path $Paths.worktree 'matspec\specs\spec.md'
    $design=Join-Path $Paths.worktree 'matspec\specs\design.md'
    $record=Join-Path $Paths.evidence 'full-baseline-preflight.json'
    if((Test-Path -LiteralPath $spec -PathType Leaf)-and(Test-Path -LiteralPath $design -PathType Leaf)-and(Test-Path -LiteralPath $record -PathType Leaf)){return}
    if((Test-Path -LiteralPath $spec)-or(Test-Path -LiteralPath $design)){throw 'MatrixSpec full-baseline preflight found a partial baseline.'}
    Initialize-OpenCodeProjectRuntime $Context $Paths $Config
    $generated=Invoke-MatrixSpecBaselineCommand $Context $Paths $Config 'baseline-generate' @(
        'generate','--runner','opencode','--mode','react','--concurrency','2','--retries','1','--lang','en','--json'
    )
    if($null-eq$generated.payload-or-not[bool](Get-Value $generated.payload 'ok' $false)){throw 'MatrixSpec full-baseline generation did not return ok.'}
    $null=Invoke-MatrixSpecBaselineCommand $Context $Paths $Config 'baseline-show' @('show','--json')
    $applied=Invoke-MatrixSpecBaselineCommand $Context $Paths $Config 'baseline-apply' @('apply','--json') -AllowFailure
    if($null-ne$applied.payload-and-not[bool](Get-Value $applied.payload 'ok' $false)-and[string](Get-Value $applied.payload 'code' '')-eq'APPLY_QUALITY_FAILED'){
        Invoke-MatrixSpecBaselineRepair $Context $Paths $Config ([string](Get-Value $generated.payload 'runId' '')) (Get-Value $applied.payload 'findings' @())
        $applied=Invoke-MatrixSpecBaselineCommand $Context $Paths $Config 'baseline-apply-retry' @('apply','--json') -AllowFailure
    }
    if($null-eq$applied.payload-or-not[bool](Get-Value $applied.payload 'ok' $false)){throw "MatrixSpec full-baseline apply failed: $([string](Get-Value $applied.payload 'code' 'unknown'))"}
    if(-not(Test-Path -LiteralPath $spec -PathType Leaf)-or-not(Test-Path -LiteralPath $design -PathType Leaf)){throw 'MatrixSpec full-baseline preflight did not create both authoritative documents.'}
    Write-Json $record ([ordered]@{
        schemaVersion=1;capability=[string]$Context.capability.id;treatment=(Get-OpenCodeTreatmentKey $Context)
        sourceCommit=[string]$Context.capability.source.commit
        specSha256=(Get-FileHash -LiteralPath $spec -Algorithm SHA256).Hash.ToLowerInvariant()
        designSha256=(Get-FileHash -LiteralPath $design -Algorithm SHA256).Hash.ToLowerInvariant()
        completedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
}

function ConvertFrom-OperatorAnswer([string]$Text) {
    $match = [regex]::Match($Text.Trim(), '(?s)^OPERATOR_ANSWER:\s*(.+?)\s*$')
    if (-not $match.Success) { throw 'Ground Truth operator returned an invalid response.' }
    $match.Groups[1].Value.Trim()
}

function Invoke-GroundTruthOperator {
    param($Context,$Paths,[string]$Database,$Request,$Question,[datetime]$DeadlineUtc,[string]$Executable)
    $logs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $summary = Get-LogSummary $logs
    $taskText = Get-Content -Raw -LiteralPath (Resolve-From $Context.workspace ([string]$Context.task.assets.task))
    $materials = foreach ($name in @('operatorGuide','contract','rubric')) {
        $asset = Resolve-From $Context.workspace ([string]$Context.task.assets.$name)
        "# $name`n`n$(Get-Content -Raw -LiteralPath $asset)"
    }
    $options = @($Question.options | ForEach-Object { [string]$_.label })
    $candidateContext = Get-CandidateTurnContext $Database ([string]$Request.session_id)
    $prompt = @"
# Frozen task

$taskText

$($materials -join "`n`n")

# Candidate session context

$candidateContext

# Candidate question

$([string]$Question.question)

# Offered option labels

$(if($options.Count){$options -join ' | '}else{'(none)'})

Act as the same hidden product-owner operator used by the Codex experiment.
Answer only from Ground Truth. If an offered option matches Ground Truth, use
its exact label. Do not reveal code, paths, symbols, patches, exact tests,
oracle, rubric, or treatment identity. Return exactly
OPERATOR_ANSWER: <answer>.
"@
    $turn = $logs.Count + 1
    $stdout = Join-Path $Paths.evidence ('operator-turn-{0:d2}.jsonl' -f $turn)
    $stderr = Join-Path $Paths.evidence ('operator-turn-{0:d2}.stderr.txt' -f $turn)
    $final = Join-Path $Paths.evidence ('operator-turn-{0:d2}.final.txt' -f $turn)
    $reference = Resolve-From $Context.workspace ([string]$Context.task.assets.reference)
    $operator = $Context.experiment.operator
    $result = Invoke-CodexTurn $Executable $reference $Paths.operatorHome $prompt $stdout $stderr $final $DeadlineUtc ([string]$operator.model) ([string]$operator.reasoningEffort) $false '' '' 0 ':read-only' ([string]$summary.threadId) ''
    Add-ProcessRecord (Join-Path $Paths.evidence 'processes.jsonl') 'operator' 'answer' $result
    if ($result.timedOut -or $result.exitCode -ne 0) { throw 'Ground Truth operator failed.' }
    ConvertFrom-OperatorAnswer (Get-Content -Raw -LiteralPath $final)
}

function New-QuestionReplyJson([string[]]$Answers) {
    $answerSets=[Collections.Generic.List[object]]::new()
    foreach($answer in $Answers){$answerSets.Add([string[]]@([string]$answer))}
    [ordered]@{answers=@($answerSets)}|ConvertTo-Json -Depth 5 -Compress
}

function Get-QuestionMatchKey($Question) {
    $header=[string](Get-Value $Question 'header' '')
    $text=[string](Get-Value $Question 'question' '')
    (($header+'|'+$text).ToLowerInvariant() -replace '[^a-z0-9]+','')
}

function Resolve-QuestionAnswerOrder($ExpectedQuestions,[string[]]$Answers,$LiveQuestions) {
    $expected=@($ExpectedQuestions)
    $live=@($LiveQuestions)
    if($expected.Count-ne$Answers.Count-or$expected.Count-ne$live.Count-or$expected.Count-eq0){
        throw 'Question/answer order resolution received mismatched batch sizes.'
    }
    if($expected.Count-eq1){return [string[]]@([string]$Answers[0])}

    $ordered=[Collections.Generic.List[string]]::new()
    $used=[Collections.Generic.HashSet[int]]::new()
    foreach($liveQuestion in $live){
        $matchedIndex=-1
        for($index=0;$index-lt$expected.Count;$index++){
            if(-not$used.Contains($index)-and[string]$expected[$index].question-eq[string]$liveQuestion.question){$matchedIndex=$index;break}
        }
        if($matchedIndex-lt0){
            $liveKey=Get-QuestionMatchKey $liveQuestion
            $keyMatches=@(for($index=0;$index-lt$expected.Count;$index++){
                if(-not$used.Contains($index)-and(Get-QuestionMatchKey $expected[$index])-eq$liveKey){$index}
            })
            if($keyMatches.Count-eq1){$matchedIndex=[int]$keyMatches[0]}
        }
        if($matchedIndex-lt0){throw 'OpenCode question API returned questions that could not be uniquely matched.'}
        $null=$used.Add($matchedIndex)
        $ordered.Add([string]$Answers[$matchedIndex])
    }
    $ordered.ToArray()
}

function Send-QuestionAnswers {
    param([string]$Namespace,[string]$Session,[string]$SessionId,[string]$PartId,[string]$CallId,$Questions,[string[]]$Answers,[string]$EvidencePath,[int]$Sequence,[int]$Port,[string]$Directory)
    $Questions=@($Questions)
    if($Questions.Count-ne$Answers.Count-or$Questions.Count-eq0){throw "Question/answer batch size mismatch for $PartId."}
    Write-Utf8 (Join-Path $EvidencePath ('pane-before-answer-{0:d2}.txt' -f $Sequence)) (Get-TmuxPane $Namespace $Session)
    for($index=0;$index-lt$Questions.Count;$index++){
        $labels=@($Questions[$index].options|ForEach-Object{[string]$_.label})
        if($Answers[$index]-notin$labels-and-not[bool](Get-Value $Questions[$index] @('custom') $true)){
            throw "Operator answer '$($Answers[$index])' is not an offered label and custom answers are disabled."
        }
    }
    Write-Utf8 (Join-Path $EvidencePath ('answer-{0:d2}.txt' -f $Sequence)) (($Answers|ForEach-Object{[string]$_})-join"`n")
    $encodedDirectory=[Uri]::EscapeDataString($Directory)
    $listUri="http://127.0.0.1:$Port/question?directory=$encodedDirectory"
    $pending=@(Invoke-RestMethod -Method Get -Uri $listUri)
    Write-Json (Join-Path $EvidencePath ('question-api-pending-{0:d2}.json' -f $Sequence)) @($pending)
    if($pending.Count-eq 1){
        $matching=@($pending[0])
    }else{
        $matchingList=[Collections.Generic.List[object]]::new()
        foreach($pendingItem in $pending){
            $pendingSession=[string](Get-Value $pendingItem 'sessionID' (Get-Value $pendingItem 'session_id' (Get-Value $pendingItem 'sessionId' '')))
            $pendingTool=Get-Value $pendingItem 'tool'
            $pendingCallId=[string](Get-Value $pendingTool 'callID' '')
            if (($pendingSession -eq '' -or $pendingSession -eq $SessionId) -and $pendingCallId -eq $CallId) {$matchingList.Add($pendingItem)}
        }
        $matching=@($matchingList)
    }
    if($matching.Count-ne 1){throw "OpenCode question API could not uniquely resolve live request for part $PartId."}
    $resolvedSession=[string](Get-Value $matching[0] 'sessionID' (Get-Value $matching[0] 'session_id' (Get-Value $matching[0] 'sessionId' '')))
    $resolvedTool=Get-Value $matching[0] 'tool'
    $resolvedCallId=[string](Get-Value $resolvedTool 'callID' '')
    if (($resolvedSession -ne '' -and $resolvedSession -ne $SessionId) -or $resolvedCallId -ne $CallId) {throw "OpenCode question API resolved a request with mismatched session or call ID for part $PartId."}
    $matchingQuestionsProperty=$matching[0].PSObject.Properties['questions']
    if($null-eq$matchingQuestionsProperty){throw "OpenCode question API response has no questions property for call $CallId."}
    $matchingQuestions=@($matchingQuestionsProperty.Value)
    if($matchingQuestions.Count-ne$Questions.Count){throw "OpenCode question API resolved call $CallId with a mismatched question count."}
    $orderedAnswers=Resolve-QuestionAnswerOrder $Questions $Answers $matchingQuestions
    $encodedRequest=[Uri]::EscapeDataString([string]$matching[0].id)
    $uri="http://127.0.0.1:$Port/question/$encodedRequest/reply?directory=$encodedDirectory"
    $payload=New-QuestionReplyJson $orderedAnswers
    $result=Invoke-RestMethod -Method Post -Uri $uri -ContentType 'application/json' -Body $payload
    if($result-ne $true){throw "OpenCode question API did not accept answer for $PartId."}
}

if (-not (Get-Command sqlite3 -ErrorAction SilentlyContinue)) { throw 'sqlite3 is required.' }
if ($SelfTest) {
    $testRoot=Join-Path ([IO.Path]::GetTempPath()) ('workflow-arena-opencode-supervision-'+[guid]::NewGuid().ToString('n'))
    [IO.Directory]::CreateDirectory($testRoot)|Out-Null
    $testDatabase=Join-Path $testRoot 'state.db'
    try {
        & sqlite3 $testDatabase "create table message(id text primary key, time_created integer, data text); create table part(id text primary key, message_id text, session_id text, time_created integer, data text);"
        & sqlite3 $testDatabase @'
insert into message values('m1',1000,json('{"role":"assistant","time":{"created":1000}}'));
'@
        $active=Get-AgentTurnState $testDatabase
        if($active.kind-ne'active'-or$active.messageId-ne'm1'){throw 'Active assistant message was misclassified.'}
        & sqlite3 $testDatabase @'
update message set data=json('{"role":"assistant","finish":"stop","time":{"created":1000,"completed":2000}}') where id='m1';
'@
        $completed=Get-AgentTurnState $testDatabase
        if($completed.kind-ne'completed'-or$completed.finish-ne'stop'){throw 'Completed assistant message was misclassified.'}
        & sqlite3 $testDatabase @'
insert into part values('q1','m1','s1',2001,json('{"type":"tool","tool":"question","state":{"status":"completed"}}'));
'@
        $stats=Get-QuestionStats $testDatabase
        if($stats.total-ne 1-or$stats.completed-ne 1){throw 'Question accounting self-test failed.'}
        & sqlite3 $testDatabase @'
insert into part values('done','m1','s1',2002,json('{"type":"text","text":"IMPLEMENTATION_COMPLETE"}'));
insert into part values('finish','m1','s1',2003,json('{"type":"step-finish"}'));
'@
        if(-not(Test-ImplementationComplete $testDatabase)){throw 'Latest completion marker self-test failed.'}
        & sqlite3 $testDatabase @'
insert into message values('m2',3000,json('{"role":"assistant","time":{"created":3000}}'));
'@
        if(Test-ImplementationComplete $testDatabase){throw 'An older completion marker masked an active assistant turn.'}
        if(-not(Test-ProviderWindowLimit 'HTTP 429: usage limit reached; reset in 2h')){throw 'Provider-window limit detection failed.'}
        if(Test-ProviderWindowLimit 'ordinary compilation error'){throw 'Ordinary failures must not be classified as provider-window limits.'}
        $socketA=New-TmuxNamespace ('experiment-' + ('x' * 120)) ('run-' + ('y' * 120))
        $socketB=New-TmuxNamespace ('experiment-' + ('x' * 120)) ('run-' + ('y' * 120))
        if($socketA.Length-gt64-or$socketA-eq$socketB-or$socketA-notmatch'^arena-[a-z0-9-]+$'){
            throw 'Tmux socket namespace generation is not short, safe, and unique.'
        }
        $batchReply=New-QuestionReplyJson @('first','second')|ConvertFrom-Json
        if($batchReply.answers.Count-ne2-or$batchReply.answers[0].Count-ne1-or$batchReply.answers[0][0]-ne'first'-or$batchReply.answers[1][0]-ne'second'){
            throw 'Native batched question reply serialization failed.'
        }
        $expectedQuestions=@(
            [pscustomobject]@{header='First';question='Use U+202A–U+202E?'}
            [pscustomobject]@{header='Second';question='Keep CRLF?'}
        )
        $liveQuestions=@(
            [pscustomobject]@{header='Second';question='Keep CRLF?'}
            [pscustomobject]@{header='First';question='Use U+202A?U+202E?'}
        )
        $ordered=Resolve-QuestionAnswerOrder $expectedQuestions @('unicode','newline') $liveQuestions
        if($ordered.Count-ne2-or$ordered[0]-ne'newline'-or$ordered[1]-ne'unicode'){
            throw 'Native batched question order matching failed.'
        }
        & sqlite3 $testDatabase @'
insert into part values('escape','m1','s1',2004,json('{"type":"text","text":"literal \\x1b sequence"}'));
'@
        $exportPath=Join-Path $testRoot 'parts.jsonl'
        Export-OpenCodeParts $testDatabase $exportPath
        $exported=@(Get-Content -LiteralPath $exportPath|ForEach-Object{$_|ConvertFrom-Json})
        $escapePart=@($exported|Where-Object{[string](Get-Value $_ 'text' '')-eq'literal \x1b sequence'})
        if($escapePart.Count-ne1-or[string]$escapePart[0]._sessionID-ne's1'){
            throw 'OpenCode JSONL export escaping self-test failed.'
        }
        'OpenCode supervision self-test passed.'
    } finally {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    return
}
if ([string]::IsNullOrWhiteSpace($Experiment)) { throw 'Experiment is required.' }
if (-not (Get-Command tmux -ErrorAction SilentlyContinue)) { throw 'tmux is required.' }
$context = Get-OpenCodeContext $Experiment
Test-OpenCodeExperiment $context | Out-Null
$openCode = Get-OpenCodeExecutable $context
$codex = Get-CodexExecutable
$openCodeAuth = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.local\share\opencode\auth.json'
$codexAuth = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex\auth.json'
if (-not (Test-Path -LiteralPath $openCodeAuth -PathType Leaf)) { throw "Missing OpenCode credential: $openCodeAuth" }
if (-not (Test-Path -LiteralPath $codexAuth -PathType Leaf)) { throw "Missing Codex credential: $codexAuth" }
$selected = if ($RunId) { @($context.experiment.runs | Where-Object id -eq $RunId) } else { @($context.experiment.runs) }
if (-not $selected.Count) { throw "Unknown run: $RunId" }

foreach ($run in $selected) {
    $paths = Get-RunPaths $context ([string]$run.id)
    [IO.Directory]::CreateDirectory($paths.evidence) | Out-Null
    $null=Repair-PersistedCompletionState $context $run $paths
    if (Complete-PersistedRunState $context $run $paths) {
        Write-Output "$($run.id): completed; recovered persisted finalization"
        continue
    }
    if (Recover-PersistedInterruptedState $context $run $paths) {
        Write-Output "$($run.id): recovered resumable state from persisted session"
    }
    $existing = $null
    $resumeMode = $false
    if (Test-Path -LiteralPath $paths.state) {
        $existing = Get-Content -Raw -LiteralPath $paths.state | ConvertFrom-Json
        if ([string]$existing.status -in @('completed','timed_out','smoke_passed')) { Write-Output "$($run.id): $($existing.status)"; continue }
        if (-not $Resume) { throw "Run $($run.id) has nonterminal state '$($existing.status)'; pass -Resume or use a fresh campaign." }
        $priorTerminationReason=[string](Get-Value $existing 'terminationReason' '')
        $interruptedActiveTurn = $priorTerminationReason -eq '' -and (Get-AgentTurnState (Join-Path $paths.candidateHome 'data\opencode\opencode.db')).kind -eq 'active'
        if ($priorTerminationReason -notin @('idle_without_protocol_marker','provider_window_limit','tmux_session_ended','psmux_session_ended','operator_turn_limit','harness_interrupted') -and $priorTerminationReason -notlike 'incomplete_treatment_adoption:*' -and -not $interruptedActiveTurn) {
            throw "Run $($run.id) is not eligible for audited resume: $([string](Get-Value $existing 'terminationReason' 'unknown'))."
        }
        $resumeMode = $true
    }
    if ($resumeMode) {
        $null = & git -C $paths.worktree merge-base --is-ancestor ([string]$context.task.baseline.commit) HEAD 2>&1
        if ($LASTEXITCODE -ne 0) { throw 'Resumable candidate history is not descended from the pinned baseline.' }
    } else {
        Assert-SealedGit $paths.worktree ([string]$context.task.baseline.commit) -AllowDirty
    }

    $candidateData = Join-Path $paths.candidateHome 'data'
    $candidateAuth = Join-Path $candidateData 'opencode\auth.json'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $candidateAuth)) | Out-Null
    Copy-Item -LiteralPath $openCodeAuth -Destination $candidateAuth -Force
    foreach ($name in @('config','cache','user')) { [IO.Directory]::CreateDirectory((Join-Path $paths.candidateHome $name)) | Out-Null }
    if ($resumeMode) {
        [IO.Directory]::CreateDirectory($paths.operatorHome) | Out-Null
        Copy-Item -LiteralPath $codexAuth -Destination (Join-Path $paths.operatorHome 'auth.json') -Force
    }
    Initialize-CodexHome $paths.operatorHome $codexAuth

    $task = Get-Content -Raw -LiteralPath (Resolve-From $context.workspace ([string]$context.task.assets.task))
    $systemPrompt = Get-CandidateSystemPrompt $context $run
    $requiredSkills = if([string]$run.treatment-eq'bare'){@()}else{@(Get-RequiredTreatmentSkills $context (Get-OpenCodeTreatmentKey $context))}
    if ([string]$run.treatment -eq 'superpowers') {
        $installRecordPath = Join-Path $paths.candidateHome 'treatment-install.json'
        if (-not (Test-Path -LiteralPath $installRecordPath -PathType Leaf)) { throw 'Missing run-local Superpowers plugin installation record.' }
        $installRecord = Get-Content -Raw -LiteralPath $installRecordPath | ConvertFrom-Json
        $actualFingerprint = Get-DirectoryFingerprint $paths.candidateTreatment
        if ([string]$installRecord.sourceCommit -ne [string]$context.capability.source.commit -or [string]$installRecord.packageFingerprint -ne $actualFingerprint) {
            throw 'Run-local Superpowers plugin package does not match its pinned installation record.'
        }
    } elseif ($null -ne (Get-OpenCodeAdapter $context)) {
        $installRecordPath = Join-Path $paths.candidateHome 'treatment-install.json'
        if (-not (Test-Path -LiteralPath $installRecordPath -PathType Leaf)) { throw 'Missing run-local capability installation record.' }
        $installRecord = Get-Content -Raw -LiteralPath $installRecordPath | ConvertFrom-Json
        $opencodeRoot=Join-Path $paths.worktree '.opencode'
        $actualFingerprint=Get-DirectoryFingerprint $opencodeRoot @('.gitignore','package.json','package-lock.json','node_modules/')
        if([string]$installRecord.sourceCommit-ne[string]$context.capability.source.commit-or[string]$installRecord.opencodeFingerprint-ne$actualFingerprint){
            throw 'Run-local capability installation does not match its pinned installation record.'
        }
    } elseif (Test-Path -LiteralPath $paths.candidateTreatment) {
        throw 'Bare run contains a Superpowers plugin package.'
    }
    $config = New-OpenCodeConfig $context $run $paths $systemPrompt
    $preflightStarted=[DateTime]::UtcNow
    Initialize-OpenCodeMatrixSpecBaseline $context $run $paths $config
    $initialPrompt = Join-Path $paths.evidence 'initial-prompt.md'
    if (-not $resumeMode) {
        Write-Utf8 $initialPrompt (Get-OpenCodeInitialPrompt $context $run $task)
        Write-Utf8 (Join-Path $paths.evidence 'candidate-system-prompt.md') $systemPrompt
    }
    $database = Join-Path $candidateData 'opencode\opencode.db'
    $priorLaunchArtifacts = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'launch-opencode*.ps1' -File -ErrorAction SilentlyContinue).Count
    $invocationNumber = $priorLaunchArtifacts + 1
    $evidenceSuffix = if ($resumeMode) { '-resume-{0:d2}' -f $invocationNumber } else { '' }
    $launch = Join-Path $paths.evidence ("launch-opencode$evidenceSuffix.ps1")
    $profile = [Environment]::GetFolderPath('UserProfile')
    $variant = [string](Get-Value $context.experiment.agent @('variant') '')
    $portProbe=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
    $portProbe.Start();$openCodePort=([Net.IPEndPoint]$portProbe.LocalEndpoint).Port;$portProbe.Stop()
    $resumeSessionId = ''
    $candidatePrompt = Get-OpenCodeInitialPrompt $context $run $task
    if ($resumeMode) {
        $resumeRecord=Get-Value $existing 'resume' $null
        $resumeSessionId=[string](Get-Value $resumeRecord 'sessionId' '')
        if(-not $resumeSessionId){
            $sessionIds = @((Get-Value (Get-Value $existing 'usage') 'sessionIds' @()) | ForEach-Object { [string]$_ } | Where-Object { $_ })
            if ($sessionIds.Count -lt 1) { throw "Run $($run.id) has no resumable OpenCode session." }
            $resumeSessionId = $sessionIds[0]
        }
        $candidatePrompt = Get-OpenCodeContinuationPrompt $context $run
    }
    $argumentLine = if ($resumeMode) {
        "`$arguments = @($(Quote-PowerShellLiteral $paths.worktree),'--auto','--port',$openCodePort,'--model',$(Quote-PowerShellLiteral ([string]$context.experiment.agent.model)),'--agent','arena','--session',$(Quote-PowerShellLiteral $resumeSessionId))"
    } else {
        "`$arguments = @($(Quote-PowerShellLiteral $paths.worktree),'--auto','--port',$openCodePort,'--model',$(Quote-PowerShellLiteral ([string]$context.experiment.agent.model)),'--agent','arena','--prompt',`$task)"
    }
    $runtimeLaunchLines = @()
    $experimentBin=Join-Path $paths.worktree '.experiment-bin'
    if(Test-Path -LiteralPath $experimentBin -PathType Container){
        $runtimeLaunchLines += "`$env:PATH = $(Quote-PowerShellLiteral ($experimentBin + [IO.Path]::PathSeparator)) + `$env:PATH"
    }
    $adapter=Get-OpenCodeAdapter $context
    if($null-ne$adapter-and[string](Get-Value (Get-Value $adapter 'adoption' $null) 'type' '')-eq'matrixspec'){
        $runtimeLaunchLines += "`$env:MATSPEC_LANG = 'en'"
        $runtimeLaunchLines += "`$env:MATSPEC_NPM_REGISTRY = 'http://127.0.0.1:9'"
    }
    $taskRuntime = Get-Value $context.task 'runtime' $null
    if ($null -ne (Get-Value $taskRuntime 'python' $null)) {
        $venvRoot = Join-Path $paths.worktree '.venv'
        $venvScripts = Get-ArenaVenvBinDirectory $venvRoot
        if (-not (Test-Path -LiteralPath (Get-ArenaVenvPython $venvRoot) -PathType Leaf)) { throw "Candidate Python runtime is missing: $venvScripts" }
        $runtimeLaunchLines += "`$env:VIRTUAL_ENV = $(Quote-PowerShellLiteral $venvRoot)"
        $runtimeLaunchLines += "`$env:PATH = $(Quote-PowerShellLiteral ($venvScripts + [IO.Path]::PathSeparator)) + `$env:PATH"
        $sourceRoot = Join-Path $paths.worktree 'src'
        if (Test-Path -LiteralPath $sourceRoot -PathType Container) {
            $runtimeLaunchLines += "`$env:PYTHONPATH = $(Quote-PowerShellLiteral $sourceRoot)"
        }
    }
    $launchLines = @(
        "`$ErrorActionPreference = 'Stop'"
        "`$env:XDG_DATA_HOME = $(Quote-PowerShellLiteral $candidateData)"
        "`$env:XDG_CONFIG_HOME = $(Quote-PowerShellLiteral (Join-Path $paths.candidateHome 'config'))"
        "`$env:XDG_CACHE_HOME = $(Quote-PowerShellLiteral (Join-Path $paths.candidateHome 'cache'))"
        "`$env:HOME = $(Quote-PowerShellLiteral (Join-Path $paths.candidateHome 'user'))"
        "`$env:USERPROFILE = `$env:HOME"
        "`$env:OPENCODE_CONFIG_DIR = $(Quote-PowerShellLiteral (Join-Path $paths.candidateHome 'config\opencode'))"
        "`$env:OPENCODE_CONFIG_CONTENT = $(Quote-PowerShellLiteral $config)"
        "`$env:OPENCODE_DISABLE_AUTOUPDATE = '1'"
        "`$env:OPENCODE_AUTO_SHARE = 'false'"
        "`$env:OPENCODE_ENABLE_EXA = '0'"
        "`$env:SUPERPOWERS_DISABLE_TELEMETRY = '1'"
        "`$env:GOPROXY = 'off'"
        "`$env:CARGO_NET_OFFLINE = 'true'"
        "`$env:PIP_NO_INDEX = '1'"
        "`$env:UV_OFFLINE = '1'"
        "`$env:npm_config_offline = 'true'"
        "`$env:CARGO_HOME = $(Quote-PowerShellLiteral $(if($env:CARGO_HOME){$env:CARGO_HOME}else{Join-Path $profile '.cargo'}))"
        "`$env:RUSTUP_HOME = $(Quote-PowerShellLiteral $(if($env:RUSTUP_HOME){$env:RUSTUP_HOME}else{Join-Path $profile '.rustup'}))"
        "`$env:GOPATH = $(Quote-PowerShellLiteral $(if($env:GOPATH){$env:GOPATH}else{Join-Path $profile 'go'}))"
        "`$task = $(Quote-PowerShellLiteral $candidatePrompt)"
        $argumentLine
    ) + $runtimeLaunchLines + @(
        "& $(Quote-PowerShellLiteral $openCode) @arguments"
    )
    Write-Utf8 $launch (($launchLines -join "`r`n") + "`r`n")

    $namespace = New-TmuxNamespace ([string]$context.experiment.id) ([string]$run.id)
    $session = 'candidate'
    $invocationStarted = [DateTime]::UtcNow
    $started = if ($resumeMode) { [datetime]$existing.startedAtUtc } else { $preflightStarted }
    $priorActiveSeconds = 0.0
    if (Test-Path -LiteralPath (Join-Path $paths.evidence 'processes.jsonl')) {
        foreach ($line in Get-Content -LiteralPath (Join-Path $paths.evidence 'processes.jsonl')) {
            $record=$line | ConvertFrom-Json
            if ([string](Get-Value $record 'actor' '') -eq 'candidate') {
                $priorActiveSeconds += [double](Get-Value $record 'durationSeconds' 0)
            }
        }
    }
    $remainingSeconds = [math]::Max(0.0, ([int]$context.experiment.budget.maxAgentMinutesPerTurn * 60.0) - $priorActiveSeconds)
    $deadline = $invocationStarted.AddSeconds($remainingSeconds)
    $exitMarker = '__ARENA_OPENCODE_EXIT_' + [guid]::NewGuid().ToString('n') + '__'
    $readyMarker = '__ARENA_TMUX_READY_' + [guid]::NewGuid().ToString('n') + '__'
    $seenParts = [Collections.Generic.HashSet[string]]::new()
    $orphanedQuestionParts = [Collections.Generic.HashSet[string]]::new()
    $existingOperatorLogs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $existingOperatorSummary = Get-LogSummary $existingOperatorLogs
    $operatorAnswers = [int]$existingOperatorSummary.turns
    $priorQuestionStats = Get-QuestionStats $database
    $completedInteractions = [int]$priorQuestionStats.completed
    $supervisorContinuations = @{}
    $rejectedCompletions = @{}
    $continuationCount = 0
    $terminationReason = ''
    $smokeTarget = if ([string](Get-Value $context.experiment @('design') '') -eq 'interaction-smoke') { [int]$context.experiment.smoke.stopAfterOperatorAnswers } else { 0 }
    $smokePassed = $false
    $pausedForProviderLimit = $false
    $interruptedRun = $false
    $timedOut = $false
    $exitCode = -1
    try {
        Stop-TmuxNamespace $namespace
        Invoke-Tmux $namespace new-session -d -s $session -n opencode -- pwsh -NoLogo -NoProfile | Out-Null
        Invoke-Tmux $namespace set-option -g history-limit 100000 | Out-Null
        Invoke-Tmux $namespace resize-window -t $session -x 180 -y 60 | Out-Null
        $readyCommand = "[Console]::OutputEncoding=[Text.UTF8Encoding]::new(); `$OutputEncoding=[Text.UTF8Encoding]::new(); Set-Location -LiteralPath $(Quote-PowerShellLiteral $paths.worktree); Write-Output $(Quote-PowerShellLiteral ($readyMarker + ':0'))"
        Send-TmuxText $namespace $session $readyCommand (Join-Path $paths.evidence ("buffer-ready$evidenceSuffix.txt"))
        try {
            $null = Wait-TmuxMarker $namespace $session $readyMarker ([DateTime]::UtcNow.AddSeconds(10))
        } catch {
            if (-not (Test-TmuxSession $namespace $session)) { throw }
            Invoke-Tmux $namespace send-keys -t $session Enter | Out-Null
            $null = Wait-TmuxMarker $namespace $session $readyMarker ([DateTime]::UtcNow.AddSeconds(10))
        }
        $launchCommand = "& $(Quote-PowerShellLiteral $launch); `$arenaExit=`$LASTEXITCODE; Write-Output `"${exitMarker}:`$arenaExit`""
        Send-TmuxText $namespace $session $launchCommand (Join-Path $paths.evidence ("buffer-launch$evidenceSuffix.txt"))
        if ($resumeMode) {
            $null = Wait-TmuxPattern $namespace $session 'Arena auto|ctrl\+p\s+commands' ([DateTime]::UtcNow.AddSeconds(60))
            $pendingAtResume=@(Get-PendingQuestions $database)
            if($pendingAtResume.Count-eq 0){
                Send-TmuxText $namespace $session $candidatePrompt (Join-Path $paths.evidence ("buffer-resume-prompt$evidenceSuffix.txt"))
                Add-JsonLine (Join-Path $paths.evidence 'supervisor-decisions.jsonl') ([ordered]@{
                    timestampUtc=[DateTime]::UtcNow.ToString('o');sourceMessageId='interrupted-active-turn'
                    sourceFinish='';action='resume';prompt=$candidatePrompt;sessionId=$resumeSessionId
                })
            } else {
                $decisionsFile=Join-Path $paths.evidence 'operator-decisions.jsonl'
                $recordedDecisions=if(Test-Path -LiteralPath $decisionsFile){@(Get-Content -LiteralPath $decisionsFile|ForEach-Object{$_|ConvertFrom-Json})}else{@()}
                $supervisorFile=Join-Path $paths.evidence 'supervisor-decisions.jsonl'
                $priorRecoveries=if(Test-Path -LiteralPath $supervisorFile){@(Get-Content -LiteralPath $supervisorFile|ForEach-Object{$_|ConvertFrom-Json}|Where-Object{$_.action-eq'recover-orphaned-question'})}else{@()}
                foreach($pendingRequest in $pendingAtResume){
                    $pendingPartId=[string]$pendingRequest.id
                    $null=$orphanedQuestionParts.Add($pendingPartId)
                    $null=$seenParts.Add($pendingPartId)
                    if(@($priorRecoveries|Where-Object{[string]$_.sourceMessageId-eq$pendingPartId}).Count-gt 0){continue}
                    $recorded=$null
                    $answerSequence=0
                    for($decisionIndex=0;$decisionIndex-lt$recordedDecisions.Count;$decisionIndex++){
                        if([string]$recordedDecisions[$decisionIndex].partId-eq$pendingPartId){
                            $recorded=$recordedDecisions[$decisionIndex]
                            $answerSequence=$decisionIndex+1
                        }
                    }
                    $pendingData=[string]$pendingRequest.data|ConvertFrom-Json
                    $pendingState=Get-Value $pendingData 'state'
                    $pendingInput=Get-Value $pendingState 'input'
                    $pendingQuestionsProperty=if($null-ne$pendingInput){$pendingInput.PSObject.Properties['questions']}else{$null}
                    if($null-eq$pendingQuestionsProperty){throw "Pending part $pendingPartId has no questions property."}
                    $pendingQuestions=@($pendingQuestionsProperty.Value)
                    if($pendingQuestions.Count-eq0){throw "Pending part $pendingPartId has an empty questions array."}
                    $recoveredAnswers=[Collections.Generic.List[string]]::new()
                    for($pendingIndex=0;$pendingIndex-lt$pendingQuestions.Count;$pendingIndex++){
                        $pendingQuestion=$pendingQuestions[$pendingIndex]
                        $recorded=$recordedDecisions|Where-Object{
                            [string]$_.partId-eq$pendingPartId-and(
                                [int](Get-Value $_ 'questionItemIndex' $(if($pendingQuestions.Count-eq1){1}else{0}))-eq($pendingIndex+1)
                            )
                        }|Select-Object -Last 1
                        if($null-eq$recorded){
                            $answer=Invoke-GroundTruthOperator $context $paths $database $pendingRequest $pendingQuestion $deadline $codex
                            $operatorAnswers++
                            $answerSequence=$operatorAnswers
                            $recorded=[pscustomobject]@{partId=$pendingPartId;answer=$answer;questionItemIndex=$pendingIndex+1}
                            Add-JsonLine $decisionsFile ([ordered]@{
                                timestampUtc=[DateTime]::UtcNow.ToString('o');partId=$pendingPartId;sessionId=[string]$pendingRequest.session_id
                                questionItemIndex=$pendingIndex+1;question=[string]$pendingQuestion.question;answer=$answer
                            })
                        }
                        $recoveredAnswers.Add([string]$recorded.answer)
                    }
                    $recoveryLines=for($pendingIndex=0;$pendingIndex-lt$pendingQuestions.Count;$pendingIndex++){
                        "Question $($pendingIndex+1): $([string]$pendingQuestions[$pendingIndex].question)`nOPERATOR_ANSWER: $($recoveredAnswers[$pendingIndex])"
                    }
                    $recoveryPrompt="Answers to the interrupted native question batch:`n`n$($recoveryLines-join"`n`n")`n`nContinue the same workflow."
                    Send-TmuxText $namespace $session $recoveryPrompt (Join-Path $paths.evidence ("buffer-resume-answer-{0:d2}.txt" -f $answerSequence))
                    Add-JsonLine $supervisorFile ([ordered]@{
                        timestampUtc=[DateTime]::UtcNow.ToString('o');sourceMessageId=$pendingPartId
                        sourceFinish='';action='recover-orphaned-question';prompt=$recoveryPrompt;sessionId=$resumeSessionId
                    })
                }
            }
        }

        while ([DateTime]::UtcNow -lt $deadline) {
            foreach ($request in @(Get-PendingQuestions $database)) {
                $partId = [string]$request.id
                if($orphanedQuestionParts.Contains($partId)){continue}
                $data = [string]$request.data | ConvertFrom-Json
                $state = Get-Value $data 'state'
                $input = Get-Value $state 'input'
                $questionsProperty = if ($null -ne $input) { $input.PSObject.Properties['questions'] } else { $null }
                if ($null -eq $questionsProperty) { continue }
                $questions = @($questionsProperty.Value)
                if ($questions.Count -eq 0) { continue }
                if (-not $seenParts.Add($partId)) { continue }
                Add-JsonLine (Join-Path $paths.evidence 'operator-questions.jsonl') ([ordered]@{partId=$partId;sessionId=[string]$request.session_id;data=$data})
                $questionIndex = 0
                $batchAnswers=[Collections.Generic.List[string]]::new()
                foreach ($question in $questions) {
                    if ($operatorAnswers -ge [int]$context.experiment.budget.maxOperatorTurns) {
                        $terminationReason = 'operator_turn_limit'
                        $interruptedRun = $true
                        break
                    }
                    $questionIndex++
                    $recordedDecision=$null
                    $decisionsFile=Join-Path $paths.evidence 'operator-decisions.jsonl'
                    if(Test-Path -LiteralPath $decisionsFile){
                        $recordedDecision=Get-Content -LiteralPath $decisionsFile|ForEach-Object{$_|ConvertFrom-Json}|Where-Object{
                            [string]$_.partId-eq$partId-and(
                                [int](Get-Value $_ 'questionItemIndex' $(if($questions.Count-eq1){1}else{0}))-eq$questionIndex
                            )
                        }|Select-Object -Last 1
                    }
                    if($null-ne$recordedDecision){
                        $answer=[string]$recordedDecision.answer
                        $answerSequence=[math]::Max(1,$operatorAnswers)
                    } else {
                        $answer = Invoke-GroundTruthOperator $context $paths $database $request $question $deadline $codex
                        $operatorAnswers++
                        $answerSequence=$operatorAnswers
                        Add-JsonLine $decisionsFile ([ordered]@{
                            timestampUtc=[DateTime]::UtcNow.ToString('o');partId=$partId;sessionId=[string]$request.session_id
                            questionItemIndex=$questionIndex;question=[string]$question.question;answer=$answer
                        })
                    }
                    $batchAnswers.Add($answer)
                }
                if($interruptedRun){break}
                Send-QuestionAnswers $namespace $session ([string]$request.session_id) $partId ([string](Get-Value $data 'callID' '')) $questions $batchAnswers.ToArray() $paths.evidence ([math]::Max(1,$operatorAnswers)) $openCodePort $paths.worktree
                Start-Sleep -Milliseconds 250
                $interactionDeadline = [DateTime]::UtcNow.AddSeconds(30)
                while ([DateTime]::UtcNow -lt $interactionDeadline -and -not (Test-QuestionCompleted $database $partId)) { Start-Sleep -Milliseconds 200 }
                if (-not (Test-QuestionCompleted $database $partId)) { throw "OpenCode did not record completion for question part $partId." }
                $completedInteractions++
                Write-Utf8 (Join-Path $paths.evidence ('pane-after-answer-{0:d2}.txt' -f $operatorAnswers)) (Get-TmuxPane $namespace $session)
                $continuationDeadline = [DateTime]::UtcNow.AddSeconds(120)
                while ([DateTime]::UtcNow -lt $continuationDeadline -and -not (Test-QuestionContinuation $database $partId)) {
                    Start-Sleep -Milliseconds 250
                }
                if (-not (Test-QuestionContinuation $database $partId)) {
                    throw "OpenCode accepted question part $partId but did not continue in the same session."
                }
                Write-Utf8 (Join-Path $paths.evidence ('pane-after-continuation-{0:d2}.txt' -f $operatorAnswers)) (Get-TmuxPane $namespace $session)
                if ($smokeTarget -gt 0 -and $completedInteractions -ge $smokeTarget) {
                    $smokePassed=$true
                    break
                }
            }
            if ($interruptedRun) { break }
            if ($smokePassed) { break }
            $turnState = Get-AgentTurnState $database
            $pane = Get-TmuxPane $namespace $session
            if ((Test-ProviderWindowLimit ([string](Get-Value $turnState 'errorText' ''))) -or
                (Test-ProviderWindowLimit $pane)) {
                $terminationReason = 'provider_window_limit'
                $pausedForProviderLimit = $true
                break
            }
            if (Test-ImplementationComplete $database) {
                $observedSkillsNow=@(Get-ObservedSkills $database)
                $liveAdoption=Get-OpenCodeTreatmentAdoption $context $run $paths ([pscustomobject]@{skills=$observedSkillsNow})
                $missingStages=@($liveAdoption.missingStages)
                if($missingStages.Count-eq 0){$exitCode=0;break}
                if($turnState.kind-eq'completed'-and-not $rejectedCompletions.ContainsKey($turnState.messageId)){
                    $nextStagePrompt=Get-OpenCodeContinuationPrompt $context $run
                    $rejectionPrompt="The declared workflow is not complete. Required stages still missing: $($missingStages -join ', ').`n`n$nextStagePrompt`n`nComplete those stages with fresh evidence, and only then emit IMPLEMENTATION_COMPLETE."
                    $continuationCount++
                    Add-JsonLine (Join-Path $paths.evidence 'supervisor-decisions.jsonl') ([ordered]@{
                        timestampUtc=[DateTime]::UtcNow.ToString('o');sourceMessageId=$turnState.messageId
                        sourceFinish=$turnState.finish;action='reject-premature-completion';missingStages=$missingStages;prompt=$rejectionPrompt
                    })
                    Send-TmuxText $namespace $session $rejectionPrompt (Join-Path $paths.evidence ('supervisor-continue-{0:d2}.txt' -f $continuationCount))
                    $rejectedCompletions[$turnState.messageId]=[DateTime]::UtcNow
                }
                continue
            }
            if ($turnState.kind -eq 'completed' -and ([DateTime]::UtcNow - $turnState.completedAtUtc).TotalSeconds -ge 5) {
                if (-not $supervisorContinuations.ContainsKey($turnState.messageId)) {
                    $continuationPrompt = Get-OpenCodeContinuationPrompt $context $run
                    $continuationCount++
                    Add-JsonLine (Join-Path $paths.evidence 'supervisor-decisions.jsonl') ([ordered]@{
                        timestampUtc=[DateTime]::UtcNow.ToString('o');sourceMessageId=$turnState.messageId
                        sourceFinish=$turnState.finish;action='continue';prompt=$continuationPrompt
                    })
                    Send-TmuxText $namespace $session $continuationPrompt (Join-Path $paths.evidence ('supervisor-continue-{0:d2}.txt' -f $continuationCount))
                    $supervisorContinuations[$turnState.messageId] = [DateTime]::UtcNow
                }
                elseif (([DateTime]::UtcNow - [datetime]$supervisorContinuations[$turnState.messageId]).TotalSeconds -ge 120) {
                    throw "OpenCode did not start a new assistant turn after supervisor continuation for $($turnState.messageId)."
                }
            }
            if ($pane -match ([regex]::Escape($exitMarker) + ':(-?\d+)')) { $exitCode=[int]$Matches[1];break }
            if (-not (Test-TmuxSession $namespace $session)) {
                $terminationReason = 'tmux_session_ended'
                $interruptedRun = $true
                break
            }
            Start-Sleep -Milliseconds 250
        }
        if (-not $smokePassed -and $exitCode -eq -1) { $timedOut=$true }
    }
    finally {
        if (Test-TmuxSession $namespace $session) { Write-Utf8 (Join-Path $paths.evidence ("pane-final$evidenceSuffix.txt")) (Get-TmuxPane $namespace $session) }
        Stop-TmuxNamespace $namespace
        $ended = [DateTime]::UtcNow
        Add-ProcessRecord (Join-Path $paths.evidence 'processes.jsonl') 'candidate' 'implement' ([pscustomobject]@{
            exitCode=$exitCode;startedAtUtc=$invocationStarted.ToString('o');endedAtUtc=$ended.ToString('o')
            durationSeconds=[math]::Round(($ended-$invocationStarted).TotalSeconds,3);timedOut=$timedOut;resumed=$resumeMode
        })
    }

    $candidateLog = Join-Path $paths.evidence 'candidate.jsonl'
    Export-OpenCodeParts $database $candidateLog
    $summary = Get-OpenCodeEvents @($candidateLog)
    $operatorLogs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $operatorSummary = Get-LogSummary $operatorLogs
    $questionStats = Get-QuestionStats $database
    $operatorDecisionRecords=if(Test-Path -LiteralPath (Join-Path $paths.evidence 'operator-decisions.jsonl')){@(Get-Content -LiteralPath (Join-Path $paths.evidence 'operator-decisions.jsonl')|ForEach-Object{$_|ConvertFrom-Json})}else{@()}
    # A native question tool call may contain multiple question items. Each
    # item is one audited Codex operator turn even though the items share a
    # partId and are replied to as one OpenCode API batch.
    $operatorDecisionCount=@($operatorDecisionRecords).Count
    $supervisorActionRecords=if(Test-Path -LiteralPath (Join-Path $paths.evidence 'supervisor-decisions.jsonl')){@(Get-Content -LiteralPath (Join-Path $paths.evidence 'supervisor-decisions.jsonl')|ForEach-Object{$_|ConvertFrom-Json})}else{@()}
    $final = [string]$summary.finalMessage
    $adoption=Get-OpenCodeTreatmentAdoption $context $run $paths $summary
    $treatmentComplete=[bool]$adoption.complete
    if (-not $smokePassed -and -not $treatmentComplete -and -not $terminationReason) {
        $terminationReason = 'incomplete_treatment_adoption:' + (@($adoption.missingStages) -join ',')
    }
    $implementationComplete=Test-ImplementationComplete $database
    $status = if($smokePassed){'smoke_passed'}elseif($pausedForProviderLimit){'paused_provider_limit'}elseif($interruptedRun){'interrupted'}elseif($timedOut){'timed_out'}elseif($exitCode-ne 0){'failed'}elseif($implementationComplete-and$treatmentComplete){'completed'}else{'invalid'}
    Write-Json $paths.state ([ordered]@{
        schemaVersion=2;runId=[string]$run.id;treatment=[string]$run.treatment;status=$status
        startedAtUtc=$started.ToString('o');updatedAtUtc=[DateTime]::UtcNow.ToString('o')
        agent=[ordered]@{runtime='opencode';version=[string]$context.experiment.agent.version;model=[string]$context.experiment.agent.model;variant=$variant;transport='tmux';namespace=$namespace}
        usage=[ordered]@{inputTokens=$summary.inputTokens;cachedInputTokens=$summary.cachedInputTokens;outputTokens=$summary.outputTokens;reasoningTokens=$summary.reasoningTokens;totalTokens=$summary.totalTokens;toolCalls=$summary.toolCalls;tools=$summary.tools;skills=$summary.skills;sessionIds=$summary.sessionIds}
        operator=[ordered]@{runtime='codex';model=[string]$context.experiment.operator.model;reasoningEffort=[string]$context.experiment.operator.reasoningEffort;turns=$operatorDecisionCount;attemptedTurns=$operatorSummary.turns;usage=$operatorSummary.usage;toolCalls=$operatorSummary.toolCalls}
        activeWallClockSeconds=[math]::Round(($priorActiveSeconds+($ended-$invocationStarted).TotalSeconds),3)
        interaction=[ordered]@{questionParts=[int]$questionStats.total;answers=$operatorDecisionCount;completedQuestionParts=([int]$questionStats.completed+$orphanedQuestionParts.Count);orphanedRecoveredQuestions=$orphanedQuestionParts.Count;supervisorActions=@($supervisorActionRecords).Count;supervisorContinuations=@($supervisorActionRecords|Where-Object{$_.action-in@('continue','reject-premature-completion')}).Count}
        resume=[ordered]@{resumed=$resumeMode;sessionId=$(if($resumeMode){$resumeSessionId}else{$summary.sessionId});priorStatus=$(if($resumeMode){[string]$existing.status}else{$null});priorTerminationReason=$(if($resumeMode){[string]$existing.terminationReason}else{$null});interruptedUsageMayBeUnreported=($resumeMode -and [string]$existing.terminationReason -ne 'provider_window_limit')}
        treatmentAdoption=$adoption
        terminationReason=$terminationReason
        finalMessage=$final
    })
    Write-Output "$($run.id): $status; questionParts=$([int]$questionStats.total); answers=$operatorDecisionCount; completed=$([int]$questionStats.completed+$orphanedQuestionParts.Count)"
}
