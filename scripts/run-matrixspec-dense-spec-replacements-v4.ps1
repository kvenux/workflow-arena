[CmdletBinding()]
param(
    [ValidateSet('Validate','Plan','Prepare','Run','Freeze','Audit','Judge','Summarize','All')]
    [string]$Action = 'Validate',
    [switch]$DryRun,
    [ValidateRange(1,4)]
    [int]$MaxParallelTasks = 4
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$invokeExperiment = Join-Path $workspace 'engine\invoke-experiment.ps1'
$stateRoot = Join-Path $workspace 'state\framework\matrixspec-dense-spec-replacements-v4'
$logRoot = Join-Path $stateRoot 'logs'
$statusPath = Join-Path $stateRoot 'set-status.json'
$relativeManifests = @(
    'experiments\matrixspec-dense-spec-bat-retry-v4\experiment.json'
    'experiments\matrixspec-dense-spec-cli-retry-v4\experiment.json'
    'experiments\matrixspec-dense-spec-eslint-retry-v4\experiment.json'
    'experiments\matrixspec-dense-spec-pytest-plugin-retry-v4\experiment.json'
)
$manifests = @($relativeManifests | ForEach-Object { Join-Path $workspace $_ })

foreach ($manifest in $manifests) {
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { throw "Missing replacement manifest: $manifest" }
}

New-Item -ItemType Directory -Path $logRoot -Force | Out-Null
$startedAt = [DateTime]::UtcNow
$isDryRun = [bool]$DryRun

$results = @($manifests | ForEach-Object -ThrottleLimit $MaxParallelTasks -Parallel {
    $manifest = $_
    $name = [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($manifest))
    $logPath = Join-Path $using:logRoot "$name.log"
    $started = [DateTime]::UtcNow
    $arguments = @('-NoProfile','-File',$using:invokeExperiment,'-Experiment',$manifest,'-Action',$using:Action)
    if ($using:isDryRun) { $arguments += '-DryRun' }
    & pwsh @arguments *> $logPath
    $exitCode = $LASTEXITCODE
    [pscustomobject]@{
        experiment = $name
        manifest = $manifest
        exitCode = $exitCode
        startedAtUtc = $started.ToString('o')
        endedAtUtc = [DateTime]::UtcNow.ToString('o')
        log = $logPath
    }
})

$status = [ordered]@{
    schemaVersion = 1
    action = $Action
    dryRun = [bool]$DryRun
    maxParallelTasks = $MaxParallelTasks
    startedAtUtc = $startedAt.ToString('o')
    endedAtUtc = [DateTime]::UtcNow.ToString('o')
    succeeded = @($results | Where-Object { $_.exitCode -eq 0 }).Count
    failed = @($results | Where-Object { $_.exitCode -ne 0 }).Count
    results = $results
}
$status | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $statusPath -Encoding utf8

if ($status.failed -gt 0) {
    throw "$($status.failed) replacement experiment(s) failed; see $statusPath and $logRoot."
}

[pscustomobject]@{
    action = $Action
    dryRun = [bool]$DryRun
    experiments = $results.Count
    status = 'complete'
    statusPath = $statusPath
}
