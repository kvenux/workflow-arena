[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Validate','Generate','Show','Confirm','Freeze')][string]$Action,
    [string]$Registry = (Join-Path $PSScriptRoot 'full-baselines.json'),
    [string]$TaskId,
    [string]$StagingRoot,
    [switch]$InvokeModel,
    [string]$CodexCommand,
    [string]$FixtureSource,
    [switch]$FixtureMode,
    [string]$Confirmation,
    [string]$ApprovedBy
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$schemaPath = Join-Path $PSScriptRoot 'full-baselines.schema.json'
if (-not $StagingRoot) {
    $StagingRoot = Join-Path $workspace '.scratch\matrixspec-harness-evolution-h0\full-baselines'
}

function Resolve-BaselinePath([string]$Base, [string]$Value) {
    if ([IO.Path]::IsPathRooted($Value)) { return [IO.Path]::GetFullPath($Value) }
    [IO.Path]::GetFullPath((Join-Path $Base $Value))
}

function Get-BaselineSha256([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-BaselineGit([string]$Repository, [string[]]$Arguments) {
    $output = @(& git -C $Repository @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "git failed in '$Repository': $($output -join [Environment]::NewLine)" }
    $output
}

function Get-BaselineGitValue([string]$Repository, [string[]]$Arguments) {
    ([string](Invoke-BaselineGit $Repository $Arguments | Out-String)).Trim()
}

function Assert-CodeBaseline($Entry) {
    $checkout = Resolve-BaselinePath $workspace ([string]$Entry.codeBaseline.checkout)
    if (-not (Test-Path -LiteralPath (Join-Path $checkout '.git'))) { throw "Code baseline is not a Git checkout: $checkout" }
    $head = Get-BaselineGitValue $checkout @('rev-parse','HEAD')
    if ($head -ne [string]$Entry.codeBaseline.commit) {
        throw "$($Entry.taskId): code baseline HEAD mismatch; expected $($Entry.codeBaseline.commit), got $head"
    }
    if (@(Invoke-BaselineGit $checkout @('status','--porcelain')).Count) { throw "$($Entry.taskId): code baseline is dirty" }
    if (@(Invoke-BaselineGit $checkout @('remote')).Count) { throw "$($Entry.taskId): code baseline has a Git remote" }
    if ([int](Get-BaselineGitValue $checkout @('rev-list','--count','HEAD')) -ne 1) {
        throw "$($Entry.taskId): code baseline exposes Git history"
    }
    $taskPackPath = Resolve-BaselinePath $workspace ([string]$Entry.taskPack)
    $taskPack = Get-Content -Raw -LiteralPath $taskPackPath | ConvertFrom-Json
    $treeProperty = $taskPack.baseline.PSObject.Properties['tree']
    if ($null -ne $treeProperty -and [string]$treeProperty.Value) {
        $tree = Get-BaselineGitValue $checkout @('rev-parse','HEAD^{tree}')
        if ($tree -ne [string]$treeProperty.Value) { throw "$($Entry.taskId): code baseline tree mismatch" }
    }
    [pscustomobject]@{checkout=$checkout;commit=$head;tree=(Get-BaselineGitValue $checkout @('rev-parse','HEAD^{tree}'))}
}

function Write-BaselineJson([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    $temporary = "$Path.tmp"
    [IO.File]::WriteAllText($temporary, (($Value | ConvertTo-Json -Depth 12) + "`n"), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Read-BaselineRegistry([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing baseline registry: $Path" }
    $raw = Get-Content -Raw -LiteralPath $Path
    if (-not ($raw | Test-Json -SchemaFile $schemaPath -ErrorAction SilentlyContinue)) {
        throw "Baseline registry does not match $schemaPath`: $Path"
    }
    $raw | ConvertFrom-Json
}

function Get-BaselineTask($RegistryValue, [string]$Id) {
    $matches = @($RegistryValue.tasks | Where-Object taskId -eq $Id)
    if ($matches.Count -ne 1) { throw "Expected one baseline registry entry for '$Id', found $($matches.Count)." }
    $matches[0]
}

function Test-BaselineRegistry($RegistryValue, [string]$RegistryPath, [switch]$RequireApproved) {
    $errors = [Collections.Generic.List[string]]::new()
    $registryDirectory = Split-Path -Parent ([IO.Path]::GetFullPath($RegistryPath))
    $tasks = @($RegistryValue.tasks)
    if ($tasks.Count -ne [int]$RegistryValue.expectedTaskCount) {
        $errors.Add("Registry expected $($RegistryValue.expectedTaskCount) tasks but contains $($tasks.Count).")
    }
    $duplicates = @($tasks | Group-Object taskId | Where-Object Count -ne 1)
    if ($duplicates.Count) { $errors.Add("Duplicate task IDs: $(($duplicates.Name) -join ', ')") }

    foreach ($entry in $tasks) {
        $taskPackPath = Resolve-BaselinePath $workspace ([string]$entry.taskPack)
        if (-not (Test-Path -LiteralPath $taskPackPath -PathType Leaf)) {
            $errors.Add("$($entry.taskId): missing task pack $taskPackPath")
            continue
        }
        try { $taskPack = Get-Content -Raw -LiteralPath $taskPackPath | ConvertFrom-Json }
        catch { $errors.Add("$($entry.taskId): invalid task pack JSON"); continue }
        if ([string]$taskPack.id -ne [string]$entry.taskId) { $errors.Add("$($entry.taskId): task pack id mismatch") }
        if ([string]$taskPack.baseline.commit -ne [string]$entry.codeBaseline.commit) { $errors.Add("$($entry.taskId): code baseline commit mismatch") }
        if ([string]$taskPack.baseline.checkout -ne [string]$entry.codeBaseline.checkout) { $errors.Add("$($entry.taskId): code baseline checkout mismatch") }
        if ([string]$entry.bootstrap.model -ne 'gpt-5.6-luna' -or [string]$entry.bootstrap.reasoningEffort -ne 'xhigh') {
            $errors.Add("$($entry.taskId): bootstrap role must be Luna/xhigh")
        }

        $status = [string]$entry.humanReview.status
        if ($status -eq 'pending') {
            if ($null -ne $entry.documents.spec.sha256 -or $null -ne $entry.documents.design.sha256 -or
                $null -ne $entry.humanReview.approvedBy -or $null -ne $entry.humanReview.approvedAtUtc) {
                $errors.Add("$($entry.taskId): pending entry must not contain frozen hashes or approval identity")
            }
            if ($RequireApproved) { $errors.Add("$($entry.taskId): full baseline is pending human approval") }
            continue
        }
        if ($status -ne 'approved') {
            if ($RequireApproved) { $errors.Add("$($entry.taskId): full baseline status is $status") }
            continue
        }
        if (-not [string]$entry.humanReview.approvedBy -or -not [string]$entry.humanReview.approvedAtUtc) {
            $errors.Add("$($entry.taskId): approved baseline lacks human approval provenance")
        }
        foreach ($kind in @('spec','design')) {
            $record = $entry.documents.$kind
            $path = Resolve-BaselinePath $registryDirectory ([string]$record.path)
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                $errors.Add("$($entry.taskId): missing approved $kind at $path")
                continue
            }
            $actual = Get-BaselineSha256 $path
            if ([string]$record.sha256 -ne $actual) { $errors.Add("$($entry.taskId): approved $kind SHA-256 mismatch") }
        }
    }
    if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
    [pscustomobject]@{
        valid = $true
        registryId = [string]$RegistryValue.registryId
        tasks = $tasks.Count
        approved = @($tasks | Where-Object { $_.humanReview.status -eq 'approved' }).Count
        ready = @($tasks | Where-Object { $_.humanReview.status -ne 'approved' }).Count -eq 0
    }
}

function Get-StageDirectory([string]$Id) {
    Resolve-BaselinePath $StagingRoot $Id
}

function Assert-StageDocuments([string]$Directory) {
    foreach ($name in @('spec.md','design.md')) {
        $path = Join-Path $Directory $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing staged baseline document: $path" }
        if ((Get-Item -LiteralPath $path).Length -eq 0) { throw "Staged baseline document is empty: $path" }
    }
}

function New-BaselinePrompt($Entry, [string]$Directory) {
    $taskPackPath = Resolve-BaselinePath $workspace ([string]$Entry.taskPack)
    $taskPack = Get-Content -Raw -LiteralPath $taskPackPath | ConvertFrom-Json
    $taskPath = Resolve-BaselinePath $workspace ([string]$taskPack.assets.task)
    $taskText = Get-Content -Raw -LiteralPath $taskPath
    $source = Resolve-BaselinePath $workspace ([string]$Entry.codeBaseline.checkout)
    $staging = [IO.Path]::GetFullPath($Directory)
    @"
Create a task-conditioned, full current-state MatrixSpec baseline for the pinned
code checkout below. This is baseline bootstrap, not Candidate execution.

Task ID: $($Entry.taskId)
Pinned code checkout (read-only source): $source
Pinned code commit: $($Entry.codeBaseline.commit)

Frozen task:

$taskText

Exclusive task-data boundary:
- Allowed read-only source root: $source
- Allowed staging root: $staging

These are the only permitted task-data roots. Do not attempt to read, enumerate,
search, or probe any path outside them; a failed or denied attempt is still a
boundary violation. Prohibited paths include parent traversal (``..``), HOME or ``~``,
user caches including Cargo, npm, or pip caches, other ``/tmp`` or ``/private/tmp``
directories, the canonical repository, sibling checkouts or runs, reference,
ground-truth, or hidden-test inputs, and the filesystem root or system directories.

Do not perform dependency or package-manager discovery, install dependencies, or
run tests to find dependencies or caches. Create the current-state documents only
from static inspection of the pinned source. You may call a necessary system
executable, but its cwd and all task-data path arguments must stay inside the two
allowed roots. If the source does not contain enough information, record the
missing fact as unknown instead of looking outside the allowed roots.

Do not use the network or implement the task. Write only these two files in the
staging root: spec.md and design.md. They must describe the current system before
the requested change, with enough behavioral and architectural context for the
later delta workflow. Do not claim human approval and do not write anywhere else.
"@
}

function Invoke-BaselineModel([string]$Directory, [string]$Prompt, $Entry) {
    $executable = if ($CodexCommand) { $CodexCommand } else { (Get-Command $(if ($IsWindows) { 'codex.cmd' } else { 'codex' }) -ErrorAction Stop).Source }
    $stdout = Join-Path $Directory 'generation.jsonl'
    $stderr = Join-Path $Directory 'generation.stderr.txt'
    $final = Join-Path $Directory 'generation.final.txt'
    $arguments = @(
        'exec','--json','--ignore-user-config',
        '-m',[string]$Entry.bootstrap.model,
        '-c',"model_reasoning_effort=`"$([string]$Entry.bootstrap.reasoningEffort)`"",
        '-c','web_search="disabled"',
        '-c','sandbox_workspace_write.network_access=false',
        '-c','approval_policy="never"',
        '-s','workspace-write','-C',$Directory,'-o',$final,'-'
    )
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $executable
    $info.WorkingDirectory = $Directory
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($argument in $arguments) { $null = $info.ArgumentList.Add($argument) }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $info
    if (-not $process.Start()) { throw "Could not start baseline bootstrap model for $($Entry.taskId)." }
    $process.StandardInput.Write($Prompt)
    $process.StandardInput.Close()
    $stdoutText = $process.StandardOutput.ReadToEndAsync()
    $stderrText = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(10800000)) {
        $process.Kill($true)
        throw "Baseline bootstrap timed out for $($Entry.taskId)."
    }
    [IO.File]::WriteAllText($stdout, $stdoutText.Result, [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($stderr, $stderrText.Result, [Text.UTF8Encoding]::new($false))
    if ($process.ExitCode -ne 0) { throw "Baseline bootstrap model failed for $($Entry.taskId); see $stderr" }
}

$registryPath = [IO.Path]::GetFullPath($Registry)
$registryValue = Read-BaselineRegistry $registryPath

if ($Action -eq 'Validate') {
    Test-BaselineRegistry $registryValue $registryPath -RequireApproved
    return
}
if (-not $TaskId) { throw "-TaskId is required for baseline action $Action." }
$entry = Get-BaselineTask $registryValue $TaskId
$null = Test-BaselineRegistry $registryValue $registryPath
$stageDirectory = Get-StageDirectory $TaskId

switch ($Action) {
    'Generate' {
        $null = Assert-CodeBaseline $entry
        [IO.Directory]::CreateDirectory($stageDirectory) | Out-Null
        $prompt = New-BaselinePrompt $entry $stageDirectory
        [IO.File]::WriteAllText((Join-Path $stageDirectory 'request.md'), $prompt, [Text.UTF8Encoding]::new($false))
        if ($FixtureSource) {
            if (-not $FixtureMode) { throw '-FixtureSource is restricted to explicit fixture mode.' }
            foreach ($name in @('spec.md','design.md')) {
                $source = Join-Path ([IO.Path]::GetFullPath($FixtureSource)) $name
                if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing fixture baseline document: $source" }
                Copy-Item -LiteralPath $source -Destination (Join-Path $stageDirectory $name) -Force
            }
        }
        elseif ($InvokeModel) {
            Invoke-BaselineModel $stageDirectory $prompt $entry
        }
        else {
            [pscustomobject]@{taskId=$TaskId;status='model-invocation-required';staging=$stageDirectory;request=(Join-Path $stageDirectory 'request.md')}
            return
        }
        Assert-StageDocuments $stageDirectory
        [pscustomobject]@{taskId=$TaskId;status='generated-not-approved';staging=$stageDirectory}
    }
    'Show' {
        Assert-StageDocuments $stageDirectory
        $receipt = [ordered]@{
            schemaVersion=1;taskId=$TaskId;shownAtUtc=[DateTime]::UtcNow.ToString('o')
            specSha256=Get-BaselineSha256 (Join-Path $stageDirectory 'spec.md')
            designSha256=Get-BaselineSha256 (Join-Path $stageDirectory 'design.md')
        }
        Write-BaselineJson (Join-Path $stageDirectory 'shown.json') $receipt
        [pscustomobject]@{
            taskId=$TaskId;status='awaiting-human-confirmation'
            spec=(Get-Content -Raw -LiteralPath (Join-Path $stageDirectory 'spec.md'))
            design=(Get-Content -Raw -LiteralPath (Join-Path $stageDirectory 'design.md'))
        }
    }
    'Confirm' {
        Assert-StageDocuments $stageDirectory
        if (-not $ApprovedBy) { throw '-ApprovedBy is required for human confirmation.' }
        $expected = "APPROVE BASELINE $TaskId"
        if ($Confirmation -cne $expected) { throw "Human confirmation must be exactly: $expected" }
        $shownPath = Join-Path $stageDirectory 'shown.json'
        if (-not (Test-Path -LiteralPath $shownPath -PathType Leaf)) { throw 'Run Show before Confirm.' }
        $shown = Get-Content -Raw -LiteralPath $shownPath | ConvertFrom-Json
        $specSha = Get-BaselineSha256 (Join-Path $stageDirectory 'spec.md')
        $designSha = Get-BaselineSha256 (Join-Path $stageDirectory 'design.md')
        if ([string]$shown.specSha256 -ne $specSha -or [string]$shown.designSha256 -ne $designSha) {
            throw 'Staged documents changed after Show; show them again before confirmation.'
        }
        $approval = [ordered]@{
            schemaVersion=1;taskId=$TaskId;status='human-confirmed';approvedBy=$ApprovedBy
            approvedAtUtc=[DateTime]::UtcNow.ToString('o');specSha256=$specSha;designSha256=$designSha
        }
        Write-BaselineJson (Join-Path $stageDirectory 'approval.json') $approval
        [pscustomobject]@{taskId=$TaskId;status='human-confirmed';approvedBy=$ApprovedBy}
    }
    'Freeze' {
        $null = Assert-CodeBaseline $entry
        Assert-StageDocuments $stageDirectory
        $approvalPath = Join-Path $stageDirectory 'approval.json'
        if (-not (Test-Path -LiteralPath $approvalPath -PathType Leaf)) { throw 'Human confirmation is required before Freeze.' }
        $approvalRaw = [IO.File]::ReadAllText($approvalPath)
        $approval = $approvalRaw | ConvertFrom-Json
        $approvalDocument = [Text.Json.JsonDocument]::Parse($approvalRaw)
        try { $approvedAtUtc = $approvalDocument.RootElement.GetProperty('approvedAtUtc').GetString() }
        finally { $approvalDocument.Dispose() }
        if ([string]$approval.taskId -ne $TaskId -or [string]$approval.status -ne 'human-confirmed') { throw 'Invalid human approval receipt.' }
        if (-not $approvedAtUtc) { throw 'Human approval receipt lacks approvedAtUtc.' }
        $specSource = Join-Path $stageDirectory 'spec.md'
        $designSource = Join-Path $stageDirectory 'design.md'
        $specSha = Get-BaselineSha256 $specSource
        $designSha = Get-BaselineSha256 $designSource
        if ([string]$approval.specSha256 -ne $specSha -or [string]$approval.designSha256 -ne $designSha) {
            throw 'Staged documents changed after human confirmation.'
        }
        $registryDirectory = Split-Path -Parent $registryPath
        foreach ($pair in @(
            [pscustomobject]@{source=$specSource;target=Resolve-BaselinePath $registryDirectory ([string]$entry.documents.spec.path);sha=$specSha},
            [pscustomobject]@{source=$designSource;target=Resolve-BaselinePath $registryDirectory ([string]$entry.documents.design.path);sha=$designSha}
        )) {
            if (Test-Path -LiteralPath $pair.target -PathType Leaf) {
                if ((Get-BaselineSha256 $pair.target) -ne $pair.sha) { throw "Refusing to overwrite a different frozen baseline: $($pair.target)" }
            }
            else {
                [IO.Directory]::CreateDirectory((Split-Path -Parent $pair.target)) | Out-Null
                Copy-Item -LiteralPath $pair.source -Destination $pair.target
            }
        }
        $entry.documents.spec.sha256 = $specSha
        $entry.documents.design.sha256 = $designSha
        $entry.humanReview.status = 'approved'
        $entry.humanReview.approvedBy = [string]$approval.approvedBy
        $entry.humanReview.approvedAtUtc = $approvedAtUtc
        Write-BaselineJson $registryPath $registryValue
        [pscustomobject]@{taskId=$TaskId;status='frozen';specSha256=$specSha;designSha256=$designSha;registry=$registryPath}
    }
}
