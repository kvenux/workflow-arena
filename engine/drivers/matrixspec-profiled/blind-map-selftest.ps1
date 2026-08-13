Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'harness.ps1')

function Assert-Throws([scriptblock]$Action,[string]$Message) {
    $threw = $false
    try { & $Action } catch { $threw = $true }
    if (-not $threw) { throw $Message }
}

function Write-JudgeCampaignAssets([string]$Campaign,[string]$ExperimentId) {
    foreach ($directory in @($Campaign,(Join-Path $Campaign 'ground-truth'),(Join-Path $Campaign 'evaluation'))) {
        [IO.Directory]::CreateDirectory($directory) | Out-Null
    }
    Write-MatrixText (Join-Path $Campaign 'task.md') "# Task`n"
    Write-MatrixText (Join-Path $Campaign 'ground-truth/contract.md') "# Contract`n"
    Write-MatrixText (Join-Path $Campaign 'ground-truth/rubric.md') "# Rubric`n"
    Write-MatrixText (Join-Path $Campaign 'evaluation/judge-prompt.md') "# Judge`n"
    Write-MatrixText (Join-Path $Campaign 'evaluation/judge-output.schema.json') "{}`n"
    Write-MatrixText (Join-Path $Campaign 'pricing.json') "{}`n"
    Write-MatrixJson (Join-Path $Campaign 'experiment.json') ([ordered]@{schemaVersion=1;id=$ExperimentId;model='model';reasoningEffort='high'})
}

function Write-FrozenJudgeRun([string]$Campaign,[string]$RunId,[string]$Status,[string]$Diff) {
    $evidence = Join-Path $Campaign "runs/$RunId"
    [IO.Directory]::CreateDirectory($evidence) | Out-Null
    Write-MatrixJson (Join-Path $evidence 'state.json') ([ordered]@{status=$Status;runId=$RunId;arm='LN';treatment='lean';profile='lean'})
    Write-MatrixText (Join-Path $evidence 'product-code.diff') $Diff
    Write-MatrixText (Join-Path $evidence 'tests.log') "EXIT_CODE: 0`n"
    Write-MatrixEvidenceManifest $evidence
    $evidence
}

function New-JudgeContext([string]$Workspace,[string]$Campaign,[string]$ExperimentId,[string[]]$RunIds) {
    [pscustomobject]@{
        workspace=$Workspace;campaign=$Campaign
        experiment=[pscustomobject]@{id=$ExperimentId;driverConfig=[pscustomobject]@{judgeReplicates=2}}
        plan=[pscustomobject]@{rows=@($RunIds | ForEach-Object { [pscustomobject]@{runId=$_;arm='LN';treatment='lean';factors=[pscustomobject]@{profile='lean';baselineMode='none'} } })}
        task=[pscustomobject]@{baseline=[pscustomobject]@{checkout='baseline'};validation=[pscustomobject]@{judgeContextPaths=@()}}
    }
}

$workspace = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path '.scratch\blind-map-selftest'
if (Test-Path -LiteralPath $workspace) { Remove-Item -LiteralPath $workspace -Recurse -Force }
[IO.Directory]::CreateDirectory((Join-Path $workspace 'campaigns')) | Out-Null
[IO.Directory]::CreateDirectory((Join-Path $workspace 'baseline')) | Out-Null

try {
    $defaultCampaign = Join-Path $workspace 'campaigns/default'
    Write-JudgeCampaignAssets $defaultCampaign 'default'
    foreach ($runId in @('run-r1','run-r2','run-r3')) { $null = Write-FrozenJudgeRun $defaultCampaign $runId 'completed' "diff-$runId`n" }
    $defaultContext = New-JudgeContext $workspace $defaultCampaign 'default' @('run-r1','run-r2','run-r3')
    $defaultSelection = @(Get-MatrixJudgeSelection $defaultContext)
    if ($defaultSelection.Count -ne 3 -or @($defaultSelection.logicalRunId | Sort-Object) -join ',' -ne 'run-r1,run-r2,run-r3') {
        throw 'Default Judge selection did not cover every logical plan row exactly once.'
    }
    $defaultMap = Get-MatrixBlindMap $defaultContext
    $defaultMapHash = (Get-FileHash -LiteralPath (Join-Path $defaultCampaign 'state/blind-map.json') -Algorithm SHA256).Hash
    $secondDefaultMap = Get-MatrixBlindMap $defaultContext
    if (@($defaultMap.candidates).Count -ne 3 -or [string]$secondDefaultMap.selectionSha256 -ne [string]$defaultMap.selectionSha256 -or
        (Get-FileHash -LiteralPath (Join-Path $defaultCampaign 'state/blind-map.json') -Algorithm SHA256).Hash -ne $defaultMapHash) {
        throw 'Exact blind map was not idempotent.'
    }

    $run1Evidence = Join-Path $defaultCampaign 'runs/run-r1'
    Write-MatrixText (Join-Path $run1Evidence 'treatment-audit.json') "{}`n"
    $null = Assert-MatrixFrozenJudgeEvidence $run1Evidence
    $originalDiff = Get-Content -Raw -LiteralPath (Join-Path $run1Evidence 'product-code.diff')
    Write-MatrixText (Join-Path $run1Evidence 'product-code.diff') "drift`n"
    Assert-Throws { $null = Get-MatrixJudgeSelection $defaultContext } 'Judge selection accepted a drifted frozen product diff.'
    Write-MatrixText (Join-Path $run1Evidence 'product-code.diff') $originalDiff

    $failedCampaign = Join-Path $workspace 'campaigns/default-failed'
    Write-JudgeCampaignAssets $failedCampaign 'default-failed'
    $null = Write-FrozenJudgeRun $failedCampaign 'failed-r1' 'failed' "failed`n"
    $failedContext = New-JudgeContext $workspace $failedCampaign 'default-failed' @('failed-r1')
    Assert-Throws { $null = Get-MatrixJudgeSelection $failedContext } 'Default Judge selection silently excluded a failed logical row.'
    $missingFreezeCampaign = Join-Path $workspace 'campaigns/default-not-frozen'
    Write-JudgeCampaignAssets $missingFreezeCampaign 'default-not-frozen'
    $missingFreezeEvidence = Join-Path $missingFreezeCampaign 'runs/not-frozen-r1'
    [IO.Directory]::CreateDirectory($missingFreezeEvidence) | Out-Null
    Write-MatrixJson (Join-Path $missingFreezeEvidence 'state.json') ([ordered]@{status='completed';runId='not-frozen-r1'})
    $missingFreezeContext = New-JudgeContext $workspace $missingFreezeCampaign 'default-not-frozen' @('not-frozen-r1')
    Assert-Throws { $null = Get-MatrixJudgeSelection $missingFreezeContext } 'Default Judge selection accepted a completed run without a frozen manifest.'

    $d4Campaign = Join-Path $workspace 'campaigns/d4'
    $replacementCampaign = Join-Path $workspace 'campaigns/d4-replacement'
    Write-JudgeCampaignAssets $d4Campaign 'd4'
    Write-JudgeCampaignAssets $replacementCampaign 'd4-replacement'
    $null = Write-FrozenJudgeRun $d4Campaign 'paln-r1' 'completed' "original-r1`n"
    $null = Write-FrozenJudgeRun $d4Campaign 'paln-r2' 'failed' "excluded-original-r2`n"
    $null = Write-FrozenJudgeRun $d4Campaign 'paln-r3' 'completed' "original-r3`n"
    $replacementEvidence = Write-FrozenJudgeRun $replacementCampaign 'paln-r2-replacement-1' 'completed' "selected-replacement-r2`n"
    $d4Context = New-JudgeContext $workspace $d4Campaign 'd4' @('paln-r1','paln-r2','paln-r3')
    $selectionPath = Join-Path $d4Campaign 'evaluation/judge-selection.json'
    $selectionManifest = [ordered]@{
        schemaVersion=1;experimentId='d4';entries=@(
            [ordered]@{logicalRunId='paln-r1';sourceCampaign='campaigns/d4';runId='paln-r1'},
            [ordered]@{logicalRunId='paln-r2';sourceCampaign='campaigns/d4-replacement';runId='paln-r2-replacement-1'},
            [ordered]@{logicalRunId='paln-r3';sourceCampaign='campaigns/d4';runId='paln-r3'}
        )
    }
    Write-MatrixJson $selectionPath $selectionManifest
    $d4Selection = @(Get-MatrixJudgeSelection $d4Context)
    $selectedR2 = @($d4Selection | Where-Object logicalRunId -eq 'paln-r2')
    if ($d4Selection.Count -ne 3 -or $selectedR2.Count -ne 1 -or [string]$selectedR2[0].runId -ne 'paln-r2-replacement-1' -or
        @($d4Selection | Where-Object runId -eq 'paln-r2').Count) {
        throw 'D4 exact selection did not replace only the original logical r2.'
    }
    $d4Map = Get-MatrixBlindMap $d4Context
    $r2Candidate = @($d4Map.candidates | Where-Object logicalRunId -eq 'paln-r2')
    if ($r2Candidate.Count -ne 1) { throw 'D4 blind map omitted the replacement logical row.' }
    $resolvedR2 = Resolve-MatrixJudgeSelectedSource $d4Context $r2Candidate[0]
    if ([string]$resolvedR2.row.runId -ne 'paln-r2' -or [string]$resolvedR2.runId -ne 'paln-r2-replacement-1' -or
        [IO.Path]::GetFullPath($resolvedR2.evidenceRoot) -ne [IO.Path]::GetFullPath($replacementEvidence)) {
        throw 'Logical-row metadata and physical replacement evidence were not resolved independently for Judge/Summarize.'
    }
    $packageManifests = @(New-MatrixJudgePackages $d4Context $d4Map)
    $replacementPackage = Join-Path $d4Campaign "evaluation/candidates/$([string]$r2Candidate[0].candidate)"
    if ((Get-Content -Raw -LiteralPath (Join-Path $replacementPackage 'product.diff')) -ne (Get-Content -Raw -LiteralPath (Join-Path $replacementEvidence 'product-code.diff'))) {
        throw 'Judge package did not copy the selected replacement product diff.'
    }
    if (@($packageManifests | Where-Object { $_.PSObject.Properties.Name -contains 'runId' }).Count) { throw 'Judge package leaked a physical run ID.' }

    $blindPath = Join-Path $d4Campaign 'state/blind-map.json'
    $staleMap = Read-MatrixJson $blindPath
    $staleR2 = @($staleMap.candidates | Where-Object logicalRunId -eq 'paln-r2')[0]
    $staleR2.runId = 'paln-r2'
    Write-MatrixJson $blindPath $staleMap
    Assert-Throws { $null = Get-MatrixBlindMap $d4Context } 'Existing blind map accepted the excluded original r2.'

    Remove-Item -LiteralPath $blindPath -Force
    $selectionManifest.entries = @($selectionManifest.entries | Where-Object logicalRunId -ne 'paln-r3')
    Write-MatrixJson $selectionPath $selectionManifest
    Assert-Throws { $null = Get-MatrixJudgeSelection $d4Context } 'Explicit Judge selection accepted an incomplete logical set.'

    $selectionManifest.entries = @(
        [ordered]@{logicalRunId='paln-r1';sourceCampaign='campaigns/d4';runId='paln-r1'},
        [ordered]@{logicalRunId='paln-r2';sourceCampaign='campaigns/d4-replacement';runId='paln-r2-replacement-1'},
        [ordered]@{logicalRunId='paln-r3';sourceCampaign='campaigns/d4';runId='paln-r3'}
    )
    Write-MatrixJson $selectionPath $selectionManifest
    Write-MatrixText (Join-Path $replacementCampaign 'pricing.json') "{`"drift`":true}`n"
    Assert-Throws { $null = Get-MatrixJudgeSelection $d4Context } 'Cross-campaign Judge selection accepted different pricing.'

    'matrixspec blind-map self-test passed'
}
finally {
    if (Test-Path -LiteralPath $workspace) { Remove-Item -LiteralPath $workspace -Recurse -Force }
}
