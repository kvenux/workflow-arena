[CmdletBinding()]
param(
    [string]$SpecPath,
    [string]$ChangeId,
    [string]$BaseRevision,
    [switch]$LibraryOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-LeanSectionRange([string[]]$Lines,[string]$HeadingPattern) {
    $matches = @(for ($index = 0; $index -lt $Lines.Count; $index++) {
        if ($Lines[$index] -match $HeadingPattern) { $index }
    })
    if ($matches.Count -ne 1) { return $null }
    $start = [int]$matches[0]
    $end = $Lines.Count
    for ($index = $start + 1; $index -lt $Lines.Count; $index++) {
        if ($Lines[$index] -match '^ {0,3}##\s+') { $end = $index; break }
    }
    $body = if ($start + 1 -lt $end) { @($Lines[($start + 1)..($end - 1)]) } else { @() }
    [pscustomobject]@{start=$start;end=$end;body=$body}
}

function Get-LeanLabeledValue([string[]]$Lines,[string]$Label) {
    $escaped = [regex]::Escape($Label)
    $patterns = @(
        ('^\s*-\s*(?:\*\*)?' + $escaped + '(?:\*\*)?\s*[：:]\s*(.*?)\s*$')
        ('^\s*(?:\*\*)?' + $escaped + '(?:\*\*)?\s*[：:]\s*(.*?)\s*$')
        ('^\s*\|\s*(?:\*\*)?' + $escaped + '(?:\*\*)?\s*\|\s*(.*?)\s*\|\s*$')
    )
    $values = @()
    for ($index = 0; $index -lt $Lines.Count; $index++) {
        foreach ($pattern in $patterns) {
            $match = [regex]::Match($Lines[$index],$pattern)
            if (-not $match.Success) { continue }
            $value = $match.Groups[1].Value.Trim()
            if (-not $value -and $pattern -notmatch '\\\|') {
                $continuation = [Collections.Generic.List[string]]::new()
                for ($next = $index + 1; $next -lt $Lines.Count; $next++) {
                    if ([string]::IsNullOrWhiteSpace($Lines[$next])) { continue }
                    if ($Lines[$next] -notmatch '^\s{2,}\S') { break }
                    $continuation.Add($Lines[$next].Trim())
                }
                $value = ($continuation -join "`n").Trim()
            }
            $values += $value
            break
        }
    }
    if ($values.Count -ne 1) { return $null }
    [string]$values[0]
}

function Test-LeanConcreteValue([string]$Value) {
    -not [string]::IsNullOrWhiteSpace($Value) -and
        $Value -notmatch '^\s*<[^>]+>\s*$|(?i)\b(?:TBD|TODO)\b|待定|待补充'
}

function Test-LeanPublicNameSignature([string]$Value) {
    if (-not (Test-LeanConcreteValue $Value)) { return $false }
    if ($Value -notmatch '^not-product-contract\s*[：:]') { return $true }
    $reason = [regex]::Match($Value,'^not-product-contract\s*[：:]\s*(.+)$').Groups[1].Value
    Test-LeanConcreteValue $reason
}

function Get-LeanRequirementBlocks([string]$Content) {
    $lines = @($Content -split '\r?\n')
    $section = Get-LeanSectionRange $lines '^ {0,3}##\s+2\.\s+变更义务\s*$'
    if ($null -eq $section) { throw 'Lean Change Spec has no unique requirement section.' }
    $requirementLines = @($section.body)
    $headers = @()
    for ($index = 0; $index -lt $requirementLines.Count; $index++) {
        $match = [regex]::Match($requirementLines[$index],'^ {0,3}###\s+(REQ-[A-Za-z0-9][A-Za-z0-9._-]*)\s*$')
        if ($match.Success) { $headers += [pscustomobject]@{id=$match.Groups[1].Value;index=$index} }
    }
    $blocks = for ($headerIndex = 0; $headerIndex -lt $headers.Count; $headerIndex++) {
        $start = [int]$headers[$headerIndex].index + 1
        $end = if ($headerIndex + 1 -lt $headers.Count) { [int]$headers[$headerIndex + 1].index } else { $requirementLines.Count }
        [pscustomobject][ordered]@{
            id=[string]$headers[$headerIndex].id
            body=if ($start -lt $end) { @($requirementLines[$start..($end - 1)]) } else { @() }
        }
    }
    @($blocks)
}

function Assert-LeanVerificationCommandMode([string[]]$Argv,[string]$RequirementId,[int]$Index) {
    $executable = [IO.Path]::GetFileName(([string]$Argv[0]).Replace('\','/')).ToLowerInvariant()
    $arguments = @($Argv | Select-Object -Skip 1)
    $usesShellCommand =
        ($executable -in @('sh','bash','zsh','fish') -and $arguments.Count -gt 0 -and $arguments[0] -eq '-c') -or
        ($executable -in @('cmd','cmd.exe') -and $arguments.Count -gt 0 -and $arguments[0] -eq '/c') -or
        ($executable -in @('powershell','powershell.exe','pwsh','pwsh.exe') -and
            @($arguments | Where-Object { $_ -in @('-c','-command','-encodedcommand','-enc') }).Count -gt 0)
    if ($usesShellCommand) { throw "$RequirementId verification $Index uses a forbidden shell command-string mode." }
}

function Get-LeanSafeRelativePath([string]$Path) {
    $value = $Path.Replace('\','/').Trim()
    if (-not $value -or [IO.Path]::IsPathRooted($value) -or @($value -split '/' | Where-Object { $_ -in @('','..') }).Count) {
        throw "Unsafe Lean relative path: $Path"
    }
    $value
}

function ConvertFrom-LeanVerificationJson([string]$Json,[string]$RequirementId,[int]$Index) {
    try { $declaration = $Json | ConvertFrom-Json -ErrorAction Stop }
    catch { throw "$RequirementId verification $Index is not valid JSON: $($_.Exception.Message)" }
    if ($null -eq $declaration -or $declaration -is [Array] -or $declaration -is [string] -or $declaration -is [ValueType]) {
        throw "$RequirementId verification $Index must be a JSON object."
    }
    $required = @('category','argv','env','cwd','timeoutSeconds')
    $names = @($declaration.PSObject.Properties.Name)
    $missing = @($required | Where-Object { $_ -notin $names })
    $extra = @($names | Where-Object { $_ -notin $required })
    if ($missing.Count -or $extra.Count) {
        throw "$RequirementId verification $Index must contain exactly category, argv, env, cwd, and timeoutSeconds."
    }
    if ($declaration.category -isnot [string]) { throw "$RequirementId verification $Index category must be a string." }
    $category = [string]$declaration.category
    if (-not (Test-LeanConcreteValue $category)) { throw "$RequirementId verification $Index has an empty category." }
    if ($declaration.argv -is [string] -or $declaration.argv -isnot [Collections.IEnumerable]) {
        throw "$RequirementId verification $Index argv must be a JSON string array."
    }
    $argv = @($declaration.argv)
    if (-not $argv.Count -or @($argv | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace([string]$_) }).Count) {
        throw "$RequirementId verification $Index argv must be a non-empty JSON string array."
    }
    if ($null -eq $declaration.env -or $declaration.env -is [Array] -or $declaration.env -is [string] -or $declaration.env -is [ValueType]) {
        throw "$RequirementId verification $Index env must be a JSON object with string values."
    }
    $environment = [ordered]@{}
    foreach ($property in @($declaration.env.PSObject.Properties | Sort-Object Name -CaseSensitive)) {
        if ($property.Value -isnot [string]) { throw "$RequirementId verification $Index env values must be strings." }
        $environment[[string]$property.Name] = [string]$property.Value
    }
    if ($declaration.cwd -isnot [string]) { throw "$RequirementId verification $Index cwd must be a string." }
    $cwd = Get-LeanSafeRelativePath ([string]$declaration.cwd)
    if ($declaration.timeoutSeconds -is [string] -or $declaration.timeoutSeconds -is [bool] -or $declaration.timeoutSeconds -isnot [ValueType]) {
        throw "$RequirementId verification $Index timeoutSeconds must be a positive integer."
    }
    try { $timeoutSeconds = [int]$declaration.timeoutSeconds }
    catch { throw "$RequirementId verification $Index timeoutSeconds must be a positive integer." }
    if ($timeoutSeconds -le 0 -or [double]$declaration.timeoutSeconds -ne [double]$timeoutSeconds) {
        throw "$RequirementId verification $Index timeoutSeconds must be a positive integer."
    }
    Assert-LeanVerificationCommandMode $argv $RequirementId $Index
    [pscustomobject][ordered]@{
        requirementId=$RequirementId
        sequence=$Index
        category=$category
        argv=@($argv | ForEach-Object { [string]$_ })
        env=[pscustomobject]$environment
        cwd=$cwd
        timeoutSeconds=$timeoutSeconds
    }
}

function Get-LeanVerificationDeclarations([string]$Content) {
    $declarations = [Collections.Generic.List[object]]::new()
    foreach ($block in @(Get-LeanRequirementBlocks $Content)) {
        $verificationLines = @($block.body | Where-Object { $_ -match '^\s*-\s*验证\s*[：:]' })
        if (-not $verificationLines.Count) { throw "$($block.id) must declare at least one verification command." }
        for ($index = 0; $index -lt $verificationLines.Count; $index++) {
            $match = [regex]::Match($verificationLines[$index],'^\s*-\s*验证\s*[：:]\s*(\{.*\})\s*$')
            if (-not $match.Success) { throw "$($block.id) verification $($index + 1) must be one inline JSON object." }
            $declarations.Add((ConvertFrom-LeanVerificationJson $match.Groups[1].Value ([string]$block.id) ($index + 1)))
        }
    }
    @($declarations)
}

function Get-LeanChangeSpecFindings([string]$Content,[string]$ChangeId,[string]$BaseRevision) {
    $findings = [Collections.Generic.List[string]]::new()
    $front = [regex]::Match($Content,'(?s)\A---\s*\r?\n(?<body>.*?)\r?\n---\s*(?:\r?\n|$)')
    if (-not $front.Success) {
        $findings.Add('metadata: missing YAML front matter')
    }
    else {
        $metadataLines = @($front.Groups['body'].Value -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $metadata = [ordered]@{}
        $metadataKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($line in $metadataLines) {
            $match = [regex]::Match($line,'^\s*([A-Za-z][A-Za-z0-9]*)\s*:\s*(.+?)\s*$')
            if (-not $match.Success) { $findings.Add("metadata: invalid line '$line'"); continue }
            $key = $match.Groups[1].Value
            if (-not $metadataKeys.Add($key)) { $findings.Add("metadata: duplicate $key"); continue }
            $metadata[$key] = $match.Groups[2].Value
        }
        $unexpected = @($metadata.Keys | Where-Object { $_ -notin @('changeId','baseRevision') })
        if ($unexpected.Count) { $findings.Add("metadata: unsupported fields $($unexpected -join ', ')") }
        if (@($metadata.Keys).Count -ne 2) { $findings.Add('metadata: exactly changeId and baseRevision are required') }
        if ([string]$metadata.changeId -ne $ChangeId) { $findings.Add('metadata: changeId does not match the expected value') }
        if ([string]$metadata.baseRevision -ne $BaseRevision) { $findings.Add('metadata: baseRevision does not match the expected value') }
    }

    $lines = @($Content -split '\r?\n')
    $documentHeadings = @($lines | ForEach-Object {
        $match = [regex]::Match($_,'^ {0,3}#\s+(.+?)\s*$')
        if ($match.Success) { $match.Groups[1].Value }
    })
    if (($documentHeadings | ConvertTo-Json -Compress) -ne (@('Change Spec') | ConvertTo-Json -Compress)) {
        $findings.Add('sections: exactly one # Change Spec document heading is required')
    }
    $patterns = @(
        '^ {0,3}##\s+1\.\s+目标、范围与非目标\s*$',
        '^ {0,3}##\s+2\.\s+变更义务\s*$',
        '^ {0,3}##\s+3\.\s+必须保持不变的行为\s*$',
        '^ {0,3}##\s+4\.\s+跨义务语义\s*$',
        '^ {0,3}##\s+5\.\s+决策闭合\s*$'
    )
    $actualHeadings = @($lines | ForEach-Object {
        $match = [regex]::Match($_,'^ {0,3}##\s+(.+?)\s*$')
        if ($match.Success) { $match.Groups[1].Value }
    })
    $expectedHeadings = @('1. 目标、范围与非目标','2. 变更义务','3. 必须保持不变的行为','4. 跨义务语义','5. 决策闭合')
    if (($actualHeadings | ConvertTo-Json -Compress) -ne ($expectedHeadings | ConvertTo-Json -Compress)) {
        $findings.Add('sections: only the five fixed semantic sections are allowed')
    }
    $sections = @($patterns | ForEach-Object { Get-LeanSectionRange $lines $_ })
    if (@($sections | Where-Object { $null -eq $_ }).Count) {
        $findings.Add('sections: all five fixed semantic sections must appear exactly once')
        return @($findings)
    }
    for ($index = 1; $index -lt $sections.Count; $index++) {
        if ([int]$sections[$index].start -le [int]$sections[$index - 1].start) {
            $findings.Add('sections: semantic sections are out of order')
            break
        }
    }

    $scope = (@($sections[0].body | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n").Trim()
    if (-not $scope) { $findings.Add('scope: goal, affected scope, and non-goals must not be empty') }

    $requirementLines = @($sections[1].body)
    $headers = @()
    for ($index = 0; $index -lt $requirementLines.Count; $index++) {
        $match = [regex]::Match($requirementLines[$index],'^ {0,3}###\s+(REQ-[A-Za-z0-9][A-Za-z0-9._-]*)\s*$')
        if ($match.Success) { $headers += [pscustomobject]@{id=$match.Groups[1].Value;index=$index} }
    }
    if (-not $headers.Count) { $findings.Add('requirements: at least one REQ-* block is required') }
    $duplicates = @($headers | Group-Object id | Where-Object Count -gt 1)
    foreach ($duplicate in $duplicates) { $findings.Add("requirements: duplicate $($duplicate.Name)") }
    for ($headerIndex = 0; $headerIndex -lt $headers.Count; $headerIndex++) {
        $start = [int]$headers[$headerIndex].index + 1
        $end = if ($headerIndex + 1 -lt $headers.Count) { [int]$headers[$headerIndex + 1].index } else { $requirementLines.Count }
        $body = if ($start -lt $end) { @($requirementLines[$start..($end - 1)]) } else { @() }
        $id = [string]$headers[$headerIndex].id
        $kind = Get-LeanLabeledValue $body '变更类型'
        if ($kind -notin @('added','modified','removed')) { $findings.Add("${id}: 变更类型 must be added, modified, or removed") }
        foreach ($label in @('受影响合同表面或消费者','修改后的有效行为','端到端观测路径','可观察验收')) {
            $value = Get-LeanLabeledValue $body $label
            if (-not (Test-LeanConcreteValue $value)) { $findings.Add("${id}: missing concrete $label") }
        }
        $publicNameSignature = Get-LeanLabeledValue $body '公开名称/签名'
        if (-not (Test-LeanPublicNameSignature $publicNameSignature)) {
            $findings.Add("${id}: 公开名称/签名 must be concrete or not-product-contract with a reason")
        }
    }
    try { $null = Get-LeanVerificationDeclarations $Content }
    catch { $findings.Add("verification: $($_.Exception.Message)") }

    $preserved = (@($sections[2].body | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n").Trim()
    if (-not $preserved) { $findings.Add('preserved: section must not be empty') }
    elseif ($preserved -match '^(?i)\s*(?:无|N/A)\s*$') { $findings.Add('preserved: N/A requires a reason') }

    $shared = (@($sections[3].body | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n").Trim()
    if (-not $shared) { $findings.Add('shared-semantics: section must not be empty') }

    $closure = @($sections[4].body | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim() })
    $openDecisions = Get-LeanLabeledValue $closure '开放决策'
    $knownConflicts = Get-LeanLabeledValue $closure '已知合同冲突'
    if ($openDecisions -ne '无') {
        $findings.Add('closure: open decisions remain unconfirmed; keep the artifact but do not request final confirmation')
    }
    if ($knownConflicts -ne '无') {
        $findings.Add('closure: known contract conflicts remain unconfirmed; keep the artifact but do not request final confirmation')
    }
    @($findings)
}

function Assert-LeanChangeSpec([string]$Content,[string]$ChangeId,[string]$BaseRevision) {
    $findings = @(Get-LeanChangeSpecFindings $Content $ChangeId $BaseRevision)
    if ($findings.Count) { throw "Lean Change Spec structure is incomplete:`n- $($findings -join "`n- ")" }
    $true
}

function Assert-LeanChangeSpecArtifact($Artifact,[string]$ChangeId,[string]$BaseRevision) {
    Assert-LeanChangeSpec ([string]$Artifact.content) $ChangeId $BaseRevision
}

if ($LibraryOnly) { return }

if ([string]::IsNullOrWhiteSpace($SpecPath) -or [string]::IsNullOrWhiteSpace($ChangeId) -or [string]::IsNullOrWhiteSpace($BaseRevision)) {
    [Console]::Error.WriteLine('SpecPath, ChangeId, and BaseRevision are required.')
    exit 2
}
if (-not (Test-Path -LiteralPath $SpecPath -PathType Leaf)) {
    [Console]::Error.WriteLine("Lean Change Spec not found: $SpecPath")
    exit 2
}

$content = Get-Content -Raw -LiteralPath $SpecPath
$structureFindings = @(Get-LeanChangeSpecFindings $content $ChangeId $BaseRevision)
if ($structureFindings.Count) {
    [Console]::Error.WriteLine('Lean Change Spec structure is incomplete:')
    foreach ($finding in $structureFindings) { [Console]::Error.WriteLine("- $finding") }
    exit 1
}

[Console]::Out.WriteLine('Lean Change Spec structure is complete. Product semantics still require Operator confirmation.')
exit 0
