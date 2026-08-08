Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:MatrixEvolutionAdapterProtocol = 'matrixspec-start-go-accept-done-v1'
$script:MatrixEvolutionHandlers = @('document','validation','implementation','review')
$script:MatrixEvolutionFormalBillableActors = @('candidate','validator','reviewer')

function Get-EvolutionProperty($Object, [string]$Name, $Default = $null) {
    if ($null -eq $Object) { return $Default }
    if ($Object -is [Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    $property.Value
}

function Resolve-EvolutionPath([string]$Base, [string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Cannot resolve an empty evolution path.' }
    if ([IO.Path]::IsPathRooted($Path)) { return [IO.Path]::GetFullPath($Path) }
    [IO.Path]::GetFullPath((Join-Path $Base $Path))
}

function Read-EvolutionJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing evolution JSON: $Path" }
    Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function Write-EvolutionJson([string]$Path, $Value) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    $temporary = "$Path.tmp"
    [IO.File]::WriteAllText($temporary, (($Value | ConvertTo-Json -Depth 30) + "`n"), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function ConvertTo-EvolutionCanonicalNode($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [string] -or $Value -is [char] -or $Value -is [bool] -or $Value -is [byte] -or
        $Value -is [int16] -or $Value -is [int32] -or $Value -is [int64] -or
        $Value -is [uint16] -or $Value -is [uint32] -or $Value -is [uint64] -or
        $Value -is [single] -or $Value -is [double] -or $Value -is [decimal]) {
        return $Value
    }
    if ($Value -is [Collections.IDictionary]) {
        $ordered = [ordered]@{}
        foreach ($key in @($Value.Keys | ForEach-Object { [string]$_ } | Sort-Object -CaseSensitive)) {
            $ordered[$key] = ConvertTo-EvolutionCanonicalNode $Value[$key]
        }
        return [pscustomobject]$ordered
    }
    if ($Value -is [Collections.IEnumerable]) {
        return @($Value | ForEach-Object { ConvertTo-EvolutionCanonicalNode $_ })
    }
    $properties = @($Value.PSObject.Properties | Where-Object MemberType -in @('NoteProperty','Property','AliasProperty') | Sort-Object Name -CaseSensitive)
    if ($properties.Count) {
        $ordered = [ordered]@{}
        foreach ($property in $properties) {
            $ordered[$property.Name] = ConvertTo-EvolutionCanonicalNode $property.Value
        }
        return [pscustomobject]$ordered
    }
    $Value
}

function ConvertTo-EvolutionCanonicalJson($Value) {
    (ConvertTo-EvolutionCanonicalNode $Value) | ConvertTo-Json -Depth 30 -Compress
}

function Get-EvolutionTextSha256([string]$Text) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
    $hash = [Security.Cryptography.SHA256]::HashData($bytes)
    [Convert]::ToHexString($hash).ToLowerInvariant()
}

function Get-EvolutionObjectSha256($Value) {
    Get-EvolutionTextSha256 (ConvertTo-EvolutionCanonicalJson $Value)
}

function Assert-EvolutionHexPin([string]$Value, [string]$Label) {
    if ($Value -notmatch '^[a-f0-9]{40}$') { throw "$Label must be a 40-character lowercase Git object id." }
}

function Compile-EvolutionWorkflowContract($Descriptor) {
    if ([int](Get-EvolutionProperty $Descriptor 'schemaVersion' 0) -ne 1) { throw 'generation descriptor schemaVersion must be 1.' }
    $generationId = [string](Get-EvolutionProperty $Descriptor 'generationId' '')
    if ($generationId -notmatch '^H[0-9]+$') { throw 'generationId must match H<number>.' }
    $adapterProtocol = [string](Get-EvolutionProperty $Descriptor 'adapterProtocol' '')
    if ($adapterProtocol -ne $script:MatrixEvolutionAdapterProtocol) {
        throw "Unsupported MatrixSpec evolution adapter protocol: $adapterProtocol"
    }
    $source = Get-EvolutionProperty $Descriptor 'source'
    $checkout = [string](Get-EvolutionProperty $source 'checkout' '')
    $commit = [string](Get-EvolutionProperty $source 'commit' '')
    $tree = [string](Get-EvolutionProperty $source 'tree' '')
    if ([string]::IsNullOrWhiteSpace($checkout) -or [IO.Path]::IsPathRooted($checkout) -or $checkout.Split([char[]]@('/','\')) -contains '..') {
        throw "Unsafe generation source.checkout: $checkout"
    }
    Assert-EvolutionHexPin $commit 'generation source.commit'
    Assert-EvolutionHexPin $tree 'generation source.tree'

    $workflow = Get-EvolutionProperty $Descriptor 'workflow'
    $rawStages = @(Get-EvolutionProperty $workflow 'stages' @())
    if (-not $rawStages.Count) { throw 'generation workflow must contain at least one stage.' }
    $keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $stages = [Collections.Generic.List[object]]::new()
    foreach ($rawStage in $rawStages) {
        $key = [string](Get-EvolutionProperty $rawStage 'key' '')
        $handler = [string](Get-EvolutionProperty $rawStage 'handler' '')
        if ($key -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw "Invalid evolution stage key: $key" }
        if (-not $keys.Add($key)) { throw "Duplicate evolution stage key: $key" }
        if ($handler -notin $script:MatrixEvolutionHandlers) { throw "Unknown evolution stage handler '$handler' for '$key'." }
        $required = [bool](Get-EvolutionProperty $rawStage 'requiredForDone' $false)
        $stages.Add([pscustomobject][ordered]@{key=$key;handler=$handler;requiredForDone=$required})
    }
    if (-not @($stages | Where-Object requiredForDone).Count) { throw 'generation workflow must contain at least one requiredForDone stage.' }

    $finalizationFiles = @((Get-EvolutionProperty $workflow 'finalizationFiles' @()) | ForEach-Object { [string]$_ })
    foreach ($file in $finalizationFiles) {
        if ([string]::IsNullOrWhiteSpace($file) -or [IO.Path]::IsPathRooted($file) -or $file.Split([char[]]@('/','\')) -contains '..') {
            throw "Unsafe finalization file path: $file"
        }
    }
    if (@($finalizationFiles | Sort-Object -Unique).Count -ne $finalizationFiles.Count) { throw 'generation finalizationFiles contains duplicates.' }

    $billableActors = @((Get-EvolutionProperty $Descriptor 'billableActors' @()) | ForEach-Object { [string]$_ })
    if (-not $billableActors.Count) { $billableActors = @($script:MatrixEvolutionFormalBillableActors) }
    $forbiddenActors = @($billableActors | Where-Object { $_ -notin $script:MatrixEvolutionFormalBillableActors })
    if ($forbiddenActors.Count) { throw "Unsupported billable actor(s): $($forbiddenActors -join ', ')" }
    if (@($billableActors | Sort-Object -Unique).Count -ne $billableActors.Count) { throw 'billableActors contains duplicates.' }

    $workflowContract = [pscustomobject][ordered]@{
        stages = @($stages)
        finalizationFiles = @($finalizationFiles)
    }
    $contractWithoutHash = [pscustomobject][ordered]@{
        schemaVersion = 1
        generationId = $generationId
        adapterProtocol = $adapterProtocol
        source = [pscustomobject][ordered]@{checkout=$checkout;commit=$commit;tree=$tree}
        parent = Get-EvolutionProperty $Descriptor 'parent' $null
        evolutionSurface = Get-EvolutionProperty $Descriptor 'evolutionSurface' $null
        workflow = $workflowContract
        workflowSha256 = Get-EvolutionObjectSha256 $workflowContract
        billableActors = @($billableActors)
    }
    [pscustomobject][ordered]@{
        schemaVersion = 1
        generationId = $generationId
        adapterProtocol = $adapterProtocol
        source = $contractWithoutHash.source
        parent = $contractWithoutHash.parent
        evolutionSurface = $contractWithoutHash.evolutionSurface
        workflow = $workflowContract
        workflowSha256 = $contractWithoutHash.workflowSha256
        billableActors = @($billableActors)
        canonicalSha256 = Get-EvolutionObjectSha256 $contractWithoutHash
    }
}

function Get-EvolutionRuntimeWorkflowProjection($RuntimeWorkflow, $Contract) {
    $runtimeStages = @(Get-EvolutionProperty $RuntimeWorkflow 'stages' @())
    $contractStages = @($Contract.workflow.stages)
    if ($runtimeStages.Count -ne $contractStages.Count) {
        throw "Runtime workflow stage count drifted: expected $($contractStages.Count), got $($runtimeStages.Count)."
    }
    $stages = for ($index = 0; $index -lt $contractStages.Count; $index++) {
        $runtime = $runtimeStages[$index]
        $expected = $contractStages[$index]
        $runtimeKey = [string](Get-EvolutionProperty $runtime 'key' '')
        $runtimeRequired = [bool](Get-EvolutionProperty $runtime 'required_for_done' (Get-EvolutionProperty $runtime 'required' $false))
        if ($runtimeKey -ne [string]$expected.key) {
            throw "Runtime workflow stage order drifted at index $index`: expected $($expected.key), got $runtimeKey."
        }
        if ($runtimeRequired -ne [bool]$expected.requiredForDone) {
            throw "Runtime required_for_done drifted for $runtimeKey."
        }
        [pscustomobject][ordered]@{key=$runtimeKey;handler=[string]$expected.handler;requiredForDone=$runtimeRequired}
    }
    $runtimeFinalization = Get-EvolutionProperty $RuntimeWorkflow 'finalization'
    $runtimeFiles = @((Get-EvolutionProperty $runtimeFinalization 'require_updated' @()) | ForEach-Object { [string]$_ })
    if ((ConvertTo-EvolutionCanonicalJson $runtimeFiles) -ne (ConvertTo-EvolutionCanonicalJson @($Contract.workflow.finalizationFiles))) {
        throw 'Runtime workflow finalization files drifted from the generation contract.'
    }
    [pscustomobject][ordered]@{stages=@($stages);finalizationFiles=@($runtimeFiles)}
}

function Assert-EvolutionRuntimeWorkflow($RuntimeWorkflow, $Contract) {
    $projection = Get-EvolutionRuntimeWorkflowProjection $RuntimeWorkflow $Contract
    $hash = Get-EvolutionObjectSha256 $projection
    if ($hash -ne [string]$Contract.workflowSha256) {
        throw "Runtime workflow contract hash drifted: expected $($Contract.workflowSha256), got $hash."
    }
    $hash
}

function Add-EvolutionStageEvent([string]$Path, $Event) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::AppendAllText($Path, ((ConvertTo-EvolutionCanonicalJson $Event) + "`n"), [Text.UTF8Encoding]::new($false))
}

function Read-EvolutionStageEvents([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    @([IO.File]::ReadLines($Path) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ | ConvertFrom-Json })
}

function Test-EvolutionStageEvents($Contract, $Events, [string]$ChangeId, [string]$FlowId) {
    $required = @($Contract.workflow.stages | Where-Object requiredForDone)
    $accepted = @($Events | Where-Object { [string]$_.event -eq 'stage-accepted' })
    $lastIndex = -1
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($event in $accepted) {
        $key = [string]$event.stageKey
        $expectedIndex = [array]::IndexOf(@($Contract.workflow.stages.key), $key)
        if ($expectedIndex -lt 0) { return [pscustomobject]@{ok=$false;reason="unknown-stage-event:$key"} }
        if (-not $seen.Add($key)) { return [pscustomobject]@{ok=$false;reason="duplicate-stage-event:$key"} }
        if ([int](Get-EvolutionProperty $event 'stageIndex' -1) -ne $expectedIndex) {
            return [pscustomobject]@{ok=$false;reason="stage-order-mismatch:$key"}
        }
        if ($expectedIndex -le $lastIndex) { return [pscustomobject]@{ok=$false;reason="non-monotonic-stage-event:$key"} }
        if ([string]$event.changeId -ne $ChangeId -or [string]$event.flowId -ne $FlowId) {
            return [pscustomobject]@{ok=$false;reason="stage-identity-mismatch:$key"}
        }
        if ([string]$event.contractSha256 -ne [string]$Contract.canonicalSha256) {
            return [pscustomobject]@{ok=$false;reason="stage-contract-mismatch:$key"}
        }
        $lastIndex = $expectedIndex
    }
    foreach ($stage in @($Contract.workflow.stages)) {
        if (-not $seen.Contains([string]$stage.key)) {
            if ([bool]$stage.requiredForDone) { return [pscustomobject]@{ok=$false;reason="missing-required-stage-event:$($stage.key)"} }
            continue
        }
    }
    [pscustomobject]@{ok=$true;requiredCount=$required.Count;acceptedCount=$accepted.Count}
}

function New-EvolutionCompletionRecord {
    param(
        $Contract, $Events, [string]$RunId, [string]$ChangeId, [string]$FlowId,
        [string]$ArchivePath, $ArchivedState, [bool]$BlockedTerminal = $false,
        $DoneReceipt
    )
    $eventsCheck = Test-EvolutionStageEvents $Contract $Events $ChangeId $FlowId
    if (-not $eventsCheck.ok) { throw "Cannot complete workflow: $($eventsCheck.reason)" }
    if ([string]::IsNullOrWhiteSpace($ArchivePath) -or $ArchivePath -notmatch '^matspec/changes/archives/.+') {
        throw "Cannot complete workflow: invalid archive path '$ArchivePath'."
    }
    if ($null -eq $DoneReceipt -or [string](Get-EvolutionProperty $DoneReceipt 'controller' '') -ne 'arena' -or
        [string](Get-EvolutionProperty $DoneReceipt 'command' '') -ne "matspec done $ChangeId --json" -or
        [bool](Get-EvolutionProperty $DoneReceipt 'force' $true) -or
        [int](Get-EvolutionProperty $DoneReceipt 'exitCode' -1) -ne 0 -or
        -not [bool](Get-EvolutionProperty (Get-EvolutionProperty $DoneReceipt 'payload') 'ok' $false)) {
        throw 'Cannot complete workflow: controller non-force done receipt is missing or invalid.'
    }
    if ([string](Get-EvolutionProperty $ArchivedState 'change' '') -ne $ChangeId) { throw 'Cannot complete workflow: archived change mismatch.' }
    if ([string](Get-EvolutionProperty $ArchivedState 'flowId' '') -ne $FlowId) { throw 'Cannot complete workflow: archived flow mismatch.' }
    $null = Assert-EvolutionRuntimeWorkflow (Get-EvolutionProperty $ArchivedState 'workflow') $Contract
    foreach ($stage in @($Contract.workflow.stages | Where-Object requiredForDone)) {
        $record = Get-EvolutionProperty (Get-EvolutionProperty $ArchivedState 'stages') ([string]$stage.key)
        if (-not [bool](Get-EvolutionProperty $record 'confirmed' $false)) {
            throw "Cannot complete workflow: archived required stage is not confirmed: $($stage.key)"
        }
    }
    [pscustomobject][ordered]@{
        schemaVersion = 1
        runId = $RunId
        generationId = [string]$Contract.generationId
        validity = 'valid_behavior'
        behaviorOutcome = 'completed'
        workflowCompleted = $true
        blockedTerminal = $BlockedTerminal
        changeId = $ChangeId
        flowId = $FlowId
        contractSha256 = [string]$Contract.canonicalSha256
        workflowSha256 = [string]$Contract.workflowSha256
        requiredStageCount = [int]$eventsCheck.requiredCount
        archivePath = $ArchivePath
        doneReceipt = $DoneReceipt
        completedAtUtc = [DateTime]::UtcNow.ToString('o')
    }
}

function Get-EvolutionOutcomeClassification([string]$Outcome, [bool]$BlockedTerminal = $false) {
    switch ($Outcome) {
        'completed' { return [pscustomobject][ordered]@{validity='valid_behavior';behaviorOutcome='completed';workflowCompleted=$true;occupiesCell=$true;blockedTerminal=$BlockedTerminal} }
        'workflow_failed' { return [pscustomobject][ordered]@{validity='valid_behavior';behaviorOutcome='workflow_failed';workflowCompleted=$false;occupiesCell=$true;blockedTerminal=$BlockedTerminal} }
        'workflow_timed_out' { return [pscustomobject][ordered]@{validity='valid_behavior';behaviorOutcome='workflow_timed_out';workflowCompleted=$false;occupiesCell=$true;blockedTerminal=$BlockedTerminal} }
        'infrastructure_invalid' { return [pscustomobject][ordered]@{validity='infrastructure_invalid';behaviorOutcome=$null;workflowCompleted=$false;occupiesCell=$false;blockedTerminal=$false} }
        default { throw "Unknown evolution outcome: $Outcome" }
    }
}
