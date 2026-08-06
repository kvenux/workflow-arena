[CmdletBinding()]
param(
    [switch]$Execute
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$campaignRoot = Join-Path $workspace 'campaigns'
$openCodeCampaignRoot = Join-Path $workspace 'opencode\campaigns'
$reportRoot = Join-Path $workspace 'reports'
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$reportPath = Join-Path $reportRoot "historical-worktree-cleanup-$timestamp.json"

function Test-PathBelow([string]$Path, [string]$Root) {
    $fullPath = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $fullRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $fullPath.StartsWith($fullRoot + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Get-JsonStatus([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    try {
        $value = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
        if ($null -ne $value.PSObject.Properties['status']) { return [string]$value.status }
        'completed'
    }
    catch { 'invalid-json' }
}

function Get-DirectoryBytes([string]$Path) {
    $dummy = Join-Path $env:TEMP 'sdd-exp-cleanup-dummy'
    $output = (& robocopy.exe $Path $dummy /L /E /XJ /BYTES /NFL /NDL /NJH /R:0 /W:0 2>&1 | Out-String)
    $match = [regex]::Match($output, 'Bytes\s*:\s*([0-9]+)')
    if ($match.Success) { return [int64]$match.Groups[1].Value }
    0L
}

function Get-ActiveCampaignNames {
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($process in Get-CimInstance Win32_Process) {
        $commandLine = [string]$process.CommandLine
        if (-not $commandLine) { continue }
        foreach ($match in [regex]::Matches($commandLine, '(?i)\\(?:opencode\\)?campaigns\\([^\\\s"'']+)')) {
            $null = $names.Add([string]$match.Groups[1].Value)
        }
    }
    ,$names
}

function Write-OpenCodeRecoveryEvidence($Context, $Run, $Paths) {
    [IO.Directory]::CreateDirectory($Paths.evidence) | Out-Null
    $diffPath = Join-Path $Paths.evidence 'product.diff'
    if (-not (Test-Path -LiteralPath $diffPath -PathType Leaf)) {
        $diffLines = @(Get-OpenCodeProductDiffLines $Paths.worktree ([string]$Context.task.baseline.commit) (Get-OpenCodeDiffExclusions $Context))
        [IO.File]::WriteAllLines($diffPath, [string[]]$diffLines, [Text.UTF8Encoding]::new($false))
    }
    $statusPath = Join-Path $Paths.evidence 'git-status-before-cleanup.txt'
    $headPath = Join-Path $Paths.evidence 'git-head-before-cleanup.txt'
    [IO.File]::WriteAllLines($statusPath, [string[]]@(& git -C $Paths.worktree status --short), [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($headPath, (([string](& git -C $Paths.worktree rev-parse HEAD)).Trim() + "`n"), [Text.UTF8Encoding]::new($false))
    if (-not (Test-Path -LiteralPath $diffPath -PathType Leaf)) { throw "Failed to save OpenCode product diff: $diffPath" }
    $diffPath
}

function Write-GitRecoveryEvidence([string]$Worktree, [string]$Evidence) {
    [IO.Directory]::CreateDirectory($Evidence) | Out-Null
    $diffPath = Join-Path $Evidence 'workspace-recovery.diff'
    $baselineOutput = @(& git -C $Worktree rev-list --max-parents=0 HEAD 2>$null)
    $baselineExitCode = $LASTEXITCODE
    $baseline = @($baselineOutput | Select-Object -First 1)
    if ($baselineExitCode -ne 0 -or $baseline.Count -ne 1) { throw "Could not resolve recovery baseline: $Worktree" }
    $lines = @(& git -c core.autocrlf=false -C $Worktree diff --binary ([string]$baseline[0]) -- . 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "Could not capture tracked recovery diff: $Worktree" }
    $untracked = @(& git -c core.autocrlf=false -C $Worktree ls-files --others --exclude-standard -- 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "Could not enumerate untracked recovery files: $Worktree" }
    foreach ($relative in $untracked) {
        Push-Location $Worktree
        try {
            $newFile = @(& git -c core.autocrlf=false diff --no-index --binary -- /dev/null ([string]$relative) 2>$null)
            $diffExitCode = $LASTEXITCODE
        }
        finally { Pop-Location }
        if ($diffExitCode -notin @(0, 1)) { throw "Could not capture untracked recovery file: $relative" }
        $lines += $newFile
    }
    [IO.File]::WriteAllLines($diffPath, [string[]]$lines, [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllLines((Join-Path $Evidence 'git-status-before-cleanup.txt'), [string[]]@(& git -C $Worktree status --short), [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $Evidence 'git-head-before-cleanup.txt'), (([string](& git -C $Worktree rev-parse HEAD)).Trim() + "`n"), [Text.UTF8Encoding]::new($false))
    $diffPath
}

$activeCampaigns = Get-ActiveCampaignNames
$records = [Collections.Generic.List[object]]::new()
$targets = [Collections.Generic.List[object]]::new()

foreach ($worktree in Get-ChildItem -LiteralPath $campaignRoot -Directory | ForEach-Object {
    Get-ChildItem -LiteralPath (Join-Path $_.FullName 'runs\worktrees') -Directory -ErrorAction SilentlyContinue
}) {
    $campaign = $worktree.Parent.Parent.Parent
    $runId = $worktree.Name
    $evidence = Join-Path $campaign.FullName "runs\$runId"
    $statePath = Join-Path $evidence 'state.json'
    $manifestPath = Join-Path $evidence 'manifest.json'
    $status = Get-JsonStatus $statePath
    if (-not $status -and (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { $status = Get-JsonStatus $manifestPath }
    if ($status -ne 'completed' -or $activeCampaigns.Contains($campaign.Name)) { continue }
    $patches = @(@('product.diff', 'product-code.diff', 'workspace.diff') | ForEach-Object { Join-Path $evidence $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    if (-not $patches.Count) {
        try { $patches = @(Write-GitRecoveryEvidence $worktree.FullName $evidence) }
        catch {
            $records.Add([ordered]@{lane='codex';campaign=$campaign.Name;runId=$runId;path=$worktree.FullName;action='skipped-no-recovery-patch';bytes=0;error=$_.Exception.Message})
            continue
        }
    }
    $base = Join-Path $campaign.FullName "state\run-bases\$runId"
    $targets.Add([pscustomobject]@{lane='codex';campaign=$campaign.Name;runId=$runId;path=$worktree.FullName;base=$base;evidence=$evidence;patches=@($patches)})
}

if (Test-Path -LiteralPath $openCodeCampaignRoot -PathType Container) {
    . (Join-Path $workspace 'opencode\engine\lib.ps1')
    $openCodeExperiments = @{}
    foreach ($experimentFile in Get-ChildItem -LiteralPath (Join-Path $workspace 'opencode\experiments') -Filter '*.json' -File -Recurse) {
        try {
            $definition = Get-Content -Raw -LiteralPath $experimentFile.FullName | ConvertFrom-Json
            if ($null -eq $definition.PSObject.Properties['campaignRoot']) { continue }
            $context = Get-OpenCodeContext $experimentFile.FullName
            $openCodeExperiments[[IO.Path]::GetFullPath($context.campaign).TrimEnd('\')] = [pscustomobject]@{path=$experimentFile.FullName;context=$context}
        }
        catch { continue }
    }
    foreach ($campaign in Get-ChildItem -LiteralPath $openCodeCampaignRoot -Directory) {
        if ($activeCampaigns.Contains($campaign.Name)) { continue }
        $campaignKey = [IO.Path]::GetFullPath($campaign.FullName).TrimEnd('\')
        if (-not $openCodeExperiments.ContainsKey($campaignKey)) {
            foreach ($worktree in Get-ChildItem -LiteralPath (Join-Path $campaign.FullName 'runs') -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                Get-Item -LiteralPath (Join-Path $_.FullName 'worktree') -ErrorAction SilentlyContinue
            } | Where-Object { $_.PSIsContainer }) {
                $runRoot = $worktree.Parent
                if ((Get-JsonStatus (Join-Path $runRoot.FullName 'state.json')) -ne 'completed') { continue }
                $targets.Add([pscustomobject]@{lane='opencode-generic';campaign=$campaign.Name;runId=$runRoot.Name;path=$worktree.FullName;base='';evidence=(Join-Path $runRoot.FullName 'evidence')})
            }
            continue
        }
        $context = $openCodeExperiments[$campaignKey].context
        foreach ($run in @($context.experiment.runs)) {
            $paths = Get-RunPaths $context ([string]$run.id)
            if ((Get-JsonStatus $paths.state) -ne 'completed' -or -not (Test-Path -LiteralPath $paths.worktree -PathType Container)) { continue }
            $targets.Add([pscustomobject]@{lane='opencode';campaign=$campaign.Name;runId=[string]$run.id;path=$paths.worktree;base='';evidence=$paths.evidence;context=$context;run=$run;paths=$paths})
        }
    }
}

foreach ($target in $targets) {
    $allowedRoot = if ($target.lane -eq 'codex') { $campaignRoot } else { $openCodeCampaignRoot }
    if (-not (Test-PathBelow $target.path $allowedRoot)) { throw "Unsafe cleanup target: $($target.path)" }
    $bytes = Get-DirectoryBytes $target.path
    $record = [ordered]@{
        lane = $target.lane
        campaign = $target.campaign
        runId = $target.runId
        path = $target.path
        bytes = $bytes
        action = if ($Execute) { 'pending' } else { 'dry-run' }
        recoveryEvidence = @()
        error = $null
    }
    try {
        if ($target.lane -eq 'opencode') {
            $record.recoveryEvidence = @(Write-OpenCodeRecoveryEvidence $target.context $target.run $target.paths)
        }
        elseif ($target.lane -eq 'opencode-generic') {
            $record.recoveryEvidence = @(Write-GitRecoveryEvidence $target.path $target.evidence)
        }
        else {
            $record.recoveryEvidence = @($target.patches)
        }
        if ($Execute) {
            if (Test-Path -LiteralPath $target.base -PathType Container) {
                & git -C $target.base worktree remove --force $target.path
                if ($LASTEXITCODE -ne 0 -and (Test-Path -LiteralPath $target.path -PathType Container)) {
                    # Git for Windows can unregister a worktree but fail to
                    # remove its top-level node_modules junction. Remove only
                    # verified immediate reparse points, then retry the exact
                    # already-validated worktree directory with PowerShell.
                    foreach ($child in Get-ChildItem -LiteralPath $target.path -Force | Where-Object {
                        $_.Attributes -band [IO.FileAttributes]::ReparsePoint
                    }) {
                        Remove-Item -LiteralPath $child.FullName -Force
                    }
                    Remove-Item -LiteralPath $target.path -Recurse -Force
                    & git -C $target.base worktree prune
                }
            }
            else {
                Remove-Item -LiteralPath $target.path -Recurse -Force
            }
            if (Test-Path -LiteralPath $target.path) { throw 'Target still exists after cleanup.' }
            $record.action = 'removed'
        }
    }
    catch {
        $record.action = 'failed'
        $record.error = $_.Exception.Message
    }
    $records.Add($record)
}

[IO.Directory]::CreateDirectory($reportRoot) | Out-Null
$removedRecords = @($records | Where-Object { $_['action'] -eq 'removed' })
$skippedRecords = @($records | Where-Object { [string]$_['action'] -like 'skipped-*' })
$failedRecords = @($records | Where-Object { $_['action'] -eq 'failed' })
$bytesSelected = [int64](($records | ForEach-Object { [int64]$_['bytes'] } | Measure-Object -Sum).Sum)
$bytesRemoved = [int64](($removedRecords | ForEach-Object { [int64]$_['bytes'] } | Measure-Object -Sum).Sum)
$report = [ordered]@{
    schemaVersion = 1
    generatedAtUtc = [DateTime]::UtcNow.ToString('o')
    execute = [bool]$Execute
    workspace = $workspace
    preservedRoots = @(
        (Join-Path $workspace 'baselines'),
        (Join-Path $workspace 'candidates'),
        (Join-Path $workspace 'tools'),
        'campaigns/*/state/run-bases/*'
    )
    activeCampaigns = @($activeCampaigns | Sort-Object)
    totals = [ordered]@{
        targets = $targets.Count
        removed = $removedRecords.Count
        skipped = $skippedRecords.Count
        failed = $failedRecords.Count
        bytesSelected = $bytesSelected
        bytesRemoved = $bytesRemoved
    }
    records = @($records)
}
[IO.File]::WriteAllText($reportPath, ($report | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
$report.totals | Format-List
"Report: $reportPath"
