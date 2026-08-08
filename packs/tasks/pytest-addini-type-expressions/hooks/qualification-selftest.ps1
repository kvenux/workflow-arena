[CmdletBinding()]
param(
    [string]$WorkspaceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $WorkspaceRoot 'engine/platform.ps1')

function Assert-Qualification([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Invoke-QualificationGit {
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(ValueFromRemainingArguments)][string[]]$Arguments
    )

    $output = @(& git -C $Repository @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "git failed in '$Repository': $($output -join [Environment]::NewLine)"
    }
    $output
}

function Get-QualificationGitValue([string]$Repository, [string[]]$Arguments) {
    ([string](Invoke-QualificationGit $Repository @Arguments | Out-String)).Trim()
}

function Assert-PinnedRepository {
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][string]$Commit,
        [string]$Tree = '',
        [switch]$Sealed
    )

    Assert-Qualification (Test-Path -LiteralPath (Join-Path $Repository '.git')) "Missing Git checkout: $Repository"
    Assert-Qualification ((Get-QualificationGitValue $Repository @('rev-parse', 'HEAD')) -eq $Commit) "HEAD mismatch: $Repository"
    Assert-Qualification (@(Invoke-QualificationGit $Repository status --porcelain).Count -eq 0) "Dirty checkout: $Repository"
    if ($Tree) {
        Assert-Qualification ((Get-QualificationGitValue $Repository @('rev-parse', 'HEAD^{tree}')) -eq $Tree) "Tree mismatch: $Repository"
    }
    if ($Sealed) {
        Assert-Qualification ([int](Get-QualificationGitValue $Repository @('rev-list', '--count', 'HEAD')) -eq 1) "Baseline exposes Git history: $Repository"
        Assert-Qualification (@(Invoke-QualificationGit $Repository remote).Count -eq 0) "Baseline exposes a Git remote: $Repository"
    }
}

function Invoke-PytestFocused {
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][string]$Python,
        [switch]$ExpectFailure
    )

    $previousPythonPath = $env:PYTHONPATH
    Push-Location -LiteralPath $Repository
    try {
        $env:PYTHONPATH = Join-Path $Repository 'src'
        $output = @(& $Python -m pytest -q testing/test_config.py testing/test_helpconfig.py 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
        if ($null -eq $previousPythonPath) { Remove-Item env:PYTHONPATH -ErrorAction SilentlyContinue }
        else { $env:PYTHONPATH = $previousPythonPath }
    }
    if (-not $ExpectFailure -and $exitCode -ne 0) {
        throw "Focused tests failed in '$Repository':`n$($output -join [Environment]::NewLine)"
    }
    if ($ExpectFailure -and $exitCode -eq 0) {
        throw "Reference tests unexpectedly passed against the sealed baseline: $Repository"
    }
    [pscustomobject]@{
        repository = $Repository
        exitCode = $exitCode
        expected = $(if ($ExpectFailure) { 'failure' } else { 'pass' })
        summary = [string](@($output | Select-Object -Last 1)[0])
    }
}

$taskPath = Join-Path $WorkspaceRoot 'packs/tasks/pytest-addini-type-expressions/task-dense-spec-v1.json'
$task = Get-Content -Raw -LiteralPath $taskPath | ConvertFrom-Json
Assert-Qualification ([string]$task.id -eq 'pytest-addini-type-expressions') 'Unexpected D4 task id.'
Assert-Qualification ([string]$task.repository -eq 'pytest-dev/pytest') 'Unexpected D4 repository.'

$source = [IO.Path]::GetFullPath((Join-Path $WorkspaceRoot ([string]$task.source.checkout)))
$baseline = [IO.Path]::GetFullPath((Join-Path $WorkspaceRoot ([string]$task.baseline.checkout)))
$reference = [IO.Path]::GetFullPath((Join-Path $WorkspaceRoot ([string]$task.assets.reference)))
$sourceCommit = [string]$task.source.commit
$referenceCommit = [string]$task.reference.commit
$referenceTree = [string]$task.reference.tree

Assert-Qualification ($sourceCommit -eq 'ef052d0bc481af97afb3fbd2aae24d8abce08604') 'D4 source pin changed unexpectedly.'
Assert-Qualification ($referenceCommit -eq '344c23787cdb3431dcc441b8b63ee9950f04b921') 'D4 reference pin changed unexpectedly.'
Assert-PinnedRepository -Repository $source -Commit $sourceCommit
Assert-PinnedRepository -Repository $baseline -Commit $sourceCommit -Sealed
Assert-PinnedRepository -Repository $reference -Commit $referenceCommit -Tree $referenceTree

$sourceVersion = Join-Path $source 'src/_pytest/_version.py'
$referenceVersion = Join-Path $reference 'src/_pytest/_version.py'
Assert-Qualification (Test-Path -LiteralPath $sourceVersion -PathType Leaf) "Missing source version metadata: $sourceVersion"
Assert-Qualification (Test-Path -LiteralPath $referenceVersion -PathType Leaf) "Missing reference version metadata: $referenceVersion"
Assert-Qualification ((Get-Content -Raw -LiteralPath $sourceVersion) -match 'gef052d0bc') 'Source version metadata is not bound to the D4 source commit.'
Assert-Qualification ((Get-Content -Raw -LiteralPath $referenceVersion) -match 'g344c23787') 'Reference version metadata is not bound to the D4 reference commit.'

$runtimeRoot = [IO.Path]::GetFullPath((Join-Path $WorkspaceRoot ([string]$task.runtime.python.target)))
$python = Get-ArenaVenvPython $runtimeRoot
Assert-Qualification (Test-Path -LiteralPath $python -PathType Leaf) "Missing D4 Python runtime: $python"
$pythonVersion = (& $python --version 2>&1 | Out-String).Trim()
Assert-Qualification ($pythonVersion -match '^Python 3\.14\.') "D4 requires Python 3.14, got $pythonVersion"

$focused = @(
    Invoke-PytestFocused -Repository $baseline -Python $python
    Invoke-PytestFocused -Repository $reference -Python $python
)

$scratchRoot = Join-Path $WorkspaceRoot '.scratch'
[IO.Directory]::CreateDirectory($scratchRoot) | Out-Null
$qualificationRoot = Join-Path $scratchRoot ("pytest-addini-qualification-{0}" -f [guid]::NewGuid().ToString('N'))
try {
    $baselineControl = Join-Path $qualificationRoot 'baseline-control'
    & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $baselineControl
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the D4 baseline-control fixture.' }
    & git -C $baselineControl remote remove origin
    if ($LASTEXITCODE -ne 0) { throw 'Could not remove the D4 baseline-control remote.' }
    Assert-PinnedRepository -Repository $baselineControl -Commit $sourceCommit -Sealed
    Copy-Item -LiteralPath $sourceVersion -Destination (Join-Path $baselineControl 'src/_pytest/_version.py') -Force
    foreach ($relative in @('testing/test_config.py', 'testing/test_helpconfig.py')) {
        Copy-Item -LiteralPath (Join-Path $reference $relative) -Destination (Join-Path $baselineControl $relative) -Force
    }
    $negativeControl = Invoke-PytestFocused -Repository $baselineControl -Python $python -ExpectFailure

    $assetPackage = Join-Path $qualificationRoot 'asset-only-inputs'
    [IO.Directory]::CreateDirectory((Join-Path $assetPackage 'baseline')) | Out-Null
    $copies = [ordered]@{
        'task.md' = [string]$task.assets.task
        'contract.md' = [string]$task.assets.contract
        'rubric.md' = [string]$task.assets.rubric
        'judge-prompt.md' = [string]$task.assets.judgePrompt
        'judge-output.schema.json' = [string]$task.assets.judgeSchema
    }
    foreach ($copy in $copies.GetEnumerator()) {
        $sourcePath = Join-Path $WorkspaceRoot $copy.Value
        Assert-Qualification (Test-Path -LiteralPath $sourcePath -PathType Leaf) "Missing evaluator asset: $($copy.Value)"
        Copy-Item -LiteralPath $sourcePath -Destination (Join-Path $assetPackage $copy.Key) -Force
    }
    [IO.File]::WriteAllText((Join-Path $assetPackage 'product.diff'), "asset-only qualification fixture`n", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $assetPackage 'tests.log'), (($focused | ConvertTo-Json -Depth 5) + "`n"), [Text.UTF8Encoding]::new($false))
    foreach ($relative in @($task.validation.judgeContextPaths)) {
        $contextSource = Join-Path $baseline ([string]$relative)
        Assert-Qualification (Test-Path -LiteralPath $contextSource -PathType Leaf) "D4 Judge context must be a leaf file: $relative"
        $target = Join-Path $assetPackage "baseline/$relative"
        [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
        Copy-Item -LiteralPath $contextSource -Destination $target -Force
    }
    $assetFiles = @(Get-ChildItem -LiteralPath $assetPackage -File -Recurse | Sort-Object FullName)
    Assert-Qualification ($assetFiles.Count -eq (7 + @($task.validation.judgeContextPaths).Count)) 'Evaluator asset-only file count changed unexpectedly.'
    $identityNames = $assetFiles | ForEach-Object { $_.FullName.Substring($assetPackage.Length) }
    Assert-Qualification (($identityNames -join "`n") -notmatch '(?i)matspec|matrixspec|pav3|l[01]-r') 'Evaluator assets leak a treatment identity.'
    $assetManifest = @($assetFiles | ForEach-Object {
        [ordered]@{
            path = $_.FullName.Substring($assetPackage.Length).TrimStart('/', '\')
            sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    })
}
finally {
    if (Test-Path -LiteralPath $qualificationRoot) { Remove-Item -LiteralPath $qualificationRoot -Recurse -Force }
}

[pscustomobject]@{
    valid = $true
    task = [string]$task.id
    sourceCommit = $sourceCommit
    referenceCommit = $referenceCommit
    referenceTree = $referenceTree
    python = $pythonVersion
    focused = $focused
    referenceTestsOnBaseline = $negativeControl
    assetOnlyInputFiles = $assetManifest.Count
    assetOnlyInputsReady = $true
    formalJudgePackageReady = $false
    formalJudgePackageReason = 'D4 has no task-local package-only assembler; latest manifest uses the blocked shared Judge path.'
}
