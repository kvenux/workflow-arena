[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$openCodeRoot = Split-Path $PSScriptRoot -Parent
. (Join-Path $openCodeRoot 'engine\lib.ps1')

$arms = @{
    'matrixspec-l0' = [ordered]@{
        manifest = 'matrixspec-profiled-f7c4911'
        treatment = 'light-no-baseline'
        tasks = @(
            'bat-sanitize',
            'eslint-preserve-caught-error',
            'prometheus-utf8-negotiation',
            'pytest-addini-type-expressions',
            'pytest-plugin-entry-points',
            'sqlmodel-field-constraints'
        )
    }
    'matrixspec-l1' = [ordered]@{
        manifest = 'matrixspec-profiled-f7c4911'
        treatment = 'light-full-baseline'
        tasks = @(
            'axum-custom-executor',
            'bat-sanitize',
            'eslint-preserve-caught-error',
            'prometheus-utf8-negotiation',
            'pytest-addini-type-expressions',
            'pytest-plugin-entry-points',
            'sqlmodel-field-constraints'
        )
    }
    'matrixspec-s1' = [ordered]@{
        manifest = 'matrixspec-profiled-f7c4911'
        treatment = 'standard-full-baseline'
        tasks = @(
            'axum-custom-executor',
            'cli-item-list-fields',
            'eslint-preserve-caught-error',
            'prometheus-utf8-negotiation',
            'pytest-addini-type-expressions',
            'pytest-plugin-entry-points',
            'sqlmodel-field-constraints'
        )
    }
}

$root = Join-Path $openCodeRoot 'experiments\capability-gap-fill-v2'
$created = [Collections.Generic.List[string]]::new()
foreach ($armId in @($arms.Keys | Sort-Object)) {
    $arm = $arms[$armId]
    $armRoot = Join-Path $root $armId
    [IO.Directory]::CreateDirectory($armRoot) | Out-Null
    foreach ($task in @($arm.tasks | Sort-Object)) {
        $path = Join-Path $armRoot "$task.json"
        if (Test-Path -LiteralPath $path) {
            throw "Gap-fill experiment already exists; do not overwrite its provenance: $path"
        }
        $manifest = [ordered]@{
            schemaVersion = 1
            id = "glm52-$task-$armId-gap-fill-v2"
            design = 'capability-arm'
            workspaceRoot = '../../../..'
            taskPack = "../../../../packs/tasks/$task/task.json"
            agent = [ordered]@{ runtime = 'opencode'; version = '1.18.9'; model = 'zai-coding-plan/glm-5.2' }
            operator = [ordered]@{ runtime = 'codex'; model = 'gpt-5.6-terra'; reasoningEffort = 'high' }
            capability = [ordered]@{ manifest = "../../../../packs/capabilities/$($arm.manifest)/capability.json"; treatment = $arm.treatment }
            budget = [ordered]@{ maxAgentMinutesPerTurn = 240; maxOperatorTurns = 40; maxParallel = 1 }
            campaignRoot = "../../../campaigns/glm52-$task-$armId-gap-fill-v2"
            runs = @([ordered]@{ id = 'c-r1'; treatment = $armId })
        }
        Write-Json $path $manifest
        $created.Add($path)
    }
}

[pscustomobject]@{
    version = 'gap-fill-v2'
    experiments = $created.Count
    root = $root
    byArm = @($arms.Keys | Sort-Object | ForEach-Object { [ordered]@{ arm = $_; runs = @($arms[$_].tasks).Count } })
}
