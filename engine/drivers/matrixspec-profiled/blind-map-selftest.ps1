Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'harness.ps1')

$root = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path '.scratch\blind-map-selftest'
if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
[IO.Directory]::CreateDirectory((Join-Path $root 'state')) | Out-Null

try {
    Write-MatrixJson (Join-Path $root 'state\blind-map.json') ([ordered]@{
        schemaVersion = 1
        generatedAtUtc = '2026-01-01T00:00:00Z'
        candidates = [ordered]@{ candidate = 'Candidate-A'; runId = 'run-r1' }
    })
    $context = [pscustomobject]@{
        campaign = $root
        plan = [pscustomobject]@{ rows = @(
            [pscustomobject]@{ runId = 'run-r1' }
            [pscustomobject]@{ runId = 'run-r2' }
            [pscustomobject]@{ runId = 'run-r3' }
        ) }
    }
    $map = Get-MatrixBlindMap $context
    $entries = @($map.candidates)
    if ($entries.Count -ne 3) { throw "Expected three blind-map entries, got $($entries.Count)." }
    if ([string]$entries[0].candidate -ne 'Candidate-A' -or [string]$entries[0].runId -ne 'run-r1') {
        throw 'Existing blind-map entry was not preserved.'
    }
    if (@($entries | Select-Object -ExpandProperty runId | Sort-Object) -join ',' -ne 'run-r1,run-r2,run-r3') {
        throw 'New run ids were not appended exactly once.'
    }
    $second = Get-MatrixBlindMap $context
    if (@($second.candidates).Count -ne 3) { throw 'Blind-map extension is not idempotent.' }
    'matrixspec blind-map self-test passed'
}
finally {
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
