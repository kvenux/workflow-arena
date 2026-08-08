[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$taskRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$workspace = [IO.Path]::GetFullPath((Join-Path $taskRoot '..\..\..'))
$denseTask = Get-Content -Raw -LiteralPath (Join-Path $taskRoot 'task-dense-spec-v1.json') | ConvertFrom-Json
$baseTask = Get-Content -Raw -LiteralPath (Join-Path $taskRoot 'task.json') | ConvertFrom-Json
$experiment = Get-Content -Raw -LiteralPath (Join-Path $workspace 'experiments\matrixspec-dense-spec-8task-v3\axum-custom-executor.json') | ConvertFrom-Json
$verifyText = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'verify.ps1')

Assert-True ([string]$denseTask.source.commit -eq [string]$baseTask.source.commit) 'Dense task source pin differs from the base task.'
Assert-True ([string]$denseTask.baseline.commit -eq [string]$baseTask.baseline.commit) 'Dense task baseline pin differs from the base task.'
Assert-True ([string]$denseTask.reference.commit -eq [string]$baseTask.reference.commit) 'Dense task reference commit differs from the base task.'
Assert-True ([string]$denseTask.reference.tree -eq [string]$baseTask.reference.tree) 'Dense task reference tree differs from the base task.'

$focusedTests = @($denseTask.validation.focusedTests)
Assert-True ($focusedTests.Count -eq 2) 'D7 qualification requires one public regression command and one hidden acceptance command.'
Assert-True ($focusedTests[0] -eq 'cargo test --locked --offline -p axum --features http2 serve::tests') 'D7 public regression command changed unexpectedly.'
Assert-True ($focusedTests[1] -match 'axum-custom-executor/hooks/verify\.ps1') 'D7 hidden acceptance hook is not wired into Freeze.'
Assert-True ($verifyText -match 'cargo test --locked --offline -p axum --test sdd_custom_executor_hidden') 'D7 hidden acceptance must stay offline and lockfile-pinned.'
Assert-True ($verifyText -match '(?s)finally\s*\{.*Remove-Item') 'D7 hidden acceptance must remove its injected test in finally.'

Assert-True ([int]$experiment.replicates -eq 3) 'D7 qualification requires exactly three replicates.'
$runIds = foreach ($arm in @($experiment.arms)) {
    foreach ($replicate in 1..([int]$experiment.replicates)) {
        ([string]$arm.runIdPattern).Replace('{replicate}', [string]$replicate)
    }
}
Assert-True (@($runIds).Count -eq 6) 'D7 L0/L1 plan must contain six runs.'
Assert-True (@($runIds | Sort-Object -Unique).Count -eq 6) 'D7 run identifiers must be unique.'

[pscustomobject]@{
    task = [string]$denseTask.id
    focusedTests = $focusedTests.Count
    replicates = [int]$experiment.replicates
    runs = @($runIds).Count
    status = 'passed'
}
