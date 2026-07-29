[CmdletBinding()]
param([string]$Root=(Split-Path -Parent $PSScriptRoot))

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Get-Sessions([string]$Path){
    $sessions=@{}
    foreach($file in Get-ChildItem $Path -Recurse -Filter '*.jsonl' -File -ErrorAction SilentlyContinue){
        try{$first=Get-Content $file.FullName -TotalCount 1|ConvertFrom-Json}catch{continue}
        if($null-eq$first-or-not$first.PSObject.Properties['type']-or$first.type-ne'session_meta'-or-not$first.PSObject.Properties['payload']-or-not$first.payload.id){continue}
        $id=[string]$first.payload.id
        if(-not$sessions.ContainsKey($id)-or$file.Length-gt(Get-Item $sessions[$id]).Length){$sessions[$id]=$file.FullName}
    }
    return $sessions
}

function Measure-Sessions($Sessions,$Pricing){
    [int64]$inputTokens=0;[int64]$cachedTokens=0;[int64]$outputTokens=0;[double]$seconds=0;$calls=[Collections.Generic.HashSet[string]]::new()
    foreach($entry in $Sessions.GetEnumerator()){
        $first=$null;$last=$null;$usageLines=[Collections.Generic.HashSet[string]]::new()
        foreach($line in Get-Content $entry.Value){
            try{$event=$line|ConvertFrom-Json}catch{continue}
            if($null-eq$event-or-not$event.PSObject.Properties['type']){continue}
            if($event.PSObject.Properties['timestamp']){$time=[datetime]$event.timestamp;if($null-eq$first){$first=$time};$last=$time}
            if($event.type-eq'event_msg'-and$event.PSObject.Properties['payload']-and$event.payload.type-eq'token_count'){
                $usage=$null
                if($event.payload.PSObject.Properties['info']-and$event.payload.info-and$event.payload.info.PSObject.Properties['last_token_usage']){$usage=$event.payload.info.last_token_usage}
                if($usage-and$usageLines.Add($line)){$inputTokens+=[int64]$usage.input_tokens;$cachedTokens+=[int64]$usage.cached_input_tokens;$outputTokens+=[int64]$usage.output_tokens}
            }
            if($event.type-eq'response_item'-and$event.PSObject.Properties['payload']-and$event.payload.type-in@('custom_tool_call','function_call','mcp_tool_call')){$id=[string]$event.payload.call_id;if(-not$id){$id=[string]$event.payload.id};$null=$calls.Add("$($entry.Key):$id")}
        }
        if($first-and$last){$seconds+=($last-$first).TotalSeconds}
    }
    $uncached=[math]::Max(0,$inputTokens-$cachedTokens)
    [pscustomobject]@{sessions=$Sessions.Count;activeSessionSeconds=[math]::Round($seconds,3);inputTokens=$inputTokens;cachedInputTokens=$cachedTokens;outputTokens=$outputTokens;totalTokens=$inputTokens+$outputTokens;toolCalls=$calls.Count;standardizedCredits=[math]::Round((($uncached*$Pricing.input)+($cachedTokens*$Pricing.cachedInput)+($outputTokens*$Pricing.output))/1000000,6)}
}

$pricing=Get-Content (Join-Path $Root 'pricing.json') -Raw|ConvertFrom-Json
$formal=Get-Sessions (Join-Path $Root 'runs')
$rows=@()
foreach($archive in Get-ChildItem (Join-Path $Root 'aborted-runs') -Directory|Sort-Object Name){
    $all=Get-Sessions $archive.FullName;$extra=@{}
    foreach($entry in $all.GetEnumerator()){if(-not$formal.ContainsKey($entry.Key)){$extra[$entry.Key]=$entry.Value}}
    $measure=Measure-Sessions $extra $pricing
    $rows+=[pscustomobject]@{archive=$archive.Name;sessions=$measure.sessions;activeSessionSeconds=$measure.activeSessionSeconds;inputTokens=$measure.inputTokens;cachedInputTokens=$measure.cachedInputTokens;outputTokens=$measure.outputTokens;totalTokens=$measure.totalTokens;toolCalls=$measure.toolCalls;standardizedCredits=$measure.standardizedCredits}
}
$total=[pscustomobject]@{sessions=($rows|Measure-Object sessions -Sum).Sum;activeSessionSeconds=($rows|Measure-Object activeSessionSeconds -Sum).Sum;totalTokens=($rows|Measure-Object totalTokens -Sum).Sum;toolCalls=($rows|Measure-Object toolCalls -Sum).Sum;standardizedCredits=[math]::Round(($rows|Measure-Object standardizedCredits -Sum).Sum,6)}
$report=[ordered]@{schemaVersion=1;generatedAtUtc=[datetime]::UtcNow.ToString('o');policy='Unique raw session IDs present only in aborted-runs; formal session IDs are excluded. Active session seconds are summed and may overlap.';archives=$rows;total=$total}
$report|ConvertTo-Json -Depth 6|Set-Content (Join-Path $Root 'reports\aborted-overhead.json') -Encoding utf8NoBOM
$markdown=@('# Excluded harness overhead','', $report.policy,'','| Archive | Sessions | Active session s | Tokens | Tools | Credits |','|---|---:|---:|---:|---:|---:|')
foreach($row in $rows){$markdown+="| $($row.archive) | $($row.sessions) | $($row.activeSessionSeconds) | $($row.totalTokens) | $($row.toolCalls) | $($row.standardizedCredits) |"}
$markdown+=@('',"Total unique excluded overhead: $($total.sessions) sessions, $($total.totalTokens) tokens, $($total.toolCalls) tools, $($total.standardizedCredits) standardized credits.")
$markdown|Set-Content (Join-Path $Root 'reports\aborted-overhead.md') -Encoding utf8NoBOM
$report|ConvertTo-Json -Depth 6
