Set-StrictMode -Version Latest

function Invoke-BaselineGit {
    param([Parameter(Mandatory)][string[]]$Arguments)

    $output = @(& git @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "git failed: git $($Arguments -join ' ')`n$($output -join [Environment]::NewLine)"
    }
    $output
}

function Get-BaselineGitValue {
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][string[]]$Arguments
    )

    $gitArguments = @('-C', $Repository) + $Arguments
    ([string](Invoke-BaselineGit $gitArguments | Out-String)).Trim()
}

function Sync-IsolatedBaselineFromLocalSource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Baseline,
        [Parameter(Mandatory)][string]$Commit
    )

    $sourcePath = [IO.Path]::GetFullPath($Source)
    $baselinePath = [IO.Path]::GetFullPath($Baseline)

    if (-not (Test-Path -LiteralPath (Join-Path $sourcePath '.git'))) {
        throw "Pinned source is not a Git checkout: $sourcePath"
    }
    $sourceHead = Get-BaselineGitValue $sourcePath @('rev-parse', 'HEAD')
    if ($sourceHead -ne $Commit) {
        throw "Pinned source mismatch at $sourcePath`: expected $Commit, got $sourceHead"
    }
    if (@(Invoke-BaselineGit @('-C', $sourcePath, 'status', '--porcelain')).Count) {
        throw "Pinned source checkout is dirty: $sourcePath"
    }
    $sourceTree = Get-BaselineGitValue $sourcePath @('rev-parse', 'HEAD^{tree}')

    if (-not (Test-Path -LiteralPath $baselinePath)) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $baselinePath)) | Out-Null
        [IO.Directory]::CreateDirectory($baselinePath) | Out-Null
        Invoke-BaselineGit @('-C', $baselinePath, 'init', '--quiet') | Out-Null
        Invoke-BaselineGit @('-C', $baselinePath, 'config', 'core.autocrlf', 'false') | Out-Null
        Invoke-BaselineGit @(
            '-C', $baselinePath,
            'fetch', '--quiet', '--depth=1', '--no-tags',
            $sourcePath, $Commit
        ) | Out-Null
        Invoke-BaselineGit @('-C', $baselinePath, 'checkout', '--quiet', '--detach', 'FETCH_HEAD') | Out-Null
    }

    if (-not (Test-Path -LiteralPath (Join-Path $baselinePath '.git'))) {
        throw "Baseline is not a Git checkout: $baselinePath"
    }
    $baselineHead = Get-BaselineGitValue $baselinePath @('rev-parse', 'HEAD')
    $baselineTree = Get-BaselineGitValue $baselinePath @('rev-parse', 'HEAD^{tree}')
    if ($baselineHead -ne $Commit) {
        throw "Baseline commit mismatch at $baselinePath`: expected $Commit, got $baselineHead"
    }
    if ($baselineTree -ne $sourceTree) {
        throw "Baseline tree does not match pinned local source: $baselinePath"
    }
    if (@(Invoke-BaselineGit @('-C', $baselinePath, 'status', '--porcelain')).Count) {
        throw "Baseline checkout is dirty: $baselinePath"
    }
    if (@(Invoke-BaselineGit @('-C', $baselinePath, 'remote')).Count) {
        throw "Baseline checkout has remotes: $baselinePath"
    }
    $commitCount = [int](Get-BaselineGitValue $baselinePath @('rev-list', '--count', 'HEAD'))
    if ($commitCount -ne 1) {
        throw "Baseline exposes more than one commit: $baselinePath"
    }

    [pscustomobject]@{
        source = $sourcePath
        baseline = $baselinePath
        commit = $baselineHead
        tree = $baselineTree
        transport = 'local'
    }
}
