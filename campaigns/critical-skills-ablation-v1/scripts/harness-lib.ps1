Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-Value {
    param($Object, [string[]]$Names, $Default = $null)
    if ($null -eq $Object) { return $Default }
    foreach ($name in $Names) {
        $property = $Object.PSObject.Properties[$name]
        if ($null -ne $property -and $null -ne $property.Value -and [string]$property.Value -ne '') { return $property.Value }
    }
    return $Default
}

function Read-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing JSON file: $Path" }
    return Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function Write-JsonAtomic([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    $temporary = "$Path.tmp"
    [IO.File]::WriteAllText($temporary, (($Value | ConvertTo-Json -Depth 12) + "`n"), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Write-Utf8([string]$Path, [string]$Text) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
}

function Resolve-RootPath([string]$Root, [string]$RelativeOrAbsolute) {
    if ([IO.Path]::IsPathRooted($RelativeOrAbsolute)) { return [IO.Path]::GetFullPath($RelativeOrAbsolute) }
    return [IO.Path]::GetFullPath((Join-Path $Root $RelativeOrAbsolute))
}

function Invoke-Git {
    param([string]$Repository, [Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
    $output = & git -C $Repository @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git failed in '$Repository': $($output -join [Environment]::NewLine)" }
    return $output
}

function Assert-FrozenGit([string]$Repository, [string]$ExpectedCommit, [switch]$AllowDirty) {
    if (-not (Test-Path -LiteralPath $Repository -PathType Container)) { throw "Missing repository: $Repository" }
    $head = ([string](Invoke-Git $Repository rev-parse HEAD)).Trim()
    if ($ExpectedCommit -and $head -ne $ExpectedCommit) { throw "Unexpected HEAD in '$Repository': $head" }
    if ([int](Invoke-Git $Repository rev-list --count HEAD) -ne 1) { throw "'$Repository' can see Git history." }
    if (@(Invoke-Git $Repository remote).Count -ne 0) { throw "'$Repository' has a Git remote." }
    if (-not $AllowDirty -and @(Invoke-Git $Repository status --porcelain).Count -ne 0) { throw "'$Repository' is dirty." }
    return $head
}

function Get-CodexExecutable([string]$Override = '') {
    if ($Override) { return $Override }
    $command = Get-Command codex.cmd -ErrorAction SilentlyContinue
    if ($null -eq $command) { $command = Get-Command codex -ErrorAction Stop }
    $native = Join-Path (Split-Path -Parent $command.Source) 'node_modules\@openai\codex\node_modules\@openai\codex-win32-x64\vendor\x86_64-pc-windows-msvc\bin\codex.exe'
    if (Test-Path -LiteralPath $native) { return $native }
    return $command.Source
}

function Initialize-CodexHome([string]$CodexHome, [string]$AuthSource) {
    New-Item -ItemType Directory -Force -Path $CodexHome | Out-Null
    $auth = Join-Path $CodexHome 'auth.json'
    if (-not (Test-Path -LiteralPath $auth)) { Copy-Item -LiteralPath $AuthSource -Destination $auth }
    $null = Get-Content -Raw -LiteralPath $auth | ConvertFrom-Json
    $previous = $env:CODEX_HOME
    try {
        $env:CODEX_HOME = $CodexHome
        $plugins = (& codex plugin list --json 2>&1 | Out-String) | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or @($plugins.installed).Count -ne 0) { throw "CODEX_HOME is not plugin-free: $CodexHome" }
    }
    finally { $env:CODEX_HOME = $previous }
}

function New-CodexArguments {
    param(
        [string]$Model,
        [string]$ReasoningEffort,
        [bool]$MultiAgent,
        [string]$SubagentModel,
        [string]$SubagentEffort,
        [int]$MaxSubagents,
        [string]$Permission = ':workspace',
        [string]$DeveloperInstructions = ''
    )
    $arguments = @(
        '--json', '--ignore-user-config', '-m', $Model,
        '-c', "model_reasoning_effort=`"$ReasoningEffort`"",
        '-c', 'web_search="disabled"',
        '-c', 'sandbox_workspace_write.network_access=false',
        '-c', 'shell_environment_policy.set={ HTTP_PROXY = "http://127.0.0.1:9", HTTPS_PROXY = "http://127.0.0.1:9", ALL_PROXY = "http://127.0.0.1:9", NO_PROXY = "", GOPROXY = "off", SUPERPOWERS_DISABLE_TELEMETRY = "1" }',
        '-c', "default_permissions=`"$Permission`""
    )
    if ($Permission -eq ':read-only') {
        $arguments += @('-c', 'approval_policy="never"')
    }
    else {
        $arguments += @('-c', 'approval_policy="on-request"', '-c', 'approvals_reviewer="auto_review"')
    }
    if ($MultiAgent) {
        $arguments += @(
            '-c', 'features.multi_agent=true',
            '-c', "agents.default_subagent_model=`"$SubagentModel`"",
            '-c', "agents.default_subagent_reasoning_effort=`"$SubagentEffort`"",
            '-c', "agents.max_concurrent_threads_per_session=$MaxSubagents"
        )
    }
    else { $arguments += @('-c', 'features.multi_agent=false') }
    if ($DeveloperInstructions) {
        $toml = ConvertTo-Json -Compress -InputObject $DeveloperInstructions
        $arguments += @('-c', "developer_instructions=$toml")
    }
    return $arguments
}

function Get-EventUsage($Event) {
    $usage = Get-Value $Event @('usage')
    if ($null -eq $usage) { return $null }
    $input = [long](Get-Value $usage @('input_tokens', 'inputTokens') 0L)
    $cached = [long](Get-Value $usage @('cached_input_tokens', 'cachedInputTokens') 0L)
    $output = [long](Get-Value $usage @('output_tokens', 'outputTokens') 0L)
    $reasoning = [long](Get-Value $usage @('reasoning_output_tokens', 'reasoningTokens') 0L)
    return [ordered]@{ inputTokens = $input; cachedInputTokens = $cached; outputTokens = $output; reasoningOutputTokens = $reasoning; totalTokens = $input + $output }
}

function Get-LogSummary([string[]]$Paths) {
    $summary = [ordered]@{
        threadId = $null; finalMessage = $null; turns = 0; parseErrors = 0; toolCalls = 0
        toolCallsByType = [ordered]@{}
        usage = [ordered]@{ inputTokens = 0L; cachedInputTokens = 0L; outputTokens = 0L; reasoningOutputTokens = 0L; totalTokens = 0L }
    }
    $seenTools = [Collections.Generic.HashSet[string]]::new()
    foreach ($path in @($Paths | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) })) {
        $lineNumber = 0
        foreach ($line in [IO.File]::ReadLines((Resolve-Path -LiteralPath $path))) {
            $lineNumber++
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try { $event = $line | ConvertFrom-Json } catch { $summary.parseErrors++; continue }
            $type = [string](Get-Value $event @('type') '')
            if ($type -eq 'thread.started') { $summary.threadId = [string](Get-Value $event @('thread_id', 'threadId')) }
            if ($type -eq 'turn.started') { $summary.turns++ }
            if ($type -eq 'item.completed') {
                $item = Get-Value $event @('item')
                if ([string](Get-Value $item @('type')) -eq 'agent_message') { $summary.finalMessage = [string](Get-Value $item @('text')) }
                $itemType = [string](Get-Value $item @('type') '')
                if ($itemType -and $itemType -notin @('agent_message', 'reasoning')) {
                    $id = [string](Get-Value $item @('id', 'call_id') "$path::$lineNumber")
                    if ($seenTools.Add($id)) {
                        $summary.toolCalls++
                        if (-not $summary.toolCallsByType.Contains($itemType)) { $summary.toolCallsByType[$itemType] = 0 }
                        $summary.toolCallsByType[$itemType]++
                    }
                }
            }
            if ($type -eq 'turn.completed') {
                $usage = Get-EventUsage $event
                if ($null -ne $usage) {
                    foreach ($name in @('inputTokens','cachedInputTokens','outputTokens','reasoningOutputTokens','totalTokens')) { $summary.usage[$name] += [long]$usage[$name] }
                }
            }
        }
    }
    return [pscustomobject]$summary
}

function Invoke-CodexTurn {
    param(
        [string]$Executable, [string]$WorkingDirectory, [string]$CodexHome,
        [string]$Prompt, [string]$StdoutPath, [string]$StderrPath, [string]$FinalPath,
        [datetime]$DeadlineUtc, [string]$Model, [string]$ReasoningEffort,
        [bool]$MultiAgent, [string]$SubagentModel, [string]$SubagentEffort,
        [int]$MaxSubagents, [string]$Permission = ':workspace',
        [string]$ThreadId = '', [string]$DeveloperInstructions = ''
    )
    $common = New-CodexArguments $Model $ReasoningEffort $MultiAgent $SubagentModel $SubagentEffort $MaxSubagents $Permission $DeveloperInstructions
    $arguments = if ($ThreadId) {
        @('exec', 'resume') + $common + @('-o', $FinalPath, $ThreadId, '-')
    }
    else {
        @('exec') + $common + @('-C', $WorkingDirectory, '-o', $FinalPath, '-')
    }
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
    $info.Environment['CODEX_HOME'] = $CodexHome
    $info.Environment['SUPERPOWERS_DISABLE_TELEMETRY'] = '1'
    foreach ($argument in $arguments) { $null = $info.ArgumentList.Add($argument) }
    $started = [DateTime]::UtcNow
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $info
    if (-not $process.Start()) { throw "Failed to start Codex: $Executable" }
    $process.StandardInput.Write($Prompt)
    $process.StandardInput.Close()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    [IO.Directory]::CreateDirectory((Split-Path -Parent $StdoutPath)) | Out-Null
    $writer = [IO.StreamWriter]::new($StdoutPath, $false, $utf8)
    $timedOut = $false
    try {
        $readTask = $process.StandardOutput.ReadLineAsync()
        while ($true) {
            if ($readTask.Wait(250)) {
                $line = $readTask.Result
                if ($null -eq $line) { break }
                $writer.WriteLine($line)
                $writer.Flush()
                $readTask = $process.StandardOutput.ReadLineAsync()
            }
            if ([DateTime]::UtcNow -ge $DeadlineUtc) {
                $timedOut = $true
                if (-not $process.HasExited) { $process.Kill($true) }
                break
            }
        }
    }
    finally {
        $writer.Dispose()
        if (-not $process.HasExited) { $process.WaitForExit(5000) | Out-Null }
        Write-Utf8 $StderrPath $stderrTask.Result
    }
    return [pscustomobject]@{
        exitCode = if ($process.HasExited) { $process.ExitCode } else { -1 }
        startedAtUtc = $started.ToString('o')
        endedAtUtc = [DateTime]::UtcNow.ToString('o')
        durationSeconds = [math]::Round(([DateTime]::UtcNow - $started).TotalSeconds, 3)
        timedOut = $timedOut
        arguments = $arguments
    }
}

function Add-ProcessRecord([string]$Path, [string]$Actor, [string]$Phase, $Result) {
    $record = [ordered]@{
        actor = $Actor; phase = $Phase; startedAtUtc = $Result.startedAtUtc; endedAtUtc = $Result.endedAtUtc
        durationSeconds = $Result.durationSeconds; exitCode = $Result.exitCode; timedOut = $Result.timedOut
    }
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    ($record | ConvertTo-Json -Compress) | Add-Content -LiteralPath $Path -Encoding utf8NoBOM
}

function Merge-JsonLogs([string[]]$Sources, [string]$Destination) {
    $writer = [IO.StreamWriter]::new($Destination, $false, [Text.UTF8Encoding]::new($false))
    try { foreach ($source in @($Sources | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })) { foreach ($line in [IO.File]::ReadLines($source)) { $writer.WriteLine($line) } } }
    finally { $writer.Dispose() }
}

function Export-CommandLog([string]$JsonlPath, [string]$OutputPath) {
    $commands = @()
    if (Test-Path -LiteralPath $JsonlPath) {
        foreach ($line in [IO.File]::ReadLines($JsonlPath)) {
            try { $event = $line | ConvertFrom-Json } catch { continue }
            if ([string](Get-Value $event @('type')) -ne 'item.completed') { continue }
            $item = Get-Value $event @('item')
            if ([string](Get-Value $item @('type')) -eq 'command_execution') { $commands += [string](Get-Value $item @('command')) }
        }
    }
    Write-Utf8 $OutputPath (($commands -join "`n") + $(if ($commands.Count) { "`n" } else { '' }))
}

function Invoke-FocusedTests([string]$Worktree, [string]$OutputDirectory, $Experiment) {
    New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
    $previous = @{
        GOPROXY=$env:GOPROXY; HTTP_PROXY=$env:HTTP_PROXY; HTTPS_PROXY=$env:HTTPS_PROXY; ALL_PROXY=$env:ALL_PROXY; NO_PROXY=$env:NO_PROXY
    }
    $results = @()
    try {
        $env:GOPROXY='off'; $env:HTTP_PROXY='http://127.0.0.1:9'; $env:HTTPS_PROXY='http://127.0.0.1:9'; $env:ALL_PROXY='http://127.0.0.1:9'; $env:NO_PROXY=''
        Push-Location $Worktree
        try {
            $number = 0
            foreach ($test in @($Experiment.focusedTests)) {
                $number++
                $path = Join-Path $OutputDirectory ('focused-test-{0:d2}.log' -f $number)
                Write-Utf8 $path "COMMAND: $test`n"
                & $env:ComSpec /d /s /c ([string]$test) 2>&1 | Add-Content -LiteralPath $path -Encoding utf8NoBOM
                $code = $LASTEXITCODE
                "EXIT_CODE: $code" | Add-Content -LiteralPath $path -Encoding utf8NoBOM
                $results += [ordered]@{ command=[string]$test; exitCode=$code; log=[IO.Path]::GetFileName($path) }
            }
        }
        finally { Pop-Location }
    }
    finally {
        foreach ($key in $previous.Keys) {
            if ($null -eq $previous[$key]) { Remove-Item -LiteralPath "env:$key" -ErrorAction SilentlyContinue }
            else { Set-Item -LiteralPath "env:$key" -Value $previous[$key] }
        }
    }
    $logs = Get-ChildItem -LiteralPath $OutputDirectory -Filter 'focused-test-*.log' -File | Sort-Object Name
    $writer = [IO.StreamWriter]::new((Join-Path $OutputDirectory 'tests.log'), $false, [Text.UTF8Encoding]::new($false))
    try { foreach ($log in $logs) { foreach ($line in [IO.File]::ReadLines($log.FullName)) { $writer.WriteLine($line) } } }
    finally { $writer.Dispose() }
    return $results
}

function Copy-SessionTree([string]$CodexHome, [string]$Destination) {
    $sessions = Join-Path $CodexHome 'sessions'
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    if (-not (Test-Path -LiteralPath $sessions -PathType Container)) { return }
    foreach ($file in Get-ChildItem -LiteralPath $sessions -Filter '*.jsonl' -File -Recurse) {
        $relative = $file.FullName.Substring($sessions.Length).TrimStart('\','/')
        $target = Join-Path $Destination $relative
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination $target -Force
    }
}

function Write-EvidenceManifest([string]$Directory, [hashtable]$Extra = @{}) {
    $manifestPath = Join-Path $Directory 'manifest.json'
    $files = Get-ChildItem -LiteralPath $Directory -File -Recurse | Where-Object FullName -ne $manifestPath | Sort-Object FullName
    $value = [ordered]@{ schemaVersion=1; frozenAtUtc=[DateTime]::UtcNow.ToString('o') }
    foreach ($entry in $Extra.GetEnumerator()) { $value[$entry.Key] = $entry.Value }
    $value.files = @($files | ForEach-Object { [ordered]@{
        path=$_.FullName.Substring($Directory.Length).TrimStart('\','/').Replace('\','/'); bytes=$_.Length
        sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    } })
    Write-JsonAtomic $manifestPath $value
}

function Get-SnapshotPairs($Experiment) {
    $pairs = @()
    foreach ($entry in @($Experiment.snapshotPairs)) {
        $id = [string](Get-Value $entry @('id','pairId','trajectory','trajectoryId'))
        $replicate = [int](Get-Value $entry @('replicate','replicateNumber') (($id -replace '^.*-r','') -as [int]))
        $kind = [string](Get-Value $entry @('kind','input','arm') $(if ($id -match '^spec-') {'spec'} else {'terse'}))
        $pre = [string](Get-Value $entry @('preRun','preRunId','preConditionRun') $(if ($kind -eq 'spec') { "c10-r$replicate" } else { "c00-r$replicate" }))
        $post = [string](Get-Value $entry @('postRun','postRunId','postConditionRun') $(if ($kind -eq 'spec') { "c11-r$replicate" } else { "c01-r$replicate" }))
        $pairs += [pscustomobject]@{ id=$id; replicate=$replicate; kind=$kind.ToLowerInvariant(); preRun=$pre; postRun=$post }
    }
    if ($pairs.Count -ne 6) { throw "Expected six implementation trajectories, found $($pairs.Count)." }
    return $pairs
}

function Get-PhasePromptPath($Experiment, [string]$Root, [string[]]$Names) {
    $phasePrompts = Get-Value $Experiment @('phasePrompts')
    $relative = Get-Value $phasePrompts $Names
    if (-not $relative) { throw "experiment.json phasePrompts is missing: $($Names -join '/')" }
    return Resolve-RootPath $Root ([string]$relative)
}

function Get-InputPath($Experiment, [string]$Root, [string[]]$Names) {
    $inputs = Get-Value $Experiment @('inputs','treatmentInputs')
    $relative = Get-Value $inputs $Names
    if (-not $relative) { throw "experiment.json inputs is missing: $($Names -join '/')" }
    return Resolve-RootPath $Root ([string]$relative)
}
