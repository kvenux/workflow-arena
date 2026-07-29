[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$ReportOnly,
    [switch]$SelfTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-Value($Object, [string[]]$Names, $Default = $null) {
    if ($null -eq $Object) { return $Default }
    foreach ($name in $Names) {
        $property = $Object.PSObject.Properties[$name]
        if ($null -ne $property -and $null -ne $property.Value -and [string]$property.Value -ne '') { return $property.Value }
    }
    return $Default
}

function Get-StatePaths($Experiment) {
    if ($Experiment.PSObject.Properties['candidateStates']) {
        return @($Experiment.candidateStates | ForEach-Object { [string](Get-Value $_ @('path', 'relativePath', 'statePath')) })
    }
    $paths = @()
    foreach ($pair in @($Experiment.snapshotPairs)) {
        $preRun = Get-Value $pair @('preRunId', 'preRun')
        $postRun = Get-Value $pair @('postRunId', 'postRun')
        $id = [string](Get-Value $pair @('pairId', 'baseTrajectory', 'id', 'trajectory', 'trajectoryId'))
        $paths += [string](Get-Value $pair @('prePath', 'preStatePath') $(if ($preRun) { "runs/$preRun" } else { "runs/$id/pre-review" }))
        $paths += [string](Get-Value $pair @('postPath', 'postStatePath') $(if ($postRun) { "runs/$postRun" } else { "runs/$id/post-review" }))
    }
    return $paths
}

function Resolve-EvidencePath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) { return [IO.Path]::GetFullPath($Path) }
    return [IO.Path]::GetFullPath((Join-Path $Root $Path))
}

function Get-EvidenceFiles([string]$Path) {
    $full = Resolve-EvidencePath $Path
    if (Test-Path -LiteralPath $full -PathType Container) { return @(Get-ChildItem -LiteralPath $full -Recurse -File -Filter '*.jsonl' | ForEach-Object FullName) }
    return @($full)
}

function Get-RawParentSession([string]$MergedLog) {
    $directory=Split-Path -Parent $MergedLog
    $metadataPath=Join-Path $directory 'metadata.json';$rawRoot=Join-Path $directory 'raw-sessions\candidate'
    if(-not(Test-Path $metadataPath)-or-not(Test-Path $rawRoot)){return $MergedLog}
    $metadata=Get-Content -Raw -LiteralPath $metadataPath|ConvertFrom-Json
    $threadId=[string](Get-Value (Get-Value $metadata @('candidate')) @('threadId'))
    if(-not$threadId){return $MergedLog}
    $matches=@(Get-ChildItem $rawRoot -Recurse -File -Filter "*$threadId*.jsonl")
    if($matches.Count-ne 1){throw "Expected one raw parent session for $MergedLog; found $($matches.Count)."}
    return $matches[0].FullName
}

function Add-SessionEvidence([hashtable]$Index, [string]$Path, [string]$Stage, [string]$Role, [string]$SourceState) {
    if (-not $Path) { return }
    $full = Resolve-EvidencePath $Path
    if (-not $Index.ContainsKey($full)) { $Index[$full] = [ordered]@{ path = $full; stages = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); roles = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); states = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) } }
    # Post snapshots are cumulative. A session file already present pre-review keeps its original phase;
    # only newly introduced parent files are review-phase evidence.
    if (-not ($Role -eq 'parent' -and $Stage -eq 'review' -and $Index[$full].stages.Contains('implementation'))) { $null = $Index[$full].stages.Add($Stage) }
    $null = $Index[$full].roles.Add($Role); $null = $Index[$full].states.Add($SourceState)
}

function Get-SessionIndex($Experiment) {
    $index = @{}
    foreach ($relative in @(Get-StatePaths $Experiment)) {
        $statePath = Join-Path (Join-Path $Root $relative) 'state.json'
        if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { continue }
        $state = Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json
        $stateStage = ([string](Get-Value $state @('stage') 'implementation')).Replace('_', '-')
        $accounting = Get-Value $state @('accounting')
        if ($null -eq $accounting) { continue }
        $candidateStage = if ($stateStage -eq 'post-review') { 'review' } else { 'implementation' }
        foreach ($entry in @($accounting.candidateSessions)) { if($entry){foreach ($file in @(Get-EvidenceFiles ([string]$entry))) { Add-SessionEvidence $index (Get-RawParentSession $file) $candidateStage 'parent' $relative } } }
        foreach ($entry in @($accounting.specSessions)) { if($entry){foreach ($file in @(Get-EvidenceFiles ([string]$entry))) { Add-SessionEvidence $index (Get-RawParentSession $file) 'spec' 'parent' $relative } } }
        foreach ($entry in @($accounting.reviewerSessions)) { if($entry){foreach ($file in @(Get-EvidenceFiles ([string]$entry))) { Add-SessionEvidence $index $file 'review' 'reviewer' $relative } } }
        foreach ($entry in @($accounting.operatorSessions)) { if($entry){foreach ($file in @(Get-EvidenceFiles ([string]$entry))) { Add-SessionEvidence $index $file $stateStage 'operator' $relative } } }
    }
    return $index
}

function Get-CommandText($Event) {
    $texts = [Collections.Generic.List[string]]::new()
    if ($Event.PSObject.Properties['item'] -and $Event.item) {
        foreach ($name in @('command', 'arguments', 'input')) { $value = Get-Value $Event.item @($name); if ($value) { $texts.Add([string]$value) } }
    }
    $payload = Get-Value $Event @('payload')
    if ($payload) {
        foreach ($name in @('command', 'arguments', 'input')) { $value = Get-Value $payload @($name); if ($value) { $texts.Add([string]$value) } }
        if ($payload.PSObject.Properties['item'] -and $payload.item) {
            foreach ($name in @('command', 'arguments', 'input')) { $value = Get-Value $payload.item @($name); if ($value) { $texts.Add([string]$value) } }
        }
    }
    return @($texts | Select-Object -Unique)
}

function Get-SessionAudit($Evidence) {
    $result = [ordered]@{
        path = $Evidence.path.Replace('\', '/')
        stages = @($Evidence.stages | Sort-Object)
        roles = @($Evidence.roles | Sort-Object)
        sourceStates = @($Evidence.states | Sort-Object)
        exists = Test-Path -LiteralPath $Evidence.path -PathType Leaf
        guardian = $false
        guardianPresent = $false
        model = $null
        reasoningEffort = $null
        modelMix = @()
        modelStatus = 'unknown'
        skillReads = @()
        violations = @()
    }
    if (-not $result.exists) { $result.violations += 'missing_session_evidence'; return [pscustomobject]$result }
    $skillReads = [Collections.Generic.List[object]]::new()
    $models = [Collections.Generic.List[object]]::new()
    $guardianOrigin = $false
    foreach ($line in Get-Content -LiteralPath $Evidence.path) {
        try { $event = $line | ConvertFrom-Json } catch { continue }
        $payload = Get-Value $event @('payload')
        $eventType = [string](Get-Value $event @('type'))
        if ($eventType -eq 'turn_context' -and $payload) {
            $model = Get-Value $payload @('model'); if ($model) { $result.model = [string]$model }
            $effort = Get-Value $payload @('effort', 'reasoning_effort'); if ($effort) { $result.reasoningEffort = [string]$effort }
            if ($model) { $models.Add([pscustomobject]@{ model = [string]$model; effort = [string]$effort }) }
        }
        if ($eventType -eq 'thread_settings_applied' -and $payload) {
            $settings = Get-Value $payload @('thread_settings', 'threadSettings')
            if ($settings) {
                $model = Get-Value $settings @('model'); if ($model) { $result.model = [string]$model }
                $effort = Get-Value $settings @('reasoning_effort', 'reasoningEffort', 'effort'); if ($effort) { $result.reasoningEffort = [string]$effort }
                if ($model) { $models.Add([pscustomobject]@{ model = [string]$model; effort = [string]$effort }) }
            }
        }
        if ($eventType -eq 'session_meta' -and $payload) {
            $origin = [string](Get-Value $payload @('originator', 'source', 'client'))
            if ($origin -match 'codex-auto-review') { $guardianOrigin = $true }
        }
        foreach ($command in @(Get-CommandText $event)) {
            if ($command -notmatch '(?i)SKILL\.md') { continue }
            $matchesFound = [regex]::Matches($command, '(?i)(?<path>(?:[A-Za-z]:)?[^"''\s]*?(?<skill>[A-Za-z0-9_-]+)[\\/]SKILL\.md)')
            foreach ($match in $matchesFound) {
                $path = $match.Groups['path'].Value
                if ($path -notmatch '(?i)(superpowers|treatment-inputs|\.experiment-skills|\.superpowers|[\\/]skills[\\/])') { continue }
                $skill = $match.Groups['skill'].Value.ToLowerInvariant()
                $approvedSource = $path -match "(?i)(?:treatment-inputs|\.experiment-skills)[\\/]$([regex]::Escape($skill))[\\/]SKILL\.md$"
                $allowedStage = if ($skill -eq 'brainstorming') { 'spec' } elseif ($skill -eq 'requesting-code-review') { 'review' } else { $null }
                $stageAllowed = $allowedStage -and @($result.stages) -contains $allowedStage
                $allowed = $approvedSource -and $stageAllowed
                $skillReads.Add([pscustomobject]@{ skill = $skill; path = $path.Replace('\', '/'); allowedStage = $allowedStage; approvedSource = $approvedSource; allowed = [bool]$allowed })
                if (-not $allowed) { $result.violations += "forbidden_skill_read:$skill" }
            }
        }
    }
    $result.skillReads = @($skillReads | Sort-Object skill, path -Unique)
    $uniqueModels = @($models | Sort-Object model, effort -Unique)
    $guardianModels = @($uniqueModels | Where-Object model -eq 'codex-auto-review')
    $nonGuardianModels = @($uniqueModels | Where-Object model -ne 'codex-auto-review')
    $result.guardianPresent = $guardianOrigin -or $guardianModels.Count -gt 0
    $result.guardian = $guardianOrigin -or ($uniqueModels.Count -gt 0 -and $nonGuardianModels.Count -eq 0)
    $result.modelMix = @($uniqueModels)
    if ($nonGuardianModels.Count) {
        $result.model = (@($nonGuardianModels.model | Select-Object -Unique) -join ';')
        $result.reasoningEffort = (@($nonGuardianModels.effort | Select-Object -Unique) -join ';')
    }
    if ($result.guardian) { $result.modelStatus = 'guardian_separate' }
    elseif (-not (@($result.roles) -contains 'parent' -or @($result.roles) -contains 'reviewer')) { $result.modelStatus = 'not_gated_role' }
    elseif ($nonGuardianModels.Count -gt 0 -and @($nonGuardianModels | Where-Object { $_.model -ne 'gpt-5.6-terra' -or $_.effort -ne 'high' }).Count -eq 0) { $result.modelStatus = 'compliant' }
    else { $result.modelStatus = 'protocol_deviation'; $result.violations += "model_or_effort:$($result.model)/$($result.reasoningEffort)" }
    $result.violations = @($result.violations | Select-Object -Unique)
    return [pscustomobject]$result
}

function Invoke-SelfTest {
    $command = [pscustomobject]@{ item = [pscustomobject]@{ command = 'Get-Content treatment-inputs/brainstorming/SKILL.md' } }
    if (@(Get-CommandText $command).Count -ne 1) { throw 'Command extraction self-test failed.' }
    $realExperimentPath = Join-Path $Root 'experiment.json'
    if (Test-Path -LiteralPath $realExperimentPath) {
        $paths = @(Get-StatePaths (Get-Content -Raw -LiteralPath $realExperimentPath | ConvertFrom-Json))
        if ($paths.Count -ne 12 -or $paths -notcontains 'runs/c01-r1') { throw 'preRun/postRun interface self-test failed.' }
    }
    'audit-treatment self-test passed'
}

if ($SelfTest) { Invoke-SelfTest; exit 0 }
$experiment = Get-Content -Raw -LiteralPath (Join-Path $Root 'experiment.json') | ConvertFrom-Json
$index = Get-SessionIndex $experiment
$sessions = @($index.Values | Sort-Object path | ForEach-Object { Get-SessionAudit $_ })
$violations = @($sessions | ForEach-Object { $session = $_; @($_.violations | ForEach-Object { [pscustomobject]@{ session = $session.path; violation = $_ } }) })
foreach ($relative in @(Get-StatePaths $experiment)) {
    $statePath = Join-Path (Join-Path $Root $relative) 'state.json'
    if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { $violations += [pscustomobject]@{ session = $relative; violation = 'missing_state_json' }; continue }
    $state = Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json
    $condition = ([string](Get-Value $state @('condition'))).ToUpperInvariant()
    $accounting = Get-Value $state @('accounting')
    if (-not $accounting) { $violations += [pscustomobject]@{ session = $relative; violation = 'missing_accounting' }; continue }
    if (@($accounting.candidateSessions).Count -eq 0) { $violations += [pscustomobject]@{ session = $relative; violation = 'missing_candidate_sessions' } }
    $needsSpec = $condition -in @('C10','C11'); $hasSpec = @($accounting.specSessions|Where-Object{$_}).Count -gt 0
    if ($needsSpec -and -not $hasSpec) { $violations += [pscustomobject]@{ session = $relative; violation = 'missing_required_spec_sessions' } }
    if (-not $needsSpec -and $hasSpec) { $violations += [pscustomobject]@{ session = $relative; violation = 'spec_sessions_in_control_arm' } }
    $needsReview = $condition -in @('C01','C11'); $hasReview = @($accounting.reviewerSessions|Where-Object{$_}).Count -gt 0
    if ($needsReview -and -not $hasReview) { $violations += [pscustomobject]@{ session = $relative; violation = 'missing_required_reviewer_sessions' } }
    if (-not $needsReview -and $hasReview) { $violations += [pscustomobject]@{ session = $relative; violation = 'reviewer_sessions_in_pre_review_arm' } }
}
$allowedBrainstormReads = @($sessions | ForEach-Object { @($_.skillReads | Where-Object { $_.allowed -and $_.skill -eq 'brainstorming' }) }).Count
$allowedReviewReads = @($sessions | ForEach-Object { @($_.skillReads | Where-Object { $_.allowed -and $_.skill -eq 'requesting-code-review' }) }).Count
if ($allowedBrainstormReads -lt 3) { $violations += [pscustomobject]@{ session = 'campaign'; violation = "missing_brainstorming_adoption:$allowedBrainstormReads/3" } }
if ($allowedReviewReads -lt 6) { $violations += [pscustomobject]@{ session = 'campaign'; violation = "missing_code_review_adoption:$allowedReviewReads/6" } }
$allowedCopies = @{ 'brainstorming' = Join-Path $Root 'treatment-inputs/brainstorming/SKILL.md'; 'requesting-code-review' = Join-Path $Root 'treatment-inputs/requesting-code-review/SKILL.md' }
$worktreesRoot = Join-Path $Root 'runs/worktrees'
if (Test-Path -LiteralPath $worktreesRoot -PathType Container) {
    foreach ($copy in Get-ChildItem -LiteralPath $worktreesRoot -Force -Recurse -File -Filter 'SKILL.md' | Where-Object FullName -Match '[\\/]\.experiment-skills[\\/]') {
        $skill = Split-Path (Split-Path $copy.FullName -Parent) -Leaf
        if (-not $allowedCopies.ContainsKey($skill)) { $violations += [pscustomobject]@{ session = $copy.FullName.Replace('\','/'); violation = "unexpected_treatment_copy:$skill" }; continue }
        if ((Get-FileHash -LiteralPath $copy.FullName -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $allowedCopies[$skill] -Algorithm SHA256).Hash) { $violations += [pscustomobject]@{ session = $copy.FullName.Replace('\','/'); violation = "treatment_copy_hash_mismatch:$skill" } }
    }
}
$report = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    treatmentValid = $violations.Count -eq 0
    hardGate = [ordered]@{
        permittedReads = @([ordered]@{ stage = 'spec'; skill = 'brainstorming'; source = 'treatment-inputs or hashed .experiment-skills copy' }, [ordered]@{ stage = 'review'; skill = 'requesting-code-review'; source = 'treatment-inputs or hashed .experiment-skills copy' })
        requiredParentAndReviewerModel = 'gpt-5.6-terra'
        requiredReasoningEffort = 'high'
        guardianPolicy = 'reported_separately_not_counted_as_parent_or_reviewer'
    }
    counts = [ordered]@{ sessions = $sessions.Count; guardianOnlySessions = @($sessions | Where-Object guardian).Count; sessionsWithGuardian = @($sessions | Where-Object guardianPresent).Count; modelDeviations = @($sessions | Where-Object modelStatus -eq protocol_deviation).Count; allowedBrainstormReads = $allowedBrainstormReads; allowedCodeReviewReads = $allowedReviewReads; forbiddenSkillReads = @($violations | Where-Object violation -like 'forbidden_skill_read:*').Count; missingEvidence = @($violations | Where-Object violation -like 'missing_*').Count }
    violations = $violations
    sessions = $sessions
}
$reports = Join-Path $Root 'reports'; New-Item -ItemType Directory -Force -Path $reports | Out-Null
$report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $reports 'treatment-audit.json') -Encoding utf8NoBOM
$sessions | Select-Object path,@{n='stages';e={$_.stages -join ';'}},@{n='roles';e={$_.roles -join ';'}},guardian,guardianPresent,model,reasoningEffort,modelStatus,@{n='skillReads';e={($_.skillReads | ForEach-Object skill) -join ';'}},@{n='violations';e={$_.violations -join ';'}} | Export-Csv -NoTypeInformation -Encoding utf8 (Join-Path $reports 'treatment-audit.csv')
if (-not $report.treatmentValid -and -not $ReportOnly) { throw "Treatment hard gate failed with $($violations.Count) violation(s); see reports/treatment-audit.json." }
"Treatment audit complete: valid=$($report.treatmentValid), sessions=$($sessions.Count), guardian-only=$($report.counts.guardianOnlySessions)."
