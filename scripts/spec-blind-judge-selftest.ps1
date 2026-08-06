[CmdletBinding()]
param(
    [string]$Campaign = (Join-Path $PSScriptRoot '..\campaigns\prometheus-utf8-negotiation-spec-quality-v2')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$campaignRoot = [IO.Path]::GetFullPath($Campaign)
$summaryPath = Join-Path $campaignRoot 'summary.json'
$mappingPath = Join-Path $campaignRoot 'state\private-blind-map.json'
$schemaPath = Join-Path $PSScriptRoot '..\evaluation\spec-quality\judge-output.schema.json'
$runnerPath = Join-Path $PSScriptRoot 'run-spec-blind-judge.ps1'

$null = [scriptblock]::Create((Get-Content -Raw -LiteralPath $runnerPath))
$null = Get-Content -Raw -LiteralPath $schemaPath | ConvertFrom-Json
$summary = Get-Content -Raw -LiteralPath $summaryPath | ConvertFrom-Json
$mapping = Get-Content -Raw -LiteralPath $mappingPath | ConvertFrom-Json

if (@($mapping.candidates).Count -ne 2) { throw 'Expected exactly two anonymous candidates.' }
if (@($mapping.candidates.condition | Sort-Object -Unique) -join ',' -ne 'delta,original') {
    throw 'Blind mapping does not contain exactly original and delta.'
}

$expected = [ordered]@{
    'Ground-truth behavioral coverage' = 30
    'Decision completeness and ambiguity closure' = 20
    'End-to-end seam propagation' = 20
    'Compatibility and failure safety' = 15
    'Verifiability' = 10
    'Implementation independence and information discipline' = 5
}
$resultFiles = @(Get-ChildItem -LiteralPath (Join-Path $campaignRoot 'results') -Recurse -Filter 'judge.final.json' -File)
if ($resultFiles.Count -ne 4) { throw "Expected four judge results, found $($resultFiles.Count)." }

$scores = @{}
foreach ($condition in @('original', 'delta')) { $scores[$condition] = [Collections.Generic.List[int]]::new() }
foreach ($file in $resultFiles) {
    $value = Get-Content -Raw -LiteralPath $file.FullName | ConvertFrom-Json
    $sum = 0
    foreach ($dimension in @($value.dimensions)) {
        $name = [string]$dimension.name
        if (-not $expected.Contains($name)) { throw "Unknown dimension '$name'." }
        if ([int]$dimension.maxScore -ne [int]$expected[$name]) { throw "Wrong max for '$name'." }
        $sum += [int]$dimension.score
    }
    if ($sum -ne [int]$value.totalScore) { throw "Score sum mismatch in $($file.FullName)." }
    $condition = [string]@($mapping.candidates | Where-Object candidate -eq ([string]$value.candidate))[0].condition
    $scores[$condition].Add([int]$value.totalScore)
}

foreach ($condition in @('original', 'delta')) {
    $expectedMean = [double]@($summary.groups | Where-Object condition -eq $condition)[0].meanScore
    $actualMean = [math]::Round((($scores[$condition] | Measure-Object -Average).Average), 2)
    if ($actualMean -ne $expectedMean) { throw "$condition mean mismatch: $actualMean != $expectedMean" }
}

'spec blind judge self-test passed'
