[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string]$Baseline,
    [string]$AuthSource = (Join-Path $env:USERPROFILE '.codex\auth.json'),
    [switch]$SelfTest
)

. (Join-Path $PSScriptRoot 'harness-lib.ps1')

function Invoke-SelfTest {
    $fake = [pscustomobject]@{ snapshotPairs = @(1..3 | ForEach-Object {
        [pscustomobject]@{ pairId="terse-r$_"; replicate=$_; input='terse'; preRun="c00-r$_"; postRun="c01-r$_" }
        [pscustomobject]@{ pairId="spec-r$_"; replicate=$_; input='spec'; preRun="c10-r$_"; postRun="c11-r$_" }
    }) }
    $pairs = @(Get-SnapshotPairs $fake)
    if ($pairs.Count -ne 6 -or @($pairs | Where-Object kind -eq 'spec').Count -ne 3) { throw 'Pair expansion failed.' }
    $names=@((1..3|ForEach-Object{"specgen-r$_"})+@($pairs.id))
    if(@($names|Sort-Object -Unique).Count-ne 9){throw 'Workspace isolation self-test failed.'}
    'prepare self-test passed'
}

if ($SelfTest) { Invoke-SelfTest; exit 0 }
$Root = [IO.Path]::GetFullPath($Root)

$experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
$replicateMap = Read-JsonFile (Join-Path $Root 'state\replicate-map.json')
$pairs = @(Get-SnapshotPairs $experiment)
if ([int](Get-Value $experiment @('replicatesPerCondition') 0) -ne 3) { throw 'This campaign requires exactly three replicates per condition.' }
if (@($experiment.runIds).Count -ne 12) { throw 'This campaign requires twelve frozen candidate states.' }
if (-not (Test-Path -LiteralPath $AuthSource -PathType Leaf)) { throw "Missing Codex auth: $AuthSource" }
$null = Get-Content -Raw -LiteralPath $AuthSource | ConvertFrom-Json

if (-not $Baseline) {
    $configured = [string](Get-Value $experiment @('baselineCheckout','baselinePath') '')
    $Baseline = if ($configured) { Resolve-RootPath $Root $configured } else { Resolve-RootPath $Root '..\forced-bootstrap-v9\fixtures\cli-baseline' }
}
$expectedRoot = Assert-FrozenGit $Baseline ([string](Get-Value $experiment @('baselineRootCommit','syntheticBaselineCommit') ''))

$brainstormInput = Get-InputPath $experiment $Root @('brainstormingSkill','brainstorming')
$reviewInput = Get-InputPath $experiment $Root @('codeReviewSkill','requestingCodeReview','requesting-code-review','review')
$brainstorming = if (Test-Path -LiteralPath $brainstormInput -PathType Leaf) { Split-Path -Parent $brainstormInput } else { $brainstormInput }
$review = if (Test-Path -LiteralPath $reviewInput -PathType Leaf) { Split-Path -Parent $reviewInput } else { $reviewInput }
foreach ($input in @($brainstorming,$review)) {
    if (-not (Test-Path -LiteralPath $input -PathType Container)) { throw "Missing pinned treatment input: $input" }
    if (-not (Test-Path -LiteralPath (Join-Path $input 'SKILL.md') -PathType Leaf)) { throw "Treatment input lacks SKILL.md: $input" }
}
if (-not (Test-Path -LiteralPath (Join-Path $review 'code-reviewer.md') -PathType Leaf)) { throw 'Pinned requesting-code-review input lacks code-reviewer.md.' }

$trajectories = @($pairs | ForEach-Object { $_.id })
$specSessions = @(1..3 | ForEach-Object { "specgen-r$_" })
$allWorkspaces = @($specSessions + $trajectories)
if (@($allWorkspaces | Sort-Object -Unique).Count -ne 9) { throw 'Expected nine unique isolated workspaces.' }
$commonDirs = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

foreach ($name in $allWorkspaces) {
    $base = Join-Path $Root "state\run-bases\$name"
    $worktree = Join-Path $Root "runs\worktrees\$name"
    $homeRoot = Join-Path $Root "state\codex-homes\$name"
    $candidateHome = Join-Path $homeRoot 'candidate'
    $operatorHome = Join-Path $homeRoot 'operator'
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $base),(Split-Path -Parent $worktree),$homeRoot | Out-Null

    if (-not (Test-Path -LiteralPath $base)) {
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $Baseline $base
        if ($LASTEXITCODE -ne 0) { throw "Could not clone isolated base for $name." }
        Invoke-Git $base remote remove origin | Out-Null
        Invoke-Git $base config core.autocrlf false | Out-Null
    }
    Assert-FrozenGit $base $expectedRoot | Out-Null
    if (-not (Test-Path -LiteralPath $worktree)) {
        & git -C $base show-ref --verify --quiet "refs/heads/$name"
        if ($LASTEXITCODE -eq 0) { & git -C $base worktree add $worktree $name }
        else { & git -C $base worktree add -b $name $worktree $expectedRoot }
        if ($LASTEXITCODE -ne 0) { throw "Could not create worktree for $name." }
    }
    Assert-FrozenGit $worktree $expectedRoot | Out-Null
    $commonDir = ([string](Invoke-Git $worktree rev-parse --path-format=absolute --git-common-dir)).Trim()
    if (-not $commonDirs.Add($commonDir)) { throw "Workspaces share a Git common directory: $name" }
    if (@(Invoke-Git $base worktree list --porcelain | Where-Object { $_ -like 'worktree *' }).Count -ne 2) { throw "$name can see a sibling worktree." }

    $exclude = ([string](Invoke-Git $worktree rev-parse --path-format=absolute --git-path info/exclude)).Trim()
    if (-not (Test-Path -LiteralPath $exclude)) { New-Item -ItemType File -Force -Path $exclude | Out-Null }
    foreach ($entry in @('/.experiment-skills/','/.experiment-review/','/.experiment-spec/')) {
        if (@(Get-Content -LiteralPath $exclude | Where-Object { $_ -eq $entry }).Count -eq 0) {
            $entry | Add-Content -LiteralPath $exclude -Encoding utf8NoBOM
        }
    }
    $skillsRoot = Join-Path $worktree '.experiment-skills'
    $taskInput = Join-Path $worktree '.experiment-spec\task.md'
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $taskInput) | Out-Null
    Copy-Item -LiteralPath (Join-Path $Root 'task.md') -Destination $taskInput -Force
    if ($name -in $specSessions) {
        New-Item -ItemType Directory -Force -Path $skillsRoot | Out-Null
        $target = Join-Path $skillsRoot 'brainstorming'
        if (-not (Test-Path -LiteralPath $target)) { Copy-Item -LiteralPath $brainstorming -Destination $target -Recurse }
        $unexpected = @(Get-ChildItem -LiteralPath $skillsRoot -Directory | Where-Object Name -ne 'brainstorming')
        if ($unexpected.Count) { throw "$name exposes treatment inputs beyond brainstorming." }
    }
    elseif (Test-Path -LiteralPath $skillsRoot) {
        throw "$name implementation workspace exposes a treatment input before the review node."
    }

    Initialize-CodexHome $candidateHome $AuthSource
    Initialize-CodexHome $operatorHome $AuthSource
}

$inputFiles = @(@($brainstorming,$review) | ForEach-Object { Get-ChildItem -LiteralPath $_ -File -Recurse } | Sort-Object FullName)
if ($inputFiles.Count -ne 10 -or @($inputFiles | Where-Object { -not $_.FullName -or -not (Test-Path -LiteralPath $_.FullName -PathType Leaf) }).Count) {
    throw 'Pinned treatment manifest must contain exactly ten real files.'
}
$inputManifest = @($inputFiles | ForEach-Object { [ordered]@{
    path=$_.FullName.Substring($Root.Length).TrimStart('\','/').Replace('\','/')
    bytes=$_.Length; sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
} })
$prepared = [ordered]@{
    schemaVersion=1; preparedAtUtc=[DateTime]::UtcNow.ToString('o'); baselineRootCommit=$expectedRoot
    sourceBaselineCommit=[string](Get-Value $experiment @('baselineCommit') '')
    specSessions=$specSessions; trajectories=$trajectories; candidateStates=@($experiment.runIds)
    pluginFree=$true; gitHistoryCommits=1; gitRemotes=0; treatmentInputs=$inputManifest
    replicateMapSha256=(Get-FileHash -LiteralPath (Join-Path $Root 'state\replicate-map.json') -Algorithm SHA256).Hash.ToLowerInvariant()
}
Write-JsonAtomic (Join-Path $Root 'state\preparation.json') $prepared
$prepared | ConvertTo-Json -Depth 6
