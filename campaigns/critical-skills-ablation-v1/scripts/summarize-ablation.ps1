[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string]$OutputBase = 'reports/ablation-summary',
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
function Get-Int($Object, [string[]]$Names) { $value = Get-Value $Object $Names; if ($null -eq $value) { return [int64]0 }; return [int64]$value }
function Get-Double($Object, [string[]]$Names) { $value = Get-Value $Object $Names; if ($null -eq $value) { return [double]0 }; return [double]$value }
function Get-Sum($Values,[string]$Property){$items=@($Values);if(-not$items.Count){return [int64]0};return [int64](($items|Measure-Object -Property $Property -Sum).Sum)}

function Get-ConditionForStage($Pair, [string]$Which) {
    $explicit = Get-Value $Pair @("${Which}Condition", "${Which}ConditionId")
    if ($explicit) { return ([string]$explicit).ToUpperInvariant() }
    $id = [string](Get-Value $Pair @('pairId', 'baseTrajectory', 'id', 'trajectory', 'trajectoryId'))
    if ($id -match '^terse-') { return $(if ($Which -eq 'pre') { 'C00' } else { 'C01' }) }
    if ($id -match '^spec-') { return $(if ($Which -eq 'pre') { 'C10' } else { 'C11' }) }
    throw "snapshotPairs entry '$id' must name pre/post conditions."
}

function Get-CandidateStates($Experiment) {
    $states = @()
    if ($Experiment.PSObject.Properties['candidateStates']) {
        foreach ($state in @($Experiment.candidateStates)) {
            $states += [pscustomobject]@{ condition = ([string](Get-Value $state @('condition', 'conditionId'))).ToUpperInvariant(); replicate = [int](Get-Value $state @('replicate', 'replicateNumber')); trajectory = [string](Get-Value $state @('trajectory', 'trajectoryId', 'pairId')); stage = ([string](Get-Value $state @('stage', 'snapshot'))).Replace('_', '-'); relativePath = [string](Get-Value $state @('path', 'relativePath', 'statePath')) }
        }
    }
    else {
        foreach ($pair in @($Experiment.snapshotPairs)) {
            $id = [string](Get-Value $pair @('pairId', 'baseTrajectory', 'id', 'trajectory', 'trajectoryId'))
            $replicate = [int](Get-Value $pair @('replicate', 'replicateNumber') (($id -replace '^.*-r', '') -as [int]))
            foreach ($which in @('pre', 'post')) {
                $stage = if ($which -eq 'pre') { 'pre-review' } else { 'post-review' }
                $runId = Get-Value $pair @("${which}Run", "${which}RunId")
                $path = Get-Value $pair @("${which}Path", "${which}StatePath") $(if ($runId) { "runs/$runId" } else { "runs/$id/$stage" })
                $states += [pscustomobject]@{ condition = Get-ConditionForStage $pair $which; replicate = $replicate; trajectory = $id; stage = $stage; relativePath = ([string]$path).Replace('\', '/') }
            }
        }
    }
    if ($states.Count -ne 12) { throw "Expected 12 candidate states, found $($states.Count)." }
    return $states
}

function Resolve-EvidenceFiles($Entries) {
    $files = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in @($Entries)) {
        if (-not $entry) { continue }
        $path = if ([IO.Path]::IsPathRooted([string]$entry)) { [string]$entry } else { Join-Path $Root ([string]$entry) }
        if (Test-Path -LiteralPath $path -PathType Leaf) { $null = $files.Add([IO.Path]::GetFullPath($path)) }
        elseif (Test-Path -LiteralPath $path -PathType Container) { foreach ($file in Get-ChildItem -LiteralPath $path -Recurse -File -Filter '*.jsonl') { $null = $files.Add($file.FullName) } }
    }
    return @($files | Sort-Object)
}

function Get-Tool($Event) {
    $eventType = [string](Get-Value $Event @('type'))
    $item = if ($eventType -in @('item.started', 'item.completed')) { Get-Value $Event @('item') } elseif ($eventType -eq 'response_item') { Get-Value $Event @('payload') }
    if (-not $item) { return $null }
    $type = [string](Get-Value $item @('type'))
    switch ($type) {
        'command_execution' { return 'shell_command' }
        'file_change' { return 'apply_patch' }
        'web_search' { return 'web_search' }
        'image_generation' { return 'image_generation' }
        'custom_tool_call' { return [string](Get-Value $item @('name') 'custom_tool_call') }
        'function_call' { return [string](Get-Value $item @('name') 'function_call') }
        'mcp_tool_call' { return 'mcp:' + [string](Get-Value $item @('tool', 'name') 'unknown') }
    }
    return $null
}

function Read-Sessions($Files) {
    $usageByLine = @{}
    $toolsById = @{}
    $parseErrors = 0
    foreach ($file in @(Resolve-EvidenceFiles $Files)) {
        $model = $null; $effort = $null; $guardian = $false; $lineNumber = 0
        foreach ($line in [IO.File]::ReadLines($file)) {
            $lineNumber++
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try { $event = $line | ConvertFrom-Json } catch { $parseErrors++; continue }
            $type = [string](Get-Value $event @('type')); $payload = Get-Value $event @('payload')
            if ($type -eq 'session_meta' -and $payload) { if ([string](Get-Value $payload @('originator', 'source', 'client')) -match 'codex-auto-review') { $guardian = $true } }
            if ($type -eq 'turn_context' -and $payload) { $m = Get-Value $payload @('model'); if ($m) { $model = [string]$m }; $e = Get-Value $payload @('effort', 'reasoning_effort'); if ($e) { $effort = [string]$e } }
            if ($type -eq 'thread_settings_applied' -and $payload) {
                $settings = Get-Value $payload @('thread_settings', 'threadSettings')
                if ($settings) { $m = Get-Value $settings @('model'); if ($m) { $model = [string]$m }; $e = Get-Value $settings @('reasoning_effort', 'reasoningEffort', 'effort'); if ($e) { $effort = [string]$e } }
            }
            $usage = $null
            if ($type -eq 'turn.completed') { $usage = Get-Value $event @('usage') }
            elseif ($type -eq 'event_msg' -and [string](Get-Value $payload @('type')) -eq 'token_count') { $usage = Get-Value (Get-Value $payload @('info')) @('last_token_usage') }
            if ($usage) {
                $record = [pscustomobject]@{ model = $(if ($model) { $model } else { 'unknown' }); effort = $(if ($effort) { $effort } else { 'unknown' }); guardian = $guardian; input = Get-Int $usage @('input_tokens', 'inputTokens'); cached = Get-Int $usage @('cached_input_tokens', 'cachedInputTokens'); output = Get-Int $usage @('output_tokens', 'outputTokens'); reasoning = Get-Int $usage @('reasoning_output_tokens', 'reasoning_tokens', 'reasoningTokens') }
                $usageKey = if ($type -eq 'turn.completed') { "${file}:$lineNumber" } else { $line }
                if (-not $usageByLine.ContainsKey($usageKey) -or ($usageByLine[$usageKey].model -eq 'unknown' -and $record.model -ne 'unknown')) { $usageByLine[$usageKey] = $record }
            }
            $tool = Get-Tool $event
            if ($tool) {
                $item = if ($type -eq 'response_item') { $payload } else { Get-Value $event @('item') }
                $id = [string](Get-Value $item @('call_id', 'id'))
                if (-not $id) { if ($type -eq 'item.completed') { continue }; $id = "${file}:$lineNumber" }
                elseif ($type -ne 'response_item') { $id = "${file}::$id" }
                if (-not $toolsById.ContainsKey($id)) { $toolsById[$id] = $tool }
            }
        }
    }
    $mix = @($usageByLine.Values | Group-Object model, effort, guardian | ForEach-Object {
        $first = $_.Group[0]
        [pscustomobject]@{ model = $first.model; reasoningEffort = $first.effort; guardian = $first.guardian; inputTokens = [int64](($_.Group | Measure-Object input -Sum).Sum); cachedInputTokens = [int64](($_.Group | Measure-Object cached -Sum).Sum); outputTokens = [int64](($_.Group | Measure-Object output -Sum).Sum); reasoningTokens = [int64](($_.Group | Measure-Object reasoning -Sum).Sum); totalTokens = [int64](($_.Group | Measure-Object input -Sum).Sum + ($_.Group | Measure-Object output -Sum).Sum) }
    } | Sort-Object guardian, model, reasoningEffort)
    $tools = [ordered]@{}; foreach ($group in @($toolsById.Values | Group-Object | Sort-Object Name)) { $tools[$group.Name] = $group.Count }
    return [pscustomobject]@{
        sessionFiles = @(Resolve-EvidenceFiles $Files).Count
        inputTokens = Get-Sum $usageByLine.Values 'input'
        cachedInputTokens = Get-Sum $usageByLine.Values 'cached'
        outputTokens = Get-Sum $usageByLine.Values 'output'
        reasoningTokens = Get-Sum $usageByLine.Values 'reasoning'
        totalTokens = (Get-Sum $usageByLine.Values 'input') + (Get-Sum $usageByLine.Values 'output')
        toolCalls = $toolsById.Count
        tools = $tools
        modelMix = $mix
        parseErrors = $parseErrors
    }
}

function Get-Credits($Usage, $Pricing) {
    $uncached = [math]::Max(0, [int64]$Usage.inputTokens - [int64]$Usage.cachedInputTokens)
    return [math]::Round((($uncached * [double]$Pricing.input) + ([int64]$Usage.cachedInputTokens * [double]$Pricing.cachedInput) + ([int64]$Usage.outputTokens * [double]$Pricing.output)) / 1000000, 6)
}

function Add-Usage($Parts) {
    $files = @($Parts | ForEach-Object { $_.files } | Select-Object -Unique)
    return Read-Sessions $files
}

function Get-DiffStats([string]$Path) {
    $stats = [ordered]@{ files = 0; additions = 0; deletions = 0; bytes = 0 }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return [pscustomobject]$stats }
    $stats.bytes = (Get-Item $Path).Length
    foreach ($line in [IO.File]::ReadLines($Path)) { if ($line.StartsWith('diff --git ')) { $stats.files++ } elseif ($line.StartsWith('+') -and -not $line.StartsWith('+++')) { $stats.additions++ } elseif ($line.StartsWith('-') -and -not $line.StartsWith('---')) { $stats.deletions++ } }
    return [pscustomobject]$stats
}

function Get-Mean($Values) { $valuesArray = @($Values | Where-Object { $null -ne $_ }); if (-not $valuesArray.Count) { return $null }; return [math]::Round([double](($valuesArray | Measure-Object -Average).Average), 4) }

function Get-JudgeData([string]$Candidate) {
    $scores = @(); $usages = @()
    foreach ($replicate in 1, 2) {
        $resultRoot = Join-Path $Root ("evaluation/results/judge-{0:d2}/$Candidate" -f $replicate)
        $resultPath = Join-Path $resultRoot 'judge.final.json'
        if (Test-Path -LiteralPath $resultPath) { $result = Get-Content -Raw -LiteralPath $resultPath | ConvertFrom-Json; $scores += [double]$result.totalScore }
        $metadataPath = Join-Path $resultRoot 'metadata.json'
        if (Test-Path -LiteralPath $metadataPath) { $meta = Get-Content -Raw -LiteralPath $metadataPath | ConvertFrom-Json; if ($meta.PSObject.Properties['usage']) { $usages += $meta.usage } }
    }
    $judgeUsage = [pscustomobject]@{ inputTokens = [int64](($usages | Measure-Object inputTokens -Sum).Sum); cachedInputTokens = [int64](($usages | Measure-Object cachedInputTokens -Sum).Sum); outputTokens = [int64](($usages | Measure-Object outputTokens -Sum).Sum) }
    $judgeUsage | Add-Member totalTokens ([int64]$judgeUsage.inputTokens + [int64]$judgeUsage.outputTokens)
    return [pscustomobject]@{ scores = $scores; meanScore = Get-Mean $scores; disagreement = $(if ($scores.Count -eq 2) { [math]::Abs($scores[0] - $scores[1]) } else { $null }); usage = $judgeUsage }
}

function Get-ActiveSeconds($State) {
    $active = Get-Value $State @('activeSeconds')
    if (-not $active) { return [pscustomobject]@{ implementation = 0.0; brainstorm = 0.0; operator = 0.0; review = 0.0; verification = 0.0; total = 0.0 } }
    $result=[pscustomobject]@{ implementation = Get-Double $active @('implementation'); brainstorm = Get-Double $active @('brainstorm', 'spec'); operator = Get-Double $active @('operator'); review = Get-Double $active @('review'); verification = Get-Double $active @('verification'); total = 0.0 }
    $result.total=$result.implementation+$result.brainstorm+$result.operator+$result.review+$result.verification
    return $result
}

function Invoke-SelfTest {
    $fake = [pscustomobject]@{ snapshotPairs = @(1..3 | ForEach-Object { [pscustomobject]@{ id = "terse-r$_"; replicate = $_; preRun = "c00-r$_"; postRun = "c01-r$_" }; [pscustomobject]@{ id = "spec-r$_"; replicate = $_; preRun = "c10-r$_"; postRun = "c11-r$_" } }) }
    $states = @(Get-CandidateStates $fake)
    if ($states.Count -ne 12 -or ($states | Where-Object relativePath -eq 'runs/c11-r3').Count -ne 1) { throw 'State expansion self-test failed.' }
    if ((Get-Mean @(1, 2, 3)) -ne 2) { throw 'Aggregation self-test failed.' }
    $realExperimentPath = Join-Path $Root 'experiment.json'
    if (Test-Path -LiteralPath $realExperimentPath) {
        $realStates = @(Get-CandidateStates (Get-Content -Raw -LiteralPath $realExperimentPath | ConvertFrom-Json))
        if (($realStates | Where-Object relativePath -eq 'runs/c10-r2').Count -ne 1) { throw 'preRun/postRun interface self-test failed.' }
    }
    'summarize-ablation self-test passed'
}

if ($SelfTest) { Invoke-SelfTest; exit 0 }
$experiment = Get-Content -Raw -LiteralPath (Join-Path $Root 'experiment.json') | ConvertFrom-Json
$pricingPath = Join-Path $Root ([string](Get-Value $experiment @('pricing') 'pricing.json'))
$pricing = Get-Content -Raw -LiteralPath $pricingPath | ConvertFrom-Json
$blindMapPath = Join-Path $Root 'state/blind-map.json'
$blindMap = if (Test-Path -LiteralPath $blindMapPath) { Get-Content -Raw -LiteralPath $blindMapPath | ConvertFrom-Json } else { [pscustomobject]@{ candidates = @() } }
$rows = @()
foreach ($stateMap in @(Get-CandidateStates $experiment | Sort-Object replicate, condition)) {
    $statePath = Join-Path (Join-Path $Root $stateMap.relativePath) 'state.json'
    $state = if (Test-Path -LiteralPath $statePath) { Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json } else { [pscustomobject]@{} }
    $accounting = Get-Value $state @('accounting') ([pscustomobject]@{})
    $parts = [ordered]@{}
    foreach ($category in @('candidateSessions', 'operatorSessions', 'specSessions', 'reviewerSessions')) {
        $entries = if ($accounting.PSObject.Properties[$category]) { @($accounting.$category) } else { @() }
        if($category-eq'specSessions'){
            $expanded=@($entries)
            foreach($entry in @($entries)){if($entry-and(Split-Path ([string]$entry) -Leaf)-eq'candidate.jsonl'){$operatorPath=Join-Path (Split-Path ([string]$entry) -Parent) 'operator.jsonl';if(Test-Path (Join-Path $Root $operatorPath)){$expanded+=$operatorPath}}}
            $entries=@($expanded|Select-Object -Unique)
        }
        $parts[$category] = [pscustomobject]@{ files = @(Resolve-EvidenceFiles $entries); usage = Read-Sessions $entries }
    }
    $allFiles = @($parts.Values | ForEach-Object { $_.files } | Select-Object -Unique)
    $allUsage = Read-Sessions $allFiles
    $candidate = @($blindMap.candidates | Where-Object { [string]$_.condition -eq $stateMap.condition -and [int]$_.replicate -eq $stateMap.replicate } | Select-Object -First 1)
    $candidateLabel = if ($candidate.Count) { [string]$candidate[0].candidate } else { $null }
    $judge = if ($candidateLabel) { Get-JudgeData $candidateLabel } else { [pscustomobject]@{ scores = @(); meanScore = $null; disagreement = $null; usage = [pscustomobject]@{ inputTokens = 0; cachedInputTokens = 0; outputTokens = 0; totalTokens = 0 } } }
    $active = Get-ActiveSeconds $state
    if($stateMap.condition.Substring(1,1)-eq'1'){
        $specMetadata=Join-Path $Root "runs/spec-sessions/specgen-r$($stateMap.replicate)/metadata.json"
        if(Test-Path $specMetadata){$active.brainstorm=Get-Double (Get-Content $specMetadata -Raw|ConvertFrom-Json) @('wallClockSeconds');$active.total+=$active.brainstorm}
    }
    $rows += [pscustomobject]@{
        condition = $stateMap.condition; replicate = $stateMap.replicate; trajectory = $stateMap.trajectory; stage = $stateMap.stage; statePath = $stateMap.relativePath; candidate = $candidateLabel
        brainstorm = $stateMap.condition.Substring(1,1) -eq '1'; review = $stateMap.condition.Substring(2,1) -eq '1'
        quality = [pscustomobject]@{ judgeScores = @($judge.scores); meanScore = $judge.meanScore; disagreement = $judge.disagreement }
        activeSeconds = $active
        resources = [pscustomobject]@{ cumulative = $allUsage; candidate = $parts.candidateSessions.usage; operator = $parts.operatorSessions.usage; spec = $parts.specSessions.usage; reviewer = $parts.reviewerSessions.usage; standardizedCredits = Get-Credits $allUsage $pricing; candidateCredits = Get-Credits $parts.candidateSessions.usage $pricing; operatorCredits = Get-Credits $parts.operatorSessions.usage $pricing; specCredits = Get-Credits $parts.specSessions.usage $pricing; reviewerCredits = Get-Credits $parts.reviewerSessions.usage $pricing; reviewIncrement = $null }
        judge = [pscustomobject]@{ usage = $judge.usage; standardizedCredits = Get-Credits $judge.usage $pricing }
        diff = Get-DiffStats (Join-Path (Join-Path $Root $stateMap.relativePath) 'product-code.diff')
        evidenceComplete = (Test-Path -LiteralPath $statePath) -and (Test-Path -LiteralPath (Join-Path (Join-Path $Root $stateMap.relativePath) 'product-code.diff')) -and (Test-Path -LiteralPath (Join-Path (Join-Path $Root $stateMap.relativePath) 'tests.log'))
    }
}

foreach ($post in @($rows | Where-Object review)) {
    $preCondition = if ($post.condition -eq 'C01') { 'C00' } else { 'C10' }
    $pre = $rows | Where-Object { $_.condition -eq $preCondition -and $_.replicate -eq $post.replicate } | Select-Object -First 1
    if ($pre) {
        $post.resources.reviewIncrement = [pscustomobject]@{ totalTokens = [int64]$post.resources.cumulative.totalTokens - [int64]$pre.resources.cumulative.totalTokens; toolCalls = [int]$post.resources.cumulative.toolCalls - [int]$pre.resources.cumulative.toolCalls; standardizedCredits = [math]::Round([double]$post.resources.standardizedCredits - [double]$pre.resources.standardizedCredits, 6); activeSeconds = [math]::Round([double]$post.activeSeconds.total - [double]$pre.activeSeconds.total, 3) }
    }
}

$conditions = @($rows | Group-Object condition | Sort-Object Name | ForEach-Object {
    $group = @($_.Group)
    [pscustomobject]@{ condition = $_.Name; n = $group.Count; qualityMean = Get-Mean ($group.quality.meanScore); activeSecondsMean = Get-Mean ($group.activeSeconds.total); tokensMean = Get-Mean ($group.resources.cumulative.totalTokens); toolCallsMean = Get-Mean ($group.resources.cumulative.toolCalls); creditsMean = Get-Mean ($group.resources.standardizedCredits); operatorCreditsMean = Get-Mean ($group.resources.operatorCredits); specCreditsMean = Get-Mean ($group.resources.specCredits); judgeDisagreementMean = Get-Mean ($group.quality.disagreement) }
})

function Get-Effects([string]$MetricPath) {
    $replicateEffects = @()
    foreach ($replicate in 1..3) {
        $v = @{}
        foreach ($row in @($rows | Where-Object replicate -eq $replicate)) {
            $value = $row
            foreach ($segment in $MetricPath.Split('.')) { $value = Get-Value $value @($segment) }
            $v[$row.condition] = if ($null -eq $value) { $null } else { [double]$value }
        }
        if (@('C00','C01','C10','C11' | Where-Object { $null -eq $v[$_] }).Count) { continue }
        $replicateEffects += [pscustomobject]@{ replicate = $replicate; brainstormEffect = (($v.C10 - $v.C00) + ($v.C11 - $v.C01)) / 2; reviewEffect = (($v.C01 - $v.C00) + ($v.C11 - $v.C10)) / 2; interaction = ($v.C11 - $v.C10) - ($v.C01 - $v.C00) }
    }
    return [pscustomobject]@{ metric = $MetricPath; replicates = $replicateEffects; meanBrainstormEffect = Get-Mean ($replicateEffects.brainstormEffect); meanReviewEffect = Get-Mean ($replicateEffects.reviewEffect); meanInteraction = Get-Mean ($replicateEffects.interaction) }
}
$effects = @('quality.meanScore','activeSeconds.total','resources.cumulative.totalTokens','resources.cumulative.toolCalls','resources.standardizedCredits' | ForEach-Object { Get-Effects $_ })
$auditPath = Join-Path $Root 'reports/treatment-audit.json'; $audit = if (Test-Path -LiteralPath $auditPath) { Get-Content -Raw -LiteralPath $auditPath | ConvertFrom-Json } else { $null }
$report = [ordered]@{
    schemaVersion = 1; generatedAtUtc = [DateTime]::UtcNow.ToString('o'); design = '2x2 paired snapshots, 3 trajectory replicates, 2 blind judge replicates'; accountingPolicy = 'Post-review rows are end-to-end cumulative. Review increments subtract their paired pre-review snapshot. Brainstorm rows include spec and operator sessions.'
    pricing = [ordered]@{ source = $pricing.source; unit = $pricing.unit; referenceModel = $pricing.model; interpretation = 'standardized Terra-equivalent credits; per-model usage is retained because non-reference models may have different actual rates' }
    treatmentAudit = if ($audit) { [ordered]@{ treatmentValid = $audit.treatmentValid; counts = $audit.counts } } else { [ordered]@{ treatmentValid = $null; note = 'Run audit-treatment.ps1.' } }
    conditions = $conditions; effects = $effects; rows = $rows
}
$output = if ([IO.Path]::IsPathRooted($OutputBase)) { $OutputBase } else { Join-Path $Root $OutputBase }
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $output) | Out-Null
$report | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath "$output.json" -Encoding utf8NoBOM
$rows | ForEach-Object { [pscustomobject]@{ condition = $_.condition; replicate = $_.replicate; trajectory = $_.trajectory; stage = $_.stage; candidate = $_.candidate; quality_mean = $_.quality.meanScore; judge_disagreement = $_.quality.disagreement; active_seconds_cumulative = $_.activeSeconds.total; tokens_cumulative = $_.resources.cumulative.totalTokens; tool_calls_cumulative = $_.resources.cumulative.toolCalls; credits_cumulative = $_.resources.standardizedCredits; operator_credits = $_.resources.operatorCredits; spec_credits = $_.resources.specCredits; review_increment_tokens = Get-Value $_.resources.reviewIncrement @('totalTokens'); review_increment_tool_calls = Get-Value $_.resources.reviewIncrement @('toolCalls'); review_increment_credits = Get-Value $_.resources.reviewIncrement @('standardizedCredits'); review_increment_active_seconds = Get-Value $_.resources.reviewIncrement @('activeSeconds'); diff_files = $_.diff.files; diff_additions = $_.diff.additions; diff_deletions = $_.diff.deletions; evidence_complete = $_.evidenceComplete } } | Export-Csv -NoTypeInformation -Encoding utf8 "$output.csv"
$markdown = @('# Critical-skills ablation summary', '', 'Post-review values are cumulative; review increments are paired differences. Credits use the frozen Terra-equivalent schedule.', '', '| Condition | n | Quality | Active s | Tokens | Tools | Credits | Spec credits | Operator credits |', '|---|---:|---:|---:|---:|---:|---:|---:|---:|')
foreach ($condition in $conditions) { $markdown += "| $($condition.condition) | $($condition.n) | $($condition.qualityMean) | $($condition.activeSecondsMean) | $($condition.tokensMean) | $($condition.toolCallsMean) | $($condition.creditsMean) | $($condition.specCreditsMean) | $($condition.operatorCreditsMean) |" }
$markdown += @('', '## Factorial effects', '', '| Metric | Brainstorm | Review | Interaction |', '|---|---:|---:|---:|')
foreach ($effect in $effects) { $markdown += "| $($effect.metric) | $($effect.meanBrainstormEffect) | $($effect.meanReviewEffect) | $($effect.meanInteraction) |" }
$markdown | Set-Content -LiteralPath "$output.md" -Encoding utf8NoBOM
"Wrote $output.json, $output.csv, and $output.md."
