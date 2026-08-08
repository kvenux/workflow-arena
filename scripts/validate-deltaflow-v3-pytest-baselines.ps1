[CmdletBinding()]
param(
    [string]$Workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $Workspace 'engine/platform.ps1')

function Write-Utf8([string]$Path, [string]$Content) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}

$validationRoot = Join-Path $Workspace '.scratch\deltaflow-v3-pytest-baseline-control'
$reportRoot = Join-Path $Workspace 'reports\deltaflow-v3-pytest-baseline-control'
if (Test-Path -LiteralPath $validationRoot) { throw "Validation root already exists: $validationRoot" }
[IO.Directory]::CreateDirectory($validationRoot) | Out-Null
[IO.Directory]::CreateDirectory($reportRoot) | Out-Null

$cases = @(
    [pscustomobject]@{task='pytest-plugin-entry-points';tempId='pb';tests=@('testing/test_config.py','testing/test_pluginmanager.py')}
    [pscustomobject]@{task='pytest-addini-type-expressions';tempId='ab';tests=@('testing/test_config.py','testing/test_helpconfig.py')}
)
$runtime = Join-Path $Workspace '.scratch\pytest-runtime'
$runtimePython = Get-ArenaVenvPython $runtime
if (-not (Test-Path -LiteralPath $runtimePython -PathType Leaf)) {
    throw 'Missing rebuilt pytest runtime.'
}

$results = foreach ($case in $cases) {
    $task = Get-Content -Raw -LiteralPath (Join-Path $Workspace "packs\tasks\$($case.task)\task.json") | ConvertFrom-Json
    $baseline = Join-Path $Workspace ([string]$task.baseline.checkout)
    $worktree = Join-Path $validationRoot $case.task
    & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $worktree
    if ($LASTEXITCODE -ne 0) { throw "Could not clone baseline for $($case.task)." }
    & git -C $worktree remote remove origin
    if ($LASTEXITCODE -ne 0) { throw "Could not remove remote for $($case.task)." }
    & git -C $worktree config core.autocrlf false
    if ($LASTEXITCODE -ne 0) { throw "Could not configure checkout for $($case.task)." }
    New-ArenaDirectoryLink -Path (Join-Path $worktree '.venv') -Target $runtime | Out-Null

    $sourceVersion = Join-Path (Join-Path $Workspace ([string]$task.source.checkout)) 'src\_pytest\_version.py'
    $targetVersion = Join-Path $worktree 'src\_pytest\_version.py'
    if ((Test-Path -LiteralPath $sourceVersion -PathType Leaf) -and -not (Test-Path -LiteralPath $targetVersion)) {
        Copy-Item -LiteralPath $sourceVersion -Destination $targetVersion
    }

    $oldPythonPath = $env:PYTHONPATH
    $oldPythonUtf8 = $env:PYTHONUTF8
    $oldPythonIoEncoding = $env:PYTHONIOENCODING
    $oldTemp = $env:TEMP
    $oldTmp = $env:TMP
    Push-Location $worktree
    try {
        $env:PYTHONPATH = Join-Path $worktree 'src'
        $env:PYTHONUTF8 = '1'
        $env:PYTHONIOENCODING = 'utf-8'
        $shortTemp = Join-Path $Workspace ".scratch\t\$($case.tempId)"
        [IO.Directory]::CreateDirectory($shortTemp) | Out-Null
        $env:TEMP = $shortTemp
        $env:TMP = $shortTemp
        $output = @(& $runtimePython -m pytest -q @($case.tests) 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
        $env:PYTHONPATH = $oldPythonPath
        $env:PYTHONUTF8 = $oldPythonUtf8
        $env:PYTHONIOENCODING = $oldPythonIoEncoding
        $env:TEMP = $oldTemp
        $env:TMP = $oldTmp
    }
    $logPath = Join-Path $reportRoot "$($case.task).log"
    Write-Utf8 $logPath ((@("COMMAND: python -m pytest -q $($case.tests -join ' ')") + @($output | ForEach-Object { [string]$_ }) + @("EXIT_CODE: $exitCode")) -join "`n")
    [pscustomobject]@{
        task = $case.task
        exitCode = $exitCode
        passed = $exitCode -eq 0
        log = [IO.Path]::GetRelativePath($Workspace, $logPath).Replace('\','/')
    }
}

$summary = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    method = 'Frozen clean baselines, shared frozen runtime, and the same focused commands and short external temp layout as candidate revalidation.'
    results = @($results)
}
Write-Utf8 (Join-Path $reportRoot 'summary.json') (($summary | ConvertTo-Json -Depth 6) + "`n")
$results | Format-Table -AutoSize
