[CmdletBinding()]
param(
    [switch]$LocalBaselinesOnly,
    [switch]$SkipRuntimeSetup,
    [switch]$SkipTaskDependencyFetch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $workspace 'scripts\baseline-sync.ps1')
. (Join-Path $workspace 'engine\platform.ps1')

function Invoke-Git([string[]]$Arguments) {
    $output = @(& git @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "git failed: git $($Arguments -join ' ')`n$($output -join [Environment]::NewLine)"
    }
    $output
}

function Resolve-RepositoryUrl([string]$Repository) {
    if ($Repository -match '^https://') { return $Repository }
    if ($Repository -match '^[^/]+/[^/]+$') { return "https://github.com/$Repository.git" }
    throw "Repository must be an HTTPS Git URL or a GitHub owner/name pair: $Repository"
}

function Set-PinnedCheckout([string]$Repository, [string]$Path, [string]$Commit) {
    $target = [IO.Path]::GetFullPath((Join-Path $workspace $Path))
    $repositoryUrl = Resolve-RepositoryUrl $Repository
    if (Test-Path -LiteralPath $target) {
        if (-not (Test-Path -LiteralPath (Join-Path $target '.git'))) {
            throw "Checkout path is not a Git repository: $target"
        }
        if (@(& git -C $target status --porcelain 2>$null).Count) {
            throw "Refusing to change dirty checkout: $target"
        }
    }
    else {
        [IO.Directory]::CreateDirectory($target) | Out-Null
        Invoke-Git @('-C', $target, 'init', '--quiet') | Out-Null
    }

    $origin = (& git -C $target remote get-url origin 2>$null | Out-String).Trim()
    if (-not $origin) {
        Invoke-Git @('-C', $target, 'remote', 'add', 'origin', $repositoryUrl) | Out-Null
    }
    elseif ($origin -ne $repositoryUrl) {
        Invoke-Git @('-C', $target, 'remote', 'set-url', 'origin', $repositoryUrl) | Out-Null
    }

    $head = (& git -C $target rev-parse HEAD 2>$null | Out-String).Trim()
    if ($head -ne $Commit) {
        Invoke-Git @('-C', $target, 'fetch', '--quiet', '--depth=1', 'origin', $Commit) | Out-Null
        Invoke-Git @('-C', $target, 'checkout', '--quiet', '--detach', 'FETCH_HEAD') | Out-Null
    }
    $head = (& git -C $target rev-parse HEAD 2>$null | Out-String).Trim()
    if ($head -ne $Commit) { throw "Checkout mismatch at $target`: expected $Commit, got $head" }
}

$tasksById = @{}
$experimentRoot = Join-Path $workspace 'opencode\experiments'
foreach ($manifestPath in @(Get-ChildItem -LiteralPath $experimentRoot -Filter '*.json' -File)) {
    $manifest = Get-Content -Raw -LiteralPath $manifestPath.FullName | ConvertFrom-Json
    $relativeTaskPath = ([string]$manifest.taskPack) -replace '^\.\./\.\./', ''
    $taskPath = Join-Path $workspace $relativeTaskPath
    $task = Get-Content -Raw -LiteralPath $taskPath | ConvertFrom-Json
    $tasksById[[string]$task.id] = $task
}

$baselineResults = @()
foreach ($task in @($tasksById.Values | Sort-Object id)) {
    if (-not $LocalBaselinesOnly) {
        Set-PinnedCheckout ([string]$task.repository) ([string]$task.source.checkout) ([string]$task.source.commit)
    }
    $source = Join-Path $workspace ([string]$task.source.checkout)
    $baseline = Join-Path $workspace ([string]$task.baseline.checkout)
    $baselineResults += Sync-IsolatedBaselineFromLocalSource `
        -Source $source `
        -Baseline $baseline `
        -Commit ([string]$task.baseline.commit)
}

if ($LocalBaselinesOnly) {
    return [pscustomobject]@{
        ready = $true
        baselines = $baselineResults.Count
        baselineTransport = 'local'
        networkAcquisition = $false
    }
}

$capabilityPath = Join-Path $workspace 'packs\capabilities\superpowers-6.1.1\capability.json'
$capability = Get-Content -Raw -LiteralPath $capabilityPath | ConvertFrom-Json
Set-PinnedCheckout `
    ([string]$capability.source.repository) `
    ([string]$capability.source.checkout) `
    ([string]$capability.source.commit)

$runtimePack = Join-Path $workspace 'opencode\runtime'
$runtime = Join-Path $workspace 'opencode\.runtime'
$executable = Join-Path $runtime $(if ($IsWindows) { 'node_modules/.bin/opencode.cmd' } else { 'node_modules/.bin/opencode' })
if (-not $SkipRuntimeSetup -and -not (Test-Path -LiteralPath $executable -PathType Leaf)) {
    [IO.Directory]::CreateDirectory($runtime) | Out-Null
    Copy-Item -Path (Join-Path $runtimePack 'package*.json') -Destination $runtime -Force
    & npm ci --prefix $runtime --ignore-scripts=false --no-audit --no-fund
    if ($LASTEXITCODE -ne 0) { throw 'OpenCode runtime installation failed.' }
}
if (-not $SkipRuntimeSetup) {
    if ((& $executable --version | Out-String).Trim() -ne '1.18.9') {
        throw 'OpenCode runtime version mismatch.'
    }

    $sqlRuntime = Join-Path $workspace 'opencode\.cache\sqlmodel-runtime'
    $sqlPython = Get-ArenaVenvPython $sqlRuntime
    if (-not (Test-Path -LiteralPath $sqlPython -PathType Leaf)) {
        & uv venv --python 3.11 $sqlRuntime
        if ($LASTEXITCODE -ne 0) { throw 'SQLModel Python runtime creation failed.' }
        & uv pip sync `
            --python $sqlPython `
            (Join-Path $workspace 'packs\tasks\sqlmodel-field-constraints\runtime-lock.txt')
        if ($LASTEXITCODE -ne 0) { throw 'SQLModel Python runtime synchronization failed.' }
    }
}

if (-not $SkipTaskDependencyFetch) {
    $axumManifest = Join-Path $workspace 'baselines\axum-custom-executor\Cargo.toml'
    & cargo fetch --locked --manifest-path $axumManifest
    if ($LASTEXITCODE -ne 0) { throw 'Axum dependency prefetch failed.' }
}

[pscustomobject]@{
    ready = $true
    agent = 'opencode'
    version = '1.18.9'
    model = 'zai-coding-plan/glm-5.2'
    baselines = $baselineResults.Count
    baselineTransport = 'local'
}
