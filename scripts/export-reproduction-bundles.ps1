[CmdletBinding()]
param(
    [string]$OutputDirectory = '.scratch/reproduction-bundles',
    [switch]$IncludeGroundTruth
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$outputRoot = if ([IO.Path]::IsPathRooted($OutputDirectory)) { [IO.Path]::GetFullPath($OutputDirectory) } else { [IO.Path]::GetFullPath((Join-Path $workspace $OutputDirectory)) }
if (Test-Path -LiteralPath $outputRoot) {
    if (@(Get-ChildItem -LiteralPath $outputRoot -Force).Count) {
        throw "Bundle output directory is not empty: $outputRoot"
    }
}
else {
    [IO.Directory]::CreateDirectory($outputRoot) | Out-Null
}

function Read-TaskManifests {
    Get-ChildItem -LiteralPath (Join-Path $workspace 'packs\tasks') -Directory |
        ForEach-Object {
            $path = Join-Path $_.FullName 'task.json'
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
            }
        }
}

function Export-GitBundle($Task, [string]$Kind, [string]$Checkout, [string]$Commit, [string]$Tree, [switch]$SealTree) {
    $source = [IO.Path]::GetFullPath((Join-Path $workspace $Checkout))
    if (-not (Test-Path -LiteralPath (Join-Path $source '.git'))) {
        throw "Missing Git checkout for $($Task.id)/$Kind`: $source"
    }
    $actualCommit = (& git -C $source rev-parse HEAD 2>$null | Out-String).Trim()
    $actualTree = (& git -C $source rev-parse 'HEAD^{tree}' 2>$null | Out-String).Trim()
    if ($actualCommit -ne $Commit) { throw "$($Task.id)/$Kind commit mismatch: $actualCommit" }
    if ($Tree -and $actualTree -ne $Tree) { throw "$($Task.id)/$Kind tree mismatch: $actualTree" }
    if (@(& git -C $source status --porcelain 2>$null).Count) { throw "$($Task.id)/$Kind checkout is dirty: $source" }

    $fileName = "$($Task.id).$Kind.bundle"
    $bundlePath = Join-Path $outputRoot $fileName
    $bundleCommit = $Commit
    if ($SealTree) {
        $temporaryRef = 'refs/workflow-arena-export/' + [guid]::NewGuid().ToString('N')
        $previous = @{
            GIT_AUTHOR_NAME=$env:GIT_AUTHOR_NAME; GIT_AUTHOR_EMAIL=$env:GIT_AUTHOR_EMAIL; GIT_AUTHOR_DATE=$env:GIT_AUTHOR_DATE
            GIT_COMMITTER_NAME=$env:GIT_COMMITTER_NAME; GIT_COMMITTER_EMAIL=$env:GIT_COMMITTER_EMAIL; GIT_COMMITTER_DATE=$env:GIT_COMMITTER_DATE
        }
        try {
            $env:GIT_AUTHOR_NAME='Workflow Arena'; $env:GIT_AUTHOR_EMAIL='workflow-arena@example.invalid'; $env:GIT_AUTHOR_DATE='2000-01-01T00:00:00Z'
            $env:GIT_COMMITTER_NAME='Workflow Arena'; $env:GIT_COMMITTER_EMAIL='workflow-arena@example.invalid'; $env:GIT_COMMITTER_DATE='2000-01-01T00:00:00Z'
            $bundleCommit = ('Sealed Ground Truth reference' | & git -C $source commit-tree $actualTree | Out-String).Trim()
            if ($LASTEXITCODE -ne 0) { throw "Could not commit sealed reference for $($Task.id)." }
            & git -C $source update-ref $temporaryRef $bundleCommit
            if ($LASTEXITCODE -ne 0) { throw "Could not set sealed reference for $($Task.id)." }
            & git -C $source bundle create $bundlePath $temporaryRef
            if ($LASTEXITCODE -ne 0) { throw "git bundle failed for $($Task.id)/$Kind" }
        }
        finally {
            & git -C $source update-ref -d $temporaryRef 2>$null
            foreach ($key in $previous.Keys) {
                if ($null -eq $previous[$key]) { Remove-Item -LiteralPath "env:$key" -ErrorAction SilentlyContinue }
                else { Set-Item -LiteralPath "env:$key" -Value $previous[$key] }
            }
        }
    }
    else {
        & git -C $source bundle create $bundlePath HEAD
        if ($LASTEXITCODE -ne 0) { throw "git bundle failed for $($Task.id)/$Kind" }
    }
    $heads = @(& git bundle list-heads $bundlePath 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not ($heads -match "^$bundleCommit ")) { throw "Bundle verification failed: $bundlePath" }

    [pscustomobject][ordered]@{
        task = [string]$Task.id
        kind = $Kind
        file = $fileName
        checkout = $Checkout.Replace('\', '/')
        commit = $bundleCommit
        sourceCommit = $Commit
        tree = $actualTree
        sha256 = (Get-FileHash -LiteralPath $bundlePath -Algorithm SHA256).Hash.ToLowerInvariant()
        bytes = (Get-Item -LiteralPath $bundlePath).Length
    }
}

$entries = @()
foreach ($task in @(Read-TaskManifests | Sort-Object id)) {
    if ($IncludeGroundTruth) {
        $entries += Export-GitBundle $task 'reference' ([string]$task.assets.reference) ([string]$task.reference.commit) ([string]$task.reference.tree) -SealTree
    }
}

$manifest = [pscustomobject][ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    includesGroundTruth = $IncludeGroundTruth.IsPresent
    entries = $entries
}
$manifestPath = Join-Path $outputRoot 'bundles.json'
[IO.File]::WriteAllText($manifestPath, (($manifest | ConvertTo-Json -Depth 8) + "`n"), [Text.UTF8Encoding]::new($false))

[pscustomobject]@{
    valid = $true
    output = $outputRoot
    bundles = $entries.Count
    bytes = [long](($entries | Measure-Object bytes -Sum).Sum)
    manifest = $manifestPath
}
