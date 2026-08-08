[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'platform.ps1')

$root = Join-Path ([IO.Path]::GetTempPath()) ('workflow-arena-platform-' + [guid]::NewGuid().ToString('n'))
[IO.Directory]::CreateDirectory($root) | Out-Null
try {
    if (-not (Test-ArenaPathWithin (Join-Path $root 'child') $root)) { throw 'Child path was rejected.' }
    if (Test-ArenaPathWithin (Join-Path $root '..') $root) { throw 'Parent path was accepted.' }
    if ([string]::IsNullOrWhiteSpace((Get-ArenaUserHome))) { throw 'User home was not resolved.' }

    $venv = Join-Path $root 'venv'
    $expectedPython = Join-Path $venv $(if ($IsWindows) { 'Scripts/python.exe' } else { 'bin/python' })
    if ((Get-ArenaVenvPython $venv) -ne $expectedPython) { throw 'Virtualenv Python path is wrong.' }

    $target = Join-Path $root 'target'
    $link = Join-Path $root 'link'
    [IO.Directory]::CreateDirectory($target) | Out-Null
    New-ArenaDirectoryLink -Path $link -Target $target | Out-Null
    if (-not (Test-Path -LiteralPath $link -PathType Container)) { throw 'Runtime directory link was not created.' }

    $echoExecutable = if ($IsWindows) { (Get-Command pwsh -ErrorAction Stop).Source } else { '/bin/echo' }
    $echoPrefix = if ($IsWindows) { @('-NoLogo','-NoProfile','-Command','Write-Output') } else { @() }
    $wrapper = New-ArenaCommandWrapper -Directory (Join-Path $root 'bin') -Name 'arena-echo' -Executable $echoExecutable -PrefixArguments $echoPrefix
    $output = (& $wrapper 'wrapper-ready' | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $output -ne 'wrapper-ready') { throw "Command wrapper failed: $output" }

    'engine platform self-test passed'
}
finally {
    if ((Test-ArenaPathWithin $root ([IO.Path]::GetTempPath())) -and (Test-Path -LiteralPath $root)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
