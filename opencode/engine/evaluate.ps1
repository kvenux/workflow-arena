[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Experiment,
    [string]$RunId
)

. (Join-Path $PSScriptRoot 'lib.ps1')

$context = Get-OpenCodeContext $Experiment
Test-OpenCodeExperiment $context | Out-Null

function Resolve-OpenCodeValidationCommand([string]$Command, [string]$Workspace) {
    $pattern = '(?i)-File\s+"?[^"]*?packs[\\/]([^"\s]+)"?'
    if ($Command -notmatch $pattern) { return $Command }
    $hook = Join-Path $Workspace ('packs/' + $Matches[1])
    if (-not (Test-Path -LiteralPath $hook -PathType Leaf)) { throw "Validation hook not found: $hook" }
    $Command -replace $pattern, ('-File "' + $hook.Replace('$', '$$') + '"')
}
$selected = if ($RunId) {
    @($context.experiment.runs | Where-Object id -eq $RunId)
} else {
    @($context.experiment.runs)
}

foreach ($run in $selected) {
    $paths = Get-RunPaths $context ([string]$run.id)
    if (-not (Test-Path -LiteralPath $paths.state)) { continue }

    $state = Get-Content -Raw -LiteralPath $paths.state | ConvertFrom-Json
    if ([string]$state.status -ne 'completed') {
        Write-Output "$($run.id): skipped; status=$($state.status)"
        continue
    }

    $testResults = @()
    $index = 0
    foreach ($command in @($context.task.validation.focusedTests)) {
        $index++
        $resolvedCommand = Resolve-OpenCodeValidationCommand ([string]$command) $context.workspace
        $log = Join-Path $paths.evidence ('test-{0:d2}.log' -f $index)
        Push-Location $paths.worktree
        try {
            & pwsh -NoLogo -NoProfile -NonInteractive -Command $resolvedCommand 2>&1 |
                Set-Content -LiteralPath $log -Encoding utf8NoBOM
            $exitCode = $LASTEXITCODE
        } finally {
            Pop-Location
        }
        $testResults += [ordered]@{
            command = [string]$command
            resolvedCommand = $resolvedCommand
            exitCode = $exitCode
            log = [IO.Path]::GetFileName($log)
        }
    }

    $diff = Join-Path $paths.evidence 'product.diff'
    $diffLines = @(Get-OpenCodeProductDiffLines $paths.worktree ([string]$context.task.baseline.commit) (Get-OpenCodeDiffExclusions $context))
    $diffLines | Set-Content -LiteralPath $diff -Encoding utf8NoBOM

    $lines = Get-Content -LiteralPath $diff -ErrorAction SilentlyContinue
    $files = @($lines | Where-Object { $_ -like 'diff --git *' }).Count
    $additions = @($lines | Where-Object { $_.StartsWith('+') -and -not $_.StartsWith('+++') }).Count
    $deletions = @($lines | Where-Object { $_.StartsWith('-') -and -not $_.StartsWith('---') }).Count
    $skills = @($state.usage.skills | ForEach-Object { [string]$_ })
    $adopted = [bool](Get-Value (Get-Value $state 'treatmentAdoption') 'complete' $false)

    Write-Json (Join-Path $paths.evidence 'evaluation.json') ([ordered]@{
        schemaVersion = 2
        runId = [string]$run.id
        treatment = [string]$run.treatment
        status = [string]$state.status
        tests = $testResults
        testsPassed = @($testResults | Where-Object exitCode -ne 0).Count -eq 0
        treatmentAdopted = $adopted
        observedSkills = $skills
        diff = [ordered]@{
            path = 'product.diff'
            files = $files
            additions = $additions
            deletions = $deletions
        }
    })
    Write-Output "$($run.id): evaluated"
}
