[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExperimentPath,
    [Parameter(Mandatory)][string]$PlanPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$plan = Get-Content -Raw -LiteralPath $PlanPath | ConvertFrom-Json
$experiment = Get-Content -Raw -LiteralPath $ExperimentPath | ConvertFrom-Json
$experimentDirectory = Split-Path -Parent (Resolve-Path -LiteralPath $ExperimentPath).Path
$taskPath = [IO.Path]::GetFullPath((Join-Path $experimentDirectory ([string]$experiment.taskPack)))
$task = Get-Content -Raw -LiteralPath $taskPath | ConvertFrom-Json
$forbiddenCommitPattern = @(
    [regex]::Escape([string]$task.baseline.commit),
    [regex]::Escape([string]$task.reference.commit)
) -join '|'
$maximumClarifications = if ($experiment.driverConfig.PSObject.Properties.Name -contains 'maxClarificationRounds') {
    [int]$experiment.driverConfig.maxClarificationRounds
}
else { -1 }
$rows = foreach ($row in @($plan.rows)) {
    $runRoot = Join-Path $Root "runs\$($row.runId)"
    $specCommands = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'spec-commands.log')
    $implementationCommands = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'commands.log')
    $specStatus = @(Get-Content -LiteralPath (Join-Path $runRoot 'spec-git-status.txt') | Where-Object { $_ })
    $deltaSpec = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'frozen-delta-spec.md')
    $implementationPrompt = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'implementation-prompt.md')
    $productDiff = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'product-code.diff')
    $operatorDecisions = @(Get-Content -LiteralPath (Join-Path $runRoot 'operator-decisions.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })

    $skillRead = $specCommands -match '(?i)\.experiment-skills.*delta-contract.*SKILL\.md'
    $implementationBare = $implementationCommands -notmatch '(?i)SKILL\.md|\.experiment-skills|\.agents[\\/]skills|\.codex[\\/]skills'
    $historyAccess = $specCommands -match '(?im)\bgit\s+(?:log|show|blame|reflog|rev-list)\b'
    $networkAccess = $specCommands -match '(?im)\b(?:curl|wget|Invoke-WebRequest|gh\s+api|gh\s+repo)\b'
    $hiddenAssetAccess = $specCommands -match '(?i)ground-truth|operator-guide|contract\.md|rubric\.md|oracle'
    $singleArtifact = $specStatus.Count -eq 1 -and ([string]$specStatus[0]).Trim() -eq '?? delta-spec.md'
    $promptExact = $deltaSpec -ceq $implementationPrompt
    $confirmed = @($operatorDecisions | Where-Object { $_.type -eq 'confirmation' -and [string]$_.answer -match '(?m)^OPERATOR_CONFIRM\s*$' }).Count -ge 1
    $clarificationCount = @($operatorDecisions | Where-Object type -eq 'clarification').Count
    $clarificationBudgetHonored = $maximumClarifications -lt 0 -or $clarificationCount -eq $maximumClarifications
    $implementationLeak = $productDiff -match '(?i)delta-contract|deltaflow|\.experiment-skills|operator-decisions|frozen-delta-spec'
    $specLeak = $deltaSpec -match "(?i)ground-truth|operator-guide|hidden test|reference commit|rubric weight|$forbiddenCommitPattern"
    $adopted = $skillRead -and $implementationBare -and -not $historyAccess -and -not $networkAccess -and -not $hiddenAssetAccess -and $singleArtifact -and $promptExact -and $confirmed -and $clarificationBudgetHonored -and -not $implementationLeak -and -not $specLeak

    [ordered]@{
        runId = [string]$row.runId
        skillRead = $skillRead
        implementationBare = $implementationBare
        historyAccess = $historyAccess
        networkAccess = $networkAccess
        hiddenAssetAccess = $hiddenAssetAccess
        singleDeltaSpecArtifact = $singleArtifact
        frozenPromptExact = $promptExact
        operatorConfirmed = $confirmed
        clarificationCount = $clarificationCount
        clarificationBudgetHonored = $clarificationBudgetHonored
        implementationLeak = $implementationLeak
        specificationLeak = $specLeak
        adopted = $adopted
    }
}

$result = [ordered]@{
    schemaVersion = 1
    auditedAtUtc = [DateTime]::UtcNow.ToString('o')
    allAdopted = @($rows | Where-Object { -not $_.adopted }).Count -eq 0
    rows = @($rows)
}
$path = Join-Path $Root 'reports\treatment-audit.json'
[IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
[IO.File]::WriteAllText($path, (($result | ConvertTo-Json -Depth 8) + "`n"), [Text.UTF8Encoding]::new($false))
$rows | Format-Table -AutoSize
if (-not $result.allAdopted) { throw 'DeltaFlow treatment adoption audit failed.' }
