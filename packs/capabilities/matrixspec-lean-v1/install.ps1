[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Worktree,
    [Parameter(Mandatory)][string]$Treatment,
    [string]$WorkspaceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path,
    [switch]$ValidateOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $WorkspaceRoot 'engine/platform.ps1')

$manifest = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'capability.json') | ConvertFrom-Json
$treatmentConfig = $manifest.treatments.PSObject.Properties[$Treatment]
if ($null -eq $treatmentConfig) { throw "Unknown MatrixSpec Lean treatment: $Treatment" }

$sourceRoot = [IO.Path]::GetFullPath((Join-Path $WorkspaceRoot ([string]$manifest.source.checkout)))
if (-not (Test-Path -LiteralPath $sourceRoot -PathType Container)) { throw "Missing MatrixSpec Lean source: $sourceRoot" }
$head = (& git -C $sourceRoot rev-parse HEAD 2>$null | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $head -ne [string]$manifest.source.commit) { throw "MatrixSpec Lean source HEAD mismatch: $head" }
if (@(& git -C $sourceRoot status --porcelain 2>$null).Count) { throw "MatrixSpec Lean source is dirty: $sourceRoot" }
foreach ($required in @('bin\matspec.js','package-lock.json','node_modules\yaml\package.json','workflow-packs\matspec\workflow.lean.yaml')) {
    if (-not (Test-Path -LiteralPath (Join-Path $sourceRoot $required))) { throw "MatrixSpec Lean runtime input is missing: $required" }
}

$overlayInputs = @()
foreach ($overlay in @($manifest.overlays)) {
    $sourceRelative = ([string]$overlay.source).Replace('\','/')
    $destinationRelative = ([string]$overlay.destination).Replace('\','/')
    if ([IO.Path]::IsPathRooted($sourceRelative) -or @($sourceRelative -split '/' | Where-Object { $_ -in @('','..') }).Count) {
        throw "Unsafe MatrixSpec Lean overlay source: $sourceRelative"
    }
    if ([IO.Path]::IsPathRooted($destinationRelative) -or @($destinationRelative -split '/' | Where-Object { $_ -in @('','..') }).Count) {
        throw "Unsafe MatrixSpec Lean overlay destination: $destinationRelative"
    }
    $overlaySource = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $sourceRelative))
    if (-not (Test-Path -LiteralPath $overlaySource -PathType Leaf)) { throw "Missing MatrixSpec Lean overlay: $sourceRelative" }
    $overlayInputs += [pscustomobject]@{
        source=$sourceRelative;destination=$destinationRelative;path=$overlaySource
        sha256=(Get-FileHash -LiteralPath $overlaySource -Algorithm SHA256).Hash.ToLowerInvariant()
    }
}
$requiredOverlayDestinations = @('.matspec-cli/workflows/project.yaml','matspec/templates/delta-spec.md','.agents/skills/matspec/scripts/validate-lean-change-spec.ps1')
if (($overlayInputs.destination | Sort-Object -CaseSensitive | ConvertTo-Json -Compress) -ne
    ($requiredOverlayDestinations | Sort-Object -CaseSensitive | ConvertTo-Json -Compress)) {
    throw 'MatrixSpec Lean capability must install exactly the workflow, Change Spec, and Spec self-check overlays.'
}

$result = [ordered]@{
    valid = $true
    capability = [string]$manifest.id
    treatment = $Treatment
    profile = [string]$treatmentConfig.Value.profile
    sourceCommit = $head
    version = [string]$manifest.source.version
    overlays = @($overlayInputs | ForEach-Object { [ordered]@{source=$_.source;destination=$_.destination;sha256=$_.sha256} })
    validateOnly = $ValidateOnly.IsPresent
}
if ($ValidateOnly) { return [pscustomobject]$result }

$worktreeRoot = [IO.Path]::GetFullPath($Worktree)
if (-not (Test-Path -LiteralPath $worktreeRoot -PathType Container)) { throw "Missing candidate worktree: $worktreeRoot" }
$gitignorePath = Join-Path $worktreeRoot '.gitignore'
$gitignoreBefore = if (Test-Path -LiteralPath $gitignorePath) { [IO.File]::ReadAllBytes($gitignorePath) } else { $null }

$previous = @{ MATSPEC_LANG=$env:MATSPEC_LANG; MATSPEC_NPM_REGISTRY=$env:MATSPEC_NPM_REGISTRY; MATSPEC_NO_REPORT=$env:MATSPEC_NO_REPORT }
try {
    $env:MATSPEC_LANG = 'en'
    $env:MATSPEC_NPM_REGISTRY = 'http://127.0.0.1:9'
    $env:MATSPEC_NO_REPORT = '1'
    $output = & node (Join-Path $sourceRoot 'bin\matspec.js') --path $worktreeRoot init --integration codex --lang en --no-template-update --json 2>&1
    if ($LASTEXITCODE -ne 0) { throw "MatrixSpec Lean init failed: $($output -join [Environment]::NewLine)" }
}
finally {
    foreach ($key in $previous.Keys) {
        if ($null -eq $previous[$key]) { Remove-Item -LiteralPath "env:$key" -ErrorAction SilentlyContinue }
        else { Set-Item -LiteralPath "env:$key" -Value $previous[$key] }
    }
}

if ($null -eq $gitignoreBefore) {
    if (Test-Path -LiteralPath $gitignorePath) { Remove-Item -LiteralPath $gitignorePath }
}
else { [IO.File]::WriteAllBytes($gitignorePath, $gitignoreBefore) }

$overlayRecords = @()
foreach ($overlay in $overlayInputs) {
    $overlayDestination = [IO.Path]::GetFullPath((Join-Path $worktreeRoot $overlay.destination))
    [IO.Directory]::CreateDirectory((Split-Path -Parent $overlayDestination)) | Out-Null
    Copy-Item -LiteralPath $overlay.path -Destination $overlayDestination -Force
    $sourceSha256 = [string]$overlay.sha256
    $destinationSha256 = (Get-FileHash -LiteralPath $overlayDestination -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($sourceSha256 -ne $destinationSha256) { throw "MatrixSpec Lean overlay copy mismatch: $($overlay.destination)" }
    $overlayRecords += [ordered]@{
        source=[string]$overlay.source;destination=[string]$overlay.destination;sha256=$sourceSha256
    }
}

$binRoot = Join-Path $worktreeRoot '.experiment-bin'
New-ArenaCommandWrapper -Directory $binRoot -Name 'matspec' -Executable (Get-Command node -ErrorAction Stop).Source -PrefixArguments @((Join-Path $sourceRoot 'bin/matspec.js'),'--path',$worktreeRoot) | Out-Null

$entrySkill = Join-Path $worktreeRoot '.agents\skills\matspec\SKILL.md'
if (-not (Test-Path -LiteralPath $entrySkill -PathType Leaf)) { throw 'MatrixSpec Codex entry skill was not installed.' }

$excludePath = (& git -C $worktreeRoot rev-parse --path-format=absolute --git-path info/exclude 2>$null | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or -not $excludePath) { throw 'Could not resolve candidate Git exclude file.' }
if (-not (Test-Path -LiteralPath $excludePath)) { New-Item -ItemType File -Force -Path $excludePath | Out-Null }
foreach ($entry in @('/.agents/','/.experiment-bin/','/.experiment-capability.json','/.matspec-cli/','/matspec/')) {
    if ($entry -notin @(Get-Content -LiteralPath $excludePath -ErrorAction SilentlyContinue)) {
        Add-Content -LiteralPath $excludePath -Value $entry -Encoding utf8NoBOM
    }
}

$record = [ordered]@{
    schemaVersion = 1
    capability = [string]$manifest.id
    treatment = $Treatment
    profile = [string]$treatmentConfig.Value.profile
    sourceCommit = $head
    version = [string]$manifest.source.version
    packageLockSha256 = (Get-FileHash -LiteralPath (Join-Path $sourceRoot 'package-lock.json') -Algorithm SHA256).Hash.ToLowerInvariant()
    entrySkillSha256 = (Get-FileHash -LiteralPath $entrySkill -Algorithm SHA256).Hash.ToLowerInvariant()
    overlays = @($overlayRecords)
    installedAtUtc = [DateTime]::UtcNow.ToString('o')
}
[IO.File]::WriteAllText((Join-Path $worktreeRoot '.experiment-capability.json'), (($record | ConvertTo-Json -Depth 5) + "`n"), [Text.UTF8Encoding]::new($false))
[pscustomobject]$result
