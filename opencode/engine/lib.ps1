Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\engine\platform.ps1')))

function Write-Utf8([string]$Path, [string]$Text) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
}

function Write-Json([string]$Path, $Value) {
    Write-Utf8 $Path (($Value | ConvertTo-Json -Depth 20) + "`n")
}

function Get-Value($Object, [string]$Name, $Default = $null) {
    if ($null -eq $Object) { return $Default }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    $property.Value
}

function Resolve-From([string]$Base, [string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) { return [IO.Path]::GetFullPath($Path) }
    [IO.Path]::GetFullPath((Join-Path $Base $Path))
}

function Get-OpenCodeContext([string]$ExperimentPath) {
    $experimentPath = (Resolve-Path -LiteralPath $ExperimentPath).Path
    $directory = Split-Path -Parent $experimentPath
    $experiment = Get-Content -Raw -LiteralPath $experimentPath | ConvertFrom-Json
    $workspace = Resolve-From $directory ([string]$experiment.workspaceRoot)
    $taskPath = Resolve-From $directory ([string]$experiment.taskPack)
    $capabilityPath = Resolve-From $directory ([string]$experiment.capability.manifest)
    [pscustomobject]@{
        experimentPath=$experimentPath; directory=$directory; experiment=$experiment; workspace=$workspace
        taskPath=$taskPath; task=(Get-Content -Raw -LiteralPath $taskPath|ConvertFrom-Json)
        capabilityPath=$capabilityPath; capability=(Get-Content -Raw -LiteralPath $capabilityPath|ConvertFrom-Json)
        campaign=Resolve-From $directory ([string]$experiment.campaignRoot)
    }
}

function Test-OpenCodeExperiment($Context) {
    $errors = [Collections.Generic.List[string]]::new()
    $experiment = $Context.experiment
    if ([int]$experiment.schemaVersion -ne 1) { $errors.Add('schemaVersion must be 1.') }
    if ([string]$experiment.agent.runtime -ne 'opencode') { $errors.Add('agent.runtime must be opencode.') }
    if ([string]$experiment.agent.version -notmatch '^\d+\.\d+\.\d+$') { $errors.Add('agent.version must be pinned.') }
    if ([string]$experiment.agent.model -notmatch '^[^/]+/[^/]+$') { $errors.Add('agent.model must use provider/model form.') }
    if ([int]$experiment.budget.maxParallel -lt 1 -or [int]$experiment.budget.maxParallel -gt 4) { $errors.Add('maxParallel must be between 1 and 4.') }
    if ([int]$experiment.budget.maxAgentMinutesPerTurn -le 0) { $errors.Add('maxAgentMinutesPerTurn must be positive.') }
    $design = [string](Get-Value $experiment 'design' '')
    $isSmoke = $design -eq 'interaction-smoke'
    $isCapabilityArm = $design -eq 'capability-arm'
    if($isSmoke){
        if(@($experiment.runs).Count-ne 1-or @($experiment.runs|Where-Object treatment -eq 'bare').Count){$errors.Add('An interaction smoke must contain exactly one non-bare run.')}
        if([string]$experiment.runs[0].treatment-ne'superpowers'-and$null-eq(Get-OpenCodeAdapter $Context)){$errors.Add('The interaction-smoke capability has no opencode adapter metadata.')}
        if([int](Get-Value (Get-Value $experiment 'smoke') 'stopAfterOperatorAnswers' 0)-ne 1){$errors.Add('An interaction smoke must stop after one observed operator answer.')}
    } elseif ($isCapabilityArm) {
        if (@($experiment.runs).Count -ne 1) { $errors.Add('A capability-arm experiment must contain exactly one run.') }
        if (@($experiment.runs | Where-Object treatment -eq 'bare').Count) { $errors.Add('A capability-arm experiment cannot use the bare treatment.') }
        if ($null -eq (Get-OpenCodeAdapter $Context)) { $errors.Add('The selected capability treatment has no opencode adapter metadata.') }
    }else{
        if (@($experiment.runs).Count -ne 2) { $errors.Add('A pilot must contain exactly one bare and one Superpowers run.') }
        if (@($experiment.runs|Where-Object treatment -eq 'bare').Count -ne 1 -or @($experiment.runs|Where-Object treatment -eq 'superpowers').Count -ne 1) { $errors.Add('Runs must contain one bare and one Superpowers treatment.') }
    }
    $operator=Get-Value $experiment 'operator'
    if([string](Get-Value $operator 'runtime' '')-ne 'codex'){$errors.Add('operator.runtime must be codex.')}
    if([string]::IsNullOrWhiteSpace([string](Get-Value $operator 'model' ''))){$errors.Add('operator.model is required.')}
    if([string]::IsNullOrWhiteSpace([string](Get-Value $operator 'reasoningEffort' ''))){$errors.Add('operator.reasoningEffort is required.')}
    $baseline = Resolve-From $Context.workspace ([string]$Context.task.baseline.checkout)
    if (-not (Test-Path -LiteralPath $baseline -PathType Container)) { $errors.Add("Missing baseline: $baseline") }
    else {
        $head = (& git -C $baseline rev-parse HEAD 2>$null|Out-String).Trim()
        if ($head -ne [string]$Context.task.baseline.commit) { $errors.Add("Baseline HEAD mismatch: $head") }
        if (@(& git -C $baseline remote 2>$null).Count) { $errors.Add('Baseline must not have remotes.') }
    }
    $source = Resolve-From $Context.workspace ([string]$Context.capability.source.checkout)
    if (-not (Test-Path -LiteralPath $source -PathType Container)) { $errors.Add("Missing capability source: $source") }
    else {
        $head = (& git -C $source rev-parse HEAD 2>$null|Out-String).Trim()
        if ($head -ne [string]$Context.capability.source.commit) { $errors.Add("Capability HEAD mismatch: $head") }
    }
    if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
    [pscustomobject]@{valid=$true;experiment=[string]$experiment.id;task=[string]$Context.task.id;agent='opencode';model=[string]$experiment.agent.model;runs=@($experiment.runs.id)}
}

function Get-OpenCodeTreatmentKey($Context) {
    [string](Get-Value (Get-Value $Context.experiment 'capability') 'treatment' '')
}

function Get-OpenCodeTreatment($Context) {
    $key = Get-OpenCodeTreatmentKey $Context
    $property = $Context.capability.treatments.PSObject.Properties[$key]
    if ($null -eq $property) { throw "Unknown capability treatment: $key" }
    $property.Value
}

function Get-OpenCodeAdapter($Context) {
    Get-Value (Get-OpenCodeTreatment $Context) 'opencode' $null
}

function Get-OpenCodeDiffExclusions($Context) {
    $adapter = Get-OpenCodeAdapter $Context
    $defaults = @('.opencode/', '.arena-treatment.json', '.experiment-bin/')
    @($defaults + @(Get-Value $adapter 'productDiffExcludes' @()) | Select-Object -Unique)
}

function Get-OpenCodeExecutable($Context) {
    $path = Join-Path $Context.workspace $(if ($IsWindows) {
        'opencode/.runtime/node_modules/.bin/opencode.cmd'
    } else {
        'opencode/.runtime/node_modules/.bin/opencode'
    })
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'Pinned OpenCode runtime is missing. Run opencode/scripts/bootstrap.ps1.' }
    $version = (& $path --version 2>$null|Out-String).Trim()
    if ($version -ne [string]$Context.experiment.agent.version) { throw "OpenCode version mismatch: expected $($Context.experiment.agent.version), got $version" }
    $path
}

function Get-RunPaths($Context, [string]$RunId) {
    $root = Join-Path $Context.campaign "runs\$RunId"
    $runHome = Join-Path $root 'home'
    [pscustomobject]@{
        root=$root
        worktree=(Join-Path $root 'worktree')
        evidence=(Join-Path $root 'evidence')
        home=$runHome
        candidateHome=(Join-Path $runHome 'candidate')
        candidateTreatment=(Join-Path $runHome 'candidate\treatment\superpowers')
        operatorHome=(Join-Path $runHome 'operator')
        state=(Join-Path $root 'state.json')
    }
}

function Get-DirectoryFingerprint([string]$Root, [string[]]$ExcludedRelativePaths = @()) {
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        throw "Fingerprint root does not exist: $Root"
    }
    $normalizedExcludes=@($ExcludedRelativePaths|ForEach-Object{([string]$_).Replace('\','/')})
    $records = foreach ($file in Get-ChildItem -LiteralPath $Root -File -Recurse | Sort-Object FullName) {
        $relative = [IO.Path]::GetRelativePath($Root, $file.FullName).Replace('\', '/')
        if(@($normalizedExcludes|Where-Object{
            ($_.EndsWith('/')-and$relative.StartsWith($_,[StringComparison]::OrdinalIgnoreCase))-or$relative.Equals($_,[StringComparison]::OrdinalIgnoreCase)
        }).Count){continue}
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        "$relative`0$hash"
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes(($records -join "`n"))
    $stream = [IO.MemoryStream]::new($bytes, $false)
    try {
        (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant()
    } finally {
        $stream.Dispose()
    }
}

function Get-RequiredTreatmentSkills($Context, [string]$Treatment) {
    $adapter = Get-OpenCodeAdapter $Context
    if ($null -ne $adapter) {
        return @((Get-Value (Get-Value $adapter 'adoption' $null) 'requiredSkills' @()) | ForEach-Object { [string]$_ })
    }
    $property = $Context.capability.treatments.PSObject.Properties[$Treatment]
    if ($null -eq $property) { throw "Unknown capability treatment: $Treatment" }
    @($property.Value.adoption | ForEach-Object { [string]$_ })
}

function Assert-SealedGit([string]$Repository, [string]$Commit, [switch]$AllowDirty) {
    $head = (& git -C $Repository rev-parse HEAD 2>$null|Out-String).Trim()
    if ($head -ne $Commit) { throw "Unexpected candidate HEAD: $head" }
    if ([int]((& git -C $Repository rev-list --count HEAD|Out-String).Trim()) -ne 1) { throw 'Candidate can see Git history.' }
    if (@(& git -C $Repository remote).Count) { throw 'Candidate has a Git remote.' }
    if (-not $AllowDirty -and @(& git -C $Repository status --porcelain).Count) { throw 'Candidate is dirty before execution.' }
}

function Get-OpenCodeProductDiffLines([string]$Worktree, [string]$BaselineCommit, [string[]]$ExcludedPrefixes = @('.superpowers/', 'docs/superpowers/')) {
    # Blind review must see every product change, including commits and untracked
    # files. Narrow allowlists silently drop new modules/tests and reward agents
    # that happen to commit. Exclude only treatment-revealing workflow artifacts.
    $diffArguments = @(
        '-c', 'core.autocrlf=false', '-C', $Worktree,
        'diff', '--binary', $BaselineCommit, '--', '.'
    )
    foreach ($prefix in $ExcludedPrefixes) {
        $normalizedPrefix = ([string]$prefix).Replace('\', '/').TrimStart('/').TrimEnd('/')
        if ($normalizedPrefix) { $diffArguments += ":(exclude)$normalizedPrefix/**" }
    }
    $lines = @(& git @diffArguments 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "Could not capture tracked product diff from: $Worktree" }

    $untracked = @(& git -c core.autocrlf=false -C $Worktree ls-files --others --exclude-standard -- 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "Could not enumerate untracked product files from: $Worktree" }
    foreach ($relative in $untracked) {
        $normalized = ([string]$relative).Replace('\', '/')
        if (@($ExcludedPrefixes | Where-Object {
            $prefix = ([string]$_).Replace('\', '/').TrimStart('/')
            $normalized.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
        }).Count) {
            continue
        }
        Push-Location $Worktree
        try {
            $newFile = @(& git -c core.autocrlf=false diff --no-index --binary -- /dev/null ([string]$relative) 2>$null)
            $diffExitCode = $LASTEXITCODE
        } finally {
            Pop-Location
        }
        if ($diffExitCode -notin @(0, 1)) { throw "Could not capture untracked product file: $relative" }
        $lines += $newFile
    }
    @($lines)
}

function Get-OpenCodeTreatmentAdoption($Context, $Run, $Paths, $Summary) {
    $implementationExclusions=@(Get-OpenCodeDiffExclusions $Context)+@('.superpowers/','docs/superpowers/')
    $productDiffLines=@(Get-OpenCodeProductDiffLines $Paths.worktree ([string]$Context.task.baseline.commit) $implementationExclusions)
    $hasProductImplementation=$productDiffLines.Count-gt0
    $adapter = Get-OpenCodeAdapter $Context
    if ($null -eq $adapter) {
        $requiredSkills = if ([string]$Run.treatment -eq 'superpowers') {
            @(Get-RequiredTreatmentSkills $Context (Get-OpenCodeTreatmentKey $Context))
        } else { @() }
        $missingSkills = @($requiredSkills | Where-Object { $_ -notin @($Summary.skills) })
        $specCount = @(Get-ChildItem -LiteralPath (Join-Path $Paths.worktree 'docs\superpowers\specs') -File -ErrorAction SilentlyContinue).Count
        $planCount = @(Get-ChildItem -LiteralPath (Join-Path $Paths.worktree 'docs\superpowers\plans') -File -ErrorAction SilentlyContinue).Count
        $missingStages=@(
            $missingSkills
            if ([string]$Run.treatment -eq 'superpowers' -and $specCount -eq 0) { 'design-spec' }
            if ([string]$Run.treatment -eq 'superpowers' -and $planCount -eq 0) { 'implementation-plan' }
            if(-not$hasProductImplementation){'product-implementation'}
        )
        $complete=$missingStages.Count-eq0
        return [pscustomobject][ordered]@{
            type=$(if ([string]$Run.treatment -eq 'superpowers') { 'superpowers' } else { 'bare' })
            requiredSkills=$requiredSkills;observedSkills=@($Summary.skills);missingSkills=$missingSkills
            designSpecs=$specCount;implementationPlans=$planCount
            productImplementation=$hasProductImplementation;productDiffLines=$productDiffLines.Count
            missingStages=$missingStages;complete=$complete
        }
    }

    $adoption = Get-Value $adapter 'adoption' $null
    $type = [string](Get-Value $adoption 'type' 'skills')
    $requiredSkills = @((Get-Value $adoption 'requiredSkills' @()) | ForEach-Object { [string]$_ })
    $missingSkills = @($requiredSkills | Where-Object { $_ -notin @($Summary.skills) })
    $relativeFiles = @(Get-ChildItem -LiteralPath $Paths.worktree -File -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
        [IO.Path]::GetRelativePath($Paths.worktree, $_.FullName).Replace('\', '/')
    })
    $requiredArtifacts = @((Get-Value $adoption 'requiredArtifacts' @()) | ForEach-Object { [string]$_ })
    $missingArtifacts = @()
    foreach ($pattern in $requiredArtifacts) {
        if (-not @($relativeFiles | Where-Object { $_ -like $pattern }).Count) { $missingArtifacts += $pattern }
    }
    $requiredArtifactNames = @((Get-Value $adoption 'requiredArtifactNames' @()) | ForEach-Object { [string]$_ })
    foreach ($name in $requiredArtifactNames) {
        if (-not @($relativeFiles | Where-Object { [IO.Path]::GetFileName($_) -eq $name }).Count) { $missingArtifacts += "**/$name" }
    }
    $missingStages = @($missingSkills + $missingArtifacts)
    $archivedChanges=0
    $archiveAuthorized=$false
    if($type-eq'matrixspec'){
        $archiveRoot=Join-Path $Paths.worktree 'matspec\changes\archives'
        $archivedChanges=@(Get-ChildItem -LiteralPath $archiveRoot -Directory -ErrorAction SilentlyContinue).Count
        if($archivedChanges-eq0){$missingStages+='archived-change'}
        $decisionPath=Join-Path $Paths.evidence 'operator-decisions.jsonl'
        if(Test-Path -LiteralPath $decisionPath -PathType Leaf){
            foreach($line in [IO.File]::ReadLines($decisionPath)){
                if([string]::IsNullOrWhiteSpace($line)){continue}
                try{$decision=$line|ConvertFrom-Json}catch{continue}
                $question=[string](Get-Value $decision 'question' '')
                $answer=[string](Get-Value $decision 'answer' '')
                if($question-match'(?i)archiv'-and$answer-match'(?i)authoriz|archiv|yes|confirm|proceed'){
                    $archiveAuthorized=$true
                    break
                }
            }
        }
        if(-not$archiveAuthorized){$missingStages+='archive-authorization'}
    }
    if(-not$hasProductImplementation){$missingStages+='product-implementation'}
    [pscustomobject][ordered]@{
        type=$type;requiredSkills=$requiredSkills;observedSkills=@($Summary.skills);missingSkills=$missingSkills
        requiredArtifacts=$requiredArtifacts;requiredArtifactNames=$requiredArtifactNames
        missingArtifacts=$missingArtifacts;archivedChanges=$archivedChanges;archiveAuthorized=$archiveAuthorized
        productImplementation=$hasProductImplementation;productDiffLines=$productDiffLines.Count
        missingStages=$missingStages;complete=($missingStages.Count -eq 0)
    }
}

function Get-OpenCodeEvents([string[]]$Paths) {
    $result = [ordered]@{
        sessionId='';sessionIds=@();finalMessage=''
        inputTokens=0L;cachedInputTokens=0L;outputTokens=0L;reasoningTokens=0L;totalTokens=0L
        toolCalls=0;tools=[ordered]@{};skills=@();parseErrors=0
    }
    $seenTools = [Collections.Generic.HashSet[string]]::new()
    $seenSessions = [Collections.Generic.HashSet[string]]::new()
    $seenSkills = [Collections.Generic.HashSet[string]]::new()
    foreach($path in $Paths){
        foreach($line in [IO.File]::ReadLines($path)){
            if([string]::IsNullOrWhiteSpace($line)){continue}
            try{$event=$line|ConvertFrom-Json}catch{$result.parseErrors++;continue}
            $sessionId=[string](Get-Value $event 'sessionID' (Get-Value $event '_sessionID' ''))
            if($sessionId){$null=$seenSessions.Add($sessionId);if(-not $result.sessionId){$result.sessionId=$sessionId}}
            $eventType=[string](Get-Value $event 'type' '')
            $nestedPart=Get-Value $event 'part'
            $part=if($null-ne $nestedPart){$nestedPart}else{$event}
            if($eventType -eq 'text'){
                $text=[string](Get-Value $part 'text' '')
                $role=[string](Get-Value $event '_role' '')
                if($text-and($role-eq''-or$role-eq'assistant')){$result.finalMessage=$text}
            }
            if($eventType -in @('tool_use','tool')){
                $state=Get-Value $part 'state';$status=[string](Get-Value $state 'status' '')
                if($status -in @('completed','error')){
                    $id=[string](Get-Value $part 'id' (Get-Value $part 'callID' ''));if(-not $id){$id=$line.GetHashCode().ToString()}
                    if($seenTools.Add($id)){
                        $tool=[string](Get-Value $part 'tool' 'unknown');$result.toolCalls++
                        if(-not $result.tools.Contains($tool)){$result.tools[$tool]=0};$result.tools[$tool]++
                        if($tool -eq 'skill'){
                            $input=Get-Value $state 'input';$name=[string](Get-Value $input 'name' '')
                            if($name){$null=$seenSkills.Add($name)}
                        }
                    }
                }
            }
            if($eventType -in @('step_finish','step-finish')){
                $tokens=Get-Value $part 'tokens';$cache=Get-Value $tokens 'cache'
                $result.inputTokens += [long](Get-Value $tokens 'input' 0L);$result.cachedInputTokens += [long](Get-Value $cache 'read' 0L)
                $result.outputTokens += [long](Get-Value $tokens 'output' 0L);$result.reasoningTokens += [long](Get-Value $tokens 'reasoning' 0L)
            }
        }
    }
    $result.sessionIds=@($seenSessions)
    $result.skills=@($seenSkills)
    # OpenCode reports uncached input, cache reads, visible output, and reasoning
    # as disjoint counters. Include all four in model-token throughput.
    $result.totalTokens=[long]$result.inputTokens+[long]$result.cachedInputTokens+[long]$result.outputTokens+[long]$result.reasoningTokens
    [pscustomobject]$result
}
