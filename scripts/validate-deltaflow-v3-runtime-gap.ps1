[CmdletBinding()]
param(
    [string]$Workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $Workspace 'engine/platform.ps1')

function Invoke-Git([string]$Repository, [Parameter(ValueFromRemainingArguments)][string[]]$Arguments) {
    $output = @(& git -C $Repository @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "git failed in '$Repository': $($output -join [Environment]::NewLine)" }
    $output
}

function Write-Utf8([string]$Path, [string]$Content) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}

$validationRoot = Join-Path $Workspace '.scratch\deltaflow-v3-runtime-revalidation'
$reportRoot = Join-Path $Workspace 'reports\deltaflow-v3-runtime-revalidation'
if (Test-Path -LiteralPath $validationRoot) { throw "Validation root already exists: $validationRoot" }
[IO.Directory]::CreateDirectory($validationRoot) | Out-Null
[IO.Directory]::CreateDirectory($reportRoot) | Out-Null

$cases = @(
    [pscustomobject]@{task='eslint-preserve-caught-error';run='edf3-r1';campaign='eslint-preserve-caught-error-deltaflow-v3';runtime='node'}
    [pscustomobject]@{task='eslint-preserve-caught-error';run='edf3-r2';campaign='eslint-preserve-caught-error-deltaflow-v3';runtime='node'}
    [pscustomobject]@{task='eslint-preserve-caught-error';run='edf3-r3';campaign='eslint-preserve-caught-error-deltaflow-v3';runtime='node'}
    [pscustomobject]@{task='pytest-plugin-entry-points';run='ppdf3-r1';campaign='pytest-plugin-entry-points-deltaflow-v3';runtime='pytest'}
    [pscustomobject]@{task='pytest-plugin-entry-points';run='ppdf3-r2';campaign='pytest-plugin-entry-points-deltaflow-v3';runtime='pytest'}
    [pscustomobject]@{task='pytest-plugin-entry-points';run='ppdf3-retry-r1';campaign='pytest-plugin-entry-points-deltaflow-v3-adoption-retry';runtime='pytest'}
    [pscustomobject]@{task='pytest-addini-type-expressions';run='padf3-r1';campaign='pytest-addini-type-expressions-deltaflow-v3';runtime='pytest'}
    [pscustomobject]@{task='pytest-addini-type-expressions';run='padf3-r2';campaign='pytest-addini-type-expressions-deltaflow-v3';runtime='pytest'}
    [pscustomobject]@{task='pytest-addini-type-expressions';run='padf3-r3';campaign='pytest-addini-type-expressions-deltaflow-v3';runtime='pytest'}
)

$results = foreach ($case in $cases) {
    $taskPath = Join-Path $Workspace "packs\tasks\$($case.task)\task.json"
    $task = Get-Content -Raw -LiteralPath $taskPath | ConvertFrom-Json
    $baseline = Join-Path $Workspace ([string]$task.baseline.checkout)
    $worktree = Join-Path $validationRoot $case.run
    & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $worktree
    if ($LASTEXITCODE -ne 0) { throw "Could not clone validation checkout for $($case.run)." }
    Invoke-Git $worktree remote remove origin | Out-Null
    Invoke-Git $worktree config core.autocrlf false | Out-Null

    $diff = Join-Path $Workspace "campaigns\$($case.campaign)\runs\$($case.run)\product.diff"
    if (-not (Test-Path -LiteralPath $diff -PathType Leaf)) { throw "Missing product diff: $diff" }
    $normalizedDiff = Join-Path $validationRoot "$($case.run).normalized.diff"
    $diffText = (Get-Content -Raw -LiteralPath $diff).Replace("`r`n", "`n")
    Write-Utf8 $normalizedDiff $diffText
    $applyOutput = @(& git -C $worktree apply --binary --whitespace=nowarn $normalizedDiff 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "Could not apply $($case.run): $($applyOutput -join [Environment]::NewLine)" }

    if ($case.runtime -eq 'node') {
        $nodeModules = Join-Path $Workspace 'candidates\eslint\node_modules'
        if (-not (Test-Path -LiteralPath (Join-Path $nodeModules 'mocha\bin\mocha.js') -PathType Leaf)) { throw 'Missing frozen ESLint node_modules.' }
        New-ArenaDirectoryLink -Path (Join-Path $worktree 'node_modules') -Target $nodeModules | Out-Null
        Push-Location $worktree
        try {
            $output = @(& node node_modules/mocha/bin/mocha.js tests/lib/rules/preserve-caught-error.js tests/tools/config-rule.js 2>&1)
            $exitCode = $LASTEXITCODE
        }
        finally { Pop-Location }
        $command = 'node node_modules/mocha/bin/mocha.js tests/lib/rules/preserve-caught-error.js tests/tools/config-rule.js'
    }
    else {
        $runtime = Join-Path $Workspace '.scratch\pytest-runtime'
        $runtimePython = Get-ArenaVenvPython $runtime
        if (-not (Test-Path -LiteralPath $runtimePython -PathType Leaf)) { throw 'Missing rebuilt pytest runtime.' }
        New-ArenaDirectoryLink -Path (Join-Path $worktree '.venv') -Target $runtime | Out-Null
        $sourceVersion = Join-Path $baseline 'src\_pytest\_version.py'
        if (-not (Test-Path -LiteralPath $sourceVersion -PathType Leaf)) {
            $sourceVersion = Join-Path (Join-Path $Workspace ([string]$task.source.checkout)) 'src\_pytest\_version.py'
        }
        $targetVersion = Join-Path $worktree 'src\_pytest\_version.py'
        if ((Test-Path -LiteralPath $sourceVersion -PathType Leaf) -and -not (Test-Path -LiteralPath $targetVersion -PathType Leaf)) {
            Copy-Item -LiteralPath $sourceVersion -Destination $targetVersion
        }
        $testFiles = if ($case.task -eq 'pytest-plugin-entry-points') {
            @('testing/test_config.py','testing/test_pluginmanager.py')
        }
        else {
            @('testing/test_config.py','testing/test_helpconfig.py')
        }
        Push-Location $worktree
        $oldPythonPath = $env:PYTHONPATH
        $oldPythonUtf8 = $env:PYTHONUTF8
        $oldPythonIoEncoding = $env:PYTHONIOENCODING
        $oldTemp = $env:TEMP
        $oldTmp = $env:TMP
        try {
            $env:PYTHONPATH = Join-Path $worktree 'src'
            $env:PYTHONUTF8 = '1'
            $env:PYTHONIOENCODING = 'utf-8'
            # Keep pytest's temp tree outside the checkout.  Nested pytester
            # processes search parent directories for pyproject.toml; placing
            # TEMP inside the checkout makes them incorrectly select the
            # candidate repository as rootdir.
            $localTemp = Join-Path $Workspace ".scratch\t\$($case.run)"
            [IO.Directory]::CreateDirectory($localTemp) | Out-Null
            $env:TEMP = $localTemp
            $env:TMP = $localTemp
            $output = @(& $runtimePython -m pytest -q @testFiles 2>&1)
            $exitCode = $LASTEXITCODE
        }
        finally {
            $env:PYTHONPATH = $oldPythonPath
            $env:PYTHONUTF8 = $oldPythonUtf8
            $env:PYTHONIOENCODING = $oldPythonIoEncoding
            $env:TEMP = $oldTemp
            $env:TMP = $oldTmp
            Pop-Location
        }
        $command = "$(if ($IsWindows) { '.venv/Scripts/python.exe' } else { '.venv/bin/python' }) -m pytest -q $($testFiles -join ' ')"
    }

    $logPath = Join-Path $reportRoot "$($case.run).log"
    Write-Utf8 $logPath ((@("COMMAND: $command") + @($output | ForEach-Object { [string]$_ }) + @("EXIT_CODE: $exitCode")) -join "`n")
    [pscustomobject]@{
        task = $case.task
        runId = $case.run
        campaign = $case.campaign
        exitCode = $exitCode
        passed = $exitCode -eq 0
        log = [IO.Path]::GetRelativePath($Workspace, $logPath).Replace('\','/')
    }
}

$summary = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    reason = 'Original focused tests could not start because the generic DeltaFlow prepare step omitted runtime junctions.'
    method = 'Fresh sealed baseline clones plus frozen product.diff plus shared frozen runtime; no candidate rerun and no product patch modification.'
    passed = @($results | Where-Object passed).Count
    total = $results.Count
    results = @($results)
}
Write-Utf8 (Join-Path $reportRoot 'summary.json') (($summary | ConvertTo-Json -Depth 8) + "`n")
$lines = @(
    '# DeltaFlow V3 runtime-gap revalidation'
    ''
    'The original candidate products were not rerun or modified. Each frozen product diff was applied to a fresh baseline clone, the missing shared runtime was attached, and the task focused command was executed.'
    ''
    '| Task | Run | Result | Log |'
    '|---|---|---:|---|'
) + @($results | ForEach-Object { "| $($_.task) | $($_.runId) | $(if($_.passed){'pass'}else{'fail'}) | $($_.log) |" })
Write-Utf8 (Join-Path $reportRoot 'summary.md') (($lines -join "`n") + "`n")
$results | Format-Table -AutoSize
[pscustomobject]@{status='complete';passed=$summary.passed;total=$summary.total;report=(Join-Path $reportRoot 'summary.md')}
