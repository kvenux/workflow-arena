[CmdletBinding()]
param([Parameter(Mandatory)][string]$Repository)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryPath = [IO.Path]::GetFullPath($Repository)
$source = Join-Path $PSScriptRoot '..\ground-truth\sdd_utf8_negotiation_evaluator_fixed_v1_hidden.py'
$target = Join-Path $repositoryPath 'tests\sdd_utf8_negotiation_evaluator_fixed_v1_hidden.py'
if (Test-Path -LiteralPath $target) { throw "Reserved hidden-test path already exists: $target" }

Copy-Item -LiteralPath $source -Destination $target
$oldPythonPath = $env:PYTHONPATH
try {
    $env:PYTHONPATH = $repositoryPath
    $python = Join-Path $repositoryPath $(if ($IsWindows) { '.venv/Scripts/python.exe' } else { '.venv/bin/python' })
    & $python -m pytest -q $target
    if ($LASTEXITCODE -ne 0) { throw "Evaluator-fixed Prometheus tests failed with exit code $LASTEXITCODE." }
}
finally {
    $env:PYTHONPATH = $oldPythonPath
    Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
}
