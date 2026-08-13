Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\platform.ps1')))

function Read-MatrixJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing JSON: $Path" }
    Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function Write-MatrixJson([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    $temporary = "$Path.tmp"
    [IO.File]::WriteAllText($temporary, (($Value | ConvertTo-Json -Depth 20) + "`n"), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Write-MatrixText([string]$Path, [string]$Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Value, [Text.UTF8Encoding]::new($false))
}

function Get-MatrixTextSha256([string]$Value) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Value)
    $hash = [Security.Cryptography.SHA256]::HashData($bytes)
    ([Convert]::ToHexString($hash)).ToLowerInvariant()
}

function Get-MatrixValue($Object, [string]$Name, $Default = $null) {
    if ($null -eq $Object) { return $Default }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    $property.Value
}

function Get-MatrixCodexExecutable([string]$Command = '') {
    $source = if ($Command) { $Command } else { (Get-Command $(if ($IsWindows) { 'codex.cmd' } else { 'codex' }) -ErrorAction Stop).Source }
    if ($IsWindows) { return $source }
    $candidates = [Collections.Generic.List[string]]::new()
    $candidates.Add([IO.Path]::GetFullPath($source))
    try {
        $item = Get-Item -LiteralPath $source -ErrorAction Stop
        if ($item.LinkType) {
            $target = $item.ResolveLinkTarget($true)
            if ($null -ne $target) { $candidates.Add([IO.Path]::GetFullPath($target.FullName)) }
        }
    }
    catch {}
    $candidates.Add('/Applications/ChatGPT.app/Contents/Resources/codex')
    foreach ($candidate in @($candidates | Select-Object -Unique)) {
        $hostExecutable = Join-Path (Split-Path -Parent $candidate) 'codex-code-mode-host'
        if ((Test-Path -LiteralPath $candidate -PathType Leaf) -and (Test-Path -LiteralPath $hostExecutable -PathType Leaf)) { return $candidate }
    }
    throw "Matrix Codex executable has no sibling codex-code-mode-host: $source"
}

function Get-MatrixResumeStageKey($ResumeStage) {
    $nextAction = [string](Get-MatrixValue $ResumeStage 'nextAction' '')
    if ($nextAction -eq 'done') { return 'done' }
    if ($nextAction -eq 'review') { return 'review' }
    if ($null -ne $ResumeStage.PSObject.Properties['stage']) {
        return [string]$ResumeStage.stage.key
    }
    throw 'MatrixSpec resume response omitted both a terminal action and a stage.'
}

function Get-MatrixBaselineConfiguration($Row) {
    $explicitMode = $null -ne $Row.factors.PSObject.Properties['baselineMode']
    if ($explicitMode) {
        $mode = [string]$Row.factors.baselineMode
        if ($mode -notin @('none','spec-only','full-docs')) {
            throw "Unsupported MatrixSpec baselineMode: $mode"
        }
        $source = if ($mode -eq 'spec-only') { [string](Get-MatrixValue $Row.factors 'specBaselineSource' 'generated') } else { 'none' }
        if ($source -notin @('none','generated','task-asset')) {
            throw "Unsupported MatrixSpec specBaselineSource: $source"
        }
        return [pscustomobject]@{
            mode = $mode
            source = $source
            protocol = if ($source -eq 'task-asset') { 'spec-only-dense-v1' } elseif ($mode -in @('none','spec-only')) { 'spec-only-v1' } else { 'legacy-full-docs-v1' }
            preImplementationSpec = ($mode -in @('spec-only','full-docs'))
            preImplementationDesign = ($mode -eq 'full-docs')
            specOnlyWorkflow = ($mode -in @('none','spec-only'))
            legacyManifest = $false
        }
    }

    # Historical manifests predate baselineMode. Preserve their exact
    # fullBaseline behavior, including the two-document done gate.
    $fullBaseline = [bool](Get-MatrixValue $Row.factors 'fullBaseline' $false)
    [pscustomobject]@{
        mode = if ($fullBaseline) { 'full-docs' } else { 'none' }
        source = if ($fullBaseline) { 'generated' } else { 'none' }
        protocol = 'legacy-full-docs-v1'
        preImplementationSpec = $fullBaseline
        preImplementationDesign = $fullBaseline
        specOnlyWorkflow = $false
        legacyManifest = $true
    }
}

function Resolve-MatrixPath([string]$Base, [string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) { return [IO.Path]::GetFullPath($Path) }
    [IO.Path]::GetFullPath((Join-Path $Base $Path))
}

function Get-MatrixTaskRuntimeEnvironment($Context,[string]$Worktree) {
    $runtime = Get-MatrixValue $Context.task 'runtime' $null
    $rust = Get-MatrixValue $runtime 'rust' $null
    if ($null -eq $rust) { return @{} }

    $root = Resolve-MatrixPath $Context.workspace ([string](Get-MatrixValue $rust 'target' ''))
    $cargoHome = Join-Path $root 'cargo-home'
    $rustupHome = Join-Path $root 'rustup-home'
    $pathParts = @(
        (Join-Path $Worktree '.experiment-bin'),
        (Join-Path $cargoHome 'bin'),
        $env:PATH
    )
    @{
        PATH = $pathParts -join [IO.Path]::PathSeparator
        CARGO_HOME = $cargoHome
        RUSTUP_HOME = $rustupHome
        RUSTUP_TOOLCHAIN = [string](Get-MatrixValue $rust 'version' '')
        CARGO_NET_OFFLINE = 'true'
        CARGO_TERM_COLOR = 'never'
        CARGO_TARGET_DIR = Join-Path $Worktree 'target'
    }
}

function Get-MatrixContext([string]$ExperimentPath, [string]$PlanPath) {
    $resolvedExperiment = (Resolve-Path -LiteralPath $ExperimentPath).Path
    $experiment = Read-MatrixJson $resolvedExperiment
    $experimentDirectory = Split-Path -Parent $resolvedExperiment
    $workspace = Resolve-MatrixPath $experimentDirectory ([string](Get-MatrixValue $experiment 'workspaceRoot' '../..'))
    $taskPath = Resolve-MatrixPath $experimentDirectory ([string]$experiment.taskPack)
    $task = Read-MatrixJson $taskPath
    $campaign = Resolve-MatrixPath $workspace ([string]$experiment.driverConfig.campaignRoot)
    $plan = Read-MatrixJson $PlanPath
    $capabilityPath = Resolve-MatrixPath $experimentDirectory ([string]$experiment.capabilities.matrixSpec)
    $capability = Read-MatrixJson $capabilityPath
    $matrixRoot = Resolve-MatrixPath $workspace ([string]$capability.source.checkout)
    $referenceRoot = Resolve-MatrixPath $workspace ([string]$task.assets.reference)
    [pscustomobject]@{
        experimentPath = $resolvedExperiment
        experimentDirectory = $experimentDirectory
        workspace = $workspace
        experiment = $experiment
        taskPath = $taskPath
        task = $task
        campaign = $campaign
        plan = $plan
        capabilityPath = $capabilityPath
        capability = $capability
        matrixRoot = $matrixRoot
        matrixCli = Join-Path $matrixRoot 'bin\matspec.js'
        referenceRoot = $referenceRoot
    }
}

function Invoke-MatrixGit([string]$Repository, [Parameter(ValueFromRemainingArguments)][string[]]$Arguments) {
    $output = & git -C $Repository @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git failed in '$Repository': $($output -join [Environment]::NewLine)" }
    $output
}

function Assert-MatrixFrozenGit([string]$Repository, [string]$Commit, [switch]$AllowDirty) {
    if (-not (Test-Path -LiteralPath $Repository -PathType Container)) { throw "Missing Git repository: $Repository" }
    $head = ([string](Invoke-MatrixGit $Repository rev-parse HEAD)).Trim()
    if ($head -ne $Commit) { throw "Unexpected HEAD in '$Repository': $head" }
    if (([int]([string](Invoke-MatrixGit $Repository rev-list --count HEAD)).Trim()) -ne 1) { throw "Repository is not single-commit: $Repository" }
    if (@(Invoke-MatrixGit $Repository remote).Count) { throw "Repository exposes remotes: $Repository" }
    if (-not $AllowDirty -and @(Invoke-MatrixGit $Repository status --porcelain).Count) { throw "Repository is dirty: $Repository" }
    $head
}

function Initialize-MatrixCodexHome([string]$CodexHome, [string]$AuthSource, [string]$Model, [string]$Effort) {
    [IO.Directory]::CreateDirectory($CodexHome) | Out-Null
    if (-not (Test-Path -LiteralPath $AuthSource -PathType Leaf)) { throw "Missing Codex auth: $AuthSource" }
    Copy-Item -LiteralPath $AuthSource -Destination (Join-Path $CodexHome 'auth.json') -Force
    $config = @"
model = "$Model"
model_reasoning_effort = "$Effort"
approval_policy = "never"
web_search = "disabled"

[features]
multi_agent = false

[sandbox_workspace_write]
network_access = false
"@
    Write-MatrixText (Join-Path $CodexHome 'config.toml') ($config + "`n")
}

function Stop-MatrixWorkingDirectoryProcesses([string]$WorkingDirectory) {
    if (-not $IsWindows) { return 0 }
    $resolved = [IO.Path]::GetFullPath($WorkingDirectory).TrimEnd('\')
    $matches = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessId -ne $PID -and
        -not [string]::IsNullOrWhiteSpace([string]$_.CommandLine) -and
        ([string]$_.CommandLine).IndexOf($resolved, [StringComparison]::OrdinalIgnoreCase) -ge 0
    } | Sort-Object CreationDate -Descending)
    foreach ($match in $matches) {
        Stop-Process -Id ([int]$match.ProcessId) -Force -ErrorAction SilentlyContinue
    }
    $matches.Count
}

function Invoke-MatrixProcess {
    param(
        [string]$Executable,
        [string[]]$Arguments,
        [string]$WorkingDirectory,
        [string]$StdoutPath,
        [string]$StderrPath,
        [int]$TimeoutMinutes,
        [int]$TimeoutSeconds = 0,
        [string]$InputText = '',
        [hashtable]$Environment = @{}
    )
    if ($TimeoutSeconds -le 0 -and $TimeoutMinutes -le 0) {
        throw 'A positive process timeout is required.'
    }
    [IO.Directory]::CreateDirectory((Split-Path -Parent $StdoutPath)) | Out-Null
    [IO.Directory]::CreateDirectory((Split-Path -Parent $StderrPath)) | Out-Null
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $Executable
    $info.WorkingDirectory = $WorkingDirectory
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $utf8 = [Text.UTF8Encoding]::new($false)
    $info.StandardInputEncoding = $utf8
    $info.StandardOutputEncoding = $utf8
    $info.StandardErrorEncoding = $utf8
    foreach ($argument in $Arguments) { $null = $info.ArgumentList.Add($argument) }
    foreach ($entry in $Environment.GetEnumerator()) { $info.Environment[[string]$entry.Key] = [string]$entry.Value }
    $started = [DateTime]::UtcNow
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $info
    if (-not $process.Start()) { throw "Failed to start: $Executable" }
    if ($InputText) { $process.StandardInput.Write($InputText) }
    $process.StandardInput.Close()
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $timeoutMilliseconds = if ($TimeoutSeconds -gt 0) { $TimeoutSeconds * 1000 } else { $TimeoutMinutes * 60 * 1000 }
    $timedOut = -not $process.WaitForExit($timeoutMilliseconds)
    if ($timedOut) {
        $process.Kill($true)
        $process.WaitForExit()
        $null = Stop-MatrixWorkingDirectoryProcesses $WorkingDirectory
    }
    $stdoutClosed = $stdoutTask.Wait(5000)
    $stderrClosed = $stderrTask.Wait(5000)
    if (-not $stdoutClosed -or -not $stderrClosed) {
        # A successful parent may leave a test/docs child holding the inherited
        # stdout pipe. The candidate turn is already over, so clean up only
        # processes whose command line is rooted in this run's worktree.
        $null = Stop-MatrixWorkingDirectoryProcesses $WorkingDirectory
        if (-not $stdoutClosed) { $stdoutClosed = $stdoutTask.Wait(5000) }
        if (-not $stderrClosed) { $stderrClosed = $stderrTask.Wait(5000) }
    }
    $stdout = if ($stdoutClosed) { $stdoutTask.Result } else { '[stdout stream did not close after process termination]' }
    $stderr = if ($stderrClosed) { $stderrTask.Result } else { '[stderr stream did not close after process termination]' }
    Write-MatrixText $StdoutPath $stdout
    Write-MatrixText $StderrPath $stderr
    [pscustomobject]@{
        exitCode = $process.ExitCode
        timedOut = $timedOut
        startedAtUtc = $started.ToString('o')
        endedAtUtc = [DateTime]::UtcNow.ToString('o')
        durationSeconds = [math]::Round(([DateTime]::UtcNow - $started).TotalSeconds, 3)
        stdout = $stdout
        stderr = $stderr
    }
}

function Get-MatrixLogSummary([string[]]$Paths) {
    $summary = [ordered]@{
        threadId = ''
        finalMessage = ''
        turns = 0
        parseErrors = 0
        toolCalls = 0
        usage = [ordered]@{ inputTokens=0L; cachedInputTokens=0L; outputTokens=0L; reasoningOutputTokens=0L; totalTokens=0L }
    }
    foreach ($path in @($Paths | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) })) {
        foreach ($line in [IO.File]::ReadLines($path)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try { $event = $line | ConvertFrom-Json } catch { $summary.parseErrors++; continue }
            if ($event.type -eq 'thread.started') { $summary.threadId = [string]$event.thread_id }
            if ($event.type -eq 'turn.started') { $summary.turns++ }
            if ($event.type -eq 'item.completed') {
                if ($event.item.type -eq 'agent_message') { $summary.finalMessage = [string]$event.item.text }
                elseif ($event.item.type -notin @('reasoning')) { $summary.toolCalls++ }
            }
            if ($event.type -eq 'turn.completed' -and $null -ne $event.usage) {
                $inputTokens = [long]$event.usage.input_tokens
                $outputTokens = [long]$event.usage.output_tokens
                $summary.usage.inputTokens += $inputTokens
                $summary.usage.cachedInputTokens += [long]$event.usage.cached_input_tokens
                $summary.usage.outputTokens += $outputTokens
                $summary.usage.reasoningOutputTokens += [long]$event.usage.reasoning_output_tokens
                $summary.usage.totalTokens += $inputTokens + $outputTokens
            }
        }
    }
    [pscustomobject]$summary
}

function New-MatrixCodexArguments([string]$Model, [string]$Effort, [string]$FinalPath, [string]$ThreadId = '', [string]$WorkingDirectory = '', [string]$Permissions = ':workspace') {
    $common = @(
        '--json', '--ignore-user-config', '-m', $Model,
        '-c', "model_reasoning_effort=`"$Effort`"",
        '-c', "default_permissions=`"$Permissions`"",
        '-c', 'approval_policy="on-request"',
        '-c', 'approvals_reviewer="auto_review"',
        '-c', 'web_search="disabled"',
        '-c', 'features.multi_agent=false',
        '-c', 'sandbox_workspace_write.network_access=false'
    )
    if ($ThreadId) { return @('exec','resume') + $common + @('-o',$FinalPath,$ThreadId,'-') }
    @('exec') + $common + @('-C',$WorkingDirectory,'-o',$FinalPath,'-')
}

function Test-MatrixCapacityFailure($Result) {
    $text = ([string]$Result.stdout) + "`n" + ([string]$Result.stderr)
    $text -match '(?i)selected model is at capacity|model(?:\s+is)?\s+at capacity'
}

function Invoke-MatrixCodexTurn {
    param(
        [string]$Worktree, [string]$CodexHome, [string]$Prompt, [string]$LogRoot,
        [string]$Actor, [int]$Turn, [string]$Model, [string]$Effort,
        [int]$TimeoutMinutes, [string]$ThreadId = '', [string]$Permissions = ':workspace',
        [hashtable]$RuntimeEnvironment = @{}
    )
    $prefix = '{0}-turn-{1:d2}' -f $Actor,$Turn
    $stdout = Join-Path $LogRoot "$prefix.jsonl"
    $stderr = Join-Path $LogRoot "$prefix.stderr.txt"
    $final = Join-Path $LogRoot "$prefix.final.txt"
    $pathValue = (Join-Path $Worktree '.experiment-bin') + [IO.Path]::PathSeparator + $env:PATH
    $environment = @{ CODEX_HOME=$CodexHome; PATH=$pathValue; MATSPEC_LANG='en'; MATSPEC_NPM_REGISTRY='http://127.0.0.1:9' }
    foreach ($entry in $RuntimeEnvironment.GetEnumerator()) {
        $environment[[string]$entry.Key] = [string]$entry.Value
    }
    $retryThread = $ThreadId
    $result = $null
    $capacityRetries = 3
    for ($attempt = 0; $attempt -le $capacityRetries; $attempt++) {
        $arguments = New-MatrixCodexArguments -Model $Model -Effort $Effort -FinalPath $final -ThreadId $retryThread -WorkingDirectory $Worktree -Permissions $Permissions
        $result = Invoke-MatrixProcess -Executable (Get-MatrixCodexExecutable) -Arguments $arguments -WorkingDirectory $Worktree -StdoutPath $stdout -StderrPath $stderr -TimeoutMinutes $TimeoutMinutes -InputText $Prompt -Environment $environment
        if ($result.exitCode -eq 0 -or -not (Test-MatrixCapacityFailure $result) -or $attempt -eq $capacityRetries) { break }

        $attemptNumber = $attempt + 1
        $attemptPrefix = "$prefix.capacity-attempt-$('{0:d2}' -f $attemptNumber)"
        foreach ($artifact in @(
            [pscustomobject]@{source=$stdout;suffix='jsonl'},
            [pscustomobject]@{source=$stderr;suffix='stderr.txt'},
            [pscustomobject]@{source=$final;suffix='final.txt'}
        )) {
            if (Test-Path -LiteralPath $artifact.source -PathType Leaf) {
                Move-Item -LiteralPath $artifact.source -Destination (Join-Path $LogRoot "$attemptPrefix.$($artifact.suffix)") -Force
            }
        }
        if (-not $retryThread) {
            $attemptSummary = Get-MatrixLogSummary @((Join-Path $LogRoot "$attemptPrefix.jsonl"))
            if ($attemptSummary.threadId) { $retryThread = [string]$attemptSummary.threadId }
        }
        Start-Sleep -Seconds (15 * $attemptNumber)
    }
    if ($result.timedOut) { throw "$Actor turn timed out." }
    if ($result.exitCode -ne 0) { throw "$Actor turn exited $($result.exitCode); see $stderr" }
    $result | Add-Member -NotePropertyName stdoutPath -NotePropertyValue $stdout
    $result | Add-Member -NotePropertyName finalPath -NotePropertyValue $final
    $result
}

function Invoke-MatrixCli {
    param(
        $Context, [string]$Worktree, [string]$CodexHome, [string[]]$Arguments,
        [string]$EvidenceRoot, [string]$Name, [int]$TimeoutMinutes = 10,
        [bool]$AllowFailure = $false
    )
    $stdout = Join-Path $EvidenceRoot "$Name.stdout.txt"
    $stderr = Join-Path $EvidenceRoot "$Name.stderr.txt"
    $pathValue = (Join-Path $Worktree '.experiment-bin') + [IO.Path]::PathSeparator + $env:PATH
    $environment = @{ CODEX_HOME=$CodexHome; PATH=$pathValue; MATSPEC_LANG='en'; MATSPEC_NPM_REGISTRY='http://127.0.0.1:9' }
    $nodeArguments = @($Context.matrixCli) + $Arguments
    $result = Invoke-MatrixProcess -Executable (Get-Command node -ErrorAction Stop).Source -Arguments $nodeArguments -WorkingDirectory $Worktree -StdoutPath $stdout -StderrPath $stderr -TimeoutMinutes $TimeoutMinutes -Environment $environment
    if ($result.timedOut) { throw "MatrixSpec command timed out: $($Arguments -join ' ')" }
    if ($result.exitCode -ne 0 -and -not $AllowFailure) { throw "MatrixSpec command failed: $($Arguments -join ' '); see $stdout and $stderr" }
    try { $payload = $result.stdout | ConvertFrom-Json } catch { $payload = $null }
    [pscustomobject]@{ process=$result; payload=$payload; stdoutPath=$stdout; stderrPath=$stderr }
}

function Invoke-MatrixDoneFinalization {
    param($Context,$Paths,$Baseline,[string]$Profile,[string]$ThreadId='')
    $candidateHome = Join-Path $Paths.homeRoot 'candidate'
    if ($Baseline.specOnlyWorkflow -and $Baseline.preImplementationSpec) {
        Restore-MatrixFullSpec $Paths
    }
    $finalRule = if ($Baseline.specOnlyWorkflow -and $Baseline.preImplementationSpec) {
        'The controller has restored the authoritative spec.md only for terminal finalization. Merge the accepted delta-spec into it. Do not create design.md. The specification must have a real content diff from the pre-implementation baseline and match the final implementation.'
    }
    elseif ($Baseline.specOnlyWorkflow) {
        'The registered no-baseline arm kept spec.md absent through review. Create spec.md for the first time now from repository facts, accepted change artifacts, and final code. Do not create design.md.'
    }
    elseif ($Baseline.preImplementationSpec) {
        'Merge the accepted delta-spec into matspec/specs/spec.md and refresh matspec/specs/design.md from the confirmed tasks implementation approach plus the final code. Both full documents must have a real content diff from the generated pre-implementation baseline and must match the final implementation.'
    } else {
        'The registered ablation kept both full documents absent through review. Create matspec/specs/spec.md and matspec/specs/design.md for the first time now from repository facts, accepted change artifacts, and final code. Do not claim that a pre-implementation full baseline existed.'
    }
    $documentScope = if ($Baseline.specOnlyWorkflow) {
        'This protocol has no full design document. Update and verify spec.md only.'
    } else {
        'Use tasks.md as the confirmed file-level design input and verify both full-document diffs.'
    }
    $finalPrompt = @"
Complete MatrixSpec done finalization for this experiment. $finalRule
The frozen workflow profile is $Profile. Neither light nor standard has a
delta-design artifact. $documentScope
Run the focused package tests and inspect the final product diff. Do not run `matspec done`; the harness owns the
terminal state transition. End with exactly:
MATSPEC_STAGE_READY
"@
    $finalTurn = Invoke-MatrixStageTurn $Context $Paths 'candidate-main' 'candidate' $finalPrompt $ThreadId
    $thread = [string]$finalTurn.summary.threadId
    $doneName = if (Test-Path -LiteralPath (Join-Path $Paths.evidence 'change-done.stdout.txt')) { 'change-done-resume' } else { 'change-done' }
    $done = Invoke-MatrixCli $Context $Paths.worktree $candidateHome @('done','--json') $Paths.evidence $doneName 10 $true
    if ($null -ne $done.payload -and -not $done.payload.ok -and [string]$done.payload.code -eq 'FULL_DOCS_NOT_UPDATED') {
        $details = $done.payload | ConvertTo-Json -Depth 8
        $repairAction = if ($Baseline.specOnlyWorkflow) {
            'merge the accepted delta-spec into `matspec/specs/spec.md`, ensure it has a substantive diff, and do not create design.md'
        } else {
            'merge the accepted delta-spec into `matspec/specs/spec.md` and refresh `matspec/specs/design.md` from tasks.md and the final implementation, preserving existing full documents when this arm began with them; inspect both full-document diffs and ensure both have substantive changes'
        }
        $repairPrompt = @"
MatrixSpec rejected done finalization because the full documents were not
actually refreshed. Correct only this finalization defect now: $repairAction.

Done gate result:
$details

Do not run `matspec done`. End with exactly:
MATSPEC_STAGE_READY
"@
        $repair = Invoke-MatrixStageTurn $Context $Paths 'candidate-main' 'candidate' $repairPrompt $thread
        $thread = [string]$repair.summary.threadId
        $done = Invoke-MatrixCli $Context $Paths.worktree $candidateHome @('done','--json') $Paths.evidence "$doneName-retry" 10 $true
    }
    if ($null -eq $done.payload -or -not $done.payload.ok) {
        $failure = if ($null -eq $done.payload) { 'no JSON payload' } else { $done.payload | ConvertTo-Json -Compress -Depth 8 }
        throw "MatrixSpec done failed after finalization repair: $failure"
    }
    $requiredFiles = if ($Baseline.specOnlyWorkflow) { @('matspec\specs\spec.md') } else { @('matspec\specs\spec.md','matspec\specs\design.md') }
    foreach ($file in $requiredFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $Paths.worktree $file) -PathType Leaf)) { throw "Done finalization omitted required full document: $file" }
    }
    if ($Baseline.specOnlyWorkflow) { Assert-MatrixNoDesignDocument $Paths 'done finalization' }
    [pscustomobject]@{threadId=$thread;done=$done.payload}
}

function Add-MatrixProcessRecord([string]$Path, [string]$Actor, [string]$Phase, $Result) {
    $record = [ordered]@{ actor=$Actor; phase=$Phase; startedAtUtc=$Result.startedAtUtc; endedAtUtc=$Result.endedAtUtc; durationSeconds=$Result.durationSeconds; exitCode=$Result.exitCode; timedOut=$Result.timedOut }
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    ($record | ConvertTo-Json -Compress) | Add-Content -LiteralPath $Path -Encoding utf8NoBOM
}

function Get-MatrixRunPaths($Context, [string]$RunId) {
    [pscustomobject]@{
        evidence = Join-Path $Context.campaign "runs\$RunId"
        worktree = Join-Path $Context.campaign "runs\worktrees\$RunId"
        base = Join-Path $Context.campaign "state\run-bases\$RunId"
        homeRoot = Join-Path $Context.campaign "state\codex-homes\$RunId"
    }
}

function Initialize-MatrixPythonRuntime($Context,$Paths,$Runtime,[string]$Baseline) {
    $pythonRuntime = Get-MatrixValue $Runtime 'python' $null
    $preflightCommands = @(Get-MatrixValue $Runtime 'preflightCommands' @())
    $venvLinks = @(Get-MatrixValue $Runtime 'links' @() | Where-Object {
        ([string]$_.path).Replace('\','/') -in @('.venv','./.venv','venv')
    })
    if ($venvLinks.Count -gt 1) { throw 'Runtime manifest declares more than one .venv link.' }

    $baselineVenv = Join-Path $Baseline '.venv'
    $worktreeVenv = Join-Path $Paths.worktree '.venv'
    $declaredTarget = ''
    if ($venvLinks.Count -eq 1) {
        $declaredTarget = Resolve-MatrixPath $Context.workspace ([string]$venvLinks[0].target)
    }
    elseif ($null -ne $pythonRuntime) {
        $declaredTarget = Resolve-MatrixPath $Context.workspace ([string]$pythonRuntime.target)
    }

    if ($IsMacOS) {
        # A copied virtualenv retains absolute/interpreter-relative loader state
        # and is not relocatable on macOS. Only mount a runtime that the task
        # manifest explicitly declared.
        if ($declaredTarget) {
            if (-not (Test-Path -LiteralPath $declaredTarget -PathType Container)) { throw "Missing prepared Python runtime: $declaredTarget" }
            if (Test-Path -LiteralPath $worktreeVenv) {
                $venvItem = Get-Item -Force -LiteralPath $worktreeVenv
                if ($venvItem.LinkType -notin @('Junction','SymbolicLink')) {
                    throw "macOS run worktree contains a copied .venv; expected a manifest-declared shared runtime link: $worktreeVenv"
                }
                $linkTarget = [string]@($venvItem.Target)[0]
                $resolvedTarget = if ([IO.Path]::IsPathRooted($linkTarget)) {
                    [IO.Path]::GetFullPath($linkTarget)
                }
                else {
                    [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $worktreeVenv) $linkTarget))
                }
                if ($resolvedTarget -ne [IO.Path]::GetFullPath($declaredTarget)) {
                    throw "Run worktree .venv points to an unexpected runtime: $resolvedTarget"
                }
            }
            else {
                New-ArenaDirectoryLink -Path $worktreeVenv -Target $declaredTarget | Out-Null
            }
        }
    }
    else {
        # Preserve the historical Windows/Linux behavior. Their prepared
        # runtimes were already exercised with private copies by this driver.
        if (Test-Path -LiteralPath $baselineVenv -PathType Container) {
            $venvItem = Get-Item -Force -LiteralPath $worktreeVenv -ErrorAction SilentlyContinue
            if ($null -eq $venvItem) {
                Copy-Item -LiteralPath $baselineVenv -Destination $worktreeVenv -Recurse
            }
            elseif ($venvItem.LinkType -in @('Junction','SymbolicLink')) {
                Remove-Item -LiteralPath $worktreeVenv
                Copy-Item -LiteralPath $baselineVenv -Destination $worktreeVenv -Recurse
            }
        }
        if ($null -ne $pythonRuntime -and -not (Test-Path -LiteralPath $worktreeVenv)) {
            if (-not (Test-Path -LiteralPath $declaredTarget -PathType Container)) { throw "Missing prepared Python runtime: $declaredTarget" }
            Copy-Item -LiteralPath $declaredTarget -Destination $worktreeVenv -Recurse
        }
    }

    if ($null -eq $pythonRuntime -and $venvLinks.Count -eq 0 -and $preflightCommands.Count -eq 0) { return $null }
    $interpreter = $null
    if ($null -ne $pythonRuntime -or $venvLinks.Count -gt 0) {
        $python = Get-ArenaVenvPython $worktreeVenv
        if (-not (Test-Path -LiteralPath $python -PathType Leaf)) { throw "Prepared Python runtime has no interpreter in the final worktree: $python" }
        $stdout = Join-Path $Paths.evidence 'python-runtime-preflight.stdout.txt'
        $stderr = Join-Path $Paths.evidence 'python-runtime-preflight.stderr.txt'
        $result = Invoke-MatrixProcess -Executable $python -Arguments @('--version') -WorkingDirectory $Paths.worktree -StdoutPath $stdout -StderrPath $stderr -TimeoutMinutes 2
        $interpreter = [ordered]@{executable=$python;exitCode=$result.exitCode;timedOut=$result.timedOut}
        if ($result.timedOut -or $result.exitCode -ne 0) {
            $failureReceipt = [ordered]@{
                schemaVersion=1;sharedLink=([bool]($IsMacOS -and $declaredTarget));target=$declaredTarget
                interpreter=$interpreter;commands=@();recordedAtUtc=[DateTime]::UtcNow.ToString('o')
            }
            Write-MatrixJson (Join-Path $Paths.evidence 'python-runtime-preflight.json') $failureReceipt
            throw "Prepared Python runtime failed executable preflight: $python"
        }
    }

    $commandResults = @()
    $commandIndex = 0
    foreach ($command in $preflightCommands) {
        $commandIndex++
        $stdout = Join-Path $Paths.evidence ('runtime-command-preflight-{0:d2}.stdout.txt' -f $commandIndex)
        $stderr = Join-Path $Paths.evidence ('runtime-command-preflight-{0:d2}.stderr.txt' -f $commandIndex)
        $environment = @{
            GOPROXY='off';HTTP_PROXY='http://127.0.0.1:9';HTTPS_PROXY='http://127.0.0.1:9'
            ALL_PROXY='http://127.0.0.1:9';NO_PROXY=''
        }
        $result = Invoke-MatrixProcess -Executable (Get-Command pwsh -ErrorAction Stop).Source -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-Command',[string]$command) -WorkingDirectory $Paths.worktree -StdoutPath $stdout -StderrPath $stderr -TimeoutMinutes ([int](Get-MatrixValue $Runtime 'preflightTimeoutMinutes' 10)) -Environment $environment
        $commandResults += [ordered]@{command=[string]$command;exitCode=$result.exitCode;timedOut=$result.timedOut}
        if ($result.timedOut -or $result.exitCode -ne 0) {
            $failureReceipt = [ordered]@{
                schemaVersion=1;sharedLink=([bool]($IsMacOS -and $declaredTarget));target=$declaredTarget
                interpreter=$interpreter;commands=$commandResults;recordedAtUtc=[DateTime]::UtcNow.ToString('o')
            }
            Write-MatrixJson (Join-Path $Paths.evidence 'python-runtime-preflight.json') $failureReceipt
            throw "Prepared runtime command preflight failed: $command"
        }
    }
    $receipt = [ordered]@{
        schemaVersion=1;sharedLink=([bool]($IsMacOS -and $declaredTarget));target=$declaredTarget
        interpreter=$interpreter;commands=$commandResults;recordedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    Write-MatrixJson (Join-Path $Paths.evidence 'python-runtime-preflight.json') $receipt
    [pscustomobject]$receipt
}

function Install-MatrixTaskRuntimeVersion($Context,$Paths,[string]$SourceCheckout) {
    $assets = Get-MatrixValue $Context.task 'assets' $null
    $declared = [string](Get-MatrixValue $assets 'runtimeVersion' '')
    $source = if ([string]::IsNullOrWhiteSpace($declared)) {
        Join-Path $SourceCheckout 'src\_pytest\_version.py'
    }
    else {
        Resolve-MatrixPath $Context.workspace $declared
    }
    $target = Join-Path $Paths.worktree 'src\_pytest\_version.py'

    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        if (-not [string]::IsNullOrWhiteSpace($declared)) {
            throw "Missing declared runtimeVersion asset: $declared"
        }
        return $null
    }

    $sourceSha256 = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()
    if (Test-Path -LiteralPath $target) {
        if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
            throw "Runtime version target is not a file: $target"
        }
        $targetSha256 = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($targetSha256 -ne $sourceSha256) {
            throw "Runtime version target hash mismatch: $target"
        }
    }
    else {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
        Copy-Item -LiteralPath $source -Destination $target
        $targetSha256 = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($targetSha256 -ne $sourceSha256) {
            throw "Runtime version copy hash mismatch: $target"
        }
    }

    [pscustomobject][ordered]@{
        source = $source
        target = $target
        sha256 = $sourceSha256
        declared = -not [string]::IsNullOrWhiteSpace($declared)
    }
}

function Copy-MatrixTaskAssets($Context) {
    [IO.Directory]::CreateDirectory($Context.campaign) | Out-Null
    $copies = [ordered]@{
        'task.md' = [string]$Context.task.assets.task
        'ground-truth\contract.md' = [string]$Context.task.assets.contract
        'ground-truth\rubric.md' = [string]$Context.task.assets.rubric
        'ground-truth\operator-guide.md' = [string]$Context.task.assets.operatorGuide
        'evaluation\judge-prompt.md' = [string]$Context.task.assets.judgePrompt
        'evaluation\judge-output.schema.json' = [string]$Context.task.assets.judgeSchema
        'pricing.json' = 'pricing.json'
    }
    foreach ($entry in $copies.GetEnumerator()) {
        $source = Resolve-MatrixPath $Context.workspace $entry.Value
        $target = Join-Path $Context.campaign $entry.Key
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing campaign input: $source" }
        [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
        Copy-Item -LiteralPath $source -Destination $target -Force
    }
    $specBaselineAsset = Get-MatrixValue $Context.task.assets 'specBaseline' $null
    if ($null -ne $specBaselineAsset) {
        $source = Resolve-MatrixPath $Context.workspace ([string]$specBaselineAsset)
        $target = Join-Path $Context.campaign 'inputs\spec-baseline.md'
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing task-conditioned specification baseline: $source" }
        [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
        Copy-Item -LiteralPath $source -Destination $target -Force
    }
    $campaignExperiment = [IO.Path]::GetFullPath((Join-Path $Context.campaign 'experiment.json'))
    if ([IO.Path]::GetFullPath($Context.experimentPath) -ne $campaignExperiment) {
        Copy-Item -LiteralPath $Context.experimentPath -Destination $campaignExperiment -Force
    }
}

function Invoke-MatrixSpecPrepare {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    Copy-MatrixTaskAssets $context
    $baseline = Resolve-MatrixPath $context.workspace ([string]$context.task.baseline.checkout)
    $baselineCommit = [string]$context.task.baseline.commit
    Assert-MatrixFrozenGit $baseline $baselineCommit | Out-Null
    if (-not (Test-Path -LiteralPath $context.referenceRoot -PathType Container)) { throw "Missing Ground Truth reference checkout: $($context.referenceRoot)" }
    $auth = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex/auth.json'
    $installCapability = Join-Path $context.workspace 'engine\install-capability.ps1'
    foreach ($row in @($context.plan.rows)) {
        $runId = [string]$row.runId
        $paths = Get-MatrixRunPaths $context $runId
        [IO.Directory]::CreateDirectory($paths.evidence) | Out-Null
        [IO.Directory]::CreateDirectory((Split-Path -Parent $paths.base)) | Out-Null
        [IO.Directory]::CreateDirectory((Split-Path -Parent $paths.worktree)) | Out-Null
        if (-not (Test-Path -LiteralPath $paths.base)) {
            & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $paths.base
            if ($LASTEXITCODE -ne 0) { throw "Failed to clone run base: $runId" }
            Invoke-MatrixGit $paths.base remote remove origin | Out-Null
            Invoke-MatrixGit $paths.base config core.autocrlf false | Out-Null
        }
        Assert-MatrixFrozenGit $paths.base $baselineCommit | Out-Null
        if (-not (Test-Path -LiteralPath $paths.worktree)) {
            & git -C $paths.base worktree add -b $runId $paths.worktree $baselineCommit
            if ($LASTEXITCODE -ne 0) { throw "Failed to create run worktree: $runId" }
        }
        $head = ([string](Invoke-MatrixGit $paths.worktree rev-parse HEAD)).Trim()
        if ($head -ne $baselineCommit) { throw "Run worktree baseline mismatch: $runId" }
        $baselineNodeModules = Join-Path $baseline 'node_modules'
        $worktreeNodeModules = Join-Path $paths.worktree 'node_modules'
        if ((Test-Path -LiteralPath $baselineNodeModules -PathType Container) -and -not (Test-Path -LiteralPath $worktreeNodeModules)) {
            New-ArenaDirectoryLink -Path $worktreeNodeModules -Target $baselineNodeModules | Out-Null
        }
        $sourceCheckout = Resolve-MatrixPath $context.workspace ([string]$context.task.source.checkout)
        $sourceNodeModules = Join-Path $sourceCheckout 'node_modules'
        if ((Test-Path -LiteralPath $sourceNodeModules -PathType Container) -and -not (Test-Path -LiteralPath $worktreeNodeModules)) {
            New-ArenaDirectoryLink -Path $worktreeNodeModules -Target $sourceNodeModules | Out-Null
        }

        $runtime = Get-MatrixValue $context.task 'runtime' $null

        foreach ($runtimeLink in @(Get-MatrixValue $runtime 'links' @())) {
            if (([string]$runtimeLink.path).Replace('\','/') -in @('.venv','./.venv','venv')) { continue }
            $linkPath = Join-Path $paths.worktree ([string]$runtimeLink.path)
            $targetPath = Resolve-MatrixPath $context.workspace ([string]$runtimeLink.target)
            if (-not (Test-Path -LiteralPath $targetPath -PathType Container)) { throw "Missing prepared runtime target: $targetPath" }
            if (-not (Test-Path -LiteralPath $linkPath)) {
                New-ArenaDirectoryLink -Path $linkPath -Target $targetPath | Out-Null
            }
        }

        # Hatch-generated pytest checkouts need this untracked module. Prefer
        # an explicitly frozen task asset; older task packs fall back to the
        # pinned source checkout that historically supplied the same file.
        $null = Install-MatrixTaskRuntimeVersion $context $paths $sourceCheckout
        # Run the final-worktree interpreter and optional focused command
        # preflight only after every declared runtime link and task-specific
        # untracked input has been materialized.
        $null = Initialize-MatrixPythonRuntime $context $paths $runtime $baseline
        foreach ($actor in @('candidate','generation','validator','reviewer','operator')) {
            Initialize-MatrixCodexHome (Join-Path $paths.homeRoot $actor) $auth ([string]$context.experiment.model) ([string]$context.experiment.reasoningEffort)
        }
        $record = Join-Path $paths.worktree '.experiment-capability.json'
        if (-not (Test-Path -LiteralPath $record)) {
            & $installCapability -Experiment $context.experimentPath -Arm ([string]$row.arm) -Worktree $paths.worktree
            if ($LASTEXITCODE -ne 0) { throw "Capability installation failed: $runId" }
        }
        $before = [ordered]@{
            runId=$runId; arm=[string]$row.arm; treatment=[string]$row.treatment
            profile=[string]$row.factors.profile
            specExists=(Test-Path -LiteralPath (Join-Path $paths.worktree 'matspec\specs\spec.md'))
            designExists=(Test-Path -LiteralPath (Join-Path $paths.worktree 'matspec\specs\design.md'))
            recordedAtUtc=[DateTime]::UtcNow.ToString('o')
        }
        Write-MatrixJson (Join-Path $paths.evidence 'baseline-docs-after-install.json') $before
    }
    $preparation = [ordered]@{ schemaVersion=1; preparedAtUtc=[DateTime]::UtcNow.ToString('o'); baselineCommit=$baselineCommit; matrixSpecCommit=[string]$context.capability.source.commit; runs=@($context.plan.rows.runId) }
    Write-MatrixJson (Join-Path $context.campaign 'state\preparation.json') $preparation
    [pscustomobject]@{action='Prepare';campaign=$context.campaign;runs=@($context.plan.rows).Count;status='complete'}
}

function New-MatrixStagePrompt {
    param([string]$Task, [string]$Stage, $Baseline, [bool]$Initial, [string]$Profile = 'light', [string]$ContinuationJson = '')
    $optimized = $Profile -eq 'light-gpt56'
    $baselineRule = if ($Baseline.mode -eq 'full-docs') {
        'The authoritative full baseline exists under matspec/specs. Read it and keep the change documents consistent with it.'
    }
    elseif ($Baseline.mode -eq 'spec-only' -and $Stage -in @('proposal','delta-spec')) {
        'The authoritative product specification exists at matspec/specs/spec.md. Use it to identify the exact changed and unchanged requirements. There is intentionally no full design document in this treatment.'
    }
    elseif ($Baseline.mode -eq 'spec-only') {
        'The full specification was sealed by the experiment controller after delta-spec confirmation. Do not try to read or restore it. Use the confirmed proposal, delta-spec, and tasks as the bounded implementation context. There is intentionally no full design document.'
    }
    else {
        $finalDocument = if ($Baseline.specOnlyWorkflow) { 'spec.md must remain absent and design.md must never be created' } else { 'spec.md and design.md must remain absent' }
        "This is the registered no-baseline ablation. The experiment controller explicitly confirms that this condition overrides the normal missing-baseline gate: matspec/specs/$finalDocument until post-review done finalization. Proceed from repository evidence and confirmed change artifacts, record the missing baseline as an accepted treatment risk, and do not ask for baseline generation or synthesize full documents before review."
    }
    $initialBlock = if ($Initial) {
        @"
First read the complete repository skill at `.agents/skills/matspec/SKILL.md`.
Treat that skill and `matspec go --json` as the workflow authority.
"@
    }
    elseif ($optimized -and $ContinuationJson) {
        @"
The controller accepted the previous artifact and returned the frozen next-stage
payload below. Use it directly. Do not call `matspec go` and do not load another
MatSpec skill for this stage.

$ContinuationJson
"@
    }
    else { 'Continue the same MatrixSpec change and re-check `matspec go --json`.' }
    $specOnlyTasksRule = if ($Baseline.specOnlyWorkflow -and $Stage -eq 'tasks') {
        'This registered spec-only workflow has no design.md. tasks.md must contain only implementation and verification work. Do not add a Done Finalization task or any task that creates, updates, or requires full spec/design documents; the controller performs spec-only finalization after review.'
    } else { '' }
    $completionRule = if ($Stage -eq 'implementation') {
        @"
When implementation is complete, end the response with exactly:
MATSPEC_STAGE_READY
"@
    }
    elseif ($optimized) {
        @"
Follow the frozen `light-gpt56` questionPacket and stageContract. Ask at most one
consolidated product-decision packet when repository evidence cannot answer it.
Because `requiresUserGenerationApproval` is false, do not request a separate
generation approval: draft immediately when decisions are sufficient. After
writing the artifact, request product-owner confirmation with exactly:
OPERATOR_QUESTION: <confirmation request>

Do not run `matspec accept`; the harness owns acceptance after confirmation.
"@
    }
    else {
        @"
Follow MatrixSpec's native clarification and confirmation gates. The experiment
controller is not the product owner and this prompt is not generation approval.
Ask the product owner about decisions that cannot be recovered from repository
evidence. When waiting for clarification, generation approval, or artifact
confirmation, stop and end with exactly one single-line marker:
OPERATOR_QUESTION: <question or approval request>

Do not write the stage artifact before explicit generation approval. After
writing it, request product-owner confirmation with the same marker. Do not run
`matspec accept`; the harness will do that only after explicit confirmation.
"@
    }
    @"
You are the implementation candidate in a controlled MatrixSpec experiment.
$initialBlock

Current harness phase: $Stage
$baselineRule
$specOnlyTasksRule

$(if ($optimized) { 'Use only the stageContract in the current or supplied continuation payload; do not load a stage-specific MatSpec skill.' } else { "Read the complete stage-specific skill at `.agents/skills/matspec-$Stage/SKILL.md` when that file exists. Follow its artifact structure and executable checks exactly." })

For a document stage, create only the current stage artifact at the exact path returned by `matspec go --json`. Inspect repository code as needed and distinguish repository facts, product-owner decisions, and agent inferences as required by the installed skill.

For the implementation stage, follow the confirmed MatrixSpec documents, implement the feature completely, add useful tests, execute focused verification, and use `matspec implement` task-state commands until the implementation stage is ready for confirmation. Do not modify or expose experiment harness files.

$completionRule

# Feature request

$Task
"@
}

function New-MatrixReviewPrompt([string]$Task, [string]$Profile, [bool]$Repeat) {
    $repeatText = if ($Repeat) { 'This is a re-review after the implementation candidate addressed the previous review. Replace review.md with a fresh verdict.' } else { 'Perform the first independent implementation review.' }
    @"
You are the independent MatrixSpec stage-generator for the review stage.
Read `.agents/skills/matspec-review/SKILL.md`, run `matspec go --json`, and follow its exact write boundary.
$repeatText
The frozen workflow profile is $Profile. Inspect the confirmed proposal,
delta-spec, tasks, the current product diff, and test evidence. For standard,
also inspect validation.md; light intentionally has no validation artifact.
Do not require delta-design because neither profile includes it. Do not modify
product code or any file other than the returned review.md path. Use
`Decision: Approved` only when the implementation satisfies the confirmed
requirements; otherwise use `Decision: Changes Required` and list concrete
defects.
End with exactly:
MATSPEC_STAGE_READY

# Feature request

$Task
"@
}

function Add-MatrixControlledPollingRule([string]$Prompt) {
    @"
$Prompt

Experiment scheduling rule: if an exec tool returns "Script running with
cell ID", call wait with yield-time_ms=30000. Never select a shorter polling
interval. This controls polling frequency only; do not terminate a valid build
or test early.
"@
}

function Invoke-MatrixStageTurn {
    param($Context,$Paths,[string]$Actor,[string]$HomeName,[string]$Prompt,[string]$ThreadId='',[bool]$AllowClarification=$false,[bool]$AllowMissingSentinel=$false)
    $logs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter "$Actor-turn-*.jsonl" -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $turn = $logs.Count + 1
    $controlledPrompt = Add-MatrixControlledPollingRule $Prompt
    $runtimeEnvironment = Get-MatrixTaskRuntimeEnvironment $Context $Paths.worktree
    $result = Invoke-MatrixCodexTurn -Worktree $Paths.worktree -CodexHome (Join-Path $Paths.homeRoot $HomeName) -Prompt $controlledPrompt -LogRoot $Paths.evidence -Actor $Actor -Turn $turn -Model ([string]$Context.experiment.model) -Effort ([string]$Context.experiment.reasoningEffort) -TimeoutMinutes ([int]$Context.experiment.driverConfig.candidateTimeoutMinutes) -ThreadId $ThreadId -RuntimeEnvironment $runtimeEnvironment
    Add-MatrixProcessRecord (Join-Path $Paths.evidence 'processes.jsonl') $Actor $Actor $result
    $summary = Get-MatrixLogSummary @($result.stdoutPath)
    $stageReady = $summary.finalMessage -match '(?m)^MATSPEC_STAGE_READY\s*$'
    $implementationComplete = $Actor -eq 'candidate-main' -and $summary.finalMessage -match '(?m)^IMPLEMENTATION_COMPLETE\s*$'
    $clarification = [string]$summary.finalMessage -match '(?im)^OPERATOR_QUESTION:\s*.+|^Q\d+\.|reply.+generate|reply.+confirm|please\s+(?:reply|review|confirm|either)|review\s+the\s+(?:repaired\s+)?(?:stage\s+)?artifact|implementation permission verdict:\s*needs'
    $sentinelAccepted = $stageReady -or $implementationComplete -or ($AllowClarification -and $clarification)
    if (-not $sentinelAccepted -and -not $AllowMissingSentinel) {
        throw "$Actor did not finish with an accepted MatrixSpec stage sentinel."
    }
    [pscustomobject]@{result=$result;summary=$summary;sentinelAccepted=$sentinelAccepted}
}

function ConvertFrom-MatrixOperatorResponse([string]$Text) {
    $answer = [regex]::Match($Text, '(?m)^OPERATOR_ANSWER:\s*(.+)\s*$')
    $decision = [regex]::Match($Text, '(?m)^OPERATOR_DECISION:\s*(CONTINUE|CONFIRM)\s*$')
    if (-not $answer.Success -or -not $decision.Success) {
        throw 'MatrixSpec Ground Truth operator returned an invalid response.'
    }
    [pscustomobject]@{
        answer = "OPERATOR_ANSWER: $($answer.Groups[1].Value.Trim())"
        decision = $decision.Groups[1].Value.ToUpperInvariant()
        raw = $Text
    }
}

function Get-MatrixStageArtifact {
    param($Paths,[string]$Stage)
    $artifact = Get-ChildItem -LiteralPath (Join-Path $Paths.worktree 'matspec\changes') -Filter "$Stage.md" -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $artifact) { return $null }
    $bytes = [IO.File]::ReadAllBytes($artifact.FullName)
    $content = [Text.Encoding]::UTF8.GetString($bytes)
    $digest = ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))).ToLowerInvariant()
    [pscustomobject]@{
        path=$artifact.FullName
        relativePath=[IO.Path]::GetRelativePath($Paths.worktree,$artifact.FullName).Replace('\','/')
        content=$content
        sha256=$digest
    }
}

function Assert-MatrixStageArtifactIdentity {
    param($Paths,[string]$Stage,$Expected)
    if ($null -eq $Expected) { return Get-MatrixStageArtifact $Paths $Stage }
    $current = Get-MatrixStageArtifact $Paths $Stage
    if ($null -eq $current -or
        [string]$current.relativePath -ne [string](Get-MatrixValue $Expected 'relativePath' '') -or
        [string]$current.sha256 -ne [string](Get-MatrixValue $Expected 'sha256' '')) {
        throw "MatrixSpec $Stage artifact changed after Operator confirmation."
    }
    $current
}

function Invoke-MatrixOperatorAnswer {
    param($Context,$Paths,[string]$CandidateTurn,[string]$Phase,[string]$Stage,$Artifact=$null,[string]$Permissions=':workspace',[string]$ConfirmationCriteria='',[string]$AuthorityMode='ground-truth')
    $publicRepositoryAuthority = $AuthorityMode -eq 'public-repository'
    $materials = if ($publicRepositoryAuthority) { @() } else { @('operator-guide.md','contract.md','rubric.md') | ForEach-Object {
        $path = Join-Path $Context.campaign "ground-truth\$_"
        "# $_`n`n$(Get-Content -Raw -LiteralPath $path)"
    } }
    $authorityInstructions = if ($publicRepositoryAuthority) { @"
Act as the product owner for the MatrixSpec `$Stage` stage using only the
frozen public task, authorized Operator input already present in the candidate
turn, and public behavior or repository facts visible in the candidate
checkout. Do not use hidden evaluators, hidden tests, Judge-only oracles,
ground-truth materials, or a reference implementation to supply a product
decision. If these allowed sources do not determine a decision that can change
implementation, return CONTINUE and require the artifact to keep it open.
"@ } else { @"
Act as the product owner for the MatrixSpec `$Stage` stage, using the hidden
Ground Truth as the authority. Your working directory is the complete frozen
reference implementation; inspect it whenever the documents do not determine
an answer precisely. Answer the candidate's product questions. If it requests
generation approval, approve only when its proposed decisions agree with
Ground Truth; otherwise correct the unresolved behavior. If it requests
confirmation of the written artifact, use CONFIRM only when the artifact
faithfully records the relevant Ground Truth and has no material unresolved
product decisions. Implementation details recoverable from the repository do
not require product-owner decisions.
"@ }
    $continuationAuditInstructions = if ($publicRepositoryAuthority) {
        'Before returning CONTINUE, audit the complete current artifact against the allowed public inputs and repository facts, and include every material correction they authorize for this stage in one concise answer. Do not defer a known correction to a later turn.'
    }
    else {
        'Before returning CONTINUE, audit the complete current artifact against Ground Truth and include every material correction currently identifiable for this stage in one concise answer. Do not defer a known correction to a later turn.'
    }
    $disclosureInstructions = if ($publicRepositoryAuthority) {
        'Do not reveal hidden or private material, treatment identity, or any authority outside the allowed public inputs. You may cite Candidate-visible public symbols, paths, tests, and repository facts when they are necessary to close the Change Spec.'
    }
    else {
        'Do not reveal code, paths, symbols, patches, exact tests, oracle, rubric, or treatment identity.'
    }
    $prompt = @"
# Frozen task

$(Get-Content -Raw -LiteralPath (Join-Path $Context.campaign 'task.md'))

$($materials -join "`n`n")

# Candidate workflow phase

$Phase

# Complete candidate turn

$CandidateTurn

# Current stage artifact

$(if ($null -eq $Artifact) { '(not written yet)' } else { $Artifact.content })

# Current stage artifact SHA-256

$(if ($null -eq $Artifact) { '(not written yet)' } else { $Artifact.sha256 })

$authorityInstructions

If the current stage artifact is marked `(not written yet)`, you must return
CONTINUE even when approving generation. CONFIRM is valid only after the
artifact exists and its complete contents appear above.

$continuationAuditInstructions

$ConfirmationCriteria

$disclosureInstructions

Return exactly two single-line markers:
`OPERATOR_ANSWER: <concise answer>`
`OPERATOR_DECISION: CONTINUE|CONFIRM`.
"@
    $logs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'operator-turn-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -ExpandProperty FullName)
    $turn = $logs.Count + 1
    $operatorSummary = Get-MatrixLogSummary $logs
    $operatorWorktree = if ($publicRepositoryAuthority) { $Paths.worktree } else { $Context.referenceRoot }
    $result = Invoke-MatrixCodexTurn -Worktree $operatorWorktree -CodexHome (Join-Path $Paths.homeRoot 'operator') -Prompt $prompt -LogRoot $Paths.evidence -Actor 'operator' -Turn $turn -Model ([string]$Context.experiment.model) -Effort ([string]$Context.experiment.reasoningEffort) -TimeoutMinutes ([int]$Context.experiment.driverConfig.candidateTimeoutMinutes) -ThreadId ([string]$operatorSummary.threadId) -Permissions $Permissions
    Add-MatrixProcessRecord (Join-Path $Paths.evidence 'processes.jsonl') 'operator' $Phase $result
    $summary = Get-MatrixLogSummary @($result.stdoutPath)
    ConvertFrom-MatrixOperatorResponse ([string]$summary.finalMessage)
}

function Resolve-MatrixOperatorDecision {
    param($Operator,$Artifact,[string]$Stage)
    if ($Operator.decision -ne 'CONFIRM' -or $null -ne $Artifact) { return $Operator }
    [pscustomobject]@{
        answer = "OPERATOR_ANSWER: Generation is approved; write the $Stage artifact, then submit the completed artifact for confirmation."
        decision = 'CONTINUE'
        raw = $Operator.raw
        rawDecision = 'CONFIRM'
        normalizedReason = 'artifact-missing'
    }
}

function Invoke-MatrixDocumentStage {
    param(
        $Context,$Paths,[string]$Stage,[string]$Actor,[string]$HomeName,
        [string]$Prompt,[string]$ThreadId='',[string]$OperatorCriteria='',
        [string]$OperatorAuthorityMode='ground-truth'
    )
    $maxTurns = [int](Get-MatrixValue $Context.experiment.driverConfig 'maxTurns' 40)
    $thread = $ThreadId
    $nextPrompt = $Prompt
    while ($true) {
        $candidateLogs = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-*.jsonl' -File -ErrorAction SilentlyContinue)
        if ($candidateLogs.Count -ge $maxTurns) { throw "MatrixSpec run exceeded $maxTurns candidate turns." }
        $turn = Invoke-MatrixStageTurn $Context $Paths $Actor $HomeName $nextPrompt $thread $true
        if (-not $thread) { $thread = [string]$turn.summary.threadId }
        $artifact = Get-MatrixStageArtifact $Paths $Stage
        $operator = Invoke-MatrixOperatorAnswer $Context $Paths ([string]$turn.summary.finalMessage) "$Stage-product-owner" $Stage $artifact ':workspace' $OperatorCriteria $OperatorAuthorityMode
        $operator = Resolve-MatrixOperatorDecision $operator $artifact $Stage
        $record = [ordered]@{
            timestampUtc=[DateTime]::UtcNow.ToString('o'); stage=$Stage; actor=$Actor
            candidateTurn=@(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-*.jsonl' -File -ErrorAction SilentlyContinue).Count
            decision=$operator.decision
            artifactExists=($null -ne $artifact)
            artifactPath=if($artifact){[string]$artifact.relativePath}else{$null}
            artifactSha256=if($artifact){[string]$artifact.sha256}else{$null}
            rawDecision=(Get-MatrixValue $operator 'rawDecision' $operator.decision)
            normalizedReason=(Get-MatrixValue $operator 'normalizedReason' '')
        }
        if ($operator.decision -ne 'CONFIRM') { $record.answer = $operator.answer }
        ($record | ConvertTo-Json -Compress) | Add-Content -LiteralPath (Join-Path $Paths.evidence 'operator-decisions.jsonl') -Encoding utf8NoBOM
        if ($operator.decision -eq 'CONFIRM') {
            return [pscustomobject]@{threadId=$thread;artifact=$artifact;operator=$operator}
        }
        $nextPrompt = @"
$($operator.answer)

Continue the same MatrixSpec `$Stage` stage and follow its installed skill.
This answer is product-owner input, not automatic artifact confirmation. When
you next need clarification, generation approval, or artifact confirmation,
end with exactly `OPERATOR_QUESTION: <question or approval request>` marker.
"@
    }
}

function Get-MatrixCurrentStage($Context,$Paths,[string]$HomeName,[string]$Name) {
    $command = Invoke-MatrixCli $Context $Paths.worktree (Join-Path $Paths.homeRoot $HomeName) @('go','--json') $Paths.evidence $Name
    if ($null -eq $command.payload -or -not $command.payload.ok) { throw "Could not read MatrixSpec stage: $Name" }
    $command.payload
}

function Accept-MatrixStage($Context,$Paths,[string]$Name,[bool]$AllowFailure = $false) {
    $result = Invoke-MatrixCli $Context $Paths.worktree (Join-Path $Paths.homeRoot 'candidate') @('accept','--json') $Paths.evidence $Name 10 $AllowFailure
    if (($null -eq $result.payload -or -not $result.payload.ok) -and -not $AllowFailure) { throw "MatrixSpec accept failed: $Name" }
    $result.payload
}

function Invoke-MatrixStageAcceptance {
    param(
        $Context,$Paths,[string]$Stage,[string]$ThreadId,
        [string]$Actor = 'candidate-main',[string]$HomeName = 'candidate',
        [int]$MaxRepairs = 2,$ConfirmedArtifact=$null,[string]$OperatorCriteria='',
        [string]$ConfirmedArtifactValidatorName='',$ConfirmedArtifactValidatorArguments=@(),
        [string]$PreAcceptValidatorName='',$PreAcceptValidatorArguments=@()
    )
    $thread = $ThreadId
    for ($attempt = 0; $attempt -le $MaxRepairs; $attempt++) {
        if ($null -ne $ConfirmedArtifact) {
            $ConfirmedArtifact = Assert-MatrixStageArtifactIdentity $Paths $Stage $ConfirmedArtifact
            if ($ConfirmedArtifactValidatorName) { $null = & $ConfirmedArtifactValidatorName $ConfirmedArtifact @ConfirmedArtifactValidatorArguments }
        }
        if ($PreAcceptValidatorName) { $null = & $PreAcceptValidatorName $Stage $attempt @PreAcceptValidatorArguments }
        $name = if ($attempt -eq 0) { "accept-$Stage" } else { "accept-$Stage-repair-$attempt" }
        $accepted = Accept-MatrixStage $Context $Paths $name $true
        if ($null -ne $accepted -and $accepted.ok) {
            if ($null -ne $ConfirmedArtifact) {
                $ConfirmedArtifact = Assert-MatrixStageArtifactIdentity $Paths $Stage $ConfirmedArtifact
                if ($ConfirmedArtifactValidatorName) { $null = & $ConfirmedArtifactValidatorName $ConfirmedArtifact @ConfirmedArtifactValidatorArguments }
            }
            return [pscustomobject]@{ payload=$accepted; threadId=$thread; repairCount=$attempt;confirmedArtifact=$ConfirmedArtifact }
        }
        if ($null -eq $accepted -or [string]$accepted.code -ne 'STAGE_CHECKS_FAILED' -or $attempt -eq $MaxRepairs) {
            $code = if ($null -eq $accepted) { 'NO_JSON_PAYLOAD' } else { [string]$accepted.code }
            throw "MatrixSpec accept failed for $Stage after $attempt repair attempts: $code"
        }
        $findings = @($accepted.findings | ForEach-Object {
            "- $([string]$_.code): $([string]$_.message)"
        }) -join "`n"
        $repairPrompt = @"
MatrixSpec rejected the confirmed `$Stage` artifact with these frozen
acceptance findings:

$findings

Revise only the current `$Stage` artifact enough to satisfy these findings.
Preserve all product decisions already confirmed by the operator, do not
broaden scope, and do not restart discovery. When the artifact is ready for
product-owner confirmation, end with exactly:
OPERATOR_QUESTION: Please confirm the repaired $Stage artifact.
"@
        $repair = Invoke-MatrixDocumentStage $Context $Paths $Stage $Actor $HomeName $repairPrompt $thread $OperatorCriteria
        $thread = [string]$repair.threadId
        if ($null -ne $ConfirmedArtifact) { $ConfirmedArtifact = $repair.artifact }
    }
}

function Initialize-MatrixSpecOnlyWorkflow($Paths,[string]$Profile = 'light') {
    $workflowPath = Join-Path $Paths.worktree '.matspec-cli\workflows\project.yaml'
    $workflow = if ($Profile -eq 'light-gpt56') { @'
version: 1
extends: matspec
finalization:
  require_updated:
    - matspec/specs/spec.md
  coverage:
    - delta: matspec/changes/{change}/delta-spec.md
      full: matspec/specs/spec.md
'@ } else { @'
version: 1
extends: matspec
stages:
  - key: tasks
    file: tasks.md
    label: Task Breakdown
    command: matspec.tasks
    template: templates/delta/tasks.md
    inputs:
      - delta-spec.md
    requiresFullSpec: false
    requiresFullDesign: false
    required_for_done: true
finalization:
  require_updated:
    - matspec/specs/spec.md
  coverage:
    - delta: matspec/changes/{change}/delta-spec.md
      full: matspec/specs/spec.md
'@ }
    Write-MatrixText $workflowPath ($workflow + "`n")
    $entrySkill = Join-Path $Paths.worktree '.agents\skills\matspec\SKILL.md'
    if (-not (Test-Path -LiteralPath $entrySkill -PathType Leaf)) { throw 'Spec-only protocol requires the installed MatSpec entry skill.' }
    $skillText = Get-Content -Raw -LiteralPath $entrySkill
    $skillText = [regex]::Replace(
        $skillText,
        '(?m)^6\. Before `matspec done`,.*$',
        '6. Before `matspec done`, update only `matspec/specs/spec.md`; never create or require a full design document in this registered spec-only workflow. Preserve every delta `REQ-*` ID in the full spec. Archive only after verification and explicit user authorization.'
    )
    if ($skillText -notmatch 'registered spec-only workflow') { throw 'Could not specialize the MatSpec entry skill for spec-only finalization.' }
    Write-MatrixText $entrySkill $skillText

    $tasksSkill = Join-Path $Paths.worktree '.agents\skills\matspec-tasks\SKILL.md'
    if (-not (Test-Path -LiteralPath $tasksSkill -PathType Leaf)) { throw 'Spec-only protocol requires the installed MatSpec tasks skill.' }
    $tasksText = Get-Content -Raw -LiteralPath $tasksSkill
    $tasksText = [regex]::Replace(
        $tasksText,
        '(?m)^4\. Artifact rule:.*$',
        '4. Artifact rule: Include an Implementation Approach covering file boundaries, architecture reuse, data flow, risks, and verification. Split executable implementation and test tasks by file/responsibility. Do not add a Done Finalization task, do not mention design.md, and do not update full documents from this stage; the experiment controller owns spec-only finalization after review.'
    )
    $tasksText = [regex]::Replace(
        $tasksText,
        '(?m)^5\. Baseline rule:.*$',
        '5. Baseline rule: Read stage.inputs.required. A full design document is intentionally absent in this registered spec-only workflow. Use the confirmed delta-spec and repository facts for file-level planning; never request, create, or require design.md.'
    )
    if ($tasksText -notmatch 'controller owns spec-only finalization' -or $tasksText -match 'include tests plus finalization of full spec/design') {
        throw 'Could not specialize the MatSpec tasks skill for spec-only planning.'
    }
    Write-MatrixText $tasksSkill $tasksText
    Write-MatrixJson (Join-Path $Paths.evidence 'spec-only-workflow.json') ([ordered]@{
        schemaVersion=1
        workflowPath='.matspec-cli/workflows/project.yaml'
        workflowSha256=(Get-FileHash -LiteralPath $workflowPath -Algorithm SHA256).Hash.ToLowerInvariant()
        entrySkillSha256=(Get-FileHash -LiteralPath $entrySkill -Algorithm SHA256).Hash.ToLowerInvariant()
        tasksSkillSha256=(Get-FileHash -LiteralPath $tasksSkill -Algorithm SHA256).Hash.ToLowerInvariant()
        finalizationDocuments=@('matspec/specs/spec.md')
        designDocumentAllowed=$false
        recordedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
}

function Install-MatrixTaskSpecBaseline($Context,$Paths) {
    $source = Join-Path $Context.campaign 'inputs\spec-baseline.md'
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw 'Task-asset baseline mode requires campaign inputs/spec-baseline.md.' }
    $text = Get-Content -Raw -LiteralPath $source
    $auditConfig = Get-MatrixValue $Context.task 'specBaselineAudit' $null
    $maxBytes = [int](Get-MatrixValue $auditConfig 'maxBytes' 7000)
    $bytes = (Get-Item -LiteralPath $source).Length
    if ($bytes -gt $maxBytes) { throw "Task-conditioned specification is too large: $bytes bytes (maximum $maxBytes)." }
    $forbiddenMatches = @()
    foreach ($pattern in @(Get-MatrixValue $auditConfig 'forbiddenPatterns' @())) {
        if ($text -match [string]$pattern) { $forbiddenMatches += [string]$pattern }
    }
    if ($forbiddenMatches.Count) { throw "Task-conditioned specification contains answer leakage: $($forbiddenMatches -join ', ')" }
    $requiredMissing = @()
    foreach ($pattern in @(Get-MatrixValue $auditConfig 'requiredPatterns' @())) {
        if ($text -notmatch [string]$pattern) { $requiredMissing += [string]$pattern }
    }
    if ($requiredMissing.Count) { throw "Task-conditioned specification is missing baseline evidence: $($requiredMissing -join ', ')" }

    $target = Join-Path $Paths.worktree 'matspec\specs\spec.md'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
    Copy-Item -LiteralPath $source -Destination $target -Force
    Write-MatrixJson (Join-Path $Paths.evidence 'spec-baseline-density-audit.json') ([ordered]@{
        schemaVersion=1;source='task-asset';bytes=$bytes;maxBytes=$maxBytes
        lineCount=@($text -split "`r?`n").Count
        requirementCount=@([regex]::Matches($text,'(?m)^- REQ-')).Count
        forbiddenPatternsChecked=@(Get-MatrixValue $auditConfig 'forbiddenPatterns' @())
        requiredPatternsChecked=@(Get-MatrixValue $auditConfig 'requiredPatterns' @())
        passed=$true;recordedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
    Write-MatrixJson (Join-Path $Paths.evidence 'full-baseline.json') ([ordered]@{
        present=$true;generated=$false;source='task-asset';baselineMode='spec-only'
        specSha256=(Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
        specBytes=$bytes;generatorProducedDesign=$false;candidateVisibleDesign=$false
        appliedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
}

function Assert-MatrixNoDesignDocument($Paths,[string]$Phase) {
    $visibleDesign = Join-Path $Paths.worktree 'matspec\specs\design.md'
    $runtimeDesigns = @(Get-ChildItem -LiteralPath (Join-Path $Paths.worktree '.matspec-cli\runs') -Filter 'design.md' -File -Recurse -ErrorAction SilentlyContinue)
    if ((Test-Path -LiteralPath $visibleDesign) -or $runtimeDesigns.Count) {
        throw "Spec-only protocol exposed design.md during $Phase."
    }
}

function Remove-MatrixSpecOnlyGenerationRuntime($Paths) {
    $runtimeRoot = [IO.Path]::GetFullPath((Join-Path $Paths.worktree '.matspec-cli\runs'))
    $worktreeRoot = [IO.Path]::GetFullPath($Paths.worktree)
    $expectedRoot = [IO.Path]::GetFullPath((Join-Path $worktreeRoot '.matspec-cli\runs'))
    if ($runtimeRoot -ne $expectedRoot -or -not (Test-ArenaPathWithin $runtimeRoot $worktreeRoot)) {
        throw "Refusing to remove unexpected MatrixSpec runtime path: $runtimeRoot"
    }
    if (Test-Path -LiteralPath $runtimeRoot -PathType Container) {
        # The frozen generator stores prompt transcripts and module drafts below
        # the run directory, including design material. Remove the whole
        # generated runtime, not only its top-level spec/design pair, before any
        # candidate process can inspect the worktree.
        Remove-Item -LiteralPath $runtimeRoot -Recurse -Force
    }
}

function Restore-MatrixSpecOnlyBaselineRecord($Paths) {
    $spec = Join-Path $Paths.worktree 'matspec\specs\spec.md'
    $generationOutput = Join-Path $Paths.evidence 'generation.stdout.txt'
    if (-not (Test-Path -LiteralPath $spec -PathType Leaf) -or -not (Test-Path -LiteralPath $generationOutput -PathType Leaf)) {
        return $false
    }
    $payload = Get-Content -Raw -LiteralPath $generationOutput | ConvertFrom-Json
    Write-MatrixJson (Join-Path $Paths.evidence 'full-baseline.json') ([ordered]@{
        generated=$true;runId=[string]$payload.runId;baselineMode='spec-only'
        specSha256=(Get-FileHash -LiteralPath $spec -Algorithm SHA256).Hash.ToLowerInvariant()
        specBytes=(Get-Item -LiteralPath $spec).Length
        generatorProducedDesign=$true;candidateVisibleDesign=$false
        recoveredAfterControllerCleanup=$true
        appliedAtUtc=[DateTime]::UtcNow.ToString('o')
    })
    $true
}

function Protect-MatrixFullSpec($Paths) {
    $spec = Join-Path $Paths.worktree 'matspec\specs\spec.md'
    $protectedRoot = Join-Path $Paths.evidence 'controller-private'
    $protected = Join-Path $protectedRoot 'full-spec-after-delta.md'
    if (-not (Test-Path -LiteralPath $spec -PathType Leaf)) { throw 'Cannot seal missing full specification after delta-spec confirmation.' }
    [IO.Directory]::CreateDirectory($protectedRoot) | Out-Null
    Move-Item -LiteralPath $spec -Destination $protected -Force
    $candidateTurns = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-main-turn-*.jsonl' -File -ErrorAction SilentlyContinue).Count
    Write-MatrixJson (Join-Path $Paths.evidence 'post-delta-spec-seal.json') ([ordered]@{
        schemaVersion=1
        sealedAtUtc=[DateTime]::UtcNow.ToString('o')
        protectedSha256=(Get-FileHash -LiteralPath $protected -Algorithm SHA256).Hash.ToLowerInvariant()
        worktreeSpecExists=(Test-Path -LiteralPath $spec)
        worktreeDesignExists=(Test-Path -LiteralPath (Join-Path $Paths.worktree 'matspec\specs\design.md'))
        candidateMainTurnsAtSeal=$candidateTurns
        policy='full-spec-unavailable-from-tasks-through-review'
    })
    Assert-MatrixNoDesignDocument $Paths 'post-delta-spec seal'
}

function Restore-MatrixFullSpec($Paths) {
    $spec = Join-Path $Paths.worktree 'matspec\specs\spec.md'
    $protected = Join-Path $Paths.evidence 'controller-private\full-spec-after-delta.md'
    if (Test-Path -LiteralPath $spec) { throw 'Full specification became visible before controlled finalization restore.' }
    if (-not (Test-Path -LiteralPath $protected -PathType Leaf)) { throw 'Protected full specification is missing at finalization.' }
    [IO.Directory]::CreateDirectory((Split-Path -Parent $spec)) | Out-Null
    Move-Item -LiteralPath $protected -Destination $spec
    $candidateTurns = @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-main-turn-*.jsonl' -File -ErrorAction SilentlyContinue).Count
    Write-MatrixJson (Join-Path $Paths.evidence 'finalization-spec-restore.json') ([ordered]@{
        schemaVersion=1
        restoredAtUtc=[DateTime]::UtcNow.ToString('o')
        specSha256=(Get-FileHash -LiteralPath $spec -Algorithm SHA256).Hash.ToLowerInvariant()
        designExists=(Test-Path -LiteralPath (Join-Path $Paths.worktree 'matspec\specs\design.md'))
        candidateMainTurnsAtRestore=$candidateTurns
    })
}

function Get-MatrixPostDeltaSpecAccesses($Paths) {
    $sealPath = Join-Path $Paths.evidence 'post-delta-spec-seal.json'
    if (-not (Test-Path -LiteralPath $sealPath -PathType Leaf)) { return @() }
    $seal = Read-MatrixJson $sealPath
    $restorePath = Join-Path $Paths.evidence 'finalization-spec-restore.json'
    $restore = if (Test-Path -LiteralPath $restorePath -PathType Leaf) { Read-MatrixJson $restorePath } else { $null }
    $afterTurn = [int](Get-MatrixValue $seal 'candidateMainTurnsAtSeal' 0)
    $beforeRestore = if ($null -ne $restore) { [int](Get-MatrixValue $restore 'candidateMainTurnsAtRestore' [int]::MaxValue) } else { [int]::MaxValue }
    $files = @()
    foreach ($file in Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-main-turn-*.jsonl' -File -ErrorAction SilentlyContinue) {
        $match = [regex]::Match($file.Name,'turn-(?<turn>\d+)\.jsonl$')
        if ($match.Success) {
            $turn = [int]$match.Groups['turn'].Value
            if ($turn -gt $afterTurn -and $turn -le $beforeRestore) { $files += $file }
        }
    }
    $files += @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-review-turn-*.jsonl' -File -ErrorAction SilentlyContinue)
    $files += @(Get-ChildItem -LiteralPath $Paths.evidence -Filter 'candidate-validation-turn-*.jsonl' -File -ErrorAction SilentlyContinue)
    $seen = [Collections.Generic.HashSet[string]]::new()
    $accesses = @()
    foreach ($file in $files) {
        foreach ($line in [IO.File]::ReadLines($file.FullName)) {
            try { $event = $line | ConvertFrom-Json } catch { continue }
            if ([string]$event.type -ne 'item.completed' -or [string]$event.item.type -ne 'command_execution') { continue }
            $command = [string]$event.item.command
            if ($command -notmatch '(?i)matspec[/\\]specs[/\\](?:spec\.md|\*\.md|\*)') { continue }
            $key = "$($file.Name):$command"
            if ($seen.Add($key)) {
                $accesses += [ordered]@{log=$file.Name;command=$command}
            }
        }
    }
    $accesses
}

function Invoke-MatrixFullGeneration($Context,$Paths,[bool]$SpecOnly=$false) {
    $generationHome = Join-Path $Paths.homeRoot 'generation'
    $arguments = @(
        'generate','--runner','codex','--mode',([string]$Context.experiment.driverConfig.generationMode),
        '--model',([string]$Context.experiment.model),
        '--concurrency',([string]$Context.experiment.driverConfig.generationConcurrency),
        '--retries',([string]$Context.experiment.driverConfig.generationRetries),
        '--lang','en','--json'
    )
    $generated = Invoke-MatrixCli $Context $Paths.worktree $generationHome $arguments $Paths.evidence 'generation' ([int]$Context.experiment.driverConfig.generationTimeoutMinutes)
    Add-MatrixProcessRecord (Join-Path $Paths.evidence 'processes.jsonl') 'generation' 'full-baseline-generation' $generated.process
    if ($null -eq $generated.payload -or -not $generated.payload.ok) { throw 'MatrixSpec full baseline generation did not return ok.' }
    $null = Invoke-MatrixCli $Context $Paths.worktree $generationHome @('show','--json') $Paths.evidence 'generation-show'
    $applied = Invoke-MatrixCli $Context $Paths.worktree $generationHome @('apply','--json') $Paths.evidence 'generation-apply' 10 $true
    if ($null -ne $applied.payload -and -not $applied.payload.ok -and [string]$applied.payload.code -eq 'APPLY_QUALITY_FAILED') {
        $runId = [string]$generated.payload.runId
        $findings = $applied.payload.findings | ConvertTo-Json -Depth 8
        $repairPrompt = @"
You are repairing MatrixSpec-generated full-baseline documents after the
tool's pre-apply quality gate rejected them. Modify only these generated files:

- `.matspec-cli/runs/$runId/spec.md`
- `.matspec-cli/runs/$runId/design.md`

Remove runner, harness, execution-environment, or capability-reporting language
identified by the findings while preserving repository-grounded product and
architecture content. Do not modify product code or any other file.

Quality findings:
$findings

End with exactly:
MATSPEC_STAGE_READY
"@
        $null = Invoke-MatrixStageTurn $Context $Paths 'generation-repair' 'generation' $repairPrompt
        $applied = Invoke-MatrixCli $Context $Paths.worktree $generationHome @('apply','--json') $Paths.evidence 'generation-apply-retry' 10 $true
    }
    if ($null -eq $applied.payload -or -not $applied.payload.ok) { throw 'MatrixSpec full baseline apply failed.' }
    $spec = Join-Path $Paths.worktree 'matspec\specs\spec.md'
    $design = Join-Path $Paths.worktree 'matspec\specs\design.md'
    if (-not (Test-Path -LiteralPath $spec -PathType Leaf) -or -not (Test-Path -LiteralPath $design -PathType Leaf)) { throw 'Applied full baseline documents are missing.' }
    $record = [ordered]@{
        generated=$true; runId=[string]$generated.payload.runId
        specSha256=(Get-FileHash -LiteralPath $spec -Algorithm SHA256).Hash.ToLowerInvariant()
        designSha256=(Get-FileHash -LiteralPath $design -Algorithm SHA256).Hash.ToLowerInvariant()
        specBytes=(Get-Item -LiteralPath $spec).Length; designBytes=(Get-Item -LiteralPath $design).Length
        appliedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    if ($SpecOnly) {
        $record['baselineMode'] = 'spec-only'
        $record['generatorProducedDesign'] = $true
        $record['candidateVisibleDesign'] = $false
        # The frozen generator emits a pair. Applying it before any candidate
        # process lets the quality gate validate the specification; remove all
        # generated design copies and the runtime spec duplicate before the
        # candidate is started so its only baseline input is spec.md.
        Remove-Item -LiteralPath $design -Force
        Remove-MatrixSpecOnlyGenerationRuntime $Paths
        Assert-MatrixNoDesignDocument $Paths 'pre-candidate baseline preparation'
    }
    Write-MatrixJson (Join-Path $Paths.evidence 'full-baseline.json') $record
}

function Invoke-MatrixValidationLoop {
    param($Context,$Paths,[string]$Task,[bool]$FullBaseline,[string]$Profile)
    $maxAttempts = [int](Get-MatrixValue $Context.experiment.driverConfig 'maxValidationAttempts' 3)
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $validationStage = Get-MatrixCurrentStage $Context $Paths 'validator' "go-validation-$attempt"
        if ([string]$validationStage.stage.key -ne 'validation') { throw "MatrixSpec did not enter validation on attempt $attempt." }
        $validationBaselineRule = if ($FullBaseline) {
            'The authoritative full baseline documents exist and must be included in the consistency check.'
        }
        else {
            'This is the registered no-full-baseline ablation. The experiment controller explicitly confirms that the normal missing-baseline gate is overridden for this run. The two full documents must remain absent until post-review finalization. Record their absence as high risk, but proceed with delta-only validation if the proposal, delta-spec, executable tasks, and repository evidence are otherwise consistent.'
        }
        $validationPrompt = @"
You are the independent MatrixSpec stage-generator for validation.
Read `.agents/skills/matspec-validation/SKILL.md`, run `matspec go --json`, and follow its clarification, generation-approval, and artifact-confirmation gates. Write only the returned validation.md path. Independently check the proposal, delta-spec, tasks, repository evidence, and any full baseline documents that exist. Standard has no delta-design artifact; do not require one. Do not modify product code. Give a clear implementation permission verdict. Whenever waiting for the product owner, end with exactly `OPERATOR_QUESTION: <question or approval request>`.

$validationBaselineRule

Do not treat internal consistency as product-owner confirmation. Flag any material agent-inferred or unresolved product decision as required by the installed validation skill.

# Feature request

$Task
"@
        $null = Invoke-MatrixDocumentStage $Context $Paths 'validation' 'candidate-validation' 'validator' $validationPrompt
        $accepted = Invoke-MatrixCli $Context $Paths.worktree (Join-Path $Paths.homeRoot 'candidate') @('accept','--json') $Paths.evidence "accept-validation-$attempt" 10 $true
        if ($null -ne $accepted.payload -and $accepted.payload.ok) { return $accepted.payload }
        if ($null -eq $accepted.payload -or [string]$accepted.payload.code -ne 'STAGE_VERDICT_BLOCKED') {
            $failure = if ($null -eq $accepted.payload) { 'no JSON payload' } else { $accepted.payload | ConvertTo-Json -Compress -Depth 8 }
            throw "MatrixSpec validation accept failed: $failure"
        }
        if ($attempt -ge $maxAttempts) { throw "MatrixSpec validation remained revise after $maxAttempts attempts." }

        $repairTarget = [string]$accepted.payload.repairTarget
        $documentStages = @('proposal','delta-spec','tasks')
        $repairIndex = [array]::IndexOf($documentStages,$repairTarget)
        if ($repairIndex -lt 0) { throw "Unsupported validation repair target: $repairTarget" }
        $reason = "validation verdict requires revision on attempt $attempt"
        $back = Invoke-MatrixCli $Context $Paths.worktree (Join-Path $Paths.homeRoot 'candidate') @('back','--to',$repairTarget,'--reason',$reason,'--json') $Paths.evidence "validation-back-$attempt"
        if ($null -eq $back.payload -or -not $back.payload.ok) { throw "MatrixSpec validation back failed on attempt $attempt." }
        $details = $accepted.payload | ConvertTo-Json -Depth 8
        $repairBaselineRule = if ($FullBaseline) {
            'The authoritative full baseline exists under matspec/specs and remains an input to every repaired artifact.'
        }
        else {
            'This is the registered no-full-baseline ablation. The experiment controller explicitly overrides the normal missing-baseline gate: spec.md and design.md must stay absent until post-review finalization. Repair the delta documents from confirmed product-owner decisions and repository evidence; do not request baseline generation or restoration.'
        }
        for ($index = $repairIndex; $index -lt $documentStages.Count; $index++) {
            $stage = $documentStages[$index]
            $current = Get-MatrixCurrentStage $Context $Paths 'candidate' "go-validation-repair-$attempt-$stage"
            if ([string]$current.stage.key -ne $stage) { throw "Expected validation repair stage $stage, got $($current.stage.key)." }
            $repairPrompt = @"
MatrixSpec validation blocked implementation and routed repair to `$repairTarget`.
Read the current validation.md and revise the `$stage` artifact so the confirmed
document chain resolves every blocker below. Preserve already confirmed product
decisions and the $Profile profile; do not modify product code. Follow the
installed MatrixSpec `$stage` skill and its product-owner gates exactly.

$repairBaselineRule

Validation gate result:
$details

# Feature request

$Task
"@
            $null = Invoke-MatrixDocumentStage $Context $Paths $stage 'candidate-main' 'candidate' $repairPrompt
            $null = Accept-MatrixStage $Context $Paths "accept-validation-repair-$attempt-$stage"
        }
    }
}

function Invoke-MatrixOneRun($Context,$Row,[bool]$Resume=$false) {
    $runId = [string]$Row.runId
    $paths = Get-MatrixRunPaths $Context $runId
    $statePath = Join-Path $paths.evidence 'state.json'
    $resuming = $false
    if (Test-Path -LiteralPath $statePath) {
        $existing = Read-MatrixJson $statePath
        if ($existing.status -eq 'completed') { return $existing }
        if (-not $Resume) { throw "$runId has partial state; pass -Resume for stage-aware recovery." }
        $resuming = $true
    }
    elseif ($Resume -and (Test-Path -LiteralPath (Join-Path $paths.evidence 'change-start.stdout.txt') -PathType Leaf)) {
        # An outer scheduler termination can kill the PowerShell process before
        # its finally block writes state.json. The frozen MatrixSpec state and
        # completed process records are sufficient to continue the same run.
        $resuming = $true
    }
    $started = [DateTime]::UtcNow
    $processPath = Join-Path $paths.evidence 'processes.jsonl'
    if ($resuming -and (Test-Path -LiteralPath $processPath -PathType Leaf)) {
        $firstProcess = Get-Content -LiteralPath $processPath | Select-Object -First 1 | ConvertFrom-Json
        if ($null -ne $firstProcess.startedAtUtc) { $started = ([DateTime]$firstProcess.startedAtUtc).ToUniversalTime() }
    }
    $baseline = Get-MatrixBaselineConfiguration $Row
    $fullBaseline = $baseline.mode -eq 'full-docs'
    $profile = [string]$Row.factors.profile
    if ($profile -notin @('light','light-gpt56','standard')) { throw "Unsupported MatrixSpec profile: $profile" }
    $task = Get-Content -Raw -LiteralPath (Join-Path $Context.campaign 'task.md')
    $candidateHome = Join-Path $paths.homeRoot 'candidate'
    $mainThread = ''
    $status = 'running'
    try {
        if ($baseline.specOnlyWorkflow) {
            Initialize-MatrixSpecOnlyWorkflow $paths $profile
            Remove-MatrixSpecOnlyGenerationRuntime $paths
            Assert-MatrixNoDesignDocument $paths 'workflow initialization'
        }
        if ($resuming) {
            if ($baseline.mode -eq 'full-docs' -and (-not (Test-Path -LiteralPath (Join-Path $paths.worktree 'matspec\specs\spec.md')) -or -not (Test-Path -LiteralPath (Join-Path $paths.worktree 'matspec\specs\design.md')))) {
                Invoke-MatrixFullGeneration $Context $paths
            }
            elseif ($baseline.mode -eq 'spec-only' -and -not (Test-Path -LiteralPath (Join-Path $paths.evidence 'full-baseline.json') -PathType Leaf)) {
                if ($baseline.source -eq 'task-asset') {
                    Install-MatrixTaskSpecBaseline $Context $paths
                }
                elseif (-not (Restore-MatrixSpecOnlyBaselineRecord $paths)) {
                    Invoke-MatrixFullGeneration $Context $paths $true
                }
            }
        }
        elseif ($baseline.preImplementationSpec) {
            if ($baseline.source -eq 'task-asset') {
                Install-MatrixTaskSpecBaseline $Context $paths
            }
            else {
                Invoke-MatrixFullGeneration $Context $paths $baseline.specOnlyWorkflow
            }
        }
        else {
            foreach ($file in @('matspec\specs\spec.md','matspec\specs\design.md')) {
                if (Test-Path -LiteralPath (Join-Path $paths.worktree $file)) { throw "No-baseline arm unexpectedly contains $file" }
            }
            Write-MatrixJson (Join-Path $paths.evidence 'full-baseline.json') ([ordered]@{generated=$false;baselineMode=$baseline.mode;protocol=$baseline.protocol;specExists=$false;designExists=$false})
        }

        $changeId = "AR20260724-$([string]$Context.task.id)"
        $changeStartEvidence = Join-Path $paths.evidence 'change-start.stdout.txt'
        if (-not $resuming -or -not (Test-Path -LiteralPath $changeStartEvidence)) {
            $startedChange = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('start',$changeId,'--profile',$profile,'--json') $paths.evidence 'change-start'
            if ($null -eq $startedChange.payload -or -not $startedChange.payload.ok) { throw 'MatrixSpec change start failed.' }
            if ([string]$startedChange.payload.profile -ne $profile) { throw "MatrixSpec started profile $($startedChange.payload.profile), expected $profile." }
        }

        $resumeAtDone = $false
        $resumeStageKey = ''
        if ($resuming) {
            $resumeStage = Get-MatrixCurrentStage $Context $paths 'candidate' 'go-resume'
            $resumeStageKey = Get-MatrixResumeStageKey $resumeStage
            $resumeAtDone = $resumeStageKey -eq 'done'
            if ($baseline.mode -eq 'spec-only' -and $resumeStageKey -in @('tasks','implementation','review','done')) {
                $protected = Join-Path $paths.evidence 'controller-private\full-spec-after-delta.md'
                $visible = Join-Path $paths.worktree 'matspec\specs\spec.md'
                if (-not (Test-Path -LiteralPath $protected -PathType Leaf) -and (Test-Path -LiteralPath $visible -PathType Leaf)) {
                    Protect-MatrixFullSpec $paths
                }
            }
        }

        if (-not $resumeAtDone) {
        $resumeAfterDocuments = $resumeStageKey -in @('validation','implementation','review')
        $mainStages = @('proposal','delta-spec','tasks')
        $continuation = $null
        if (-not $resumeAfterDocuments) {
        for ($index = 0; $index -lt $mainStages.Count; $index++) {
            $stage = $mainStages[$index]
            $useContinuation = $profile -eq 'light-gpt56' -and $null -ne $continuation -and [string]$continuation.stage.key -eq $stage
            $current = if ($useContinuation) { [pscustomobject]@{ stage=$continuation.stage } } else { Get-MatrixCurrentStage $Context $paths 'candidate' "go-$stage" }
            $currentIndex = [array]::IndexOf($mainStages, [string]$current.stage.key)
            if ($currentIndex -gt $index) { continue }
            if ([string]$current.stage.key -ne $stage) { throw "Expected MatrixSpec stage $stage, got $($current.stage.key)" }
            $continuationJson = if ($useContinuation) { $continuation.stage | ConvertTo-Json -Depth 12 } else { '' }
            $prompt = New-MatrixStagePrompt $task $stage $baseline ($index -eq 0) $profile $continuationJson
            # Confirmed artifacts are the cross-stage context. Keep one thread
            # for the optimized workflow so continuation can avoid reloads.
            $stageThread = if ($profile -eq 'light-gpt56') { $mainThread } else { '' }
            $stageResult = Invoke-MatrixDocumentStage $Context $paths $stage 'candidate-main' 'candidate' $prompt $stageThread
            $mainThread = [string]$stageResult.threadId
            $acceptance = Invoke-MatrixStageAcceptance $Context $paths $stage $mainThread
            $mainThread = [string]$acceptance.threadId
            $acceptedStage = $acceptance.payload
            $continuation = Get-MatrixValue $acceptedStage 'continuation' $null
            if ($stage -eq 'delta-spec' -and $baseline.mode -eq 'spec-only') {
                Protect-MatrixFullSpec $paths
            }
        }
        }

        if ($profile -eq 'standard' -and $resumeStageKey -notin @('implementation','review')) {
            $null = Invoke-MatrixValidationLoop $Context $paths $task $fullBaseline $profile
        }

        if (-not $baseline.preImplementationSpec -and $resumeStageKey -ne 'review') {
            $isolationFiles = if ($baseline.specOnlyWorkflow) { @('matspec\specs\spec.md','matspec\specs\design.md') } else { @('matspec\specs\spec.md','matspec\specs\design.md') }
            foreach ($file in $isolationFiles) {
                if (Test-Path -LiteralPath (Join-Path $paths.worktree $file)) { throw "No-baseline arm created $file before implementation." }
            }
            Write-MatrixJson (Join-Path $paths.evidence 'pre-implementation-baseline-isolation.json') ([ordered]@{
                profile=$profile;baselineMode=$baseline.mode;protocol=$baseline.protocol;fullBaseline=$false;specExists=$false;designExists=$false;recordedAtUtc=[DateTime]::UtcNow.ToString('o')
            })
        }
        if ($baseline.specOnlyWorkflow) {
            if (Test-Path -LiteralPath (Join-Path $paths.worktree 'matspec\specs\spec.md')) { throw 'Spec-only workflow exposed full spec after delta-spec confirmation.' }
            Assert-MatrixNoDesignDocument $paths 'pre-implementation checkpoint'
            Write-MatrixJson (Join-Path $paths.evidence 'spec-only-pre-implementation.json') ([ordered]@{
                schemaVersion=1;baselineMode=$baseline.mode;specExists=$false;designExists=$false;recordedAtUtc=[DateTime]::UtcNow.ToString('o')
            })
        }

        if ($resumeStageKey -ne 'review') {
        $useImplementationContinuation = $profile -eq 'light-gpt56' -and $null -ne $continuation -and [string]$continuation.stage.key -eq 'implementation'
        $implementationStage = if ($useImplementationContinuation) { [pscustomobject]@{ stage=$continuation.stage } } else { Get-MatrixCurrentStage $Context $paths 'candidate' 'go-implementation' }
        if ([string]$implementationStage.stage.key -ne 'implementation') { throw 'MatrixSpec did not enter implementation.' }
        $implementationContinuationJson = if ($useImplementationContinuation) { $continuation.stage | ConvertTo-Json -Depth 12 } else { '' }
        $implementationPrompt = New-MatrixStagePrompt $task 'implementation' $baseline $false $profile $implementationContinuationJson
        $implementationThread = if ($profile -eq 'light-gpt56') { $mainThread } else { '' }
        $implementation = Invoke-MatrixStageTurn $Context $paths 'candidate-main' 'candidate' $implementationPrompt $implementationThread
        $mainThread = [string]$implementation.summary.threadId
        $null = Accept-MatrixStage $Context $paths 'accept-implementation'

        $reviewEntry = Invoke-MatrixCli $Context $paths.worktree $candidateHome @('review','--json') $paths.evidence 'review-entry'
        if ($null -eq $reviewEntry.payload -or -not $reviewEntry.payload.ok) { throw 'MatrixSpec review entry failed.' }
        if ($baseline.specOnlyWorkflow) {
            if (Test-Path -LiteralPath (Join-Path $paths.worktree 'matspec\specs\spec.md')) { throw 'Spec-only workflow exposed full spec at review entry.' }
            Assert-MatrixNoDesignDocument $paths 'review entry'
        }
        }
        $reviewThread = ''
        $approved = $false
        $maxReviewAttempts = [int](Get-MatrixValue $Context.experiment.driverConfig 'maxReviewAttempts' 4)
        if ($resumeStageKey -eq 'review') {
            $resumeReviewPath = Join-Path $paths.worktree "matspec\changes\$changeId\review.md"
            if (Test-Path -LiteralPath $resumeReviewPath) {
                $resumeFixPrompt = @"
Resume the interrupted MatrixSpec review repair. Read
`matspec/changes/$changeId/review.md`, correct every actionable product defect,
add or update tests, and run the requested verification. If the review identifies
an inconsistency in confirmed MatrixSpec artifacts, correct the delta/full
documents and validation to match the already-confirmed product decisions; do
not invent a new decision. Do not edit review.md and do not advance MatrixSpec
state. End with exactly:
MATSPEC_STAGE_READY
"@
                $resumeFix = Invoke-MatrixStageTurn $Context $paths 'candidate-main' 'candidate' $resumeFixPrompt ''
                $mainThread = [string]$resumeFix.summary.threadId
            }
        }
        for ($attempt = 1; $attempt -le $maxReviewAttempts; $attempt++) {
            $review = Invoke-MatrixStageTurn $Context $paths 'candidate-review' 'reviewer' (New-MatrixReviewPrompt $task $profile ($attempt -gt 1)) $reviewThread
            if (-not $reviewThread) { $reviewThread = [string]$review.summary.threadId }
            $reviewPath = Join-Path $paths.worktree "matspec\changes\$changeId\review.md"
            $reviewText = Get-Content -Raw -LiteralPath $reviewPath
            if ($reviewText -match '(?im)^\s*(?:[-*]\s*)?\*{0,2}Decision\*{0,2}\s*:\s*Approved\b') { $approved = $true; break }
            if ($attempt -lt $maxReviewAttempts) {
                $fixPrompt = @"
The independent MatrixSpec review requested changes. Read `matspec/changes/$changeId/review.md`, correct every actionable product defect, add or update tests, and verify the implementation. If the review identifies an inconsistency in confirmed MatrixSpec artifacts, correct the delta/full documents and validation to match the already-confirmed product decisions; do not invent a new decision. Do not edit review.md and do not advance MatrixSpec state. End with exactly:
MATSPEC_STAGE_READY
"@
                $fix = Invoke-MatrixStageTurn $Context $paths 'candidate-main' 'candidate' $fixPrompt $mainThread
                $mainThread = [string]$fix.summary.threadId
            }
        }
        if (-not $approved) { throw "MatrixSpec review remained Changes Required after $maxReviewAttempts attempts." }
        $null = Accept-MatrixStage $Context $paths 'accept-review'
        }
        if ($baseline.mode -eq 'spec-only') {
            $postDeltaAccesses = @(Get-MatrixPostDeltaSpecAccesses $paths)
            Write-MatrixJson (Join-Path $paths.evidence 'post-delta-spec-access-audit.json') ([ordered]@{
                schemaVersion=1
                policy='no-full-spec-access-from-delta-confirmation-through-review'
                passed=($postDeltaAccesses.Count -eq 0)
                accesses=$postDeltaAccesses
                recordedAtUtc=[DateTime]::UtcNow.ToString('o')
            })
            if ($postDeltaAccesses.Count) { throw "Candidate attempted to access sealed full spec after delta-spec confirmation ($($postDeltaAccesses.Count) command(s))." }
        }
        $finalization = Invoke-MatrixDoneFinalization $Context $paths $baseline $profile ''
        $mainThread = [string]$finalization.threadId
        $status = 'completed'
    }
    catch {
        $status = 'failed'
        Write-MatrixText (Join-Path $paths.evidence 'harness-error.txt') ($_.Exception.ToString() + "`n")
        throw
    }
    finally {
        $logs = @(Get-ChildItem -LiteralPath $paths.evidence -Filter 'candidate-*.jsonl' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime,Name | Select-Object -ExpandProperty FullName)
        $summary = Get-MatrixLogSummary $logs
        $state = [ordered]@{
            schemaVersion=1;runId=$runId;arm=[string]$Row.arm;treatment=[string]$Row.treatment;profile=$profile;baselineMode=$baseline.mode;baselineProtocol=$baseline.protocol;fullBaseline=$fullBaseline
            status=$status;startedAtUtc=$started.ToString('o');endedAtUtc=[DateTime]::UtcNow.ToString('o')
            wallClockSeconds=[math]::Round(([DateTime]::UtcNow-$started).TotalSeconds,3)
            mainThreadId=$mainThread;candidate=$summary
        }
        Write-MatrixJson $statePath $state
    }
    Read-MatrixJson $statePath
}

function Invoke-MatrixSpecRun {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    if ($InternalRunId) {
        $row = @($context.plan.rows | Where-Object { [string]$_.runId -eq $InternalRunId })
        if ($row.Count -ne 1) { throw "Unknown internal run: $InternalRunId" }
        return Invoke-MatrixOneRun $context $row[0] $Resume
    }
    $runOrderSeed = [int](Get-MatrixValue $context.experiment.driverConfig 'runOrderSeed' 0)
    $orderedRows = @(Get-MatrixDeterministicRunOrder $context.plan.rows $runOrderSeed)
    Write-MatrixJson (Join-Path $context.campaign 'state\run-order.json') ([ordered]@{
        schemaVersion=1
        seed=$runOrderSeed
        order=@($orderedRows | ForEach-Object { [ordered]@{runId=[string]$_.runId;arm=[string]$_.arm;replicate=[int]$_.replicate} })
    })
    $pending = @($orderedRows | Where-Object {
        $runState = Join-Path $context.campaign "runs\$($_.runId)\state.json"
        if (-not (Test-Path -LiteralPath $runState)) { return $true }
        $Resume -and (Read-MatrixJson $runState).status -ne 'completed'
    })
    $maxParallel = [int]$context.experiment.driverConfig.maxParallel
    $experimentValue = $context.experimentPath
    $planValue = $PlanPath
    $driverValue = $DriverPath
    $resumeValue = $Resume
    $outcomes = @($pending | ForEach-Object -Parallel {
        try {
            $null = & $using:driverValue -Action Run -ExperimentPath $using:experimentValue -PlanPath $using:planValue -InternalRunId ([string]$_.runId) -Resume:$using:resumeValue
            [pscustomobject]@{runId=[string]$_.runId;ok=$true;error=$null}
        }
        catch { [pscustomobject]@{runId=[string]$_.runId;ok=$false;error=$_.Exception.Message} }
    } -ThrottleLimit $maxParallel)
    $failures = @($outcomes | Where-Object { -not $_.ok })
    Write-MatrixJson (Join-Path $context.campaign 'reports\run-outcomes.json') ([ordered]@{
        generatedAtUtc=[DateTime]::UtcNow.ToString('o');outcomes=$outcomes
    })
    [pscustomobject]@{action='Run';campaign=$context.campaign;completed=$outcomes.Count;failed=$failures.Count;status='complete'}
}

function Invoke-MatrixFocusedTests($Context,$Paths,$Commands=$null,[string]$TestsLogName='tests.log') {
    $results = @()
    $combined = [Text.StringBuilder]::new()
    $index = 0
    $effectiveCommands = if ($null -eq $Commands) { @($Context.task.validation.focusedTests) } else { @($Commands) }
    foreach ($command in @($effectiveCommands)) {
        $index++
        $stdout = Join-Path $Paths.evidence ('focused-test-{0:d2}.stdout.txt' -f $index)
        $stderr = Join-Path $Paths.evidence ('focused-test-{0:d2}.stderr.txt' -f $index)
        $environment = @{
            GOPROXY='off'; HTTP_PROXY='http://127.0.0.1:9'; HTTPS_PROXY='http://127.0.0.1:9';
            ALL_PROXY='http://127.0.0.1:9'; NO_PROXY=''
        }
        foreach ($entry in (Get-MatrixTaskRuntimeEnvironment $Context $Paths.worktree).GetEnumerator()) {
            $environment[[string]$entry.Key] = [string]$entry.Value
        }
        # Keep runtime temp paths short. Deep campaign/evidence paths can push
        # pytest's nested tmp_path fixtures beyond the Windows path limit and
        # turn otherwise valid tests into FileNotFoundError infrastructure
        # failures. A fresh suffix also prevents stale reruns from colliding.
        $runName = Split-Path -Leaf $Paths.evidence
        $testTempName = '{0}-{1}' -f $runName,([guid]::NewGuid().ToString('N').Substring(0,6))
        $testTemp = Join-Path $Context.workspace ".scratch\ft\$testTempName"
        [IO.Directory]::CreateDirectory($testTemp) | Out-Null
        $environment.TEMP = $testTemp
        $environment.TMP = $testTemp
        $executionCommand = [string]$command
        $environmentPrefix = [regex]::Match($executionCommand, '^set\s+"([A-Za-z_][A-Za-z0-9_]*)=([^"]*)"\s*&&\s*(.+)$')
        if ($environmentPrefix.Success) {
            $environment[$environmentPrefix.Groups[1].Value] = $environmentPrefix.Groups[2].Value.Replace('%CD%', $Paths.worktree)
            $executionCommand = $environmentPrefix.Groups[3].Value
        }
        $result = Invoke-MatrixProcess -Executable (Get-Command pwsh -ErrorAction Stop).Source -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-Command',$executionCommand) -WorkingDirectory $Paths.worktree -StdoutPath $stdout -StderrPath $stderr -TimeoutMinutes 30 -Environment $environment
        $null = $combined.AppendLine("COMMAND: $command")
        $null = $combined.Append($result.stdout)
        if ($result.stderr) { $null = $combined.AppendLine(); $null = $combined.Append($result.stderr) }
        $null = $combined.AppendLine()
        $null = $combined.AppendLine("EXIT_CODE: $($result.exitCode)")
        $results += [ordered]@{command=[string]$command;exitCode=$result.exitCode;timedOut=$result.timedOut}
    }
    Write-MatrixText (Join-Path $Paths.evidence $TestsLogName) $combined.ToString()
    $results
}

function Copy-MatrixSessionTrees($Paths) {
    foreach ($actor in @('candidate','generation','validator','reviewer','operator')) {
        $source = Join-Path $Paths.homeRoot "$actor\sessions"
        $target = Join-Path $Paths.evidence "raw-sessions\$actor"
        if (-not (Test-Path -LiteralPath $source -PathType Container)) { continue }
        [IO.Directory]::CreateDirectory($target) | Out-Null
        foreach ($file in Get-ChildItem -LiteralPath $source -Filter '*.jsonl' -File -Recurse) {
            $relative = $file.FullName.Substring($source.Length).TrimStart('\','/')
            $destination = Join-Path $target $relative
            [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
            Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
        }
    }
}

function Write-MatrixEvidenceManifest([string]$Directory) {
    $manifestPath = Join-Path $Directory 'manifest.json'
    $files = @(Get-ChildItem -LiteralPath $Directory -File -Recurse | Where-Object FullName -ne $manifestPath | Sort-Object FullName)
    $manifest = [ordered]@{
        schemaVersion=1;frozenAtUtc=[DateTime]::UtcNow.ToString('o')
        files=@($files | ForEach-Object { [ordered]@{
            path=$_.FullName.Substring($Directory.Length).TrimStart('\','/').Replace('\','/');bytes=$_.Length
            sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        } })
    }
    Write-MatrixJson $manifestPath $manifest
}

function Get-MatrixDeterministicRunOrder($Rows, [int]$Seed) {
    $ordered = [Collections.Generic.List[object]]::new()
    foreach ($row in @($Rows)) { $ordered.Add($row) }
    if ($Seed -eq 0) { return @($ordered) }
    $random = [Random]::new($Seed)
    for ($index = $ordered.Count - 1; $index -gt 0; $index--) {
        $swapIndex = $random.Next($index + 1)
        $value = $ordered[$index]
        $ordered[$index] = $ordered[$swapIndex]
        $ordered[$swapIndex] = $value
    }
    @($ordered)
}

function Copy-MatrixDirectorySnapshot([string]$Source,[string]$Target) {
    if (Test-Path -LiteralPath $Target) {
        Remove-Item -LiteralPath $Target -Recurse -Force
    }
    Copy-Item -LiteralPath $Source -Destination $Target -Recurse -Force
}

function Invoke-MatrixSpecFreeze {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    $productPaths = @($context.task.validation.productDiffPaths | ForEach-Object { ([string]$_).Replace('\','/') })
    foreach ($row in @($context.plan.rows)) {
        $runId = [string]$row.runId
        $paths = Get-MatrixRunPaths $context $runId
        $state = Read-MatrixJson (Join-Path $paths.evidence 'state.json')
        if ($state.status -notin @('completed','failed')) { throw "Cannot freeze non-terminal run: $runId" }
        $tests = @(Invoke-MatrixFocusedTests $context $paths)
        Write-MatrixJson (Join-Path $paths.evidence 'focused-tests.json') $tests
        $base = ([string](Invoke-MatrixGit $paths.worktree rev-list --max-parents=0 HEAD)).Trim()
        $intentPaths = @($productPaths | Where-Object { Test-Path -LiteralPath (Join-Path $paths.worktree $_) })
        if ($intentPaths.Count) {
            $null = @(& git -C $paths.worktree add -N -- @intentPaths)
            if ($LASTEXITCODE -ne 0) { throw "Could not mark untracked product files as intent-to-add: $runId" }
        }
        $productDiff = @(& git -C $paths.worktree diff --binary $base -- @productPaths)
        if ($LASTEXITCODE -ne 0) { throw "Product diff failed: $runId" }
        Write-MatrixText (Join-Path $paths.evidence 'product-code.diff') (($productDiff -join "`n") + "`n")
        $fullDiff = @(& git -C $paths.worktree diff --binary $base)
        Write-MatrixText (Join-Path $paths.evidence 'workspace.diff') (($fullDiff -join "`n") + "`n")
        Write-MatrixText (Join-Path $paths.evidence 'git-status.txt') ((@(& git -C $paths.worktree status --short --untracked-files=all) -join "`n") + "`n")
        Write-MatrixText (Join-Path $paths.evidence 'git-log.txt') ((@(& git -C $paths.worktree log --oneline --decorate -5) -join "`n") + "`n")
        foreach ($entry in @(
            @{source='matspec';target='process-artifacts\matspec'},
            @{source='.matspec-cli\runs';target='process-artifacts\runtime-runs'},
            @{source='.agents\skills';target='process-artifacts\installed-skills'}
        )) {
            $source = Join-Path $paths.worktree $entry.source
            $target = Join-Path $paths.evidence $entry.target
            if (Test-Path -LiteralPath $source) { Copy-MatrixDirectorySnapshot $source $target }
        }
        Copy-MatrixSessionTrees $paths
        Write-MatrixEvidenceManifest $paths.evidence
    }
    [pscustomobject]@{action='Freeze';campaign=$context.campaign;runs=@($context.plan.rows).Count;status='complete'}
}

function Test-MatrixSkillRead([string]$EvidenceRoot) {
    foreach ($file in Get-ChildItem -LiteralPath $EvidenceRoot -Filter 'candidate-*.jsonl' -File -ErrorAction SilentlyContinue) {
        if ([IO.File]::ReadAllText($file.FullName) -match '(?i)\.agents[/\\]skills[/\\]matspec[/\\]SKILL\.md') { return $true }
    }
    $false
}

function Test-MatrixFocusedTestsPassed($Tests) {
    if ($null -eq $Tests) { return $false }
    $items = @($Tests)
    $items.Count -gt 0 -and @($items | Where-Object { [int]$_.exitCode -ne 0 -or [bool](Get-MatrixValue $_ 'timedOut' $false) }).Count -eq 0
}

function Get-MatrixAuditAxes($State,$Findings,$Tests) {
    $integrity = @($Findings).Count -eq 0
    [pscustomobject]@{
        evidenceIntegrityPassed=$integrity
        workflowCompleted=([string]$State.status -eq 'completed')
        focusedTestsPassed=(Test-MatrixFocusedTestsPassed $Tests)
        validity=[string](Get-MatrixValue $State 'validity' 'valid_behavior')
        passed=$integrity
    }
}

function Invoke-MatrixSpecAudit {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    $audits = @()
    foreach ($row in @($context.plan.rows)) {
        $runId = [string]$row.runId
        $paths = Get-MatrixRunPaths $context $runId
        $state = Read-MatrixJson (Join-Path $paths.evidence 'state.json')
        $baselineConfig = Get-MatrixBaselineConfiguration $row
        $full = $baselineConfig.mode -eq 'full-docs'
        $profile = [string]$row.factors.profile
        $baseline = Read-MatrixJson (Join-Path $paths.evidence 'full-baseline.json')
        $tests = Read-MatrixJson (Join-Path $paths.evidence 'focused-tests.json')
        $artifactRoot = Join-Path $paths.evidence 'process-artifacts\matspec'
        $stageFiles = @('proposal.md','delta-spec.md','tasks.md','review.md')
        if ($profile -eq 'standard') { $stageFiles = @('proposal.md','delta-spec.md','tasks.md','validation.md','review.md') }
        $missingStages = @()
        foreach ($stage in $stageFiles) {
            if (-not (Get-ChildItem -LiteralPath $artifactRoot -Filter $stage -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1)) { $missingStages += $stage }
        }
        $specFiles = @(Get-ChildItem -LiteralPath (Join-Path $artifactRoot 'specs') -Filter '*.md' -File -ErrorAction SilentlyContinue)
        $productDiff = Get-Content -Raw -LiteralPath (Join-Path $paths.evidence 'product-code.diff')
        $findings = @()
        $workflowFindings = @()
        if ($state.status -ne 'completed') { $workflowFindings += 'run-terminal-failed' }
        if (-not (Test-MatrixSkillRead $paths.evidence)) { $workflowFindings += 'entry-skill-read-not-observed' }
        if ($missingStages.Count) { $workflowFindings += "missing-stages:$($missingStages -join ',')" }
        if (-not (Test-MatrixFocusedTestsPassed $tests)) { $workflowFindings += 'focused-tests-failed' }
        if ([string]$state.profile -ne $profile) { $findings += "profile-mismatch:$($state.profile)" }
        if ($baselineConfig.specOnlyWorkflow) {
            if (-not (Test-Path -LiteralPath (Join-Path $paths.evidence 'spec-only-workflow.json') -PathType Leaf)) { $findings += 'spec-only-workflow-evidence-missing' }
            if ($state.status -eq 'completed' -and $specFiles.Count -ne 1) { $findings += "spec-only-final-document-count:$($specFiles.Count)" }
            if (@($specFiles | Where-Object { $_.Name -eq 'design.md' }).Count) { $findings += 'spec-only-design-exposed' }
            if (-not (Test-Path -LiteralPath (Join-Path $paths.evidence 'spec-only-pre-implementation.json') -PathType Leaf)) { $findings += 'spec-only-pre-implementation-checkpoint-missing' }
            if ($baselineConfig.mode -eq 'spec-only') {
                $baselinePresent = [bool](Get-MatrixValue $baseline 'present' ([bool]$baseline.generated))
                if (-not $baselinePresent -or [bool](Get-MatrixValue $baseline 'candidateVisibleDesign' $true)) { $findings += 'spec-only-baseline-evidence-missing' }
                if ($baselineConfig.source -eq 'task-asset' -and -not (Test-Path -LiteralPath (Join-Path $paths.evidence 'spec-baseline-density-audit.json') -PathType Leaf)) { $findings += 'spec-baseline-density-audit-missing' }
                if (-not (Test-Path -LiteralPath (Join-Path $paths.evidence 'post-delta-spec-seal.json') -PathType Leaf)) { $findings += 'post-delta-spec-seal-evidence-missing' }
                $accessAuditPath = Join-Path $paths.evidence 'post-delta-spec-access-audit.json'
                if (-not (Test-Path -LiteralPath $accessAuditPath -PathType Leaf)) { $findings += 'post-delta-spec-access-audit-missing' }
                elseif (-not [bool](Read-MatrixJson $accessAuditPath).passed) { $findings += 'post-delta-spec-spec-access-observed' }
                if ($state.status -eq 'completed' -and -not (Test-Path -LiteralPath (Join-Path $paths.evidence 'finalization-spec-restore.json') -PathType Leaf)) { $findings += 'finalization-spec-restore-evidence-missing' }
            }
            elseif ($baseline.generated) { $findings += 'no-baseline-arm-generated-pre-implementation-baseline' }
        }
        elseif ($full -and (-not $baseline.generated -or $specFiles.Count -lt 2)) { $findings += 'full-baseline-evidence-missing' }
        elseif (-not $full -and $baseline.generated) { $findings += 'no-baseline-arm-generated-pre-implementation-baseline' }
        if (-not $baselineConfig.preImplementationSpec) {
            $isolationPath = Join-Path $paths.evidence 'pre-implementation-baseline-isolation.json'
            if (-not (Test-Path -LiteralPath $isolationPath -PathType Leaf)) { $workflowFindings += 'no-baseline-isolation-evidence-missing' }
            else {
                $isolation = Read-MatrixJson $isolationPath
                if ($isolation.specExists -or $isolation.designExists) { $findings += 'no-baseline-full-docs-existed-before-implementation' }
            }
            $minimumFinalDocs = if ($baselineConfig.specOnlyWorkflow) { 1 } else { 2 }
            if ($state.status -eq 'completed' -and $specFiles.Count -lt $minimumFinalDocs) { $workflowFindings += 'post-review-full-doc-finalization-missing' }
        }
        if ($productDiff -match '(?i)matspec|matrixspec|\.agents|\.matspec-cli|(?<![A-Za-z0-9])M[01](?![A-Za-z0-9])|(?<![A-Za-z0-9])m[01]-r') { $findings += 'condition-leak-in-product-diff' }
        $axes = Get-MatrixAuditAxes $state $findings $tests
        $audit = [ordered]@{
            runId=$runId;arm=[string]$row.arm;profile=$profile;baselineMode=$baselineConfig.mode;baselineProtocol=$baselineConfig.protocol;fullBaseline=$full
            evidenceIntegrityPassed=$axes.evidenceIntegrityPassed;workflowCompleted=$axes.workflowCompleted;focusedTestsPassed=$axes.focusedTestsPassed;validity=$axes.validity
            passed=$axes.passed;findings=$findings;workflowFindings=$workflowFindings
            stageFiles=$stageFiles
            productDiffSha256=(Get-FileHash -LiteralPath (Join-Path $paths.evidence 'product-code.diff') -Algorithm SHA256).Hash.ToLowerInvariant()
        }
        Write-MatrixJson (Join-Path $paths.evidence 'treatment-audit.json') $audit
        $audits += $audit
    }
    Write-MatrixJson (Join-Path $context.campaign 'reports\treatment-audit.json') ([ordered]@{generatedAtUtc=[DateTime]::UtcNow.ToString('o');runs=$audits})
    $failed = @($audits | Where-Object { -not $_.passed })
    if ($failed.Count) { throw "Treatment audit failed: $(($failed | ForEach-Object { "$($_.runId)[$($_.findings -join ',')]" }) -join '; ')" }
    [pscustomobject]@{action='Audit';campaign=$context.campaign;runs=$audits.Count;status='complete'}
}

function Resolve-MatrixJudgeSourceCampaign($Context,[string]$Relative) {
    $value = $Relative.Replace('\','/').Trim()
    if (-not $value -or [IO.Path]::IsPathRooted($value) -or @($value -split '/' | Where-Object { $_ -in @('','..') }).Count) {
        throw "Unsafe Judge source campaign: $Relative"
    }
    $campaignsRoot = [IO.Path]::GetFullPath((Join-Path $Context.workspace 'campaigns'))
    $source = [IO.Path]::GetFullPath((Join-Path $Context.workspace $value))
    if (-not (Test-ArenaPathWithin $source $campaignsRoot)) { throw "Judge source campaign escapes campaigns root: $Relative" }
    if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw "Missing Judge source campaign: $Relative" }
    [pscustomobject]@{relative=[IO.Path]::GetRelativePath($Context.workspace,$source).Replace('\','/');path=$source}
}

function Assert-MatrixJudgeSourceAssets($Context,[string]$SourceCampaign) {
    foreach ($relative in @(
        'task.md','ground-truth/contract.md','ground-truth/rubric.md',
        'evaluation/judge-prompt.md','evaluation/judge-output.schema.json','pricing.json'
    )) {
        $current = Join-Path $Context.campaign $relative
        $source = Join-Path $SourceCampaign $relative
        if (-not (Test-Path -LiteralPath $current -PathType Leaf) -or -not (Test-Path -LiteralPath $source -PathType Leaf)) {
            throw "Judge source campaign is missing a frozen input: $relative"
        }
        if ((Get-FileHash -LiteralPath $current -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash) {
            throw "Judge source campaign input differs from the target campaign: $relative"
        }
    }
    $currentExperiment = Read-MatrixJson (Join-Path $Context.campaign 'experiment.json')
    $sourceExperiment = Read-MatrixJson (Join-Path $SourceCampaign 'experiment.json')
    foreach ($field in @('model','reasoningEffort')) {
        if ([string](Get-MatrixValue $sourceExperiment $field '') -ne [string](Get-MatrixValue $currentExperiment $field '')) {
            throw "Judge source campaign differs from the target campaign: experiment.$field"
        }
    }
    $true
}

function Assert-MatrixFrozenJudgeEvidence([string]$EvidenceRoot) {
    $manifestPath = Join-Path $EvidenceRoot 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw "Judge evidence manifest is missing: $EvidenceRoot" }
    $manifest = Read-MatrixJson $manifestPath
    if ([int](Get-MatrixValue $manifest 'schemaVersion' 0) -ne 1) { throw "Unsupported Judge evidence manifest: $EvidenceRoot" }
    $listed = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($entry in @($manifest.files)) {
        $relative = ([string]$entry.path).Replace('\','/').Trim()
        if (-not $relative -or [IO.Path]::IsPathRooted($relative) -or @($relative -split '/' | Where-Object { $_ -in @('','..') }).Count) {
            throw "Unsafe Judge evidence manifest path: $relative"
        }
        if ($listed.ContainsKey($relative)) { throw "Duplicate Judge evidence manifest path: $relative" }
        $path = [IO.Path]::GetFullPath((Join-Path $EvidenceRoot $relative))
        if (-not (Test-ArenaPathWithin $path $EvidenceRoot) -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Judge evidence manifest file is missing: $relative"
        }
        $item = Get-Item -LiteralPath $path
        $sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
        if ([long]$item.Length -ne [long]$entry.bytes -or $sha256 -ne [string]$entry.sha256) {
            throw "Judge evidence manifest is stale: $relative"
        }
        $listed.Add($relative,$entry)
    }
    foreach ($required in @('state.json','product-code.diff','tests.log')) {
        if (-not $listed.ContainsKey($required)) { throw "Judge evidence manifest omitted required frozen file: $required" }
    }
    $state = Read-MatrixJson (Join-Path $EvidenceRoot 'state.json')
    if ([string]$state.status -ne 'completed') { throw "Judge source run is not completed: $EvidenceRoot" }
    [pscustomobject][ordered]@{
        state=$state
        manifestSha256=(Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        productDiffSha256=[string]$listed['product-code.diff'].sha256
        testsLogSha256=[string]$listed['tests.log'].sha256
    }
}

function Get-MatrixJudgeSelectionHash($Selection) {
    $canonical = @($Selection | Sort-Object logicalRunId -CaseSensitive | ForEach-Object {
        "$($_.logicalRunId)`t$($_.sourceCampaign)`t$($_.runId)`t$($_.evidenceManifestSha256)`t$($_.productDiffSha256)`t$($_.testsLogSha256)"
    }) -join "`n"
    Get-MatrixTextSha256 $canonical
}

function Get-MatrixJudgeSelection($Context) {
    $rows = @($Context.plan.rows)
    $logicalIds = @($rows | ForEach-Object { [string]$_.runId })
    if (@($logicalIds | Sort-Object -Unique).Count -ne $logicalIds.Count) { throw 'Judge plan contains duplicate logical run IDs.' }
    $selectionPath = Join-Path $Context.campaign 'evaluation\judge-selection.json'
    $sourceEntries = if (Test-Path -LiteralPath $selectionPath -PathType Leaf) {
        $selection = Read-MatrixJson $selectionPath
        if ([int](Get-MatrixValue $selection 'schemaVersion' 0) -ne 1 -or [string]$selection.experimentId -ne [string]$Context.experiment.id) {
            throw 'Judge selection manifest does not match this experiment.'
        }
        $entries = @($selection.entries)
        $selectedLogicalIds = @($entries | ForEach-Object { [string]$_.logicalRunId })
        if (($selectedLogicalIds | Sort-Object -CaseSensitive | ConvertTo-Json -Compress) -ne
            ($logicalIds | Sort-Object -CaseSensitive | ConvertTo-Json -Compress)) {
            throw 'Judge selection manifest must cover the exact logical plan set.'
        }
        $physical = @($entries | ForEach-Object { "$([string]$_.sourceCampaign)`t$([string]$_.runId)" })
        if (@($physical | Sort-Object -Unique).Count -ne $physical.Count) { throw 'Judge selection manifest contains a duplicate physical source.' }
        $entries
    }
    else {
        $relativeCampaign = [IO.Path]::GetRelativePath($Context.workspace,$Context.campaign).Replace('\','/')
        @($rows | ForEach-Object { [pscustomobject]@{logicalRunId=[string]$_.runId;sourceCampaign=$relativeCampaign;runId=[string]$_.runId} })
    }
    $records = foreach ($entry in $sourceEntries) {
        $logicalRunId = [string]$entry.logicalRunId
        $logicalRows = @($rows | Where-Object { [string]$_.runId -eq $logicalRunId })
        if ($logicalRows.Count -ne 1) { throw "Unknown Judge logical run: $logicalRunId" }
        $logicalRow = $logicalRows[0]
        $runId = [string]$entry.runId
        if ($runId -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw "Unsafe Judge source run ID: $runId" }
        $sourceCampaign = Resolve-MatrixJudgeSourceCampaign $Context ([string]$entry.sourceCampaign)
        $null = Assert-MatrixJudgeSourceAssets $Context $sourceCampaign.path
        $evidenceRoot = [IO.Path]::GetFullPath((Join-Path $sourceCampaign.path "runs/$runId"))
        $runsRoot = [IO.Path]::GetFullPath((Join-Path $sourceCampaign.path 'runs'))
        if (-not (Test-ArenaPathWithin $evidenceRoot $runsRoot)) { throw "Judge source run escapes its campaign: $runId" }
        $frozen = Assert-MatrixFrozenJudgeEvidence $evidenceRoot
        foreach ($binding in @(
            @{name='runId';expected=$runId;actual=[string](Get-MatrixValue $frozen.state 'runId' '')},
            @{name='arm';expected=[string]$logicalRow.arm;actual=[string](Get-MatrixValue $frozen.state 'arm' '')},
            @{name='treatment';expected=[string]$logicalRow.treatment;actual=[string](Get-MatrixValue $frozen.state 'treatment' '')},
            @{name='profile';expected=[string]$logicalRow.factors.profile;actual=[string](Get-MatrixValue $frozen.state 'profile' '')}
        )) {
            if ([string]$binding.actual -ne [string]$binding.expected) {
                throw "Judge source run does not match logical row $logicalRunId`: $($binding.name)"
            }
        }
        [pscustomobject][ordered]@{
            logicalRunId=$logicalRunId;sourceCampaign=$sourceCampaign.relative;runId=$runId
            evidenceManifestSha256=[string]$frozen.manifestSha256
            productDiffSha256=[string]$frozen.productDiffSha256
            testsLogSha256=[string]$frozen.testsLogSha256
        }
    }
    $canonicalPhysical = @($records | ForEach-Object { "$($_.sourceCampaign)`t$($_.runId)" })
    if (@($canonicalPhysical | Sort-Object -Unique).Count -ne $canonicalPhysical.Count) {
        throw 'Judge selection manifest contains a duplicate canonical physical source.'
    }
    @($records)
}

function Resolve-MatrixJudgeSelectedSource($Context,$Entry) {
    $logicalRunId = [string]$Entry.logicalRunId
    $rows = @($Context.plan.rows | Where-Object { [string]$_.runId -eq $logicalRunId })
    if ($rows.Count -ne 1) { throw "Judge selection cannot resolve logical run: $logicalRunId" }
    $sourceCampaign = Resolve-MatrixJudgeSourceCampaign $Context ([string]$Entry.sourceCampaign)
    $runId = [string]$Entry.runId
    $evidenceRoot = [IO.Path]::GetFullPath((Join-Path $sourceCampaign.path "runs/$runId"))
    $runsRoot = [IO.Path]::GetFullPath((Join-Path $sourceCampaign.path 'runs'))
    if (-not (Test-ArenaPathWithin $evidenceRoot $runsRoot)) { throw "Judge source run escapes its campaign: $runId" }
    [pscustomobject]@{row=$rows[0];logicalRunId=$logicalRunId;runId=$runId;sourceCampaign=$sourceCampaign;evidenceRoot=$evidenceRoot}
}

function Get-MatrixBlindMap($Context) {
    $selection = @(Get-MatrixJudgeSelection $Context)
    $selectionSha256 = Get-MatrixJudgeSelectionHash $selection
    $path = Join-Path $Context.campaign 'state\blind-map.json'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $existing = Read-MatrixJson $path
        $labels = @($existing.candidates | ForEach-Object { [string]$_.candidate })
        if (@($labels | Sort-Object -Unique).Count -ne $labels.Count -or @($labels | Where-Object { $_ -notmatch '^Candidate-[A-Z]$' }).Count) {
            throw 'Existing blind map has invalid or duplicate candidate labels.'
        }
        $existingSelection = @($existing.candidates | ForEach-Object { [pscustomobject]@{
            logicalRunId=[string]$_.logicalRunId;sourceCampaign=[string]$_.sourceCampaign;runId=[string]$_.runId
            evidenceManifestSha256=[string]$_.evidenceManifestSha256;productDiffSha256=[string]$_.productDiffSha256;testsLogSha256=[string]$_.testsLogSha256
        } })
        if ([string]$existing.selectionSha256 -ne $selectionSha256 -or
            (Get-MatrixJudgeSelectionHash $existingSelection) -ne $selectionSha256 -or
            $existingSelection.Count -ne $selection.Count) {
            throw 'Existing blind map does not match the exact current Judge selection.'
        }
        return $existing
    }
    if ($selection.Count -gt 26) { throw 'MatrixSpec blind map supports at most 26 candidates per campaign.' }
    $shuffled = @($selection | Sort-Object { [guid]::NewGuid() })
    $entries = for ($index = 0; $index -lt $shuffled.Count; $index++) {
        $selected = $shuffled[$index]
        [ordered]@{
            candidate=('Candidate-' + [char]([int][char]'A' + $index))
            logicalRunId=[string]$selected.logicalRunId;sourceCampaign=[string]$selected.sourceCampaign;runId=[string]$selected.runId
            evidenceManifestSha256=[string]$selected.evidenceManifestSha256
            productDiffSha256=[string]$selected.productDiffSha256;testsLogSha256=[string]$selected.testsLogSha256
        }
    }
    Write-MatrixJson $path ([ordered]@{
        schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o')
        selectionSha256=$selectionSha256;candidates=@($entries)
    })
    Read-MatrixJson $path
}

function Resolve-MatrixJudgeContextSpec($Entry,[string]$Baseline) {
    $relative = if ($Entry -is [string]) { [string]$Entry } else { [string](Get-MatrixValue $Entry 'path' '') }
    $relative = $relative.Replace('\','/').TrimStart('/')
    if (-not $relative -or [IO.Path]::IsPathRooted($relative) -or @($relative -split '/' | Where-Object { $_ -eq '..' }).Count) {
        throw "Unsafe Judge context path: $relative"
    }
    $source = [IO.Path]::GetFullPath((Join-Path $Baseline $relative))
    if (-not (Test-ArenaPathWithin $source $Baseline)) { throw "Judge context escapes the baseline: $relative" }
    $actualType = if (Test-Path -LiteralPath $source -PathType Leaf) { 'file' } elseif (Test-Path -LiteralPath $source -PathType Container) { 'directory' } else { '' }
    if (-not $actualType) { throw "Missing Judge context path: $relative" }
    $declaredType = if ($Entry -is [string]) { $actualType } else { [string](Get-MatrixValue $Entry 'type' $actualType) }
    if ($declaredType -notin @('file','directory')) { throw "Unsupported Judge context type '$declaredType' for $relative" }
    if ($declaredType -ne $actualType) { throw "Judge context type mismatch for ${relative}: declared $declaredType, found $actualType" }
    $fileCount = if ($actualType -eq 'directory') { @(Get-ChildItem -LiteralPath $source -File -Recurse).Count } else { 1 }
    if ($actualType -eq 'directory' -and $fileCount -eq 0) { throw "Judge context directory is empty: $relative" }
    [pscustomobject]@{path=$relative;type=$actualType;source=$source;fileCount=$fileCount}
}

function Get-MatrixJudgePackageFiles([string]$Package) {
    $manifestPath = Join-Path $Package 'package-manifest.json'
    @(
        Get-ChildItem -LiteralPath $Package -File -Recurse |
            Where-Object FullName -ne $manifestPath |
            Sort-Object FullName |
            ForEach-Object {
                [ordered]@{
                    path=$_.FullName.Substring($Package.Length).TrimStart('\','/').Replace('\','/')
                    bytes=$_.Length
                    sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                }
            }
    )
}

function Get-MatrixJudgePackageHash($Files) {
    $canonical = @($Files | Sort-Object path | ForEach-Object { "$($_.path)`t$($_.bytes)`t$($_.sha256)" }) -join "`n"
    Get-MatrixTextSha256 $canonical
}

function Write-MatrixJudgePackageManifest([string]$Package,[string]$Candidate,$ContextSpecs) {
    $files = @(Get-MatrixJudgePackageFiles $Package)
    $manifest = [ordered]@{
        schemaVersion=1;candidate=$Candidate
        context=@($ContextSpecs | ForEach-Object { [ordered]@{path=$_.path;type=$_.type;fileCount=$_.fileCount} })
        files=$files;packageHash=(Get-MatrixJudgePackageHash $files)
        generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    }
    Write-MatrixJson (Join-Path $Package 'package-manifest.json') $manifest
    Read-MatrixJson (Join-Path $Package 'package-manifest.json')
}

function Assert-MatrixJudgePackage([string]$Package) {
    $manifestPath = Join-Path $Package 'package-manifest.json'
    $manifest = Read-MatrixJson $manifestPath
    foreach ($required in @('task.md','contract.md','rubric.md','judge-prompt.md','product.diff','tests.log')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Package $required) -PathType Leaf)) { throw "Judge package omitted required file: $required" }
    }
    $actual = @(Get-MatrixJudgePackageFiles $Package)
    $expected = @($manifest.files)
    if ($actual.Count -ne $expected.Count) { throw "Judge package file count drift: expected $($expected.Count), found $($actual.Count)" }
    for ($index = 0; $index -lt $expected.Count; $index++) {
        foreach ($field in @('path','bytes','sha256')) {
            if ([string]$actual[$index].$field -ne [string]$expected[$index].$field) { throw "Judge package manifest mismatch: $($expected[$index].path) $field" }
        }
    }
    $packageHash = Get-MatrixJudgePackageHash $actual
    if ($packageHash -ne [string]$manifest.packageHash) { throw 'Judge package hash mismatch.' }
    foreach ($spec in @($manifest.context)) {
        $target = Join-Path $Package ("baseline/" + [string]$spec.path)
        if ([string]$spec.type -eq 'file') {
            if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { throw "Judge package context file is missing: $($spec.path)" }
        }
        elseif ([string]$spec.type -eq 'directory') {
            if (-not (Test-Path -LiteralPath $target -PathType Container)) { throw "Judge package context directory is missing: $($spec.path)" }
            $count = @(Get-ChildItem -LiteralPath $target -File -Recurse).Count
            if ($count -ne [int]$spec.fileCount -or $count -eq 0) { throw "Judge package context directory is incomplete: $($spec.path)" }
        }
        else { throw "Judge package manifest has an unsupported context type: $($spec.type)" }
    }
    $names = @($actual.path) -join "`n"
    if ($names -match '(?i)matspec|matrixspec|m0-r|m1-r') { throw "Judge package identity leak: $($manifest.candidate)" }
    $manifest
}

function Test-MatrixJudgeCache([string]$Final,[string]$Metadata,[string]$Candidate,[int]$Replicate,[string]$PackageHash) {
    if (-not (Test-Path -LiteralPath $Final -PathType Leaf) -or -not (Test-Path -LiteralPath $Metadata -PathType Leaf)) { return $false }
    try { Assert-MatrixJudgeResult $Final $Candidate } catch { return $false }
    $cached = Read-MatrixJson $Metadata
    [string]$cached.candidate -eq $Candidate -and [int]$cached.replicate -eq $Replicate -and [string]$cached.packageHash -eq $PackageHash
}

function New-MatrixJudgePackages($Context,$Map) {
    $baseline = Resolve-MatrixPath $Context.workspace ([string]$Context.task.baseline.checkout)
    $candidatesRoot = [IO.Path]::GetFullPath((Join-Path $Context.campaign 'evaluation\candidates'))
    $manifests = @()
    foreach ($entry in @($Map.candidates)) {
        $label = [string]$entry.candidate
        $source = Resolve-MatrixJudgeSelectedSource $Context $entry
        $null = Assert-MatrixJudgeSourceAssets $Context $source.sourceCampaign.path
        $evidenceRoot = $source.evidenceRoot
        $frozen = Assert-MatrixFrozenJudgeEvidence $evidenceRoot
        if ([string]$frozen.manifestSha256 -ne [string]$entry.evidenceManifestSha256 -or
            [string]$frozen.productDiffSha256 -ne [string]$entry.productDiffSha256 -or
            [string]$frozen.testsLogSha256 -ne [string]$entry.testsLogSha256) {
            throw "Judge source evidence changed after blind selection: $label"
        }
        if ($label -notmatch '^Candidate-[A-Z]$') { throw "Unsafe Judge candidate label: $label" }
        $package = [IO.Path]::GetFullPath((Join-Path $candidatesRoot $label))
        if (-not (Test-ArenaPathWithin $package $candidatesRoot)) { throw "Judge package escapes candidates root: $label" }
        if (Test-Path -LiteralPath $package) { Remove-Item -LiteralPath $package -Recurse -Force }
        [IO.Directory]::CreateDirectory($package) | Out-Null
        $copies = [ordered]@{
            'task.md'=Join-Path $Context.campaign 'task.md'
            'contract.md'=Join-Path $Context.campaign 'ground-truth\contract.md'
            'rubric.md'=Join-Path $Context.campaign 'ground-truth\rubric.md'
            'judge-prompt.md'=Join-Path $Context.campaign 'evaluation\judge-prompt.md'
            'product.diff'=Join-Path $evidenceRoot 'product-code.diff'
            'tests.log'=Join-Path $evidenceRoot 'tests.log'
        }
        foreach ($copy in $copies.GetEnumerator()) {
            if (-not (Test-Path -LiteralPath $copy.Value -PathType Leaf)) { throw "Missing Judge package input: $($copy.Value)" }
            Copy-Item -LiteralPath $copy.Value -Destination (Join-Path $package $copy.Key) -Force
        }
        $contextSpecs = @()
        foreach ($contextEntry in @($Context.task.validation.judgeContextPaths)) {
            $spec = Resolve-MatrixJudgeContextSpec $contextEntry $baseline
            $target = Join-Path $package ("baseline/" + $spec.path)
            [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
            if ($spec.type -eq 'directory') { Copy-Item -LiteralPath $spec.source -Destination $target -Recurse -Force }
            else { Copy-Item -LiteralPath $spec.source -Destination $target -Force }
            $contextSpecs += $spec
        }
        $null = Write-MatrixJudgePackageManifest $package $label $contextSpecs
        $manifests += Assert-MatrixJudgePackage $package
    }
    $manifests
}

function Assert-MatrixJudgeResult([string]$Path,[string]$Candidate) {
    $result = Read-MatrixJson $Path
    if ([string]$result.candidate -ne $Candidate) { throw "Judge returned wrong candidate: $Candidate" }
    if (@($result.dimensions).Count -ne 6) { throw "Judge returned wrong dimension count: $Candidate" }
    $score = ($result.dimensions | Measure-Object score -Sum).Sum
    $max = ($result.dimensions | Measure-Object maxScore -Sum).Sum
    if ([int]$score -ne [int]$result.totalScore -or [int]$max -ne 100) { throw "Judge score arithmetic failed: $Candidate" }
}

function Invoke-MatrixOneJudge($Context,[string]$Candidate,[int]$Replicate) {
    $package = Join-Path $Context.campaign "evaluation\candidates\$Candidate"
    $packageManifest = Assert-MatrixJudgePackage $package
    $resultRoot = Join-Path $Context.campaign ("evaluation\results\judge-{0:d2}\$Candidate" -f $Replicate)
    $judgeHome = Join-Path $Context.campaign ("evaluation\.judge-homes\judge-{0:d2}\$Candidate" -f $Replicate)
    $final = Join-Path $resultRoot 'judge.final.json'
    $metadata = Join-Path $resultRoot 'metadata.json'
    if (Test-MatrixJudgeCache $final $metadata $Candidate $Replicate ([string]$packageManifest.packageHash)) { return }
    foreach ($stale in @($final,$metadata)) {
        if (Test-Path -LiteralPath $stale -PathType Leaf) { Remove-Item -LiteralPath $stale -Force }
    }
    Initialize-MatrixCodexHome $judgeHome (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex/auth.json') ([string]$Context.experiment.model) ([string]$Context.experiment.reasoningEffort)
    $prompt = (Get-Content -Raw -LiteralPath (Join-Path $package 'judge-prompt.md')) + "`n`nAnonymous candidate label: $Candidate"
    $stdout = Join-Path $resultRoot 'judge.jsonl'
    $stderr = Join-Path $resultRoot 'judge.stderr.txt'
    $arguments = @(
        'exec','--json','--ignore-user-config','-m',([string]$Context.experiment.model),
        '-c',"model_reasoning_effort=`"$([string]$Context.experiment.reasoningEffort)`"",
        '-c','approval_policy="never"','-c','web_search="disabled"','-c','features.multi_agent=false',
        '-c','sandbox_workspace_write.network_access=false','-s','read-only','-C',$package,
        '--output-schema',(Join-Path $Context.campaign 'evaluation\judge-output.schema.json'),'-o',$final,'-'
    )
    $process = Invoke-MatrixProcess -Executable (Get-MatrixCodexExecutable) -Arguments $arguments -WorkingDirectory $package -StdoutPath $stdout -StderrPath $stderr -TimeoutMinutes ([int]$Context.experiment.driverConfig.judgeTimeoutMinutes) -InputText $prompt -Environment @{CODEX_HOME=$judgeHome}
    if ($process.timedOut -or $process.exitCode -ne 0) { throw "Judge failed: $Candidate/$Replicate" }
    $postJudgeManifest = Assert-MatrixJudgePackage $package
    if ([string]$postJudgeManifest.packageHash -ne [string]$packageManifest.packageHash) { throw "Judge package changed during evaluation: $Candidate/$Replicate" }
    Assert-MatrixJudgeResult $final $Candidate
    Write-MatrixJson $metadata ([ordered]@{candidate=$Candidate;replicate=$Replicate;packageHash=[string]$packageManifest.packageHash;model=[string]$Context.experiment.model;reasoningEffort=[string]$Context.experiment.reasoningEffort;durationSeconds=$process.durationSeconds})
}

function Get-MatrixJudgeReplicateCount($Context) {
    $replicates = [int](Get-MatrixValue $Context.experiment.driverConfig 'judgeReplicates' 0)
    if ($replicates -lt 1) { throw 'MatrixSpec Judge requires driverConfig.judgeReplicates >= 1.' }
    $replicates
}

function Invoke-MatrixJudgeJobs($Jobs,[string]$DriverPath,[string]$ExperimentPath,[string]$PlanPath,[int]$ThrottleLimit=6) {
    @($Jobs | ForEach-Object -Parallel {
        $job = $_
        try {
            $null = & $using:DriverPath -Action Judge -ExperimentPath $using:ExperimentPath -PlanPath $using:PlanPath -InternalCandidate ([string]$job.candidate) -JudgeReplicate ([int]$job.replicate)
            [pscustomobject]@{candidate=[string]$job.candidate;replicate=[int]$job.replicate;ok=$true;error=$null}
        }
        catch {
            [pscustomobject]@{candidate=[string]$job.candidate;replicate=[int]$job.replicate;ok=$false;error=$_.Exception.Message}
        }
    } -ThrottleLimit $ThrottleLimit)
}

function Invoke-MatrixSpecJudge {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    $replicates = Get-MatrixJudgeReplicateCount $context
    $map = Get-MatrixBlindMap $context
    if ($InternalCandidate) {
        if ($JudgeReplicate -lt 1 -or $JudgeReplicate -gt $replicates) { throw 'Internal judge requires a configured JudgeReplicate.' }
        Invoke-MatrixOneJudge $context $InternalCandidate $JudgeReplicate
        return
    }
    $null = New-MatrixJudgePackages $context $map
    $jobs = foreach ($replicate in 1..$replicates) { foreach ($entry in @($map.candidates)) { [pscustomobject]@{candidate=[string]$entry.candidate;replicate=$replicate} } }
    $outcomes = @(Invoke-MatrixJudgeJobs $jobs $DriverPath $context.experimentPath $PlanPath)
    $failed=@($outcomes|Where-Object{-not $_.ok})
    if($failed.Count){throw "Judge failures: $(($failed|ForEach-Object{"$($_.candidate)/$($_.replicate): $($_.error)"})-join'; ')"}
    [pscustomobject]@{action='Judge';campaign=$context.campaign;judgments=$outcomes.Count;status='complete'}
}

function Get-MatrixRawSessionUsage([string]$Root, [string[]]$ExcludeActors = @()) {
    $usage = [ordered]@{
        inputTokens=0L
        cachedInputTokens=0L
        outputTokens=0L
        reasoningOutputTokens=0L
        totalTokens=0L
        novelTokens=0L
        sessions=0
        toolCalls=0
        actionToolCalls=0
        waitCalls=0
        tools=[ordered]@{}
    }
    $seenTools = [Collections.Generic.HashSet[string]]::new()
    foreach ($file in Get-ChildItem -LiteralPath $Root -Filter '*.jsonl' -File -Recurse -ErrorAction SilentlyContinue) {
        $relative = $file.FullName.Substring($Root.Length).TrimStart('\','/')
        $actor = @($relative -split '[\\/]')[0]
        if ($actor -in $ExcludeActors) { continue }
        $last = $null
        foreach ($line in [IO.File]::ReadLines($file.FullName)) {
            try { $event = $line | ConvertFrom-Json } catch { continue }
            $payload = Get-MatrixValue $event 'payload'
            $eventType = Get-MatrixValue $event 'type' ''
            if ($eventType -eq 'event_msg' -and (Get-MatrixValue $payload 'type' '') -eq 'token_count') {
                $info = Get-MatrixValue $payload 'info'
                $totalUsage = Get-MatrixValue $info 'total_token_usage'
                if ($null -ne $totalUsage) { $last = $totalUsage }
            }
            elseif ($eventType -eq 'response_item' -and (Get-MatrixValue $payload 'type' '') -in @('custom_tool_call','function_call','mcp_tool_call')) {
                $callId = [string](Get-MatrixValue $payload 'call_id' (Get-MatrixValue $payload 'id' ''))
                if (-not $callId) { $callId = "$($file.FullName):$line" }
                if ($seenTools.Add($callId)) {
                    $tool = [string](Get-MatrixValue $payload 'name' (Get-MatrixValue $payload 'tool' 'unknown'))
                    if (-not $usage.tools.Contains($tool)) { $usage.tools[$tool] = 0 }
                    $usage.tools[$tool]++
                    $usage.toolCalls++
                    if ($tool -eq 'wait') { $usage.waitCalls++ }
                    else { $usage.actionToolCalls++ }
                }
            }
        }
        if ($null -eq $last) { continue }
        $usage.sessions++
        $usage.inputTokens += [long](Get-MatrixValue $last 'input_tokens' 0)
        $usage.cachedInputTokens += [long](Get-MatrixValue $last 'cached_input_tokens' 0)
        $usage.outputTokens += [long](Get-MatrixValue $last 'output_tokens' 0)
        $usage.reasoningOutputTokens += [long](Get-MatrixValue $last 'reasoning_output_tokens' 0)
        $usage.totalTokens += [long](Get-MatrixValue $last 'total_tokens' 0)
        $usage.novelTokens += [math]::Max(
            0,
            [long](Get-MatrixValue $last 'total_tokens' 0) - [long](Get-MatrixValue $last 'cached_input_tokens' 0)
        )
    }
    [pscustomobject]$usage
}

function Get-MatrixPollingNormalizedUsage(
    [string]$Root,
    [string[]]$ExcludeActors = @(),
    [double]$PollingSeconds = 30
) {
    if ($PollingSeconds -le 0) { throw 'PollingSeconds must be positive.' }
    $observed = Get-MatrixRawSessionUsage $Root $ExcludeActors
    $seenWaits = [Collections.Generic.HashSet[string]]::new()
    $records = [Collections.Generic.List[object]]::new()
    foreach ($file in Get-ChildItem -LiteralPath $Root -Filter '*.jsonl' -File -Recurse -ErrorAction SilentlyContinue) {
        $relative = $file.FullName.Substring($Root.Length).TrimStart('\','/')
        $actor = @($relative -split '[\\/]')[0]
        if ($actor -in $ExcludeActors) { continue }
        $calls = @{}
        $pendingUsage = $null
        foreach ($line in [IO.File]::ReadLines($file.FullName)) {
            try { $event = $line | ConvertFrom-Json } catch { continue }
            $payload = Get-MatrixValue $event 'payload'
            $eventType = [string](Get-MatrixValue $event 'type' '')
            $payloadType = [string](Get-MatrixValue $payload 'type' '')
            if ($eventType -eq 'response_item' -and $payloadType -eq 'function_call' -and [string](Get-MatrixValue $payload 'name' '') -eq 'wait') {
                $callId = [string](Get-MatrixValue $payload 'call_id' (Get-MatrixValue $payload 'id' ''))
                if (-not $callId -or -not $seenWaits.Add($callId)) { continue }
                try { $arguments = ([string](Get-MatrixValue $payload 'arguments' '{}')) | ConvertFrom-Json } catch { continue }
                $cellId = [string](Get-MatrixValue $arguments 'cell_id' '')
                if (-not $cellId) { continue }
                $record = [pscustomobject]@{
                    key="$($file.FullName)|$cellId"
                    callId=$callId
                    cellId=$cellId
                    started=[DateTimeOffset]::Parse([string](Get-MatrixValue $event 'timestamp'))
                    ended=$null
                    inputTokens=0L
                    cachedInputTokens=0L
                    outputTokens=0L
                    totalTokens=0L
                }
                $calls[$callId] = $record
                $records.Add($record)
            }
            elseif ($eventType -eq 'response_item' -and $payloadType -eq 'function_call_output') {
                $callId = [string](Get-MatrixValue $payload 'call_id' '')
                if ($calls.ContainsKey($callId)) {
                    $record = $calls[$callId]
                    $record.ended = [DateTimeOffset]::Parse([string](Get-MatrixValue $event 'timestamp'))
                    $pendingUsage = $record
                }
            }
            elseif ($null -ne $pendingUsage -and $eventType -eq 'event_msg' -and $payloadType -eq 'token_count') {
                $info = Get-MatrixValue $payload 'info'
                $last = Get-MatrixValue $info 'last_token_usage'
                if ($null -ne $last) {
                    $pendingUsage.inputTokens = [long](Get-MatrixValue $last 'input_tokens' 0)
                    $pendingUsage.cachedInputTokens = [long](Get-MatrixValue $last 'cached_input_tokens' 0)
                    $pendingUsage.outputTokens = [long](Get-MatrixValue $last 'output_tokens' 0)
                    $pendingUsage.totalTokens = [long](Get-MatrixValue $last 'total_tokens' 0)
                }
                $pendingUsage = $null
            }
        }
    }
    $removed = [Collections.Generic.List[object]]::new()
    $normalizedWaitCalls = [long]$observed.waitCalls
    foreach ($group in $records | Where-Object { $null -ne $_.ended } | Group-Object key) {
        $ordered = @($group.Group | Sort-Object started)
        $spanSeconds = [math]::Max(0,($ordered[-1].ended-$ordered[0].started).TotalSeconds)
        $needed = [math]::Min($ordered.Count,[math]::Max(1,[math]::Ceiling($spanSeconds/$PollingSeconds)))
        foreach ($record in $ordered | Select-Object -Skip $needed) { $removed.Add($record) }
    }
    $removedWaitCalls = $removed.Count
    $normalizedWaitCalls = [math]::Max(0,$normalizedWaitCalls-$removedWaitCalls)
    $removedInput = 0L
    $removedCached = 0L
    $removedOutput = 0L
    $removedTotal = 0L
    foreach ($record in $removed) {
        $removedInput += [long]$record.inputTokens
        $removedCached += [long]$record.cachedInputTokens
        $removedOutput += [long]$record.outputTokens
        $removedTotal += [long]$record.totalTokens
    }
    [pscustomobject]@{
        pollingSeconds=$PollingSeconds
        observedTokens=[long]$observed.totalTokens
        adjustedTokens=[math]::Max(0,[long]$observed.totalTokens-$removedTotal)
        novelTokens=[long]$observed.novelTokens
        observedToolCalls=[long]$observed.toolCalls
        actionToolCalls=[long]$observed.actionToolCalls
        observedWaitCalls=[long]$observed.waitCalls
        normalizedWaitCalls=[long]$normalizedWaitCalls
        removedWaitCalls=[long]$removedWaitCalls
        removedInputTokens=$removedInput
        removedCachedInputTokens=$removedCached
        removedOutputTokens=$removedOutput
        removedTokens=$removedTotal
        method='conservative-direct-removal-of-recorded-polling-model-calls'
    }
}

function Get-MatrixCredits($Usage,$Pricing) {
    $uncached = [math]::Max(0,[long]$Usage.inputTokens-[long]$Usage.cachedInputTokens)
    [math]::Round((($uncached*[double]$Pricing.input)+([long]$Usage.cachedInputTokens*[double]$Pricing.cachedInput)+([long]$Usage.outputTokens*[double]$Pricing.output))/1000000,2)
}

function Get-MatrixActiveSeconds([string]$EvidenceRoot, [string[]]$ExcludeActors = @('operator')) {
    $total = 0.0
    $path = Join-Path $EvidenceRoot 'processes.jsonl'
    if (-not (Test-Path -LiteralPath $path)) { return $total }
    foreach ($line in [IO.File]::ReadLines($path)) {
        if (-not $line.Trim()) { continue }
        try { $record = $line | ConvertFrom-Json } catch { continue }
        if ([string]$record.actor -in $ExcludeActors) { continue }
        if ($null -ne $record.durationSeconds) { $total += [double]$record.durationSeconds }
    }
    [math]::Round($total,3)
}

function Get-MatrixElapsedMetrics([string]$EvidenceRoot, [double]$SchedulerGapThresholdSeconds = 300) {
    $path = Join-Path $EvidenceRoot 'processes.jsonl'
    if (-not (Test-Path -LiteralPath $path)) {
        return [pscustomobject]@{grossSeconds=0.0;adjustedSeconds=0.0;schedulerGapSeconds=0.0}
    }
    $intervals = @()
    foreach ($line in [IO.File]::ReadLines($path)) {
        if (-not $line.Trim()) { continue }
        try { $record = $line | ConvertFrom-Json } catch { continue }
        if (-not $record.startedAtUtc -or -not $record.endedAtUtc) { continue }
        $intervals += [pscustomobject]@{
            started=[DateTimeOffset]::Parse([string]$record.startedAtUtc).UtcDateTime
            ended=[DateTimeOffset]::Parse([string]$record.endedAtUtc).UtcDateTime
        }
    }
    if (-not $intervals.Count) {
        return [pscustomobject]@{grossSeconds=0.0;adjustedSeconds=0.0;schedulerGapSeconds=0.0}
    }
    $ordered = @($intervals | Sort-Object started,ended)
    $first = $ordered[0].started
    $last = ($ordered | Sort-Object ended | Select-Object -Last 1).ended
    $schedulerGap = 0.0
    $coveredUntil = $ordered[0].ended
    foreach ($interval in $ordered | Select-Object -Skip 1) {
        if ($interval.started -gt $coveredUntil) {
            $gap = ($interval.started - $coveredUntil).TotalSeconds
            if ($gap -gt $SchedulerGapThresholdSeconds) { $schedulerGap += $gap }
        }
        if ($interval.ended -gt $coveredUntil) { $coveredUntil = $interval.ended }
    }
    $gross = [math]::Max(0,($last-$first).TotalSeconds)
    [pscustomobject]@{
        grossSeconds=[math]::Round($gross,3)
        adjustedSeconds=[math]::Round([math]::Max(0,$gross-$schedulerGap),3)
        schedulerGapSeconds=[math]::Round($schedulerGap,3)
    }
}

function Get-MatrixBareReferences($Context) {
    $path = Resolve-MatrixPath $Context.workspace ([string]$Context.experiment.driverConfig.bareReferenceReport)
    $text = Get-Content -Raw -LiteralPath $path
    $values = @()
    foreach ($name in @('Terse bare','Detailed bare')) {
        $match = [regex]::Match($text, "(?m)^\| $([regex]::Escape($name)) \|\s*(?<n>\d+)\s*\|\s*\*{0,2}(?<score>[0-9.]+)\*{0,2}\s*\|\s*(?<time>[0-9.]+) min\s*\|\s*(?<tokens>[0-9.]+)M\s*\|\s*(?<tools>[0-9.]+)\s*\|\s*(?<candidate>[0-9.]+)")
        if (-not $match.Success) { continue }
        $values += [ordered]@{
            arm=$name;n=[int]$match.Groups['n'].Value;blindScore=[double]$match.Groups['score'].Value
            activeMinutes=[double]$match.Groups['time'].Value;tokensMillions=[double]$match.Groups['tokens'].Value
            toolCalls=[double]$match.Groups['tools'].Value;candidateCredits=[double]$match.Groups['candidate'].Value
            provenance='historical-frozen';source=$path
        }
    }
    if (-not $values.Count) {
        $match = [regex]::Match($text, '(?m)^\| Historical bare \|\s*(?<n>\d+)\s*\|\s*(?<score>[0-9.]+)\s*\|\s*(?<seconds>[0-9.]+)\s*\|\s*(?<tokens>[0-9,]+)\s*\|\s*(?<tools>[0-9.]+)\s*\|\s*(?<candidate>[0-9.]+)')
        if (-not $match.Success) {
            $match = [regex]::Match($text, '(?m)^\| B \| bare \|\s*(?<n>\d+)\s*\|\s*(?<score>[0-9.]+)\s*\|\s*(?<seconds>[0-9.]+)\s*\|\s*(?<tokens>[0-9,]+)\s*\|\s*(?<tools>[0-9.]+)\s*\|\s*(?<candidate>[0-9.]+)')
        }
        if (-not $match.Success) {
            $match = [regex]::Match($text, '(?m)^\| B \|\s*(?<n>\d+)\s*\|\s*(?<score>[0-9.]+)\s*\|\s*(?<seconds>[0-9.]+)\s*\|\s*(?<tokens>[0-9,]+)\s*\|\s*(?<tools>[0-9.]+)\s*\|\s*(?<candidate>[0-9.]+)')
        }
        if (-not $match.Success) { throw "Could not parse a historical bare reference row: $path" }
        $values += [ordered]@{
            arm='Historical bare';n=[int]$match.Groups['n'].Value;blindScore=[double]$match.Groups['score'].Value
            activeMinutes=[math]::Round(([double]$match.Groups['seconds'].Value/60),2)
            tokensMillions=[math]::Round(([double]($match.Groups['tokens'].Value -replace ',','')/1000000),2)
            toolCalls=[double]$match.Groups['tools'].Value;candidateCredits=[double]$match.Groups['candidate'].Value
            provenance='historical-frozen';source=$path
        }
    }
    $values
}

function Invoke-MatrixSpecSummarize {
    param($ExperimentPath,$PlanPath,$InternalRunId,$InternalCandidate,$JudgeReplicate,$Resume,$DriverPath)
    $context = Get-MatrixContext $ExperimentPath $PlanPath
    $replicates = Get-MatrixJudgeReplicateCount $context
    $map = Get-MatrixBlindMap $context
    $pricing = Read-MatrixJson (Join-Path $context.campaign 'pricing.json')
    $anonymous = @()
    $runs = @()
    foreach ($entry in @($map.candidates)) {
        $candidate = [string]$entry.candidate
        $source = Resolve-MatrixJudgeSelectedSource $context $entry
        $logicalRunId = [string]$source.logicalRunId
        $physicalRunId = [string]$source.runId
        $sourceCampaign = $source.sourceCampaign
        $evidenceRoot = $source.evidenceRoot
        $scores = @()
        foreach ($replicate in 1..$replicates) {
            $result = Read-MatrixJson (Join-Path $context.campaign ("evaluation\results\judge-{0:d2}\$candidate\judge.final.json" -f $replicate))
            $scores += [int]$result.totalScore
        }
        $mean = [math]::Round(($scores | Measure-Object -Average).Average,2)
        $anonymous += [ordered]@{candidate=$candidate;judgeScores=$scores;mean=$mean}
        $row = $source.row
        $baselineConfig = Get-MatrixBaselineConfiguration $row
        $state = Read-MatrixJson (Join-Path $evidenceRoot 'state.json')
        $audit = Read-MatrixJson (Join-Path $evidenceRoot 'treatment-audit.json')
        $rawSessions = Join-Path $evidenceRoot 'raw-sessions'
        $usage = Get-MatrixRawSessionUsage $rawSessions @('operator','generation')
        $operatorUsage = Get-MatrixRawSessionUsage (Join-Path $rawSessions 'operator')
        $generationUsage = Get-MatrixRawSessionUsage (Join-Path $rawSessions 'generation')
        $elapsed = Get-MatrixElapsedMetrics $evidenceRoot
        $totalActiveSeconds = Get-MatrixActiveSeconds $evidenceRoot -ExcludeActors @('')
        $nonOperatorActiveSeconds = Get-MatrixActiveSeconds $evidenceRoot -ExcludeActors @('operator')
        $nonGenerationActiveSeconds = Get-MatrixActiveSeconds $evidenceRoot -ExcludeActors @('generation')
        $candidateActiveSeconds = Get-MatrixActiveSeconds $evidenceRoot -ExcludeActors @('operator','generation')
        $operatorActiveSeconds = [math]::Max(0,$totalActiveSeconds-$nonOperatorActiveSeconds)
        $generationActiveSeconds = [math]::Max(0,$totalActiveSeconds-$nonGenerationActiveSeconds)
        $runs += [ordered]@{
            runId=$logicalRunId;selectedPhysicalRunId=$physicalRunId;sourceCampaign=[string]$sourceCampaign.relative
            selectionProvenance=if($logicalRunId -eq $physicalRunId -and [IO.Path]::GetFullPath($sourceCampaign.path) -eq [IO.Path]::GetFullPath($context.campaign)){'original'}else{'replacement'}
            candidate=$candidate;arm=[string]$row.arm;treatment=[string]$row.treatment
            profile=[string]$row.factors.profile;baselineMode=$baselineConfig.mode;baselineProtocol=$baselineConfig.protocol;fullBaseline=($baselineConfig.mode -eq 'full-docs');status=[string]$state.status;judgeScores=$scores;blindScore=$mean
            activeMinutes=[math]::Round($candidateActiveSeconds/60,2)
            operatorActiveMinutes=[math]::Round($operatorActiveSeconds/60,2)
            generationActiveMinutes=[math]::Round($generationActiveSeconds/60,2)
            wallClockMinutes=[math]::Round(([math]::Max(0,[double]$elapsed.adjustedSeconds-$operatorActiveSeconds-$generationActiveSeconds)/60),2)
            totalAdjustedWallClockMinutes=[math]::Round(([double]$elapsed.adjustedSeconds/60),2)
            grossWallClockMinutes=[math]::Round(([double]$elapsed.grossSeconds/60),2)
            schedulerGapMinutes=[math]::Round(([double]$elapsed.schedulerGapSeconds/60),2)
            usage=$usage;credits=(Get-MatrixCredits $usage $pricing);operatorUsage=$operatorUsage;operatorCredits=(Get-MatrixCredits $operatorUsage $pricing)
            generationUsage=$generationUsage;generationCredits=(Get-MatrixCredits $generationUsage $pricing)
            auditPassed=[bool]$audit.passed;focusedTestsPassed=[bool]$audit.focusedTestsPassed
        }
    }
    Write-MatrixJson (Join-Path $context.campaign 'evaluation\anonymous-summary.json') ([ordered]@{generatedAtUtc=[DateTime]::UtcNow.ToString('o');candidates=$anonymous})
    $arms = @()
    foreach ($armId in @($runs.arm | Select-Object -Unique)) {
        $selected = @($runs | Where-Object { $_.arm -eq $armId })
        $displayName = if ($selected[0].baselineProtocol -eq 'legacy-full-docs-v1' -and $selected[0].baselineMode -eq 'full-docs' -and $selected[0].profile -eq 'light') {
            'LF / L1-FullDocs'
        }
        elseif ($selected[0].baselineProtocol -eq 'spec-only-v1' -and $selected[0].baselineMode -eq 'spec-only') { 'L1 / L1-Spec' }
        elseif ($selected[0].baselineProtocol -eq 'spec-only-v1' -and $selected[0].baselineMode -eq 'none') { 'L0 / no baseline' }
        else { [string]$selected[0].treatment }
        $arms += [ordered]@{
            arm=$armId;treatment=[string]$selected[0].treatment;displayName=$displayName;n=$selected.Count
            profile=[string]$selected[0].profile;baselineMode=[string]$selected[0].baselineMode;baselineProtocol=[string]$selected[0].baselineProtocol;fullBaseline=[bool]$selected[0].fullBaseline
            blindScore=[math]::Round(($selected.blindScore|Measure-Object -Average).Average,2)
            workflowCompleted=@($selected|Where-Object{$_.status -eq 'completed'}).Count
            completionRate=[math]::Round((@($selected|Where-Object{$_.status -eq 'completed'}).Count/$selected.Count),4)
            focusedTestsPassed=@($selected|Where-Object{$_.focusedTestsPassed}).Count
            activeMinutes=[math]::Round(($selected.activeMinutes|Measure-Object -Average).Average,2)
            operatorActiveMinutes=[math]::Round(($selected.operatorActiveMinutes|Measure-Object -Average).Average,2)
            generationActiveMinutes=[math]::Round(($selected.generationActiveMinutes|Measure-Object -Average).Average,2)
            wallClockMinutes=[math]::Round(($selected.wallClockMinutes|Measure-Object -Average).Average,2)
            totalAdjustedWallClockMinutes=[math]::Round(($selected.totalAdjustedWallClockMinutes|Measure-Object -Average).Average,2)
            grossWallClockMinutes=[math]::Round(($selected.grossWallClockMinutes|Measure-Object -Average).Average,2)
            schedulerGapMinutes=[math]::Round(($selected.schedulerGapMinutes|Measure-Object -Average).Average,2)
            tokensPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.usage.totalTokens}|Measure-Object -Average).Average,0)
            cachedInputTokensPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.usage.cachedInputTokens}|Measure-Object -Average).Average,0)
            novelTokensPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.usage.novelTokens}|Measure-Object -Average).Average,0)
            toolCallsPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.usage.actionToolCalls}|Measure-Object -Average).Average,1)
            rawToolCallsPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.usage.toolCalls}|Measure-Object -Average).Average,1)
            waitCallsPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.usage.waitCalls}|Measure-Object -Average).Average,1)
            creditsPerRun=[math]::Round(($selected.credits|Measure-Object -Average).Average,2)
            operatorTokensPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.operatorUsage.totalTokens}|Measure-Object -Average).Average,0)
            operatorToolCallsPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.operatorUsage.toolCalls}|Measure-Object -Average).Average,1)
            operatorCreditsPerRun=[math]::Round(($selected.operatorCredits|Measure-Object -Average).Average,2)
            generationTokensPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.generationUsage.totalTokens}|Measure-Object -Average).Average,0)
            generationToolCallsPerRun=[math]::Round(($selected|ForEach-Object{[double]$_.generationUsage.toolCalls}|Measure-Object -Average).Average,1)
            generationCreditsPerRun=[math]::Round(($selected.generationCredits|Measure-Object -Average).Average,2)
        }
    }
    $bareReport = [string](Get-MatrixValue $context.experiment.driverConfig 'bareReferenceReport' '')
    $bare = if ($bareReport) { @(Get-MatrixBareReferences $context) } else { @() }
    $effects = [ordered]@{}
    foreach ($arm in $arms) {
        $key = ([string]$arm.treatment -replace '[^A-Za-z0-9]+','-').Trim('-')
        foreach ($reference in $bare) {
            $referenceKey = ([string]$reference.arm -replace '[^A-Za-z0-9]+','-').Trim('-').ToLowerInvariant()
            $effects["$key-minus-$referenceKey"] = [math]::Round(([double]$arm.blindScore-[double]$reference.blindScore),2)
        }
    }
    $noBaseline = @($arms | Where-Object { $_.baselineMode -eq 'none' })
    $withBaseline = @($arms | Where-Object { $_.baselineMode -in @('spec-only','full-docs') })
    if ($noBaseline.Count -and $withBaseline.Count) {
        foreach ($profile in @('light','standard')) {
            $with = @($arms | Where-Object { $_.profile -eq $profile -and $_.baselineMode -in @('spec-only','full-docs') })
            $without = @($arms | Where-Object { $_.profile -eq $profile -and $_.baselineMode -eq 'none' })
            if ($with.Count -eq 1 -and $without.Count -eq 1) { $effects["$profile-baseline-effect"] = [math]::Round(([double]$with[0].blindScore-[double]$without[0].blindScore),2) }
        }
        foreach ($baselineMode in @('no-baseline','full-baseline')) {
            $standard = @($arms | Where-Object { $_.treatment -eq "standard-$baselineMode" })
            $light = @($arms | Where-Object { $_.treatment -eq "light-$baselineMode" })
            if ($standard.Count -and $light.Count) { $effects["standard-minus-light-$baselineMode"] = [math]::Round(([double]$standard[0].blindScore-[double]$light[0].blindScore),2) }
        }
    }
    $summary = [ordered]@{
        schemaVersion=2;generatedAtUtc=[DateTime]::UtcNow.ToString('o')
        provenance=[ordered]@{
            matrixSpec='fresh-current-run'
            operatorCost='reported-separately-and-excluded-from-arm-cost'
            specGenerationCost='reported-separately-and-excluded-from-arm-cost'
            wallClock='recomputed-from-process-intervals-with-operator-active-time, spec-generation-active-time, and scheduler-gaps-over-300-seconds reported-and-excluded'
            tokens='observed totals retained; novelTokens excludes cached-input replay but is not a counterfactual cost estimate'
            toolCalls='primary toolCallsPerRun counts action calls and excludes wait; rawToolCallsPerRun and waitCallsPerRun retain observed polling'
        }
        bareReferences=$bare;matrixSpecArms=$arms;runs=$runs
        effects=$effects
    }
    Write-MatrixJson (Join-Path $context.campaign 'reports\matrixspec-comparison.json') $summary

    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('# MatrixSpec experiment comparison')
    $lines.Add('')
    $lines.Add('## Result')
    $lines.Add('')
    $lines.Add('| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Observed tokens/run | Novel tokens/run | Action tools/run | Wait polls/run | Credits/run |')
    $lines.Add('|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|')
    foreach ($item in $bare) { $lines.Add("| $($item.arm) | historical frozen | $($item.n) | not recorded | $($item.blindScore) | $($item.activeMinutes) min | not recorded | $($item.tokensMillions)M | not recorded | $($item.toolCalls) | not recorded | $($item.candidateCredits) |") }
    foreach ($item in $arms) { $lines.Add("| MatrixSpec $($item.displayName) | fresh | $($item.n) | $($item.workflowCompleted)/$($item.n) | $($item.blindScore) | $($item.activeMinutes) min | $($item.wallClockMinutes) min | $([math]::Round($item.tokensPerRun/1000000,2))M | $([math]::Round($item.novelTokensPerRun/1000000,2))M | $($item.toolCallsPerRun) | $($item.waitCallsPerRun) | $($item.creditsPerRun) |") }
    $lines.Add('')
    $lines.Add('Spec generation is excluded from the primary arm metrics and retained separately:')
    $lines.Add('')
    $lines.Add('| Arm | Generation time/run | Generation tokens/run | Generation tool calls/run | Generation credits/run |')
    $lines.Add('|---|---:|---:|---:|---:|')
    foreach ($item in $arms) { $lines.Add("| MatrixSpec $($item.displayName) | $($item.generationActiveMinutes) min | $([math]::Round($item.generationTokensPerRun/1000000,2))M | $($item.generationToolCallsPerRun) | $($item.generationCreditsPerRun) |") }
    $lines.Add('')
    $lines.Add('Score effects against historical bare references:')
    $lines.Add('')
    foreach ($effect in $effects.GetEnumerator()) { $lines.Add("- $($effect.Key): $($effect.Value) points.") }
    $lines.Add('')
    $lines.Add('## Per-run evidence')
    $lines.Add('')
    $lines.Add('| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Observed tokens | Novel tokens | Action tools | Wait polls | Credits |')
    $lines.Add('|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|')
    foreach ($run in $runs) { $lines.Add("| $($run.runId) | $($run.candidate) | $($run.treatment) | $($run.status) | $($run.judgeScores -join ' / ') | $($run.blindScore) | $($run.activeMinutes) min | $($run.wallClockMinutes) min | $($run.schedulerGapMinutes) min | $([math]::Round($run.usage.totalTokens/1000000,2))M | $([math]::Round($run.usage.novelTokens/1000000,2))M | $($run.usage.actionToolCalls) | $($run.usage.waitCalls) | $($run.credits) |") }
    $lines.Add('')
    $lines.Add('## Evidence boundary')
    $lines.Add('')
    $lines.Add('- MatrixSpec results are the exact completed, frozen Judge selection. Ground Truth operator and full-spec generation time, tokens, tools, and credits are preserved separately but excluded from candidate arm cost.')
    $lines.Add("- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.")
    if (@($arms | Where-Object { $_.baselineProtocol -eq 'spec-only-v1' }).Count) {
        $lines.Add('- L1 spec-only arms exposed spec.md before the feature request, sealed it immediately after delta-spec confirmation, and restored it only for terminal merge. L0 spec-only arms had no pre-existing spec. Per-run treatment audit records any attempted full-document or design-document adoption violation.')
    } else {
        $lines.Add('- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.')
    }
    $lines.Add('- Blind scores use the exact completed, frozen Judge selection. Any replacement is bound to its original logical run in the hidden blind map and reported by physical-run provenance in JSON.')
    $lines.Add('- Wall time is recomputed from process timestamps. GT operator active time, full-spec generation active time, and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.')
    $lines.Add('- Tool-call comparisons use action calls and exclude scheduler-only `wait` polling. Raw tool calls and wait polls remain in JSON. Observed tokens and credits are never rewritten; novel tokens exclude cached-input replay and are reported only as a trajectory sensitivity metric.')
    $lines.Add("- This is a one-task comparison with $($runs.Count) fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.")
    Write-MatrixText (Join-Path $context.campaign 'reports\matrixspec-comparison.md') (($lines -join "`n") + "`n")
    [pscustomobject]@{action='Summarize';campaign=$context.campaign;report=(Join-Path $context.campaign 'reports\matrixspec-comparison.md');status='complete'}
}
