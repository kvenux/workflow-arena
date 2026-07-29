[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string]$Baseline = (Join-Path (Split-Path -Parent (Split-Path -Parent $Root)) 'campaigns\forced-bootstrap-v9\fixtures\cli-baseline'),
    [string]$AuthSource = (Join-Path $env:USERPROFILE '.codex\auth.json')
)

$ErrorActionPreference = 'Stop'
$config = Get-Content -Raw -LiteralPath (Join-Path $Root 'experiment.json') | ConvertFrom-Json
$expected = (& git -C $Baseline rev-parse HEAD).Trim()
if (-not $expected) { throw "Frozen baseline is unavailable: $Baseline" }
if ([int](& git -C $Baseline rev-list --count HEAD) -ne 1) { throw 'Frozen baseline must have exactly one commit.' }
if (@(& git -C $Baseline remote).Count -ne 0) { throw 'Frozen baseline must have no remotes.' }
if (-not (Test-Path -LiteralPath $AuthSource -PathType Leaf)) { throw "Codex auth is unavailable: $AuthSource" }

foreach ($run in @($config.runIds)) {
    $run = [string]$run
    $base = Join-Path $Root "state\run-bases\$run"
    $worktree = Join-Path $Root "runs\worktrees\$run"
    $evidence = Join-Path $Root "runs\$run"
    $candidateHome = Join-Path $Root "state\codex-homes\$run\candidate"
    $operatorHome = Join-Path $Root "state\codex-homes\$run\operator"
    New-Item -ItemType Directory -Force -Path $evidence,$candidateHome,$operatorHome | Out-Null

    if (-not (Test-Path -LiteralPath $base)) {
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $Baseline $base
        if ($LASTEXITCODE -ne 0) { throw "Could not clone isolated base for $run" }
        & git -C $base remote remove origin
        & git -C $base config core.autocrlf false
    }
    if ((& git -C $base rev-parse HEAD).Trim() -ne $expected) { throw "$run base is not frozen." }
    if ([int](& git -C $base rev-list --count HEAD) -ne 1) { throw "$run can see Git history." }
    if (@(& git -C $base remote).Count -ne 0) { throw "$run base has a remote." }

    if (-not (Test-Path -LiteralPath $worktree)) {
        & git -C $base worktree add -b $run $worktree $expected
        if ($LASTEXITCODE -ne 0) { throw "Could not create worktree for $run" }
    }
    if ([int](& git -C $worktree rev-list --count HEAD) -ne 1) { throw "$run worktree can see Git history." }
    if (@(& git -C $worktree remote).Count -ne 0) { throw "$run worktree has a remote." }
    if (Test-Path -LiteralPath (Join-Path $worktree '.superpowers')) { throw "$run unexpectedly contains Superpowers." }

    foreach ($codexHomePath in $candidateHome,$operatorHome) {
        $auth = Join-Path $codexHomePath 'auth.json'
        if (-not (Test-Path -LiteralPath $auth)) { Copy-Item -LiteralPath $AuthSource -Destination $auth }
        $previous = $env:CODEX_HOME
        try {
            $env:CODEX_HOME = $codexHomePath
            $plugins = (& codex plugin list --json 2>&1 | Out-String) | ConvertFrom-Json
            if ($LASTEXITCODE -ne 0 -or @($plugins.installed).Count -ne 0) { throw "$run CODEX_HOME is not plugin-free." }
        }
        finally { $env:CODEX_HOME = $previous }
    }
}

[ordered]@{ baseline = $expected; runs = @($config.runIds); pluginFree = $true; historyCommits = 1; remotes = 0 } |
    ConvertTo-Json -Depth 3
