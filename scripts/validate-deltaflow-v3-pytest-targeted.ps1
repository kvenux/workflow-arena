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

$reportRoot = Join-Path $Workspace 'reports\deltaflow-v3-pytest-targeted'
[IO.Directory]::CreateDirectory($reportRoot) | Out-Null
$runtime = Get-ArenaVenvPython (Join-Path $Workspace '.scratch\pytest-runtime')
$cases = @(
    [pscustomobject]@{id='plugin-baseline';root='.scratch/deltaflow-v3-pytest-baseline-control/pytest-plugin-entry-points';tests=@('testing/test_config.py::test_disable_plugin_autoload','testing/test_config.py::test_config_blocked_default_plugins')}
    [pscustomobject]@{id='ppdf3-r2';root='.scratch/deltaflow-v3-runtime-revalidation/ppdf3-r2';tests=@('testing/test_config.py::test_disable_plugin_autoload','testing/test_config.py::test_config_blocked_default_plugins')}
    [pscustomobject]@{id='ppdf3-retry-r1';root='.scratch/deltaflow-v3-runtime-revalidation/ppdf3-retry-r1';tests=@('testing/test_config.py::test_config_blocked_default_plugins')}
    [pscustomobject]@{id='addini-baseline';root='.scratch/deltaflow-v3-pytest-baseline-control/pytest-addini-type-expressions';tests=@('testing/test_config.py::test_config_blocked_default_plugins','testing/test_config.py::TestOverrideIniArgs::test_override_ini_handled_asap')}
    [pscustomobject]@{id='padf3-r2';root='.scratch/deltaflow-v3-runtime-revalidation/padf3-r2';tests=@('testing/test_config.py::test_config_blocked_default_plugins')}
    [pscustomobject]@{id='padf3-r3';root='.scratch/deltaflow-v3-runtime-revalidation/padf3-r3';tests=@('testing/test_config.py::TestOverrideIniArgs::test_override_ini_handled_asap')}
)

$results = foreach ($case in $cases) {
    $worktree = Join-Path $Workspace $case.root
    if (-not (Test-Path -LiteralPath $worktree -PathType Container)) { throw "Missing checkout: $worktree" }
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
        $shortTemp = Join-Path $Workspace ".scratch\t\tg-$($case.id)"
        [IO.Directory]::CreateDirectory($shortTemp) | Out-Null
        $env:TEMP = $shortTemp
        $env:TMP = $shortTemp
        $output = @(& $runtime -m pytest -q @($case.tests) 2>&1)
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
    $logPath = Join-Path $reportRoot "$($case.id).log"
    Write-Utf8 $logPath ((@("TESTS: $($case.tests -join ' ')") + @($output | ForEach-Object { [string]$_ }) + @("EXIT_CODE: $exitCode")) -join "`n")
    [pscustomobject]@{id=$case.id;exitCode=$exitCode;passed=$exitCode -eq 0;log=[IO.Path]::GetRelativePath($Workspace,$logPath).Replace('\','/')}
}

$summary = [ordered]@{schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o');results=@($results)}
Write-Utf8 (Join-Path $reportRoot 'summary.json') (($summary | ConvertTo-Json -Depth 6) + "`n")
$results | Format-Table -AutoSize
