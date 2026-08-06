[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$openCodeRoot = Split-Path $PSScriptRoot -Parent
. (Join-Path $openCodeRoot 'engine\lib.ps1')

$tasks = @(
    'pytest-plugin-entry-points',
    'cli-item-list-fields',
    'sqlmodel-field-constraints',
    'axum-custom-executor',
    'bat-sanitize',
    'prometheus-utf8-negotiation',
    'pytest-addini-type-expressions',
    'eslint-preserve-caught-error'
)
$arms = @(
    [ordered]@{ id='grill-me'; manifest='mattpocock-grill-me'; treatment='grill-me' },
    [ordered]@{ id='openspec'; manifest='openspec'; treatment='core-propose-apply' },
    [ordered]@{ id='ponytail'; manifest='ponytail-16f2980'; treatment='full' },
    [ordered]@{ id='matrixspec-l0'; manifest='matrixspec-profiled-f7c4911'; treatment='light-no-baseline' },
    [ordered]@{ id='matrixspec-l1'; manifest='matrixspec-profiled-f7c4911'; treatment='light-full-baseline' },
    [ordered]@{ id='matrixspec-s0'; manifest='matrixspec-profiled-f7c4911'; treatment='standard-no-baseline' },
    [ordered]@{ id='matrixspec-s1'; manifest='matrixspec-profiled-f7c4911'; treatment='standard-full-baseline' }
)

function New-Experiment($Arm,[string]$Task,[string]$Directory,[string]$Design,[string]$CampaignRoot,[string]$FileName,[string]$Version='v1') {
    $depth = if($Design -eq 'interaction-smoke'){'../../..'}else{'../../../..'}
    $manifest = [ordered]@{
        schemaVersion=1
        id="glm52-$Task-$($Arm.id)-$Version"
        design=$Design
        workspaceRoot=$depth
        taskPack="$depth/packs/tasks/$Task/task.json"
        agent=[ordered]@{runtime='opencode';version='1.18.9';model='zai-coding-plan/glm-5.2'}
        operator=[ordered]@{runtime='codex';model='gpt-5.6-terra';reasoningEffort='high'}
        capability=[ordered]@{manifest="$depth/packs/capabilities/$($Arm.manifest)/capability.json";treatment=$Arm.treatment}
        budget=[ordered]@{maxAgentMinutesPerTurn=240;maxOperatorTurns=40;maxParallel=1}
        campaignRoot=$CampaignRoot
        runs=@([ordered]@{id='c-r1';treatment=$Arm.id})
    }
    if($Design -eq 'interaction-smoke'){$manifest.smoke=[ordered]@{stopAfterOperatorAnswers=1}}
    Write-Json (Join-Path $Directory "$FileName.json") $manifest
}

$formalRoot=Join-Path $openCodeRoot 'experiments\capability-arms'
$smokeRoot=Join-Path $openCodeRoot 'experiments\capability-smokes'
[IO.Directory]::CreateDirectory($formalRoot)|Out-Null
[IO.Directory]::CreateDirectory($smokeRoot)|Out-Null
foreach($arm in $arms){
    $armRoot=Join-Path $formalRoot $arm.id
    [IO.Directory]::CreateDirectory($armRoot)|Out-Null
    foreach($task in $tasks){
        $version=if(
            $task-eq'axum-custom-executor'-and$arm.id-in@('matrixspec-l0','matrixspec-l1','matrixspec-s0','openspec')
        ){'v2'}else{'v1'}
        New-Experiment $arm $task $armRoot 'capability-arm' "../../../campaigns/glm52-$task-$($arm.id)-$version" $task $version
    }
    New-Experiment $arm 'eslint-preserve-caught-error' $smokeRoot 'interaction-smoke' "../../.scratch/capability-smokes-v5/$($arm.id)" $arm.id
}

[pscustomobject]@{formal=$tasks.Count*$arms.Count;smokes=$arms.Count;arms=@($arms.id);tasks=$tasks}
