Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:MatrixEvolutionAdapterProtocol = 'matrixspec-start-go-accept-done-v1'
$script:MatrixEvolutionBackAdapterProtocol = 'matrixspec-start-go-accept-back-done-v2'
$script:MatrixEvolutionHandlers = @('document','validation','implementation','review')
$script:MatrixEvolutionFormalBillableActors = @('candidate','validator','reviewer')
$script:MatrixEvolutionEvidenceInputKinds = @('stage-artifact','full-document','product-projection','evidence-receipt')
$script:MatrixEvolutionPositiveGate = 'current-passed-focused-verification'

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

function ConvertFrom-EvolutionJsonElement([Text.Json.JsonElement]$Element) {
    switch ($Element.ValueKind) {
        ([Text.Json.JsonValueKind]::Object) {
            $record = [ordered]@{}
            foreach ($property in $Element.EnumerateObject()) {
                $record[$property.Name] = ConvertFrom-EvolutionJsonElement $property.Value
            }
            return [pscustomobject]$record
        }
        ([Text.Json.JsonValueKind]::Array) {
            $items = [Collections.Generic.List[object]]::new()
            foreach ($item in $Element.EnumerateArray()) {
                $items.Add((ConvertFrom-EvolutionJsonElement $item))
            }
            return ,$items.ToArray()
        }
        ([Text.Json.JsonValueKind]::String) { return $Element.GetString() }
        ([Text.Json.JsonValueKind]::Number) { return ($Element.GetRawText() | ConvertFrom-Json) }
        ([Text.Json.JsonValueKind]::True) { return $true }
        ([Text.Json.JsonValueKind]::False) { return $false }
        default { return $null }
    }
}

function ConvertFrom-EvolutionJsonText([string]$Text) {
    $document = [Text.Json.JsonDocument]::Parse($Text)
    try {
        ConvertFrom-EvolutionJsonElement $document.RootElement
    }
    finally {
        $document.Dispose()
    }
}

function Read-EvolutionJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing evolution JSON: $Path" }
    ConvertFrom-EvolutionJsonText (Get-Content -Raw -LiteralPath $Path)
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

function Test-EvolutionSafeRelativePath([string]$Path) {
    -not [string]::IsNullOrWhiteSpace($Path) -and
        -not [IO.Path]::IsPathRooted($Path) -and
        -not ($Path.Split([char[]]@('/','\')) -contains '..')
}

function New-EvolutionCanonicalSourceRecord {
    param(
        [string]$Path,
        [ValidateSet('present','missing')][string]$State,
        [ValidateSet('stage-artifact','full-document','product-projection','evidence-receipt')][string]$Kind,
        [AllowNull()][string]$Sha256
    )
    if (-not (Test-EvolutionSafeRelativePath $Path)) { throw "Unsafe evolution evidence source path: $Path" }
    $normalizedPath = $Path.Replace('\','/')
    if ($State -eq 'present') {
        if ($Sha256 -notmatch '^[a-f0-9]{64}$') { throw "Present evolution evidence source must have a lowercase SHA-256: $normalizedPath" }
    }
    elseif (-not [string]::IsNullOrEmpty($Sha256)) {
        throw "Missing evolution evidence source must have a null SHA-256: $normalizedPath"
    }
    [pscustomobject][ordered]@{
        path = $normalizedPath
        state = $State
        kind = $Kind
        sha256 = $(if ($State -eq 'present') { $Sha256 } else { $null })
    }
}

function Get-EvolutionCanonicalEvidenceSet($Records) {
    $canonical = [Collections.Generic.List[object]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($record in @($Records)) {
        $item = New-EvolutionCanonicalSourceRecord -Path ([string](Get-EvolutionProperty $record 'path' '')) `
            -State ([string](Get-EvolutionProperty $record 'state' '')) `
            -Kind ([string](Get-EvolutionProperty $record 'kind' '')) `
            -Sha256 (Get-EvolutionProperty $record 'sha256' $null)
        $identity = "$(($item.kind))`0$(($item.path))"
        if (-not $seen.Add($identity)) { throw "Duplicate evolution evidence source: $($item.kind):$($item.path)" }
        $canonical.Add($item)
    }
    $ordered = @($canonical | Sort-Object @{Expression='kind';Ascending=$true}, @{Expression='path';Ascending=$true} -CaseSensitive)
    [pscustomobject][ordered]@{
        records = @($ordered)
        sha256 = Get-EvolutionObjectSha256 @($ordered)
        presentCount = @($ordered | Where-Object state -eq 'present').Count
        missingCount = @($ordered | Where-Object state -eq 'missing').Count
    }
}

function Assert-EvolutionHexPin([string]$Value, [string]$Label) {
    if ($Value -notmatch '^[a-f0-9]{40}$') { throw "$Label must be a 40-character lowercase Git object id." }
}

function Get-EvolutionContractCanonicalPayload($Contract) {
    [pscustomobject][ordered]@{
        schemaVersion = [int](Get-EvolutionProperty $Contract 'schemaVersion' 0)
        generationId = [string](Get-EvolutionProperty $Contract 'generationId' '')
        adapterProtocol = [string](Get-EvolutionProperty $Contract 'adapterProtocol' '')
        source = Get-EvolutionProperty $Contract 'source'
        parent = Get-EvolutionProperty $Contract 'parent' $null
        evolutionSurface = Get-EvolutionProperty $Contract 'evolutionSurface' $null
        workflow = Get-EvolutionProperty $Contract 'workflow'
        workflowSha256 = [string](Get-EvolutionProperty $Contract 'workflowSha256' '')
        billableActors = @((Get-EvolutionProperty $Contract 'billableActors' @()) | ForEach-Object { [string]$_ })
    }
}

function Compile-EvolutionWorkflowContract($Descriptor) {
    $schemaVersion = [int](Get-EvolutionProperty $Descriptor 'schemaVersion' 0)
    if ($schemaVersion -notin @(1,2)) { throw 'generation descriptor schemaVersion must be 1 or 2.' }
    $generationId = [string](Get-EvolutionProperty $Descriptor 'generationId' '')
    if ($generationId -notmatch '^H[0-9]+$') { throw 'generationId must match H<number>.' }
    $adapterProtocol = [string](Get-EvolutionProperty $Descriptor 'adapterProtocol' '')
    $expectedProtocol = if ($schemaVersion -eq 1) { $script:MatrixEvolutionAdapterProtocol } else { $script:MatrixEvolutionBackAdapterProtocol }
    if ($adapterProtocol -ne $expectedProtocol) {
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
        if ($schemaVersion -eq 1) {
            $stages.Add([pscustomobject][ordered]@{key=$key;handler=$handler;requiredForDone=$required})
            continue
        }

        $checker = Get-EvolutionProperty $rawStage 'checker'
        $rawInputs = @((Get-EvolutionProperty $checker 'evidenceInputs' @()))
        if ($handler -in @('validation','review') -and -not $rawInputs.Count) {
            throw "Evolution stage '$key' with handler '$handler' must declare non-empty checker.evidenceInputs."
        }
        $inputIdentities = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $inputs = [Collections.Generic.List[object]]::new()
        $stageIndex = $stages.Count
        foreach ($rawInput in $rawInputs) {
            $kind = [string](Get-EvolutionProperty $rawInput 'kind' '')
            if ($kind -notin $script:MatrixEvolutionEvidenceInputKinds) {
                throw "Unknown evolution checker evidence input kind '$kind' for '$key'."
            }
            $input = switch ($kind) {
                'stage-artifact' {
                    $sourceStageKey = [string](Get-EvolutionProperty $rawInput 'stageKey' '')
                    $sourceIndex = [array]::IndexOf(@($rawStages | ForEach-Object { [string](Get-EvolutionProperty $_ 'key' '') }), $sourceStageKey)
                    if ($sourceIndex -lt 0 -or $sourceIndex -ge $stageIndex) {
                        throw "Evolution stage-artifact input for '$key' must reference an earlier stage: $sourceStageKey"
                    }
                    [pscustomobject][ordered]@{kind=$kind;stageKey=$sourceStageKey}
                }
                { $_ -in @('full-document','evidence-receipt') } {
                    $path = [string](Get-EvolutionProperty $rawInput 'path' '')
                    if (-not (Test-EvolutionSafeRelativePath $path)) { throw "Unsafe evolution checker evidence path for '$key': $path" }
                    [pscustomobject][ordered]@{kind=$kind;path=$path.Replace('\','/')}
                }
                'product-projection' { [pscustomobject][ordered]@{kind=$kind} }
            }
            $identity = ConvertTo-EvolutionCanonicalJson $input
            if (-not $inputIdentities.Add($identity)) { throw "Duplicate evolution checker evidence input for '$key': $identity" }
            $inputs.Add($input)
        }
        $positiveGate = [string](Get-EvolutionProperty $checker 'positiveGate' '')
        if ($positiveGate) {
            if ($positiveGate -ne $script:MatrixEvolutionPositiveGate) {
                throw "Unknown evolution checker positiveGate '$positiveGate' for '$key'."
            }
            if ($handler -ne 'review') { throw "Evolution checker positiveGate is only supported for a review stage: $key" }
            if (-not @($inputs | Where-Object kind -eq 'evidence-receipt').Count -or
                -not @($inputs | Where-Object kind -eq 'product-projection').Count) {
                throw "Evolution review positiveGate for '$key' requires evidence-receipt and product-projection inputs."
            }
            if (-not @($stages | Where-Object handler -eq 'implementation').Count) {
                throw "Evolution review positiveGate for '$key' requires an earlier implementation stage."
            }
        }
        $compiledChecker = [ordered]@{evidenceInputs=@($inputs)}
        if ($positiveGate) { $compiledChecker.positiveGate = $positiveGate }
        $stages.Add([pscustomobject][ordered]@{
            key=$key;handler=$handler;requiredForDone=$required
            checker=[pscustomobject]$compiledChecker
        })
    }
    if (-not @($stages | Where-Object requiredForDone).Count) { throw 'generation workflow must contain at least one requiredForDone stage.' }
    if (@($stages | Where-Object { [string](Get-EvolutionProperty (Get-EvolutionProperty $_ 'checker') 'positiveGate' '') }).Count -gt 1) {
        throw 'generation workflow may declare only one checker positiveGate.'
    }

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
        schemaVersion = $schemaVersion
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
        schemaVersion = $schemaVersion
        generationId = $generationId
        adapterProtocol = $adapterProtocol
        source = $contractWithoutHash.source
        parent = $contractWithoutHash.parent
        evolutionSurface = $contractWithoutHash.evolutionSurface
        workflow = $workflowContract
        workflowSha256 = $contractWithoutHash.workflowSha256
        billableActors = @($billableActors)
        canonicalSha256 = Get-EvolutionObjectSha256 (Get-EvolutionContractCanonicalPayload $contractWithoutHash)
    }
}

function Get-EvolutionPositiveGateStage($Contract) {
    if ($null -eq $Contract) { return $null }
    $workflow = Get-EvolutionProperty $Contract 'workflow'
    $matches = @((Get-EvolutionProperty $workflow 'stages' @()) | Where-Object {
        [string](Get-EvolutionProperty (Get-EvolutionProperty $_ 'checker') 'positiveGate' '') -eq $script:MatrixEvolutionPositiveGate
    } | Select-Object -First 1)
    if (-not $matches.Count) { return $null }
    $matches[0]
}

function Test-EvolutionPositiveGateProof($Contract,$Projection) {
    $reviewStage = Get-EvolutionPositiveGateStage $Contract
    if ($null -eq $reviewStage) { return [pscustomobject]@{ok=$true;required=$false;reason=$null} }
    $reviewIndex = [array]::IndexOf(@($Contract.workflow.stages.key),[string]$reviewStage.key)
    $implementationStage = @($Contract.workflow.stages[0..($reviewIndex - 1)] | Where-Object handler -eq 'implementation' | Select-Object -Last 1)[0]
    $implementations = @($Projection.activeConfirmations | Where-Object stageKey -eq ([string]$implementationStage.key) | Select-Object -First 1)
    $reviews = @($Projection.activeConfirmations | Where-Object stageKey -eq ([string]$reviewStage.key) | Select-Object -First 1)
    if (-not $implementations.Count -or -not $reviews.Count) {
        return [pscustomobject]@{ok=$false;required=$true;reason='positive-gate-confirmation-missing'}
    }
    $implementation = $implementations[0]
    $review = $reviews[0]
    $implementationReceipt = [string](Get-EvolutionProperty $implementation 'focusedVerificationReceiptSha256' '')
    $reviewReceipt = [string](Get-EvolutionProperty $review 'focusedVerificationReceiptSha256' '')
    if ($implementationReceipt -notmatch '^[a-f0-9]{64}$' -or $reviewReceipt -ne $implementationReceipt) {
        return [pscustomobject]@{ok=$false;required=$true;reason='positive-gate-receipt-mismatch'}
    }
    [pscustomobject]@{ok=$true;required=$true;reason=$null;receiptSha256=$implementationReceipt;implementationStageKey=[string]$implementationStage.key;reviewStageKey=[string]$reviewStage.key}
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
        if ([int](Get-EvolutionProperty $Contract 'schemaVersion' 1) -eq 1) {
            [pscustomobject][ordered]@{key=$runtimeKey;handler=[string]$expected.handler;requiredForDone=$runtimeRequired}
        }
        else {
            [pscustomobject][ordered]@{
                key=$runtimeKey;handler=[string]$expected.handler;requiredForDone=$runtimeRequired
                checker=Get-EvolutionProperty $expected 'checker'
            }
        }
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
    $events = [Collections.Generic.List[object]]::new()
    foreach ($line in [IO.File]::ReadLines($Path)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $event = $line | ConvertFrom-Json
        if ($null -eq $event) { throw "Evolution stage event log contains a null record: $Path" }
        $events.Add($event)
    }
    @($events)
}

function New-EvolutionStageEventProjectionResult {
    param(
        [int]$SchemaVersion, [bool]$Ok, [AllowNull()][string]$Reason, [int]$RevisionEpoch,
        $ActiveConfirmations, $SupersededConfirmations, $ConsumedBacktracks,
        [int]$NextStageIndex, [AllowNull()][string]$NextStageKey, [bool]$Complete,
        [int]$RequiredCount, [int]$AcceptedCount
    )
    [pscustomobject][ordered]@{
        schemaVersion = $SchemaVersion
        ok = $Ok
        reason = $Reason
        revisionEpoch = $RevisionEpoch
        activeConfirmations = @($ActiveConfirmations)
        supersededConfirmations = @($SupersededConfirmations)
        consumedBacktracks = @($ConsumedBacktracks)
        nextStageIndex = $NextStageIndex
        nextStageKey = $NextStageKey
        complete = $Complete
        requiredCount = $RequiredCount
        acceptedCount = $AcceptedCount
    }
}

function Get-EvolutionStageEventProjection($Contract, $Events, [string]$ChangeId, [string]$FlowId) {
    if ($null -eq $Events) { $Events = @() }
    $schemaVersion = [int](Get-EvolutionProperty $Contract 'schemaVersion' 1)
    $contractStages = @($Contract.workflow.stages)
    $requiredCount = @($contractStages | Where-Object requiredForDone).Count
    if ($schemaVersion -eq 1) {
        $accepted = @($Events | Where-Object { [string]$_.event -eq 'stage-accepted' })
        $lastIndex = -1
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $active = [Collections.Generic.List[object]]::new()
        foreach ($event in $accepted) {
            $key = [string]$event.stageKey
            $expectedIndex = [array]::IndexOf(@($contractStages.key), $key)
            $reason = $null
            if ($expectedIndex -lt 0) { $reason = "unknown-stage-event:$key" }
            elseif (-not $seen.Add($key)) { $reason = "duplicate-stage-event:$key" }
            elseif ([int](Get-EvolutionProperty $event 'stageIndex' -1) -ne $expectedIndex) { $reason = "stage-order-mismatch:$key" }
            elseif ($expectedIndex -le $lastIndex) { $reason = "non-monotonic-stage-event:$key" }
            elseif ([string]$event.changeId -ne $ChangeId -or [string]$event.flowId -ne $FlowId) { $reason = "stage-identity-mismatch:$key" }
            elseif ([string]$event.contractSha256 -ne [string]$Contract.canonicalSha256) { $reason = "stage-contract-mismatch:$key" }
            if ($reason) {
                return New-EvolutionStageEventProjectionResult $schemaVersion $false $reason 0 @($active) @() @() ($lastIndex + 1) $null $false $requiredCount $accepted.Count
            }
            $active.Add([pscustomobject][ordered]@{
                stageIndex=$expectedIndex;stageKey=$key;revisionEpoch=0
                confirmationSha256=Get-EvolutionObjectSha256 ([pscustomobject][ordered]@{
                    changeId=$ChangeId;flowId=$FlowId;contractSha256=[string]$Contract.canonicalSha256
                    revisionEpoch=0;stageIndex=$expectedIndex;stageKey=$key
                })
            })
            $lastIndex = $expectedIndex
        }
        $complete = @($contractStages | Where-Object { [bool]$_.requiredForDone -and -not $seen.Contains([string]$_.key) }).Count -eq 0
        $nextIndex = $lastIndex + 1
        $nextKey = if ($nextIndex -lt $contractStages.Count) { [string]$contractStages[$nextIndex].key } else { $null }
        return New-EvolutionStageEventProjectionResult $schemaVersion $true $null 0 @($active) @() @() $nextIndex $nextKey $complete $requiredCount $accepted.Count
    }
    if ($schemaVersion -ne 2 -or [string]$Contract.adapterProtocol -ne $script:MatrixEvolutionBackAdapterProtocol) {
        return New-EvolutionStageEventProjectionResult $schemaVersion $false 'unsupported-event-protocol' 0 @() @() @() 0 $(if($contractStages.Count){[string]$contractStages[0].key}else{$null}) $false $requiredCount 0
    }

    $active = [ordered]@{}
    $superseded = [Collections.Generic.List[object]]::new()
    $consumedBacktracks = [Collections.Generic.List[object]]::new()
    $acceptedIdentities = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $receiptDigests = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $revisionEpoch = 0
    $cursorIndex = -1
    $acceptedCount = 0

    foreach ($event in @($Events)) {
        $eventName = [string](Get-EvolutionProperty $event 'event' '')
        if ($eventName -in @('blocked','stage-blocked','checker-blocked','diagnostic-blocked')) { continue }
        $failure = $null
        if ($eventName -notin @('stage-accepted','backtrack-consumed')) { $failure = "unknown-stage-event-type:$eventName" }
        elseif ([string](Get-EvolutionProperty $event 'changeId' '') -ne $ChangeId -or [string](Get-EvolutionProperty $event 'flowId' '') -ne $FlowId) { $failure = "stage-identity-mismatch:$eventName" }
        elseif ([string](Get-EvolutionProperty $event 'contractSha256' '') -ne [string]$Contract.canonicalSha256) { $failure = "stage-contract-mismatch:$eventName" }
        if ($failure) {
            $nextIndex = $cursorIndex + 1
            $nextKey = if ($nextIndex -lt $contractStages.Count) { [string]$contractStages[$nextIndex].key } else { $null }
            return New-EvolutionStageEventProjectionResult $schemaVersion $false $failure $revisionEpoch @($active.Values) @($superseded) @($consumedBacktracks) $nextIndex $nextKey $false $requiredCount $acceptedCount
        }

        if ($eventName -eq 'stage-accepted') {
            $eventEpoch = 0
            if (-not [int]::TryParse([string](Get-EvolutionProperty $event 'revisionEpoch' ''), [ref]$eventEpoch) -or $eventEpoch -lt 0) {
                $failure = 'invalid-stage-revision-epoch'
            }
            $key = [string](Get-EvolutionProperty $event 'stageKey' '')
            $stageIndex = [array]::IndexOf(@($contractStages.key), $key)
            $declaredIndex = -1
            $null = [int]::TryParse([string](Get-EvolutionProperty $event 'stageIndex' '-1'), [ref]$declaredIndex)
            $acceptIdentity = "$eventEpoch`0$key"
            if (-not $failure -and $stageIndex -lt 0) { $failure = "unknown-stage-event:$key" }
            elseif (-not $failure -and $acceptedIdentities.Contains($acceptIdentity)) { $failure = "duplicate-stage-event:$key@$eventEpoch" }
            elseif (-not $failure -and $eventEpoch -ne $revisionEpoch) { $failure = "stage-revision-mismatch:$key" }
            elseif (-not $failure -and $declaredIndex -ne $stageIndex) { $failure = "stage-order-mismatch:$key" }
            elseif (-not $failure -and $stageIndex -le $cursorIndex) { $failure = "non-monotonic-stage-event:$key" }
            elseif (-not $failure -and $stageIndex -gt ($cursorIndex + 1)) {
                foreach ($skipped in $contractStages[($cursorIndex + 1)..($stageIndex - 1)]) {
                    if ([bool]$skipped.requiredForDone) {
                        $failure = "missing-required-stage-before:$key"
                        break
                    }
                }
            }
            if ($failure) {
                $nextIndex = $cursorIndex + 1
                $nextKey = if ($nextIndex -lt $contractStages.Count) { [string]$contractStages[$nextIndex].key } else { $null }
                return New-EvolutionStageEventProjectionResult $schemaVersion $false $failure $revisionEpoch @($active.Values) @($superseded) @($consumedBacktracks) $nextIndex $nextKey $false $requiredCount $acceptedCount
            }
            $evidenceSha256 = [string](Get-EvolutionProperty $event 'evidenceSha256' '')
            if ($evidenceSha256 -notmatch '^[a-f0-9]{64}$') {
                return New-EvolutionStageEventProjectionResult $schemaVersion $false "invalid-stage-evidence-digest:$key" $revisionEpoch @($active.Values) @($superseded) @($consumedBacktracks) ($cursorIndex + 1) $key $false $requiredCount $acceptedCount
            }
            $receiptSha256 = [string](Get-EvolutionProperty $event 'focusedVerificationReceiptSha256' '')
            if ($receiptSha256 -and $receiptSha256 -notmatch '^[a-f0-9]{64}$') {
                return New-EvolutionStageEventProjectionResult $schemaVersion $false "invalid-focused-verification-receipt-digest:$key" $revisionEpoch @($active.Values) @($superseded) @($consumedBacktracks) ($cursorIndex + 1) $key $false $requiredCount $acceptedCount
            }
            $confirmationPayload = [ordered]@{
                changeId=$ChangeId;flowId=$FlowId;contractSha256=[string]$Contract.canonicalSha256
                revisionEpoch=$revisionEpoch;stageIndex=$stageIndex;stageKey=$key
                evidenceSha256=$(if($evidenceSha256){$evidenceSha256}else{$null})
            }
            if ($receiptSha256) { $confirmationPayload.focusedVerificationReceiptSha256 = $receiptSha256 }
            $confirmation = [ordered]@{
                stageIndex=$stageIndex;stageKey=$key;revisionEpoch=$revisionEpoch
                evidenceSha256=$(if($evidenceSha256){$evidenceSha256}else{$null})
                confirmationSha256=Get-EvolutionObjectSha256 ([pscustomobject]$confirmationPayload)
            }
            if ($receiptSha256) { $confirmation.focusedVerificationReceiptSha256 = $receiptSha256 }
            $active[$key] = [pscustomobject]$confirmation
            $null = $acceptedIdentities.Add($acceptIdentity)
            $acceptedCount++
            $cursorIndex = $stageIndex
            continue
        }

        $receiptIdentity = [string](Get-EvolutionProperty $event 'receiptIdentity' (Get-EvolutionProperty $event 'backReceiptIdentity' (Get-EvolutionProperty $event 'backtrackId' '')))
        $fromStageKey = [string](Get-EvolutionProperty $event 'fromStageKey' (Get-EvolutionProperty $event 'backFromStageKey' ''))
        $targetStageKey = [string](Get-EvolutionProperty $event 'targetStageKey' (Get-EvolutionProperty $event 'backToStageKey' ''))
        $invalidatedStageKeys = @((Get-EvolutionProperty $event 'invalidatedStageKeys' @()) | ForEach-Object { [string]$_ })
        $backEpoch = 0
        $validEpoch = [int]::TryParse([string](Get-EvolutionProperty $event 'revisionEpoch' ''), [ref]$backEpoch) -and $backEpoch -ge 1
        $failureKindValue = Get-EvolutionProperty $event 'failureKind' $null
        $failureKind = if ($null -eq $failureKindValue) { $null } else { [string]$failureKindValue }
        $semanticBacktrack = [pscustomobject][ordered]@{
            receiptIdentity=$receiptIdentity;revisionEpoch=$backEpoch;fromStageKey=$fromStageKey;targetStageKey=$targetStageKey
            invalidatedStageKeys=@($invalidatedStageKeys);failureKind=$failureKind
            changeId=$ChangeId;flowId=$FlowId;contractSha256=[string]$Contract.canonicalSha256
        }
        $receiptDigest = Get-EvolutionObjectSha256 $semanticBacktrack
        if ($receiptIdentity -and $receiptDigests.ContainsKey($receiptIdentity)) {
            if ($receiptDigests[$receiptIdentity] -ne $receiptDigest) {
                $failure = "backtrack-id-conflict:$receiptIdentity"
            }
            if (-not $failure) { continue }
        }
        elseif ([string]::IsNullOrWhiteSpace($receiptIdentity)) { $failure = 'missing-backtrack-receipt-identity' }
        elseif (-not $validEpoch -or $backEpoch -ne ($revisionEpoch + 1)) { $failure = 'backtrack-revision-mismatch' }
        $fromIndex = [array]::IndexOf(@($contractStages.key), $fromStageKey)
        $targetIndex = [array]::IndexOf(@($contractStages.key), $targetStageKey)
        if (-not $failure -and $fromIndex -lt 0) { $failure = "unknown-backtrack-from-stage:$fromStageKey" }
        if (-not $failure -and $fromIndex -ne ($cursorIndex + 1)) { $failure = "backtrack-from-stage-mismatch:$fromStageKey" }
        if (-not $failure -and $targetIndex -lt 0) { $failure = "unknown-backtrack-stage:$targetStageKey" }
        $expectedSuffix = if ($targetIndex -ge 0) { @($contractStages[$targetIndex..($contractStages.Count - 1)].key) } else { @() }
        if (-not $failure -and (ConvertTo-EvolutionCanonicalJson @($invalidatedStageKeys)) -ne (ConvertTo-EvolutionCanonicalJson @($expectedSuffix))) {
            $failure = "backtrack-invalidation-mismatch:$targetStageKey"
        }
        if (-not $failure -and $targetIndex -gt $cursorIndex) { $failure = "backtrack-target-not-earlier:$targetStageKey" }
        if ($failure) {
            $nextIndex = $cursorIndex + 1
            $nextKey = if ($nextIndex -lt $contractStages.Count) { [string]$contractStages[$nextIndex].key } else { $null }
            return New-EvolutionStageEventProjectionResult $schemaVersion $false $failure $revisionEpoch @($active.Values) @($superseded) @($consumedBacktracks) $nextIndex $nextKey $false $requiredCount $acceptedCount
        }
        foreach ($stage in @($contractStages | Where-Object { [int]([array]::IndexOf(@($contractStages.key), [string]$_.key)) -ge $targetIndex })) {
            $stageKey = [string]$stage.key
            if (-not $active.Contains($stageKey)) { continue }
            $prior = $active[$stageKey]
            $supersededRecord = [ordered]@{
                stageIndex=[int]$prior.stageIndex;stageKey=$stageKey;revisionEpoch=[int]$prior.revisionEpoch
                evidenceSha256=$prior.evidenceSha256;confirmationSha256=[string]$prior.confirmationSha256
                supersededAtRevisionEpoch=$backEpoch;receiptIdentity=$receiptIdentity;failureKind=$failureKind
            }
            $priorReceiptSha256 = [string](Get-EvolutionProperty $prior 'focusedVerificationReceiptSha256' '')
            if ($priorReceiptSha256) { $supersededRecord.focusedVerificationReceiptSha256 = $priorReceiptSha256 }
            $superseded.Add([pscustomobject]$supersededRecord)
            $active.Remove($stageKey)
        }
        $receiptDigests[$receiptIdentity] = $receiptDigest
        $consumedBacktracks.Add([pscustomobject][ordered]@{
            receiptIdentity=$receiptIdentity;revisionEpoch=$backEpoch;fromStageKey=$fromStageKey;targetStageKey=$targetStageKey
            invalidatedStageKeys=@($invalidatedStageKeys);failureKind=$failureKind;receiptSha256=$receiptDigest
        })
        $revisionEpoch = $backEpoch
        $cursorIndex = $targetIndex - 1
    }

    $activeValues = @($contractStages | ForEach-Object { if ($active.Contains([string]$_.key)) { $active[[string]$_.key] } })
    $activeKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($confirmation in $activeValues) { $null = $activeKeys.Add([string]$confirmation.stageKey) }
    $complete = @($contractStages | Where-Object { [bool]$_.requiredForDone -and -not $activeKeys.Contains([string]$_.key) }).Count -eq 0
    $nextIndex = $cursorIndex + 1
    $nextKey = if ($nextIndex -lt $contractStages.Count) { [string]$contractStages[$nextIndex].key } else { $null }
    New-EvolutionStageEventProjectionResult $schemaVersion $true $null $revisionEpoch @($activeValues) @($superseded) @($consumedBacktracks) $nextIndex $nextKey $complete $requiredCount $acceptedCount
}

function Test-EvolutionStageEvents($Contract, $Events, [string]$ChangeId, [string]$FlowId) {
    if ([int](Get-EvolutionProperty $Contract 'schemaVersion' 1) -eq 2) {
        $projection = Get-EvolutionStageEventProjection $Contract $Events $ChangeId $FlowId
        if (-not $projection.ok) { return [pscustomobject]@{ok=$false;reason=[string]$projection.reason} }
        $activeKeys = @($projection.activeConfirmations.stageKey)
        foreach ($stage in @($Contract.workflow.stages)) {
            if ([bool]$stage.requiredForDone -and [string]$stage.key -notin $activeKeys) {
                return [pscustomobject]@{ok=$false;reason="missing-required-stage-event:$($stage.key)"}
            }
        }
        $gateProof = Test-EvolutionPositiveGateProof $Contract $projection
        if (-not [bool]$gateProof.ok) { return [pscustomobject]@{ok=$false;reason=[string]$gateProof.reason} }
        return [pscustomobject]@{
            ok=$true;requiredCount=[int]$projection.requiredCount;acceptedCount=[int]$projection.acceptedCount
            revisionEpoch=[int]$projection.revisionEpoch;activeCount=@($projection.activeConfirmations).Count
            supersededCount=@($projection.supersededConfirmations).Count
        }
    }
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
    if ([int](Get-EvolutionProperty $Contract 'schemaVersion' 1) -eq 2) {
        $projection = Get-EvolutionStageEventProjection $Contract $Events $ChangeId $FlowId
        if (-not $projection.ok) { throw "Cannot complete workflow: $($projection.reason)" }
        if (-not $projection.complete) {
            foreach ($stage in @($Contract.workflow.stages)) {
                if ([bool]$stage.requiredForDone -and [string]$stage.key -notin @($projection.activeConfirmations.stageKey)) {
                    throw "Cannot complete workflow: missing-required-stage-event:$($stage.key)"
                }
            }
            throw 'Cannot complete workflow: final active stage confirmations are incomplete.'
        }
        $gateProof = Test-EvolutionPositiveGateProof $Contract $projection
        if (-not [bool]$gateProof.ok) { throw "Cannot complete workflow: $($gateProof.reason)" }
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
        foreach ($confirmation in @($projection.activeConfirmations)) {
            $stage = @($Contract.workflow.stages)[[int]$confirmation.stageIndex]
            if (-not [bool]$stage.requiredForDone) { continue }
            $record = Get-EvolutionProperty (Get-EvolutionProperty $ArchivedState 'stages') ([string]$confirmation.stageKey)
            if (-not [bool](Get-EvolutionProperty $record 'confirmed' $false)) {
                throw "Cannot complete workflow: archived final active stage is not confirmed: $($confirmation.stageKey)"
            }
        }
        $activeProjection = @($projection.activeConfirmations | ForEach-Object {
            $record = [ordered]@{
                stageIndex=[int]$_.stageIndex;stageKey=[string]$_.stageKey;revisionEpoch=[int]$_.revisionEpoch
                evidenceSha256=$_.evidenceSha256;confirmationSha256=[string]$_.confirmationSha256
            }
            $receiptSha256 = [string](Get-EvolutionProperty $_ 'focusedVerificationReceiptSha256' '')
            if ($receiptSha256) { $record.focusedVerificationReceiptSha256 = $receiptSha256 }
            [pscustomobject]$record
        })
        $activeProjectionSha256 = Get-EvolutionObjectSha256 @($activeProjection)
        return [pscustomobject][ordered]@{
            schemaVersion = 2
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
            requiredStageCount = [int]$projection.requiredCount
            acceptedEventCount = [int]$projection.acceptedCount
            revisionEpoch = [int]$projection.revisionEpoch
            activeConfirmations = @($activeProjection)
            activeProjectionSha256 = $activeProjectionSha256
            supersededConfirmationCount = @($projection.supersededConfirmations).Count
            archivePath = $ArchivePath
            doneReceipt = $DoneReceipt
            completedAtUtc = [DateTime]::UtcNow.ToString('o')
        }
    }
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
