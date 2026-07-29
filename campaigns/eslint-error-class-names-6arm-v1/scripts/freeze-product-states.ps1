[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [Alias('RunId')][string]$Trajectory,
    [ValidateSet('pre-review', 'post-review', 'pre_review', 'post_review', 'final')][string]$Stage,
    [string]$Worktree,
    [string]$TestsLog,
    [string]$BaseCommit,
    [switch]$Force,
    [switch]$SelfTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-Value($Object, [string[]]$Names, $Default = $null) {
    foreach ($name in $Names) {
        $property = $Object.PSObject.Properties[$name]
        if ($null -ne $property -and $null -ne $property.Value -and [string]$property.Value -ne '') { return $property.Value }
    }
    return $Default
}

function Get-ConditionForStage($Pair, [string]$Which) {
    $explicit = Get-Value $Pair @("${Which}Condition", "${Which}ConditionId")
    if ($explicit) { return ([string]$explicit).ToUpperInvariant() }
    $id = [string](Get-Value $Pair @('pairId', 'baseTrajectory', 'id', 'trajectory', 'trajectoryId'))
    if ($id -match '^terse-') { return $(if ($Which -eq 'pre') { 'C00' } else { 'C01' }) }
    if ($id -match '^spec-') { return $(if ($Which -eq 'pre') { 'C10' } else { 'C11' }) }
    throw "snapshotPairs entry '$id' must name pre/post conditions."
}

function Get-CandidateStates($Experiment) {
    $states = @()
    if ($Experiment.PSObject.Properties['candidateStates']) {
        foreach ($state in @($Experiment.candidateStates)) {
            $states += [pscustomobject]@{
                condition = ([string](Get-Value $state @('condition', 'conditionId'))).ToUpperInvariant()
                replicate = [int](Get-Value $state @('replicate', 'replicateNumber'))
                trajectory = [string](Get-Value $state @('trajectory', 'trajectoryId', 'pairId'))
                stage = ([string](Get-Value $state @('stage', 'snapshot'))).Replace('_', '-')
                relativePath = [string](Get-Value $state @('path', 'relativePath'))
            }
        }
    }
    else {
        foreach ($pair in @($Experiment.snapshotPairs)) {
            $id = [string](Get-Value $pair @('pairId', 'baseTrajectory', 'id', 'trajectory', 'trajectoryId'))
            $replicate = [int](Get-Value $pair @('replicate', 'replicateNumber') (($id -replace '^.*-r', '') -as [int]))
            foreach ($which in @('pre', 'post')) {
                $stageName = if ($which -eq 'pre') { 'pre-review' } else { 'post-review' }
                $runId = Get-Value $pair @("${which}Run", "${which}RunId")
                $path = Get-Value $pair @("${which}Path", "${which}StatePath") $(if ($runId) { "runs/$runId" } else { "runs/{0}/{1}" -f $id, $stageName })
                $states += [pscustomobject]@{
                    condition = Get-ConditionForStage $pair $which
                    replicate = $replicate
                    trajectory = $id
                    stage = $stageName
                    relativePath = ([string]$path).Replace('\', '/')
                }
            }
        }
    }
    if ($states.Count -ne 18) { throw "Expected 18 candidate states, found $($states.Count)." }
    $keys = @($states | ForEach-Object { "$($_.condition)-r$($_.replicate)" })
    if (($keys | Select-Object -Unique).Count -ne 18) { throw 'Candidate state map is not bijective.' }
    return $states
}

function Get-Scope($Experiment) {
    $scope = @()
    if ($Experiment.PSObject.Properties['productScope']) { $scope = @($Experiment.productScope) }
    elseif ($Experiment.PSObject.Properties['diffScope']) { $scope = @($Experiment.diffScope) }
    if ($scope.Count -eq 0) {
        $scope = @(
            'lib/rules/preserve-caught-error.js', 'lib/types/rules.d.ts',
            'docs/src/rules/preserve-caught-error.md', 'tests/lib/rules/preserve-caught-error.js',
            'tools/config-rule.js', 'tests/tools/config-rule.js',
            'tests/fixtures/config-rule/schemas.js'
        )
    }
    return @($scope | ForEach-Object { [string]$_ })
}

function Write-Utf8([string]$Path, [string]$Text) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
}

function Assert-NeutralEvidence([string]$Path) {
    $text = [IO.File]::ReadAllText($Path)
    $forbidden = '(?i)(?:critical-skills-ablation|(?:condition|replicate|workflow)\s*[:=])'
    if ($text -match $forbidden) { throw "Blindness leak in $Path (matched '$($Matches[0])')." }
}

function Freeze-One($State, $Experiment, [string]$OverrideWorktree, [string]$OverrideTests, [string]$OverrideBase, [bool]$Overwrite) {
    $directory = Join-Path $Root $State.relativePath
    New-Item -ItemType Directory -Force -Path $directory | Out-Null
    $statePath = Join-Path $directory 'state.json'
    $metadata = if (Test-Path -LiteralPath $statePath) { Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json } else { [pscustomobject]@{} }
    $worktreePath = if ($OverrideWorktree) { $OverrideWorktree } else { [string](Get-Value $metadata @('worktree', 'worktreePath')) }
    if ($worktreePath -and -not [IO.Path]::IsPathRooted($worktreePath)) { $worktreePath = Join-Path $Root $worktreePath }
    $base = if ($OverrideBase) { $OverrideBase } else { [string](Get-Value $metadata @('baseCommit', 'baselineCommit') (Get-Value $Experiment @('baselineCommit'))) }
    $diffPath = Join-Path $directory 'product-code.diff'
    if ((Test-Path -LiteralPath $diffPath -PathType Leaf) -and -not $Overwrite) {
        # Immutable boundary: never rewrite a pre-review snapshot from the later post-review worktree.
    }
    elseif ($worktreePath) {
        if (-not (Test-Path -LiteralPath $worktreePath -PathType Container)) { throw "Missing worktree for $($State.trajectory): $worktreePath" }
        if (-not $base) { throw "No base commit for $($State.trajectory)." }
        $arguments = @('-C', $worktreePath, 'diff', '--binary', $base, '--') + @(Get-Scope $Experiment)
        $lines = & git @arguments
        if ($LASTEXITCODE -ne 0) { throw "git diff failed for $($State.trajectory)/$($State.stage)." }
        Write-Utf8 $diffPath (($lines -join "`n") + "`n")
    }
    elseif (-not (Test-Path -LiteralPath $diffPath -PathType Leaf)) {
        throw "No worktree in state.json and no frozen product-code.diff for $($State.trajectory)/$($State.stage)."
    }

    $testsPath = Join-Path $directory 'tests.log'
    $sourceTests = if ($OverrideTests) { $OverrideTests } else { [string](Get-Value $metadata @('testsLog', 'testsLogPath')) }
    if ($sourceTests -and -not [IO.Path]::IsPathRooted($sourceTests)) { $sourceTests = Join-Path $Root $sourceTests }
    if ($sourceTests -and ((-not (Test-Path -LiteralPath $testsPath)) -or $Overwrite) -and ([IO.Path]::GetFullPath($sourceTests) -ne [IO.Path]::GetFullPath($testsPath))) {
        Copy-Item -LiteralPath $sourceTests -Destination $testsPath -Force
    }
    if (-not (Test-Path -LiteralPath $testsPath -PathType Leaf)) { throw "Missing tests.log for $($State.trajectory)/$($State.stage)." }
    Assert-NeutralEvidence $diffPath
    Assert-NeutralEvidence $testsPath
    $entry = [ordered]@{
        condition = $State.condition
        replicate = $State.replicate
        trajectory = $State.trajectory
        stage = $State.stage
        relativePath = $State.relativePath
        baseCommit = $base
        productDiff = [ordered]@{ bytes = (Get-Item $diffPath).Length; sha256 = (Get-FileHash $diffPath -Algorithm SHA256).Hash.ToLowerInvariant() }
        tests = [ordered]@{ bytes = (Get-Item $testsPath).Length; sha256 = (Get-FileHash $testsPath -Algorithm SHA256).Hash.ToLowerInvariant() }
    }
    $existingSnapshot = Get-Value $metadata @('snapshot')
    if ($existingSnapshot -and -not $Overwrite) {
        $expectedDiff = [string](Get-Value $existingSnapshot @('productDiffSha256'))
        $expectedTests = [string](Get-Value $existingSnapshot @('testsSha256'))
        if (($expectedDiff -and $expectedDiff -ne $entry.productDiff.sha256) -or ($expectedTests -and $expectedTests -ne $entry.tests.sha256)) { throw "Immutable snapshot hash mismatch for $($State.trajectory)/$($State.stage)." }
        $snapshot = $existingSnapshot
    }
    else { $snapshot = [pscustomobject]@{ frozenAtUtc = [DateTime]::UtcNow.ToString('o'); immutable = $true; productDiffSha256 = $entry.productDiff.sha256; testsSha256 = $entry.tests.sha256 } }
    foreach ($field in ([ordered]@{ condition = $State.condition; replicate = $State.replicate; trajectory = $State.trajectory; stage = $State.stage.Replace('-', '_'); baseCommit = $base; worktree = $worktreePath; testsLog = $testsPath }).GetEnumerator()) {
        if (-not $metadata.PSObject.Properties[$field.Key]) { $metadata | Add-Member -NotePropertyName $field.Key -NotePropertyValue $field.Value }
    }
    if ($metadata.PSObject.Properties['snapshot']) { $metadata.snapshot = $snapshot } else { $metadata | Add-Member -NotePropertyName snapshot -NotePropertyValue $snapshot }
    $metadata | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $statePath -Encoding utf8NoBOM
    return $entry
}

function Invoke-SelfTest {
    $fake = [pscustomobject]@{ snapshotPairs = @(1..3 | ForEach-Object {
        [pscustomobject]@{ id = "terse-r$_"; replicate = $_ }
        [pscustomobject]@{ id = "spec-r$_"; replicate = $_ }
    }) }
    $states = @(Get-CandidateStates $fake)
    if (($states | Where-Object condition -eq C11).Count -ne 3) { throw 'State expansion self-test failed.' }
    $realExperimentPath = Join-Path $Root 'experiment.json'
    if (Test-Path -LiteralPath $realExperimentPath) {
        $realStates = @(Get-CandidateStates (Get-Content -Raw -LiteralPath $realExperimentPath | ConvertFrom-Json))
        if (($realStates | Where-Object relativePath -eq 'runs/c11-r3').Count -ne 1) { throw 'preRun/postRun interface self-test failed.' }
    }
    'freeze-product-states self-test passed'
}

if ($SelfTest) { Invoke-SelfTest; exit 0 }
$experiment = Get-Content -Raw -LiteralPath (Join-Path $Root 'experiment.json') | ConvertFrom-Json
$states = @(Get-CandidateStates $experiment)
if ($Trajectory) {
    if (-not $Stage) { throw '-Stage is required with -Trajectory.' }
    $normalizedStage = $Stage.Replace('_', '-')
    $states = @($states | Where-Object { ($_.trajectory -eq $Trajectory -or (Split-Path $_.relativePath -Leaf) -eq $Trajectory) -and $_.stage -eq $normalizedStage })
    if ($states.Count -ne 1) { throw "Unknown trajectory/stage: $Trajectory/$Stage" }
}
elseif ($Worktree -or $TestsLog -or $BaseCommit) { throw 'Override arguments require -Trajectory and -Stage.' }

$entries = @($states | ForEach-Object { Freeze-One $_ $experiment $Worktree $TestsLog $BaseCommit $Force.IsPresent })
if (-not $Trajectory) {
    $manifest = [ordered]@{ schemaVersion = 1; frozenAtUtc = [DateTime]::UtcNow.ToString('o'); scope = @(Get-Scope $experiment); states = $entries }
    $manifestPath = Join-Path $Root 'reports\product-state-manifest.json'
    Write-Utf8 $manifestPath (($manifest | ConvertTo-Json -Depth 8) + "`n")
}
"Frozen $($entries.Count) product state(s)."
