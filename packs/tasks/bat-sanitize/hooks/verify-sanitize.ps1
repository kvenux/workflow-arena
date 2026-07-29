[CmdletBinding()]
param([Parameter(Mandatory)][string]$Repository)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryPath = [IO.Path]::GetFullPath($Repository)
$source = Join-Path $PSScriptRoot '..\ground-truth\sdd_sanitize_hidden.rs'
$target = Join-Path $repositoryPath 'tests\sdd_sanitize_hidden.rs'
if (Test-Path -LiteralPath $target) {
    throw "Reserved hidden-test path already exists: $target"
}

Copy-Item -LiteralPath $source -Destination $target
try {
    Push-Location $repositoryPath
    try {
        & cargo test --locked --offline --no-default-features --features minimal-application --test sdd_sanitize_hidden
        if ($LASTEXITCODE -ne 0) { throw "Hidden sanitize tests failed with exit code $LASTEXITCODE." }
    }
    finally {
        Pop-Location
    }
}
finally {
    Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
}
