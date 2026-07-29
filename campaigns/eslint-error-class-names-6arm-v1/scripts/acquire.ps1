[CmdletBinding()]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Root = [IO.Path]::GetFullPath($Root)
$workspace = [IO.Path]::GetFullPath((Join-Path $Root '..\..'))
$source = Join-Path $workspace 'candidates\eslint'
$oracle = Join-Path $workspace 'candidates\eslint-oracle'
$evidence = Join-Path $Root 'ground-truth\evidence'
$reference = Join-Path $Root 'ground-truth\reference'
$baseline = Join-Path $Root 'fixtures\eslint-baseline'
$taskPack = Join-Path $workspace 'packs\tasks\eslint-preserve-caught-error\task.json'
$baselineSource = 'c30d80801ca561bdf65c6c3eba4ee57dced278cf'
$oracleCommit = 'cf2a9bf2d982642f760370c15f1196f4658f4e27'
$utf8 = [Text.UTF8Encoding]::new($false)

function Write-Text([string]$Path, [string]$Text) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Text + $(if ($Text.EndsWith("`n")) { '' } else { "`n" }), $utf8)
}

if ((& git -C $source rev-parse HEAD).Trim() -ne $baselineSource) { throw 'Source checkout is not on the frozen baseline.' }
[IO.Directory]::CreateDirectory($evidence) | Out-Null
Write-Text (Join-Path $evidence 'issue-20428.json') ((& gh issue view 20428 --repo eslint/eslint --json number,title,body,author,state,createdAt,closedAt,comments,url 2>&1) -join "`n")
Write-Text (Join-Path $evidence 'pr-21032.json') ((& gh pr view 21032 --repo eslint/eslint --json number,title,body,author,state,createdAt,mergedAt,baseRefOid,headRefOid,mergeCommit,files,reviews,comments,url 2>&1) -join "`n")
Write-Text (Join-Path $evidence 'pr-21032-review-comments.json') ((& gh api --paginate repos/eslint/eslint/pulls/21032/comments 2>&1) -join "`n")
Write-Text (Join-Path $evidence 'oracle.diff') ((& git -C $source diff $baselineSource $oracleCommit -- 2>&1) -join "`n")
Write-Text (Join-Path $evidence 'provenance.json') (([ordered]@{
    acquiredAtUtc = [DateTime]::UtcNow.ToString('o'); repository = 'eslint/eslint'; issue = 20428; pullRequest = 21032
    baselineCommit = $baselineSource; oracleCommit = $oracleCommit
} | ConvertTo-Json -Depth 4))

if (-not (Test-Path -LiteralPath $reference)) {
    & robocopy $oracle $reference /E /XD .git node_modules /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -gt 7) { throw "Could not copy oracle reference: robocopy $LASTEXITCODE" }
}

if (-not (Test-Path -LiteralPath $baseline)) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $baseline)) | Out-Null
    & git -c core.autocrlf=false clone --no-hardlinks --quiet $source $baseline
    if ($LASTEXITCODE -ne 0) { throw 'Could not clone baseline source.' }
    & git -C $baseline checkout --detach $baselineSource | Out-Null
    $gitDir = Join-Path $baseline '.git'
    $resolvedGitDir = [IO.Path]::GetFullPath($gitDir)
    if (-not $resolvedGitDir.StartsWith([IO.Path]::GetFullPath($Root), [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe baseline .git target.' }
    Remove-Item -LiteralPath $resolvedGitDir -Recurse -Force
    & git -C $baseline init --quiet
    & git -C $baseline config core.autocrlf false
    & git -C $baseline add -A
    & git -C $baseline -c user.name='SDD Experiment' -c user.email='sdd-experiment@invalid.example' -c commit.gpgsign=false commit --quiet -m 'Frozen ESLint baseline'
}
$baselineHead = (& git -C $baseline rev-parse HEAD).Trim()
if ((& git -C $baseline rev-list --count HEAD).Trim() -ne '1') { throw 'Baseline exposes history.' }
if (@(& git -C $baseline remote).Count) { throw 'Baseline has remotes.' }

$task = Get-Content -Raw -LiteralPath $taskPack | ConvertFrom-Json
$task.baseline | Add-Member -NotePropertyName commit -NotePropertyValue $baselineHead -Force
Write-Text $taskPack ($task | ConvertTo-Json -Depth 12)
Write-Text (Join-Path $Root 'state\acquisition.json') (([ordered]@{
    acquiredAtUtc=[DateTime]::UtcNow.ToString('o'); baselineSourceCommit=$baselineSource; baselineRootCommit=$baselineHead
    oracleCommit=$oracleCommit; issueEvidence='ground-truth/evidence/issue-20428.json'; prEvidence='ground-truth/evidence/pr-21032.json'
    reviewEvidence='ground-truth/evidence/pr-21032-review-comments.json'; oracleDiff='ground-truth/evidence/oracle.diff'; referenceCheckout='ground-truth/reference'
} | ConvertTo-Json -Depth 4))
[pscustomobject]@{ baselineRootCommit=$baselineHead; evidence=$evidence; reference=$reference }

