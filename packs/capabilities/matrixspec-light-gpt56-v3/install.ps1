[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Worktree,
    [Parameter(Mandatory)][string]$Treatment,
    [string]$WorkspaceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path,
    [switch]$ValidateOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$manifestPath = Join-Path $PSScriptRoot 'capability.json'
$manifest = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
$treatmentConfig = $manifest.treatments.PSObject.Properties[$Treatment]
if ($null -eq $treatmentConfig) { throw "Unknown MatrixSpec treatment: $Treatment" }

$sourceRoot = [IO.Path]::GetFullPath((Join-Path $WorkspaceRoot ([string]$manifest.source.checkout)))
if (-not (Test-Path -LiteralPath $sourceRoot -PathType Container)) { throw "Missing MatrixSpec source: $sourceRoot" }
$head = (& git -C $sourceRoot rev-parse HEAD 2>$null | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $head -ne [string]$manifest.source.commit) { throw "MatrixSpec source HEAD mismatch: $head" }
$trackedDirty = @(& git -C $sourceRoot status --porcelain --untracked-files=no 2>$null)
if ($trackedDirty.Count) { throw "MatrixSpec tracked source is dirty: $sourceRoot" }
foreach ($required in @('bin\matspec.js','package-lock.json','node_modules\yaml\package.json')) {
    if (-not (Test-Path -LiteralPath (Join-Path $sourceRoot $required))) { throw "MatrixSpec runtime input is missing: $required" }
}

$baselineMode = [string]$treatmentConfig.Value.baselineMode
$documentMode = [string]$treatmentConfig.Value.documentMode
$result = [ordered]@{
    valid = $true
    capability = [string]$manifest.id
    treatment = $Treatment
    baselineMode = $baselineMode
    documentMode = $documentMode
    profile = [string]$treatmentConfig.Value.profile
    sourceCommit = $head
    version = [string]$manifest.source.version
    validateOnly = $ValidateOnly.IsPresent
}
if ($ValidateOnly) { return [pscustomobject]$result }

$worktreeRoot = [IO.Path]::GetFullPath($Worktree).TrimEnd('\')
if (-not (Test-Path -LiteralPath $worktreeRoot -PathType Container)) { throw "Missing candidate worktree: $worktreeRoot" }
$gitignorePath = Join-Path $worktreeRoot '.gitignore'
$gitignoreBefore = if (Test-Path -LiteralPath $gitignorePath) { [IO.File]::ReadAllBytes($gitignorePath) } else { $null }

$previous = @{ MATSPEC_LANG=$env:MATSPEC_LANG; MATSPEC_NPM_REGISTRY=$env:MATSPEC_NPM_REGISTRY }
try {
    $env:MATSPEC_LANG = 'en'
    $env:MATSPEC_NPM_REGISTRY = 'http://127.0.0.1:9'
    $output = & node (Join-Path $sourceRoot 'bin\matspec.js') init $worktreeRoot --integration codex --lang en --json 2>&1
    if ($LASTEXITCODE -ne 0) { throw "MatrixSpec init failed: $($output -join [Environment]::NewLine)" }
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
else {
    [IO.File]::WriteAllBytes($gitignorePath, $gitignoreBefore)
}

$binRoot = Join-Path $worktreeRoot '.experiment-bin'
[IO.Directory]::CreateDirectory($binRoot) | Out-Null
$wrapper = "@echo off`r`nnode `"$((Join-Path $sourceRoot 'bin\matspec.js'))`" %*`r`n"
[IO.File]::WriteAllText((Join-Path $binRoot 'matspec.cmd'), $wrapper, [Text.ASCIIEncoding]::new())

$entrySkill = Join-Path $worktreeRoot '.agents\skills\matspec\SKILL.md'
if (-not (Test-Path -LiteralPath $entrySkill -PathType Leaf)) { throw 'MatrixSpec Codex entry skill was not installed.' }

$excludePath = (& git -C $worktreeRoot rev-parse --path-format=absolute --git-path info/exclude 2>$null | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or -not $excludePath) { throw 'Could not resolve candidate Git exclude file.' }
if (-not (Test-Path -LiteralPath $excludePath)) { New-Item -ItemType File -Force -Path $excludePath | Out-Null }
foreach ($entry in @('/.agents/','/.experiment-bin/','/.experiment-capability.json','/.matspec-cli/','/matspec/')) {
    if (@(Get-Content -LiteralPath $excludePath | Where-Object { $_ -eq $entry }).Count -eq 0) {
        $entry | Add-Content -LiteralPath $excludePath -Encoding utf8NoBOM
    }
}

$record = [ordered]@{
    schemaVersion = 1
    capability = [string]$manifest.id
    treatment = $Treatment
    baselineMode = $baselineMode
    documentMode = $documentMode
    profile = [string]$treatmentConfig.Value.profile
    sourceCommit = $head
    version = [string]$manifest.source.version
    packageLockSha256 = (Get-FileHash -LiteralPath (Join-Path $sourceRoot 'package-lock.json') -Algorithm SHA256).Hash.ToLowerInvariant()
    entrySkillSha256 = (Get-FileHash -LiteralPath $entrySkill -Algorithm SHA256).Hash.ToLowerInvariant()
    installedAtUtc = [DateTime]::UtcNow.ToString('o')
}
[IO.File]::WriteAllText((Join-Path $worktreeRoot '.experiment-capability.json'), (($record | ConvertTo-Json -Depth 5) + "`n"), [Text.UTF8Encoding]::new($false))
[pscustomobject]$result
