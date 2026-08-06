[CmdletBinding()]
param(
    [string]$Workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Utf8([string]$Path, [string]$Content) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}

$campaigns = @(
    [pscustomobject]@{campaign='cli-item-list-fields-deltaflow-v3';task='cli-item-list-fields'}
    [pscustomobject]@{campaign='eslint-preserve-caught-error-deltaflow-v3';task='eslint-preserve-caught-error'}
    [pscustomobject]@{campaign='pytest-plugin-entry-points-deltaflow-v3';task='pytest-plugin-entry-points'}
    [pscustomobject]@{campaign='pytest-plugin-entry-points-deltaflow-v3-adoption-retry';task='pytest-plugin-entry-points'}
    [pscustomobject]@{campaign='pytest-addini-type-expressions-deltaflow-v3';task='pytest-addini-type-expressions'}
    [pscustomobject]@{campaign='bat-sanitize-deltaflow-v3';task='bat-sanitize'}
    [pscustomobject]@{campaign='sqlmodel-field-constraints-deltaflow-v3';task='sqlmodel-field-constraints'}
    [pscustomobject]@{campaign='axum-custom-executor-deltaflow-v3';task='axum-custom-executor'}
    [pscustomobject]@{campaign='prometheus-deltaflow-v3';task='prometheus-utf8-negotiation'}
)

$patchRoot = Join-Path $Workspace '.scratch\deltaflow-v3-worktree-restore-patches'
[IO.Directory]::CreateDirectory($patchRoot) | Out-Null

$results = foreach ($entry in $campaigns) {
    $campaignRoot = Join-Path $Workspace "campaigns\$($entry.campaign)"
    $runsRoot = Join-Path $campaignRoot 'runs'
    $task = Get-Content -Raw -LiteralPath (Join-Path $Workspace "packs\tasks\$($entry.task)\task.json") | ConvertFrom-Json
    $baseline = Join-Path $Workspace ([string]$task.baseline.checkout)
    $expectedHead = [string]$task.baseline.commit
    $worktreesRoot = Join-Path $runsRoot 'worktrees'
    [IO.Directory]::CreateDirectory($worktreesRoot) | Out-Null

    $runDirectories = @(Get-ChildItem -LiteralPath $runsRoot -Directory | Where-Object {
        $_.Name -notin @('worktrees','spec-worktrees') -and (Test-Path -LiteralPath (Join-Path $_.FullName 'product.diff') -PathType Leaf)
    })
    foreach ($runDirectory in $runDirectories) {
        $runId = $runDirectory.Name
        $target = Join-Path $worktreesRoot $runId
        if (-not (Test-Path -LiteralPath $target)) {
            & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $target
            if ($LASTEXITCODE -ne 0) { throw "Could not clone baseline for $runId." }
            & git -C $target remote remove origin
            if ($LASTEXITCODE -ne 0) { throw "Could not remove remote for $runId." }
            & git -C $target config core.autocrlf false
            if ($LASTEXITCODE -ne 0) { throw "Could not configure worktree for $runId." }
        }

        $head = (& git -C $target rev-parse HEAD).Trim()
        if ($LASTEXITCODE -ne 0 -or $head -ne $expectedHead) { throw "Unexpected baseline HEAD for ${runId}: $head" }
        $remoteCount = @(& git -C $target remote).Count
        if ($LASTEXITCODE -ne 0 -or $remoteCount -ne 0) { throw "Restored worktree has a remote: $runId" }

        $productDiff = Join-Path $runDirectory.FullName 'product.diff'
        $normalizedPatch = Join-Path $patchRoot "$runId.diff"
        $diffText = (Get-Content -Raw -LiteralPath $productDiff).Replace("`r`n", "`n")
        Write-Utf8 $normalizedPatch $diffText
        $reverseCheck = @(& git -C $target apply --check --reverse $normalizedPatch 2>&1)
        $alreadyApplied = $LASTEXITCODE -eq 0
        if (-not $alreadyApplied) {
            $reverseCheck = @(& git -C $target apply --check --reverse --ignore-space-change $normalizedPatch 2>&1)
            $alreadyApplied = $LASTEXITCODE -eq 0
        }
        if (-not $alreadyApplied) {
            $status = @(& git -C $target status --short)
            if ($LASTEXITCODE -ne 0 -or $status.Count -ne 0) {
                throw "Existing worktree is neither clean nor reverse-verified: $runId"
            }
            $applyOutput = @(& git -C $target apply --binary --whitespace=nowarn $normalizedPatch 2>&1)
            if ($LASTEXITCODE -ne 0) {
                $applyOutput = @(& git -C $target apply --binary --ignore-space-change --whitespace=nowarn $normalizedPatch 2>&1)
            }
            if ($LASTEXITCODE -ne 0) { throw "Could not restore ${runId}: $($applyOutput -join [Environment]::NewLine)" }
        }
        $reverseCheck = @(& git -C $target apply --check --reverse --ignore-space-change $normalizedPatch 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "Reverse verification failed for ${runId}: $($reverseCheck -join [Environment]::NewLine)" }

        [pscustomobject]@{
            campaign = $entry.campaign
            task = $entry.task
            runId = $runId
            head = $head
            reverseApplyVerified = $true
            worktree = [IO.Path]::GetRelativePath($Workspace, $target).Replace('\','/')
        }
    }
}

$reportPath = Join-Path $Workspace 'reports\deltaflow-v3-worktree-restoration.json'
$summary = [ordered]@{
    schemaVersion = 1
    restoredAtUtc = [DateTime]::UtcNow.ToString('o')
    method = 'Fresh sealed baseline clone plus normalized frozen product.diff; reverse git apply check proves each recorded patch is present.'
    count = @($results).Count
    results = @($results)
}
Write-Utf8 $reportPath (($summary | ConvertTo-Json -Depth 7) + "`n")
$results | Group-Object campaign | Select-Object Name,Count | Format-Table -AutoSize
[pscustomobject]@{status='complete';count=@($results).Count;report=$reportPath}
