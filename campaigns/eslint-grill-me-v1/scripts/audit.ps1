[CmdletBinding()]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
$config = Get-Content -Raw -LiteralPath (Join-Path $Root 'experiment.json') | ConvertFrom-Json
$rows = foreach ($run in @($config.runIds)) {
    $runRoot = Join-Path $Root "runs\$run"
    $files = @(Get-ChildItem -LiteralPath (Join-Path $runRoot 'raw-sessions\candidate') -Filter '*.jsonl' -File -Recurse)
    $text = ($files | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName }) -join "`n"
    $loaded = @([regex]::Matches($text, '(?i)\.experiment-skills[\\/]+([^\\/"`]+)[\\/]+SKILL\.md') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
    $expected = @('grill-me','grilling')
    $missing = @($expected | Where-Object { $_ -notin $loaded })
    $forbidden = @($loaded | Where-Object { $_ -notin $expected })
    $decisions = @(Get-Content -LiteralPath (Join-Path $runRoot 'operator-decisions.jsonl') -ErrorAction SilentlyContinue).Count
    $diff = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'product-code.diff')
    if ($diff -match '(?i)mattpocock|grill-me|\.experiment-skills') { throw "Treatment leak in product diff for $run." }
    [ordered]@{runId=$run;sessionFiles=$files.Count;expected=$expected;loaded=$loaded;missing=$missing;forbidden=$forbidden;operatorDecisions=$decisions;adopted=($missing.Count -eq 0 -and $forbidden.Count -eq 0 -and $decisions -gt 0)}
}
$result = [ordered]@{schemaVersion=1;auditedAtUtc=[DateTime]::UtcNow.ToString('o');allAdopted=(@($rows | Where-Object { -not $_.adopted }).Count -eq 0);rows=$rows}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Root 'reports\treatment-audit.json') -Encoding utf8NoBOM
$rows | Format-Table -AutoSize
if (-not $result.allAdopted) { throw 'Grill Me treatment adoption audit failed.' }
