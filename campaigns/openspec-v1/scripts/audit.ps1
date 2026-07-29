[CmdletBinding()]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
$config = Get-Content -Raw -LiteralPath (Join-Path $Root 'experiment.json') | ConvertFrom-Json
$expected = @('openspec-apply-change','openspec-propose')
$rows = foreach ($run in @($config.runIds)) {
    $runRoot = Join-Path $Root "runs\$run"
    $commands = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'commands.log')
    $loaded = @(
        [regex]::Matches($commands, '(?i)[.]codex[\\/]+skills[\\/]+(openspec-[^\\/"''` ]+)[\\/]+SKILL[.]md') |
            ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } |
            Sort-Object -Unique
    )
    $missing = @($expected | Where-Object { $_ -notin $loaded })
    $forbidden = @($loaded | Where-Object { $_ -notin $expected })
    $cliCalls = @([regex]::Matches($commands, '(?im)\bopenspec\s+(?:status|instructions|validate|show|list|new)\b')).Count

    $artifactRoot = Join-Path $runRoot 'openspec-artifacts'
    $requiredArtifacts = @('proposal.md','tasks.md')
    $missingArtifacts = @($requiredArtifacts | Where-Object { -not (Test-Path -LiteralPath (Join-Path $artifactRoot $_) -PathType Leaf) })
    $deltaSpecs = @(Get-ChildItem -LiteralPath (Join-Path $artifactRoot 'specs') -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue)
    if ($deltaSpecs.Count -eq 0) { $missingArtifacts += 'specs/**/*.md' }
    $incompleteTasks = 0
    if (Test-Path -LiteralPath (Join-Path $artifactRoot 'tasks.md') -PathType Leaf) {
        $incompleteTasks = @([regex]::Matches((Get-Content -Raw -LiteralPath (Join-Path $artifactRoot 'tasks.md')), '(?m)^\s*- \[ \]')).Count
    }
    $validationLog = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'openspec-validation-final.log')
    $strictValidationPassed = $validationLog -match '(?m)^EXIT_CODE:\s*0\s*$'
    $diff = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'product-code.diff')
    if ($diff -match '(?i)openspec|[.]codex') { throw "Treatment leak in product diff for $run." }

    $adopted = $missing.Count -eq 0 -and $forbidden.Count -eq 0 -and $cliCalls -gt 0 -and
        $missingArtifacts.Count -eq 0 -and $incompleteTasks -eq 0 -and $strictValidationPassed
    [ordered]@{
        runId=$run;expected=$expected;loaded=$loaded;missing=$missing;forbidden=$forbidden;cliCalls=$cliCalls
        missingArtifacts=$missingArtifacts;deltaSpecCount=$deltaSpecs.Count;incompleteTasks=$incompleteTasks
        strictValidationPassed=$strictValidationPassed;adopted=$adopted
    }
}
$result = [ordered]@{
    schemaVersion=1;auditedAtUtc=[DateTime]::UtcNow.ToString('o')
    allAdopted=(@($rows | Where-Object { -not $_.adopted }).Count -eq 0);rows=$rows
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Root 'reports\treatment-audit.json') -Encoding utf8NoBOM
$rows | Format-Table -AutoSize
if (-not $result.allAdopted) { throw 'OpenSpec treatment adoption audit failed.' }
