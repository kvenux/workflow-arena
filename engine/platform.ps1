Set-StrictMode -Version Latest

function Get-ArenaUserHome {
    $userHome = [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
    if ([string]::IsNullOrWhiteSpace($userHome)) { throw 'Could not resolve the current user home directory.' }
    [IO.Path]::GetFullPath($userHome)
}

function Get-ArenaAuthPath {
    Join-Path (Get-ArenaUserHome) '.codex/auth.json'
}

function Get-ArenaVenvBinDirectory([string]$VenvRoot) {
    Join-Path $VenvRoot $(if ($IsWindows) { 'Scripts' } else { 'bin' })
}

function Get-ArenaVenvPython([string]$VenvRoot) {
    Join-Path (Get-ArenaVenvBinDirectory $VenvRoot) $(if ($IsWindows) { 'python.exe' } else { 'python' })
}

function New-ArenaDirectoryLink {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Target
    )

    if (Test-Path -LiteralPath $Path) { return Get-Item -LiteralPath $Path }
    [IO.Directory]::CreateDirectory((Split-Path -Parent ([IO.Path]::GetFullPath($Path)))) | Out-Null
    $itemType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
    New-Item -ItemType $itemType -Path $Path -Target $Target
}

function Test-ArenaPathWithin([string]$Path, [string]$Root) {
    $relative = [IO.Path]::GetRelativePath(
        [IO.Path]::GetFullPath($Root),
        [IO.Path]::GetFullPath($Path)
    )
    -not [IO.Path]::IsPathRooted($relative) -and
        $relative -ne '..' -and
        -not $relative.StartsWith('..' + [IO.Path]::DirectorySeparatorChar, [StringComparison]::Ordinal)
}

function Invoke-ArenaCommandString {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Command)

    & pwsh -NoLogo -NoProfile -NonInteractive -Command $Command
}

function New-ArenaCommandWrapper {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Executable,
        [string[]]$PrefixArguments = @()
    )

    [IO.Directory]::CreateDirectory($Directory) | Out-Null
    if ($IsWindows) {
        $path = Join-Path $Directory "$Name.cmd"
        $parts = @($Executable) + $PrefixArguments | ForEach-Object { '"' + ($_ -replace '"', '""') + '"' }
        $contents = "@echo off`r`n$($parts -join ' ') %*`r`n"
    }
    else {
        $path = Join-Path $Directory $Name
        $singleQuoteEscape = "'" + [char]34 + "'" + [char]34 + "'"
        $parts = @($Executable) + $PrefixArguments | ForEach-Object { "'" + ([string]$_).Replace("'", $singleQuoteEscape) + "'" }
        $contents = "#!/bin/sh`nexec $($parts -join ' ') `"`$@`"`n"
    }
    [IO.File]::WriteAllText($path, $contents, [Text.UTF8Encoding]::new($false))
    if (-not $IsWindows) {
        & chmod 755 $path
        if ($LASTEXITCODE -ne 0) { throw "Could not mark command wrapper executable: $path" }
    }
    $path
}
