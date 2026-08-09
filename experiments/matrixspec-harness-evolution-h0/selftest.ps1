[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
. (Join-Path $workspace 'engine\platform.ps1')

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Write-TestJson([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, (($Value | ConvertTo-Json -Depth 16) + "`n"), [Text.UTF8Encoding]::new($false))
}

function Invoke-TestGit([string]$Repository, [string[]]$Arguments) {
    $output = @(& git -C $Repository @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "git failed in fixture: $($output -join [Environment]::NewLine)" }
    $output
}

$scratch = Join-Path $workspace '.scratch'
[IO.Directory]::CreateDirectory($scratch) | Out-Null
$testRoot = Join-Path $scratch ("matrixspec-h0-assets-selftest-{0}" -f [guid]::NewGuid().ToString('N'))
if (-not (Test-ArenaPathWithin $testRoot $scratch)) { throw "Unsafe self-test root: $testRoot" }

try {
    $descriptor = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'generations\H0.json') | ConvertFrom-Json
    Assert-True ([string]$descriptor.source.commit -eq 'a93d0b8d804db4b7864159f8b04234a457c18f1e') 'H0 commit pin changed.'
    Assert-True ([string]$descriptor.source.tree -eq '8c26cd2b18c05cec0fd52dc90d745e11d10b4490') 'H0 tree pin changed.'
    Assert-True (@($descriptor.workflow.stages).Count -eq 7) 'H0 must have seven stages.'
    Assert-True (@($descriptor.workflow.stages | Where-Object {-not $_.requiredForDone}).Count -eq 0) 'Every H0 stage must be required for done.'
    Assert-True ((@($descriptor.workflow.stages.handler | Sort-Object -Unique) -join ',') -eq 'document,implementation,review,validation') 'H0 handler mapping changed.'
    Assert-True ('delta-design' -in @($descriptor.workflow.stages.key)) 'H0 delta-design stage is missing.'
    Assert-True ((@($descriptor.workflow.finalizationFiles) -join ',') -eq 'matspec/specs/spec.md,matspec/specs/design.md') 'H0 finalization files changed.'

    $formalBaselines = & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Validate
    Assert-True ([bool]$formalBaselines.ready -and [int]$formalBaselines.approved -eq 8) 'Approved formal baselines are not ready.'

    $baseline = Join-Path $testRoot 'code-baseline'
    [IO.Directory]::CreateDirectory($baseline) | Out-Null
    Invoke-TestGit $baseline @('init','--quiet') | Out-Null
    Invoke-TestGit $baseline @('config','user.name','MatrixSpec Fixture') | Out-Null
    Invoke-TestGit $baseline @('config','user.email','matrixspec-fixture@example.invalid') | Out-Null
    [IO.File]::WriteAllText((Join-Path $baseline 'fixture.txt'), "fixture baseline`n", [Text.UTF8Encoding]::new($false))
    Invoke-TestGit $baseline @('add','fixture.txt') | Out-Null
    Invoke-TestGit $baseline @('commit','--quiet','-m','fixture baseline') | Out-Null
    $commit = ([string](Invoke-TestGit $baseline @('rev-parse','HEAD') | Out-String)).Trim()
    $tree = ([string](Invoke-TestGit $baseline @('rev-parse','HEAD^{tree}') | Out-String)).Trim()

    $taskText = Join-Path $testRoot 'task.md'
    [IO.File]::WriteAllText($taskText, "# Fixture task`n`nPreserve deterministic behavior.`n", [Text.UTF8Encoding]::new($false))
    $taskPack = Join-Path $testRoot 'task.json'
    Write-TestJson $taskPack ([ordered]@{
        schemaVersion=1;id='fixture-task'
        baseline=[ordered]@{checkout=$baseline;commit=$commit}
        assets=[ordered]@{task=$taskText}
    })
    $registryPath = Join-Path $testRoot 'registry.json'
    Write-TestJson $registryPath ([ordered]@{
        schemaVersion=1;registryId='fixture-registry';expectedTaskCount=1
        tasks=@([ordered]@{
            taskId='fixture-task';taskPack=$taskPack
            codeBaseline=[ordered]@{checkout=$baseline;commit=$commit}
            documents=[ordered]@{
                spec=[ordered]@{path='frozen/spec.md';sha256=$null}
                design=[ordered]@{path='frozen/design.md';sha256=$null}
            }
            bootstrap=[ordered]@{model='gpt-5.6-luna';reasoningEffort='xhigh'}
            humanReview=[ordered]@{status='pending';approvedBy=$null;approvedAtUtc=$null}
        })
    })
    $fixturePendingRejected = $false
    try { & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Validate -Registry $registryPath | Out-Null }
    catch { $fixturePendingRejected = $_.Exception.Message -match 'pending human approval' }
    Assert-True $fixturePendingRejected 'Pending fixture baseline did not fail closed.'
    $staging = Join-Path $testRoot 'staging'
    $fixtureSource = Join-Path $PSScriptRoot 'fixtures\full-baseline'
    [IO.File]::WriteAllText((Join-Path $baseline 'fixture.txt'), "dirty fixture baseline`n", [Text.UTF8Encoding]::new($false))
    $dirtyBaselineRejected = $false
    try {
        & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Generate -Registry $registryPath -TaskId fixture-task -StagingRoot $staging -FixtureSource $fixtureSource -FixtureMode | Out-Null
    }
    catch { $dirtyBaselineRejected = $_.Exception.Message -match 'code baseline is dirty' }
    Assert-True $dirtyBaselineRejected 'Generate did not reject a dirty code baseline.'
    [IO.File]::WriteAllText((Join-Path $baseline 'fixture.txt'), "fixture baseline`n", [Text.UTF8Encoding]::new($false))

    $fakeCodexScript = Join-Path $testRoot 'fake-codex.ps1'
    $fakeCodexSource = @'
$request = [Console]::In.ReadToEnd()
$capture = [ordered]@{
    arguments = @($args)
    request = $request
    environment = [ordered]@{
        HTTP_PROXY = [Environment]::GetEnvironmentVariable('HTTP_PROXY')
        HTTPS_PROXY = [Environment]::GetEnvironmentVariable('HTTPS_PROXY')
        ALL_PROXY = [Environment]::GetEnvironmentVariable('ALL_PROXY')
        NO_PROXY = [Environment]::GetEnvironmentVariable('NO_PROXY')
    }
}
[IO.File]::WriteAllText((Join-Path (Get-Location) 'invocation.json'), ($capture | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText((Join-Path (Get-Location) 'spec.md'), "# Fake spec`n", [Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText((Join-Path (Get-Location) 'design.md'), "# Fake design`n", [Text.UTF8Encoding]::new($false))
'{"type":"turn.completed"}'
'@
    [IO.File]::WriteAllText($fakeCodexScript, $fakeCodexSource, [Text.UTF8Encoding]::new($false))
    $fakeCodex = New-ArenaCommandWrapper -Directory (Join-Path $testRoot 'bin') -Name 'fake-codex' -Executable (Get-Command pwsh -ErrorAction Stop).Source -PrefixArguments @('-NoLogo','-NoProfile','-NonInteractive','-File',$fakeCodexScript)
    $modelStaging = Join-Path $testRoot 'model-staging'
    $expectedTransportEnvironment = [ordered]@{
        HTTP_PROXY = 'http://host-proxy.example.invalid:8080'
        HTTPS_PROXY = 'http://host-proxy.example.invalid:8443'
        ALL_PROXY = 'socks5://host-proxy.example.invalid:1080'
        NO_PROXY = 'chatgpt.com,localhost'
    }
    $previousTransportEnvironment = @{}
    try {
        foreach ($name in $expectedTransportEnvironment.Keys) {
            $previousTransportEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
            [Environment]::SetEnvironmentVariable($name, [string]$expectedTransportEnvironment[$name], 'Process')
        }
        & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Generate -Registry $registryPath -TaskId fixture-task -StagingRoot $modelStaging -InvokeModel -CodexCommand $fakeCodex | Out-Null
    }
    finally {
        foreach ($name in $expectedTransportEnvironment.Keys) {
            [Environment]::SetEnvironmentVariable($name, $previousTransportEnvironment[$name], 'Process')
        }
    }
    $invocation = Get-Content -Raw -LiteralPath (Join-Path $modelStaging 'fixture-task\invocation.json') | ConvertFrom-Json
    foreach ($name in $expectedTransportEnvironment.Keys) {
        Assert-True ([string]$invocation.environment.$name -eq [string]$expectedTransportEnvironment[$name]) "Baseline bootstrap changed the Codex control-plane $name environment."
    }
    $bootstrapArguments = @($invocation.arguments | ForEach-Object { [string]$_ })
    Assert-True ($bootstrapArguments -contains 'web_search="disabled"') 'Baseline bootstrap no longer disables web search.'
    Assert-True ($bootstrapArguments -contains 'sandbox_workspace_write.network_access=false') 'Baseline bootstrap no longer disables task sandbox network access.'
    Assert-True ($bootstrapArguments -contains 'approval_policy="never"') 'Baseline bootstrap no longer fixes approval policy to never.'
    $bootstrapRequest = [string]$invocation.request
    $normalizedBootstrapRequest = $bootstrapRequest -replace '\s+', ' '
    $modelStageDirectory = [IO.Path]::GetFullPath((Join-Path $modelStaging 'fixture-task'))
    Assert-True ($normalizedBootstrapRequest.Contains("Allowed read-only source root: $baseline")) 'Baseline request does not identify the exact pinned source root.'
    Assert-True ($normalizedBootstrapRequest.Contains("Allowed staging root: $modelStageDirectory")) 'Baseline request does not identify the exact staging root.'
    foreach ($requiredBoundary in @(
        'only permitted task-data roots',
        'failed or denied attempt is still a boundary violation',
        'parent traversal (`..`)',
        'HOME or `~`',
        'Cargo, npm, or pip caches',
        'other `/tmp` or `/private/tmp` directories',
        'canonical repository, sibling checkouts or runs',
        'reference, ground-truth, or hidden-test inputs',
        'filesystem root or system directories',
        'dependency or package-manager discovery',
        'install dependencies',
        'run tests to find dependencies or caches',
        'static inspection of the pinned source',
        'record the missing fact as unknown',
        'task-data path arguments must stay inside the two allowed roots',
        'Write only these two files in the staging root: spec.md and design.md'
    )) {
        Assert-True ($normalizedBootstrapRequest.Contains($requiredBoundary)) "Baseline request is missing the boundary clause: $requiredBoundary"
    }

    & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Generate -Registry $registryPath -TaskId fixture-task -StagingRoot $staging -FixtureSource $fixtureSource -FixtureMode | Out-Null
    & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Show -Registry $registryPath -TaskId fixture-task -StagingRoot $staging | Out-Null
    & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Confirm -Registry $registryPath -TaskId fixture-task -StagingRoot $staging -ApprovedBy 'fixture-human' -Confirmation 'APPROVE BASELINE fixture-task' | Out-Null
    $approvalDocument = [Text.Json.JsonDocument]::Parse([IO.File]::ReadAllText((Join-Path $staging 'fixture-task\approval.json')))
    try { $expectedApprovedAtUtc = $approvalDocument.RootElement.GetProperty('approvedAtUtc').GetString() }
    finally { $approvalDocument.Dispose() }
    Assert-True ($expectedApprovedAtUtc -match '^\d{4}-\d{2}-\d{2}T.*Z$') 'Fixture approval receipt does not contain an ISO UTC timestamp.'
    & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Freeze -Registry $registryPath -TaskId fixture-task -StagingRoot $staging | Out-Null
    $ready = & (Join-Path $PSScriptRoot 'bootstrap-baselines.ps1') -Action Validate -Registry $registryPath
    Assert-True ([bool]$ready.ready) 'Fixture baseline did not become ready.'
    $frozen = Get-Content -Raw -LiteralPath $registryPath | ConvertFrom-Json
    Assert-True ([string]$frozen.tasks[0].humanReview.status -eq 'approved') 'Fixture approval was not frozen.'
    Assert-True ([string]$frozen.tasks[0].documents.spec.sha256 -match '^[0-9a-f]{64}$') 'Fixture spec hash was not frozen.'
    Assert-True ([string]$frozen.tasks[0].documents.design.sha256 -match '^[0-9a-f]{64}$') 'Fixture design hash was not frozen.'
    $frozenDocument = [Text.Json.JsonDocument]::Parse([IO.File]::ReadAllText($registryPath))
    try {
        $frozenTask = @($frozenDocument.RootElement.GetProperty('tasks').EnumerateArray())[0]
        $actualApprovedAtUtc = $frozenTask.GetProperty('humanReview').GetProperty('approvedAtUtc').GetString()
    }
    finally { $frozenDocument.Dispose() }
    Assert-True ($actualApprovedAtUtc -ceq $expectedApprovedAtUtc) 'Freeze did not preserve the approval receipt ISO UTC timestamp exactly.'

    $fixtureDryRunCells = 0
    foreach ($index in 1..8) {
        $fixtureTaskId = 'fixture-task-{0:d2}' -f $index
        $fixtureTaskPack = Join-Path $testRoot "$fixtureTaskId.json"
        Write-TestJson $fixtureTaskPack ([ordered]@{
            schemaVersion=1;id=$fixtureTaskId
            source=[ordered]@{checkout=$baseline;commit=$commit}
            baseline=[ordered]@{checkout=$baseline;commit=$commit;sourceCommit=$commit}
            reference=[ordered]@{commit=$commit;tree=$tree}
            assets=[ordered]@{task=$taskText;reference=$baseline}
            isolation=[ordered]@{requireSingleCommit=$true;requireNoRemotes=$true;networkDuringRun=$false;hideSiblingRuns=$true;hideGroundTruthFromCandidate=$true}
        })
        $fixtureExperiment = Join-Path $testRoot "$fixtureTaskId-experiment.json"
        Write-TestJson $fixtureExperiment ([ordered]@{
            schemaVersion=1;id="$fixtureTaskId-matrixspec-h0";workspaceRoot=$testRoot;taskPack=$fixtureTaskPack
            model='gpt-5.6-luna';reasoningEffort='xhigh';replicates=3
            driver=(Join-Path $workspace 'engine\drivers\matrixspec-evolution\driver.ps1')
            arms=@([ordered]@{id='H0';runIdPattern="$fixtureTaskId-r{replicate}";trajectoryPattern="$fixtureTaskId-r{replicate}";stage='final';prompt='fixture'})
        })
        $fixturePlan = & (Join-Path $workspace 'engine\invoke-experiment.ps1') -Experiment $fixtureExperiment -Action Plan -PassThru
        $fixtureDryRun = & (Join-Path $workspace 'engine\invoke-experiment.ps1') -Experiment $fixtureExperiment -Action All -DryRun -PassThru
        Assert-True (@($fixturePlan.rows).Count -eq 3) "$fixtureTaskId did not plan three cells."
        Assert-True ([bool]$fixtureDryRun.dryRun -and [int]$fixtureDryRun.runCount -eq 3 -and @($fixtureDryRun.actions).Count -eq 6) "$fixtureTaskId engine dry-run was invalid."
        $fixtureDryRunCells += [int]$fixtureDryRun.runCount
    }
    Assert-True ($fixtureDryRunCells -eq 24) 'Engine fixture dry-run did not compile 24 cells.'

    $definition = & (Join-Path $PSScriptRoot 'generation.ps1') -Action Validate -AllowPendingBaselines
    Assert-True ([int]$definition.tasks -eq 8 -and [int]$definition.cells -eq 24) 'H0 generation did not compile to 8 tasks and 24 cells.'

    $generation = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'generation.json') | ConvertFrom-Json
    $resultRoot = Join-Path $testRoot 'task-results'
    foreach ($task in @($generation.tasks)) {
        $runs = [Collections.Generic.List[object]]::new()
        foreach ($cell in @($task.cells)) {
            if ([int]$cell.replicate -eq 1) {
                $runs.Add([ordered]@{cellId=[string]$cell.cellId;runId=[string]$cell.runId;attempt=1;validity='infrastructure_invalid';behaviorOutcome='model_unavailable';workflowCompleted=$false;focusedTestsPassed=$false;judgeScores=@();candidateCost=[ordered]@{totalTokens=99;toolCalls=1;credits=0.01}})
            }
            $runs.Add([ordered]@{
                cellId=[string]$cell.cellId;runId=[string]$cell.runId;attempt=$(if([int]$cell.replicate -eq 1){2}else{1})
                validity='valid_behavior';behaviorOutcome='completed';workflowCompleted=$true;focusedTestsPassed=$true;judgeScores=@(80,82)
                candidateCost=[ordered]@{
                    included=$true
                    actors=[ordered]@{candidate=[ordered]@{};validator=[ordered]@{};reviewer=[ordered]@{}}
                    usage=[ordered]@{totalTokens=1000;toolCalls=10}
                    totalTokens=1000;credits=0.25
                }
            })
        }
        Write-TestJson (Join-Path $resultRoot "$($task.taskId).json") ([ordered]@{schemaVersion=1;scope='task';generationId='H0';taskId=[string]$task.taskId;runs=@($runs)})
    }
    $completePath = Join-Path $testRoot 'generation-complete.json'
    $complete = & (Join-Path $PSScriptRoot 'generation.ps1') -Action Summarize -AllowPendingBaselines -TaskResultRoot $resultRoot -OutputPath $completePath
    Assert-True ([string]$complete.status -eq 'complete') 'Generation with 24 valid cells was not complete.'
    Assert-True ([int]$complete.validCells -eq 24 -and [int]$complete.infrastructureInvalidAttempts -eq 8) 'First-valid attempt selection is incorrect.'
    Assert-True ([long]$complete.candidateCost.totalTokens -eq 24000) 'Infrastructure-invalid Candidate cost leaked into the formal total.'

    $firstTask = $generation.tasks[0]
    $firstSummaryPath = Join-Path $resultRoot "$($firstTask.taskId).json"
    $firstSummary = Get-Content -Raw -LiteralPath $firstSummaryPath | ConvertFrom-Json
    $firstValid = @($firstSummary.runs | Where-Object { [string]$_.validity -eq 'valid_behavior' } | Select-Object -First 1)[0]
    $savedJudgeScores = @($firstValid.judgeScores)
    $firstValid.judgeScores = @($savedJudgeScores[0])
    Write-TestJson $firstSummaryPath $firstSummary
    $incompletePath = Join-Path $testRoot 'generation-incomplete-evidence.json'
    $incomplete = & (Join-Path $PSScriptRoot 'generation.ps1') -Action Summarize -AllowPendingBaselines -TaskResultRoot $resultRoot -OutputPath $incompletePath
    Assert-True ([string]$incomplete.status -eq 'blocked' -and [int]$incomplete.validCells -eq 23) 'Incomplete Judge evidence filled a valid cell.'
    $firstValid.judgeScores = $savedJudgeScores
    Write-TestJson $firstSummaryPath $firstSummary
    $firstSummary.runs = @($firstSummary.runs | Where-Object { -not (
        [string]$_.cellId -eq [string]$firstTask.cells[0].cellId -and [string]$_.validity -eq 'valid_behavior'
    ) })
    Write-TestJson $firstSummaryPath $firstSummary
    $blockedPath = Join-Path $testRoot 'generation-blocked.json'
    $blocked = & (Join-Path $PSScriptRoot 'generation.ps1') -Action Summarize -AllowPendingBaselines -TaskResultRoot $resultRoot -OutputPath $blockedPath
    Assert-True ([string]$blocked.status -eq 'blocked' -and [int]$blocked.validCells -eq 23) 'Missing valid cell did not block the generation.'

    [pscustomobject]@{
        valid=$true
        descriptorStages=7
        formalBaselines='approved-ready'
        fixturePendingBaseline='rejected'
        dirtyCodeBaseline='rejected'
        bootstrapInvocation='transport-preserved-task-network-disabled'
        fixtureBootstrap='generate-show-confirm-freeze'
        generationCells=24
        engineDryRunCells=$fixtureDryRunCells
        incompleteJudgeEvidence='blocked'
        missingValidCellStatus='blocked'
    }
}
finally {
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}
