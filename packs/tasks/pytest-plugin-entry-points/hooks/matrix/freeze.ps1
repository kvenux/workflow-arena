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
    $path = Join-Path $runRoot 'product-code.diff'
    if (-not (Test-Path -LiteralPath (Join-Path $runRoot 'manifest.json') -PathType Leaf)) { throw "Run evidence is incomplete: $run" }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing product diff: $run" }
    $text = Get-Content -Raw -LiteralPath $path
    if ($text -match '(?i)\.experiment-skills|\.experiment-capability|\.experiment-bin|\.codex[\\/]+skills|\.agents[\\/]+skills|openspec[\\/]+changes|matspec[\\/]+') { throw "Treatment leak in product diff: $run" }
    [ordered]@{runId=$run;path="runs/$run/product-code.diff";bytes=(Get-Item -LiteralPath $path).Length;sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}
}
$report = Join-Path $Root 'reports\product-code-diff-manifest.json'
[IO.Directory]::CreateDirectory((Split-Path -Parent $report)) | Out-Null
[IO.File]::WriteAllText($report, (([ordered]@{schemaVersion=1;frozenAtUtc=[DateTime]::UtcNow.ToString('o');runs=@($rows)} | ConvertTo-Json -Depth 6) + "`n"), [Text.UTF8Encoding]::new($false))
"Frozen $($rows.Count) condition-neutral matrix product diffs."
