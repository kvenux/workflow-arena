[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Experiment,
    [string]$RunId
)
. (Join-Path $PSScriptRoot 'lib.ps1')
$context=Get-OpenCodeContext $Experiment;Test-OpenCodeExperiment $context|Out-Null
$baseline=Resolve-From $context.workspace ([string]$context.task.baseline.checkout);$commit=[string]$context.task.baseline.commit
$selected=if($RunId){@($context.experiment.runs|Where-Object id -eq $RunId)}else{@($context.experiment.runs)}
if(-not $selected.Count){throw "Unknown run: $RunId"}
foreach($run in $selected){
    $paths=Get-RunPaths $context ([string]$run.id)
    if(-not(Test-Path -LiteralPath $paths.worktree)){
        [IO.Directory]::CreateDirectory((Split-Path -Parent $paths.worktree))|Out-Null
        & git -c core.autocrlf=false clone --no-hardlinks --quiet $baseline $paths.worktree
        if($LASTEXITCODE-ne 0){throw "Could not clone $($run.id)."}; & git -C $paths.worktree remote remove origin
    }
    Assert-SealedGit $paths.worktree $commit
    $exclude=(& git -C $paths.worktree rev-parse --path-format=absolute --git-path info/exclude|Out-String).Trim()
    $runtime = Get-Value $context.task 'runtime' $null
    $excludeEntries = @('/.opencode/','/.arena-treatment.json') + @(Get-Value $runtime 'exclusions' @())
    $excludeEntries += @(Get-Value $runtime 'links' @() | ForEach-Object { '/' + ([string]$_.path).Trim('/') })
    foreach($entry in @($excludeEntries | Select-Object -Unique)){
        if($entry -notin @(Get-Content $exclude -ErrorAction SilentlyContinue)){Add-Content -LiteralPath $exclude -Value $entry -Encoding utf8NoBOM}
    }
    foreach($link in @(Get-Value $runtime 'links' @())){$target=if([string]$context.task.id-eq 'sqlmodel-field-constraints'){Join-Path $context.workspace 'opencode\.cache\sqlmodel-runtime'}else{Resolve-From $context.workspace ([string]$link.target)};$path=Join-Path $paths.worktree ([string]$link.path);if(-not(Test-Path $path)){New-ArenaDirectoryLink -Path $path -Target $target|Out-Null}}
    $pythonRuntime = Get-Value $runtime 'python' $null
    $venvPath = Join-Path $paths.worktree '.venv'
    if ($null -ne $pythonRuntime -and -not (Test-Path -LiteralPath $venvPath)) {
        $venvTarget = Resolve-From $context.workspace ([string](Get-Value $pythonRuntime 'target' ''))
        if (-not (Test-Path -LiteralPath (Get-ArenaVenvPython $venvTarget) -PathType Leaf)) { throw "Prepared Python runtime is missing: $venvTarget" }
        New-ArenaDirectoryLink -Path $venvPath -Target $venvTarget | Out-Null
    }
    $sourceCheckout = Resolve-From $context.workspace ([string](Get-Value (Get-Value $context.task 'source' $null) 'checkout' ''))
    $sourceVersion = Join-Path $sourceCheckout 'src\_pytest\_version.py'
    $worktreeVersion = Join-Path $paths.worktree 'src\_pytest\_version.py'
    if ((Test-Path -LiteralPath $sourceVersion -PathType Leaf) -and -not (Test-Path -LiteralPath $worktreeVersion)) {
        Copy-Item -LiteralPath $sourceVersion -Destination $worktreeVersion
    }
    $sourceNodeModules = Join-Path $sourceCheckout 'node_modules'
    $worktreeNodeModules = Join-Path $paths.worktree 'node_modules'
    if ((Test-Path -LiteralPath $sourceNodeModules -PathType Container) -and -not (Test-Path -LiteralPath $worktreeNodeModules)) {
        New-ArenaDirectoryLink -Path $worktreeNodeModules -Target $sourceNodeModules | Out-Null
    }
    $adapter = Get-OpenCodeAdapter $context
    if([string]$run.treatment -eq 'superpowers'){
        $source=Resolve-From $context.workspace ([string]$context.capability.source.checkout)
        if(-not(Test-Path -LiteralPath $paths.candidateTreatment)){
            [IO.Directory]::CreateDirectory($paths.candidateTreatment)|Out-Null
            Copy-Item -LiteralPath (Join-Path $source 'package.json') -Destination $paths.candidateTreatment
            Copy-Item -LiteralPath (Join-Path $source 'skills') -Destination $paths.candidateTreatment -Recurse
            $pluginTarget=Join-Path $paths.candidateTreatment '.opencode\plugins'
            [IO.Directory]::CreateDirectory($pluginTarget)|Out-Null
            Copy-Item -LiteralPath (Join-Path $source '.opencode\plugins\superpowers.js') -Destination $pluginTarget
            $fingerprint=Get-DirectoryFingerprint $paths.candidateTreatment
            Write-Json (Join-Path $paths.candidateHome 'treatment-install.json') ([ordered]@{
                schemaVersion=1;treatment='superpowers';installMechanism='opencode-local-plugin'
                capability=[string]$context.capability.id;sourceCommit=[string]$context.capability.source.commit
                packagePath=$paths.candidateTreatment;packageFingerprint=$fingerprint
            })
        }
    } elseif ($null -ne $adapter) {
        $source=Resolve-From $context.workspace ([string]$context.capability.source.checkout)
        $installType=[string](Get-Value $adapter 'install' '')
        $gitignore=Join-Path $paths.worktree '.gitignore'
        $gitignoreExisted=Test-Path -LiteralPath $gitignore -PathType Leaf
        $gitignoreBytes=if($gitignoreExisted){[IO.File]::ReadAllBytes($gitignore)}else{$null}
        try {
            switch($installType){
                'skills' {
                    $treatment=Get-OpenCodeTreatment $context
                    foreach($copy in @(Get-Value $treatment 'copy' @())){
                        $copySource=Join-Path $source ([string]$copy.source)
                        $copyTarget=Join-Path $paths.worktree ('.opencode\skills\'+[string]$copy.target)
                        if(-not(Test-Path -LiteralPath (Join-Path $copySource 'SKILL.md') -PathType Leaf)){throw "Missing OpenCode skill source: $copySource"}
                        [IO.Directory]::CreateDirectory((Split-Path -Parent $copyTarget))|Out-Null
                        if(Test-Path -LiteralPath $copyTarget){Remove-Item -LiteralPath $copyTarget -Recurse -Force}
                        Copy-Item -LiteralPath $copySource -Destination $copyTarget -Recurse
                    }
                }
                'openspec-init' {
                    $cli=Join-Path $source 'bin\openspec.js'
                    & node $cli init $paths.worktree --tools opencode --profile ([string](Get-Value $adapter 'profile' 'core')) --force | Out-Null
                    if($LASTEXITCODE-ne 0){throw 'Pinned OpenSpec OpenCode installation failed.'}
                    $bin=Join-Path $paths.worktree '.experiment-bin'
                    New-ArenaCommandWrapper -Directory $bin -Name 'openspec' -Executable (Get-Command node -ErrorAction Stop).Source -PrefixArguments @($cli) | Out-Null
                }
                'matrixspec-init' {
                    $cli=Join-Path $source 'bin\matspec.js'
                    & node $cli init $paths.worktree --integration opencode --lang en --json | Out-Null
                    if($LASTEXITCODE-ne 0){throw 'Pinned MatrixSpec OpenCode installation failed.'}
                    $bin=Join-Path $paths.worktree '.experiment-bin'
                    New-ArenaCommandWrapper -Directory $bin -Name 'matspec' -Executable (Get-Command node -ErrorAction Stop).Source -PrefixArguments @($cli) | Out-Null
                    $pinnedOpenCode=Get-OpenCodeExecutable $context
                    New-ArenaCommandWrapper -Directory $bin -Name 'opencode' -Executable $pinnedOpenCode | Out-Null
                }
                default { throw "Unsupported OpenCode capability install type: $installType" }
            }
        } finally {
            if($gitignoreExisted){[IO.File]::WriteAllBytes($gitignore,$gitignoreBytes)}elseif(Test-Path -LiteralPath $gitignore){Remove-Item -LiteralPath $gitignore -Force}
        }
        foreach($entry in @(Get-OpenCodeDiffExclusions $context)){
            $gitExclude='/'+([string]$entry).Replace('\','/').TrimStart('/')
            if($gitExclude -notin @(Get-Content $exclude -ErrorAction SilentlyContinue)){Add-Content -LiteralPath $exclude -Value $gitExclude -Encoding utf8NoBOM}
        }
        $opencodeRoot=Join-Path $paths.worktree '.opencode'
        if(-not(Test-Path -LiteralPath $opencodeRoot -PathType Container)){throw "Capability $($context.capability.id) did not install .opencode assets."}
        Write-Json (Join-Path $paths.candidateHome 'treatment-install.json') ([ordered]@{
            schemaVersion=1;treatment=[string]$run.treatment;installMechanism=$installType
            capability=[string]$context.capability.id;capabilityTreatment=(Get-OpenCodeTreatmentKey $context)
            sourceCommit=[string]$context.capability.source.commit
            opencodeFingerprint=(Get-DirectoryFingerprint $opencodeRoot @('.gitignore','package.json','package-lock.json','node_modules/'))
        })
    } else {
        if(Test-Path (Join-Path $paths.worktree '.opencode')){throw "Bare run exposes project OpenCode skills: $($run.id)"}
        if(Test-Path -LiteralPath $paths.candidateTreatment){throw "Bare run exposes the Superpowers plugin package: $($run.id)"}
    }
    Assert-SealedGit $paths.worktree $commit
}
[pscustomobject]@{prepared=$true;experiment=[string]$context.experiment.id;runs=@($selected.id)}
