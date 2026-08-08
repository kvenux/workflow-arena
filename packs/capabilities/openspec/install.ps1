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
if ($null -eq $treatmentConfig) { throw "Unknown OpenSpec treatment: $Treatment" }
$sourceRoot = [IO.Path]::GetFullPath((Join-Path $WorkspaceRoot ([string]$manifest.source.checkout)))
$head = (& git -C $sourceRoot rev-parse HEAD 2>$null | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $head -ne [string]$manifest.source.commit) { throw "OpenSpec source HEAD mismatch: $head" }
$cli = Join-Path $sourceRoot 'bin\openspec.js'
if (-not (Test-Path -LiteralPath (Join-Path $sourceRoot 'dist') -PathType Container)) { throw 'Pinned OpenSpec CLI is not built.' }
if ($ValidateOnly) {
    [pscustomobject]@{valid=$true;capability=$manifest.id;treatment=$Treatment;sourceCommit=$head;version=$manifest.source.version}
    return
}

$worktreeRoot = [IO.Path]::GetFullPath($Worktree)
$runtimeHome = Join-Path $worktreeRoot '.openspec-runtime'
$previous = @{APPDATA=$env:APPDATA;LOCALAPPDATA=$env:LOCALAPPDATA;OPENSPEC_TELEMETRY=$env:OPENSPEC_TELEMETRY}
try {
    $env:APPDATA=$runtimeHome; $env:LOCALAPPDATA=$runtimeHome; $env:OPENSPEC_TELEMETRY='0'
    & node $cli init $worktreeRoot --tools ([string]$treatmentConfig.Value.tool) --profile ([string]$treatmentConfig.Value.profile) --force
    if ($LASTEXITCODE -ne 0) { throw "OpenSpec init failed with exit code $LASTEXITCODE." }
}
finally {
    foreach ($key in $previous.Keys) {
        if ($null -eq $previous[$key]) { Remove-Item -LiteralPath "env:$key" -ErrorAction SilentlyContinue }
        else { Set-Item -LiteralPath "env:$key" -Value $previous[$key] }
    }
}
$skillsRoot = Join-Path $worktreeRoot '.codex\skills'
$actual = @(Get-ChildItem -LiteralPath $skillsRoot -Directory -Filter 'openspec-*' | Select-Object -ExpandProperty Name | Sort-Object)
$expected = @($treatmentConfig.Value.installedSkills | Sort-Object)
if (($actual -join ',') -ne ($expected -join ',')) { throw "OpenSpec skill set mismatch: $($actual -join ',')." }
$record = [ordered]@{capability=$manifest.id;treatment=$Treatment;sourceCommit=$head;version=$manifest.source.version;installedSkills=$actual;installedAtUtc=[DateTime]::UtcNow.ToString('o')}
$record | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $worktreeRoot '.experiment-capability.json') -Encoding utf8NoBOM
[pscustomobject]@{valid=$true;capability=$manifest.id;treatment=$Treatment;sourceCommit=$head;version=$manifest.source.version;skills=$actual}
