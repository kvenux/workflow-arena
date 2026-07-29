[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$plan = Get-Content -Raw -LiteralPath $PlanPath | ConvertFrom-Json
$rows = foreach ($run in @($plan.rows.runId)) {
    $runRoot = Join-Path $Root "runs\$run"
    $commands = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'commands.log')
    $developer = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'developer-instructions.md')
    $diff = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'product-code.diff')
    $skillRead = $commands -match '(?i)\.experiment-skills[\\/]+ponytail[\\/]+SKILL\.md'
    $active = $developer -match 'PONYTAIL MODE ACTIVE.+level:\s*full'
    $forbiddenReads = @($commands -split "`r?`n" | Where-Object { $_ -match '(?i)SKILL\.md' -and $_ -notmatch '(?i)\.experiment-skills[\\/]+ponytail[\\/]+SKILL\.md' })
    $leaked = $diff -match '(?i)ponytail|\.experiment-skills|\.experiment-capability'
    [ordered]@{runId=$run;skillRead=$skillRead;fullModeInjected=$active;forbiddenSkillReads=$forbiddenReads;treatmentLeak=$leaked;adopted=($skillRead -and $active -and -not $forbiddenReads.Count -and -not $leaked)}
}
$result = [ordered]@{schemaVersion=1;auditedAtUtc=[DateTime]::UtcNow.ToString('o');allAdopted=(@($rows | Where-Object {-not $_.adopted}).Count -eq 0);rows=@($rows)}
$path = Join-Path $Root 'reports\treatment-audit.json'
[IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
[IO.File]::WriteAllText($path, (($result | ConvertTo-Json -Depth 8) + "`n"), [Text.UTF8Encoding]::new($false))
$rows | Format-Table -AutoSize
if (-not $result.allAdopted) { throw 'Ponytail treatment adoption audit failed.' }
