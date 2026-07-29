param(
    [Parameter(Mandatory)][string]$RunRoot,
    [Parameter(Mandatory)][ValidateSet('full', 'none')][string]$BaselineMode,
    [Parameter(Mandatory)][string]$Session
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resolvedRunRoot = [IO.Path]::GetFullPath($RunRoot)
$candidateHome = Join-Path $resolvedRunRoot 'codex-home'
$harness = 'C:\Users\kvenu\playground\MatrixSpec\scripts\psmux-codex-history-e2e.ps1'
$pwsh = (Get-Command pwsh -ErrorAction Stop).Source
$rawOutput = Join-Path $resolvedRunRoot 'harness.stdout.log'
$errorOutput = Join-Path $resolvedRunRoot 'harness.stderr.log'
$previousCodexHome = $env:CODEX_HOME

try {
    $env:CODEX_HOME = $candidateHome
    $arguments = @(
        '-NoLogo', '-NoProfile', '-File', $harness,
        '-SourceRepository', 'C:\Users\kvenu\playground\repos\echo',
        '-HistoricalCommit', 'dac56bceda4c9e799afc3cee2d4f137c8102db58',
        '-Model', 'gpt-5.6-terra',
        '-ReasoningEffort', 'high',
        '-Profile', 'standard',
        '-BaselineMode', $BaselineMode,
        '-ExperimentRoot', $resolvedRunRoot,
        '-Session', $Session,
        '-TimeoutSeconds', '1200',
        '-AllowDangerFullAccess',
        '-KeepArtifacts'
    )

    $outputLines = @(& $pwsh @arguments 2> $errorOutput)
    $exitCode = $LASTEXITCODE
    $outputLines | Set-Content -LiteralPath $rawOutput -Encoding utf8NoBOM
    if ($exitCode -ne 0) {
        throw "Historical E2E failed with exit code $exitCode. See harness.stderr.log."
    }

    $parsed = $null
    for ($index = 0; $index -lt $outputLines.Count; $index++) {
        $line = [string]$outputLines[$index]
        if (-not $line.TrimStart().StartsWith('{')) { continue }
        try {
            $candidate = (($outputLines[$index..($outputLines.Count - 1)] | ForEach-Object { [string]$_ }) -join "`n") | ConvertFrom-Json -Depth 100
            $parsed = $candidate
            break
        }
        catch { }
    }
    if ($null -eq $parsed) { throw 'Harness completed but did not emit a parseable JSON result.' }
    $parsed | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath (Join-Path $resolvedRunRoot 'result.json') -Encoding utf8NoBOM
    $parsed
}
finally {
    $env:CODEX_HOME = $previousCodexHome
}
