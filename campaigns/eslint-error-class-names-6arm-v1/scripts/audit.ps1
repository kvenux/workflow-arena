[CmdletBinding()]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

. (Join-Path $PSScriptRoot 'harness-lib.ps1')
$Root = [IO.Path]::GetFullPath($Root)
$expected = @{
    A=@(); B=@(); C=@('requesting-code-review'); D=@('brainstorming');
    E=@('brainstorming','requesting-code-review');
    F=@('brainstorming','writing-plans','test-driven-development','requesting-code-review','verification-before-completion')
}
$rows = @()
foreach ($condition in 'A','B','C','D','E','F') {
    foreach ($replicate in 1..3) {
        $runId = "$($condition.ToLowerInvariant())-r$replicate"
        $runRoot = Join-Path $Root "runs\$runId"
        if (-not (Test-Path -LiteralPath $runRoot)) { throw "Missing run: $runId" }
        $files = @(Get-ChildItem -LiteralPath (Join-Path $runRoot 'raw-sessions') -Filter '*.jsonl' -File -Recurse -ErrorAction SilentlyContinue)
        if ($condition -in @('D','E')) { $files += @(Get-ChildItem -LiteralPath (Join-Path $Root "runs\spec-sessions\specgen-r$replicate\raw-sessions") -Filter '*.jsonl' -File -Recurse -ErrorAction SilentlyContinue) }
        # Count only paths in assistant-issued tool calls. Prompt text, user
        # messages, tool output, approval transcripts, and final claims are not
        # adoption evidence.
        $toolCallText = foreach ($file in $files) {
            foreach ($line in Get-Content -LiteralPath $file.FullName) {
                try { $event = $line | ConvertFrom-Json -Depth 30 } catch { continue }
                if ($event.type -ne 'response_item' -or $event.payload.type -notin @('function_call','custom_tool_call')) { continue }
                foreach ($field in @('arguments','input')) {
                    $property = $event.payload.PSObject.Properties[$field]
                    if ($property -and $property.Value) { [string]$property.Value }
                }
            }
        }
        $loaded = @([regex]::Matches(($toolCallText -join "`n"), '(?i)\.experiment-skills[\\/]+([^\\/"`]+)[\\/]+SKILL\.md') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
        $missing = @($expected[$condition] | Where-Object { $_ -notin $loaded })
        $forbidden = @(if ($condition -ne 'F') { $loaded | Where-Object { $_ -notin $expected[$condition] } })
        $rows += [pscustomobject][ordered]@{ runId=$runId; condition=$condition; replicate=$replicate; sessionFiles=$files.Count; expected=$expected[$condition]; loaded=$loaded; missing=$missing; forbidden=$forbidden; adopted=($missing.Count -eq 0 -and $forbidden.Count -eq 0) }
    }
}
$result = [ordered]@{ schemaVersion=1; auditedAtUtc=[DateTime]::UtcNow.ToString('o'); allAdopted=(@($rows | Where-Object { -not $_.adopted }).Count -eq 0); rows=$rows }
Write-JsonAtomic (Join-Path $Root 'reports\treatment-audit.json') $result
$rows | Format-Table runId,loaded,missing,forbidden,adopted -AutoSize
if (-not $result.allAdopted) { throw 'Treatment adoption audit failed.' }
