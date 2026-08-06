Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ('workflow-arena-opencode-'+[guid]::NewGuid().ToString('n'));[IO.Directory]::CreateDirectory($root)|Out-Null
try{
    $fixture=Join-Path $root 'events.jsonl'
    @(
        '{"type":"step_start","sessionID":"ses_fixture","part":{"type":"step-start"}}',
        '{"type":"tool_use","sessionID":"ses_fixture","part":{"id":"tool_1","tool":"skill","state":{"status":"completed","input":{"name":"using-superpowers"}}}}',
        '{"type":"text","sessionID":"ses_fixture","part":{"text":"IMPLEMENTATION_COMPLETE"}}',
        '{"type":"step_finish","sessionID":"ses_fixture","part":{"type":"step-finish","reason":"stop","tokens":{"input":100,"output":20,"reasoning":10,"cache":{"read":40}}}}'
    )|Set-Content -LiteralPath $fixture -Encoding utf8NoBOM
    $summary=Get-OpenCodeEvents @($fixture)
    if($summary.sessionId-ne 'ses_fixture'-or $summary.finalMessage-ne 'IMPLEMENTATION_COMPLETE'-or $summary.inputTokens-ne 100-or $summary.cachedInputTokens-ne 40-or $summary.outputTokens-ne 20-or $summary.reasoningTokens-ne 10-or $summary.totalTokens-ne 170-or $summary.toolCalls-ne 1-or 'using-superpowers'-notin @($summary.skills)){throw 'OpenCode event parser self-test failed.'}
    $fingerprintRoot=Join-Path $root 'fingerprint'
    [IO.Directory]::CreateDirectory($fingerprintRoot)|Out-Null
    Write-Utf8 (Join-Path $fingerprintRoot 'a.txt') 'one'
    $firstFingerprint=Get-DirectoryFingerprint $fingerprintRoot
    if($firstFingerprint-ne (Get-DirectoryFingerprint $fingerprintRoot)){throw 'Directory fingerprint is not deterministic.'}
    Write-Utf8 (Join-Path $fingerprintRoot 'a.txt') 'two'
    if($firstFingerprint-eq (Get-DirectoryFingerprint $fingerprintRoot)){throw 'Directory fingerprint did not detect content drift.'}
    $stableFingerprint=Get-DirectoryFingerprint $fingerprintRoot @('.gitignore','node_modules/')
    Write-Utf8 (Join-Path $fingerprintRoot '.gitignore') "runtime metadata`n"
    Write-Utf8 (Join-Path $fingerprintRoot 'node_modules\runtime.txt') "runtime dependency`n"
    if($stableFingerprint-ne(Get-DirectoryFingerprint $fingerprintRoot @('.gitignore','node_modules/'))){throw 'Excluded runtime metadata changed the capability fingerprint.'}

    $diffRoot = Join-Path $root 'product-diff'
    [IO.Directory]::CreateDirectory((Join-Path $diffRoot 'src')) | Out-Null
    & git -C $diffRoot init --quiet
    & git -C $diffRoot config user.name 'Workflow Arena Selftest'
    & git -C $diffRoot config user.email 'workflow-arena-selftest@example.invalid'
    Write-Utf8 (Join-Path $diffRoot 'src\tracked.txt') "before`n"
    & git -C $diffRoot add --all
    & git -C $diffRoot commit --quiet -m baseline
    $baselineCommit = (& git -C $diffRoot rev-parse HEAD | Out-String).Trim()
    Write-Utf8 (Join-Path $diffRoot 'src\tracked.txt') "after`n"
    Write-Utf8 (Join-Path $diffRoot 'src\new-module.txt') "new`n"
    Write-Utf8 (Join-Path $diffRoot 'new-top-level.txt') "top`n"
    Write-Utf8 (Join-Path $diffRoot '.superpowers\plan.md') "private`n"
    Write-Utf8 (Join-Path $diffRoot 'docs\superpowers\design.md') "private`n"
    $productDiff = @(Get-OpenCodeProductDiffLines $diffRoot $baselineCommit) -join "`n"
    foreach ($expected in @('src/tracked.txt', 'src/new-module.txt', 'new-top-level.txt')) {
        if ($productDiff -notmatch [regex]::Escape($expected)) { throw "Product diff omitted: $expected" }
    }
    foreach ($excluded in @('.superpowers/plan.md', 'docs/superpowers/design.md')) {
        if ($productDiff -match [regex]::Escape($excluded)) { throw "Product diff leaked treatment artifact: $excluded" }
    }
    Write-Utf8 (Join-Path $diffRoot 'matspec\specs\spec.md') "# Final specification`n"
    $adoptionContext=[pscustomobject]@{
        experiment=[pscustomobject]@{capability=[pscustomobject]@{treatment='fixture'}}
        capability=[pscustomobject]@{treatments=[pscustomobject]@{
            fixture=[pscustomobject]@{opencode=[pscustomobject]@{
                adoption=[pscustomobject]@{type='fixture';requiredArtifacts=@('matspec/specs/spec.md')}
                productDiffExcludes=@('matspec/')
            }}
        }}
        task=[pscustomobject]@{baseline=[pscustomobject]@{commit=$baselineCommit}}
    }
    $adoption=Get-OpenCodeTreatmentAdoption $adoptionContext ([pscustomobject]@{treatment='fixture'}) ([pscustomobject]@{worktree=$diffRoot}) ([pscustomobject]@{skills=@()})
    if(-not$adoption.complete-or$adoption.missingArtifacts.Count-ne0-or-not$adoption.productImplementation){
        throw 'Windows capability artifact paths or product implementation evidence were misclassified.'
    }
    & (Join-Path $PSScriptRoot 'run.ps1') -SelfTest
    'OpenCode engine self-test passed.'
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
