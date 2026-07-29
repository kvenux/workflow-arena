[CmdletBinding()]
param([Parameter(Mandatory)][string]$Repository)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryPath = [IO.Path]::GetFullPath($Repository)
$source = Join-Path $PSScriptRoot '..\ground-truth\sdd_custom_executor_hidden.rs'
$target = Join-Path $repositoryPath 'axum\tests\sdd_custom_executor_hidden.rs'
if (Test-Path -LiteralPath $target) { throw "Reserved hidden-test path already exists: $target" }

Copy-Item -LiteralPath $source -Destination $target
try {
    Push-Location $repositoryPath
    try {
        & cargo test --locked --offline -p axum --test sdd_custom_executor_hidden
        if ($LASTEXITCODE -ne 0) { throw "Hidden Axum tests failed with exit code $LASTEXITCODE." }
    }
    finally {
        Pop-Location
    }
}
finally {
    Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
}
