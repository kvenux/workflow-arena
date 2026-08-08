[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$taskRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$workspace = [IO.Path]::GetFullPath((Join-Path $taskRoot '..\..\..'))
$baseTask = Get-Content -Raw -LiteralPath (Join-Path $taskRoot 'task.json') | ConvertFrom-Json
$denseTask = Get-Content -Raw -LiteralPath (Join-Path $taskRoot 'task-dense-spec-v1.json') | ConvertFrom-Json
$experiment = Get-Content -Raw -LiteralPath (Join-Path $workspace 'experiments\matrixspec-dense-spec-8task-v3\sqlmodel-field-constraints.json') | ConvertFrom-Json
$verifyText = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'verify.ps1')

Assert-True ([string]$denseTask.source.commit -eq [string]$baseTask.source.commit) 'Dense task source pin differs from the base task.'
Assert-True ([string]$denseTask.baseline.commit -eq [string]$baseTask.baseline.commit) 'Dense task baseline pin differs from the base task.'
Assert-True ([string]$denseTask.reference.commit -eq [string]$baseTask.reference.commit) 'Dense task reference commit differs from the base task.'
Assert-True ([string]$denseTask.reference.tree -eq [string]$baseTask.reference.tree) 'Dense task reference tree differs from the base task.'

foreach ($task in @($baseTask, $denseTask)) {
    $paths = @($task.validation.productDiffPaths | ForEach-Object { ([string]$_).TrimEnd('/', '\') })
    Assert-True ($paths -contains 'sqlmodel/main.py') 'D6 product diff must include the implementation module.'
    Assert-True ($paths -contains 'tests') 'D6 product diff must include Candidate-named regression tests.'
    $candidateTest = 'tests/test_candidate_regression.py'
    $covered = @($paths | Where-Object { $candidateTest -eq $_ -or $candidateTest.StartsWith("$_/", [StringComparison]::Ordinal) }).Count -gt 0
    Assert-True $covered 'D6 product diff excludes a valid Candidate-named regression test.'
}

Assert-True ($verifyText -match 'pytest -q') 'D6 hidden acceptance no longer invokes pytest.'
Assert-True ($verifyText -match '(?s)finally\s*\{.*Remove-Item') 'D6 hidden acceptance must remove its injected test in finally.'
Assert-True ([int]$experiment.replicates -eq 3) 'D6 qualification requires exactly three replicates.'
$runIds = foreach ($arm in @($experiment.arms)) {
    foreach ($replicate in 1..([int]$experiment.replicates)) {
        ([string]$arm.runIdPattern).Replace('{replicate}', [string]$replicate)
    }
}
Assert-True (@($runIds).Count -eq 6) 'D6 L0/L1 plan must contain six runs.'
Assert-True (@($runIds | Sort-Object -Unique).Count -eq 6) 'D6 run identifiers must be unique.'

[pscustomobject]@{
    task = [string]$denseTask.id
    productDiffPaths = @($denseTask.validation.productDiffPaths)
    replicates = [int]$experiment.replicates
    runs = @($runIds).Count
    status = 'passed'
}
