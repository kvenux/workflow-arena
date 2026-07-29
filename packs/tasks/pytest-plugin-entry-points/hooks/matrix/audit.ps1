[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$plan = Get-Content -Raw -LiteralPath $PlanPath | ConvertFrom-Json
$rules = @{
    B  = @()
    S  = @('(?i)\.experiment-skills.*using-superpowers.*SKILL\.md')
    O  = @('(?i)\.codex.*skills.*openspec-propose.*SKILL\.md','(?i)\.codex.*skills.*openspec-apply-change.*SKILL\.md')
    G  = @('(?i)\.experiment-skills.*grill-me.*SKILL\.md','(?i)\.experiment-skills.*grilling.*SKILL\.md')
    P  = @('(?i)\.experiment-skills.*ponytail.*SKILL\.md')
    D  = @('(?i)\.experiment-skills.*brainstorming.*SKILL\.md')
    E  = @('(?i)\.experiment-skills.*brainstorming.*SKILL\.md','(?i)\.experiment-skills.*requesting-code-review.*SKILL\.md')
    M0 = @('(?i)\.agents.*skills.*matspec.*SKILL\.md')
    M1 = @('(?i)\.agents.*skills.*matspec.*SKILL\.md')
}
$rows = foreach ($row in @($plan.rows)) {
    $runRoot = Join-Path $Root "runs\$($row.runId)"
    $commands = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'commands.log')
    $developer = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'developer-instructions.md')
    $diff = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'product-code.diff')
    $missing = @($rules[[string]$row.arm] | Where-Object { $commands -notmatch $_ })
    $allSkillReads = @($commands -split "`r?`n" | Where-Object { $_ -match '(?i)SKILL\.md' })
    $bareClean = [string]$row.arm -ne 'B' -or $allSkillReads.Count -eq 0
    $modeInjected = if ([string]$row.arm -eq 'B') { $developer -match 'No workflow skill is available' } else { $developer -match '(?i)MODE' }
    $leaked = $diff -match '(?i)\.experiment-skills|\.experiment-capability|\.experiment-bin|\.codex[\\/]+skills|\.agents[\\/]+skills|openspec[\\/]+changes|matspec[\\/]+'
    $adopted = $missing.Count -eq 0 -and $bareClean -and $modeInjected -and -not $leaked
    [ordered]@{runId=[string]$row.runId;arm=[string]$row.arm;requiredReadsMissing=$missing;bareSkillReads=$allSkillReads;modeInjected=$modeInjected;treatmentLeak=$leaked;adopted=$adopted}
}
$result = [ordered]@{schemaVersion=1;auditedAtUtc=[DateTime]::UtcNow.ToString('o');allAdopted=(@($rows | Where-Object {-not $_.adopted}).Count -eq 0);rows=@($rows)}
$path = Join-Path $Root 'reports\treatment-audit.json'
[IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
[IO.File]::WriteAllText($path, (($result | ConvertTo-Json -Depth 8) + "`n"), [Text.UTF8Encoding]::new($false))
$rows | Format-Table -AutoSize
if (-not $result.allAdopted) { throw 'Workflow treatment adoption audit failed.' }
