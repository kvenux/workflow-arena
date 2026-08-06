[CmdletBinding()]
param(
    [ValidateSet('Validate','Plan','Prepare','Run','Freeze','Audit','Judge','Summarize','All')]
    [string]$Action = 'Validate',
    [switch]$DryRun,
    [ValidateRange(1,8)]
    [int]$MaxParallelTasks = 4
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$experimentRoot = Join-Path $workspace 'experiments\matrixspec-dense-spec-8task-v2'
$invokeExperiment = Join-Path $workspace 'engine\invoke-experiment.ps1'
$stateRoot = Join-Path $workspace 'state\framework\matrixspec-dense-spec-8task-v2'
$logRoot = Join-Path $stateRoot 'logs'
$statusPath = Join-Path $stateRoot 'set-status.json'
$manifests = @(Get-ChildItem -LiteralPath $experimentRoot -Filter '*.json' -File | Sort-Object Name | Select-Object -ExpandProperty FullName)

if ($manifests.Count -ne 8) {
    throw "Expected exactly eight experiment manifests in $experimentRoot; found $($manifests.Count)."
}

New-Item -ItemType Directory -Path $logRoot -Force | Out-Null
$startedAt = [DateTime]::UtcNow
$isDryRun = [bool]$DryRun

$results = @($manifests | ForEach-Object -ThrottleLimit $MaxParallelTasks -Parallel {
    $manifest = $_
    $name = [IO.Path]::GetFileNameWithoutExtension($manifest)
    $logPath = Join-Path $using:logRoot "$name.log"
    $started = [DateTime]::UtcNow
    $arguments = @('-NoProfile','-File',$using:invokeExperiment,'-Experiment',$manifest,'-Action',$using:Action)
    if ($using:isDryRun) { $arguments += '-DryRun' }
    $output = @(& pwsh @arguments 2>&1)
    $exitCode = $LASTEXITCODE
    $output | Set-Content -LiteralPath $logPath -Encoding utf8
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
    throw "$($status.failed) experiment(s) failed; see $statusPath and $logRoot."
}

[pscustomobject]@{
    action = $Action
    dryRun = [bool]$DryRun
    experiments = $results.Count
    status = 'complete'
    statusPath = $statusPath
}
