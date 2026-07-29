[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$SelfTest
)

. (Join-Path $PSScriptRoot 'harness-lib.ps1')

function Assert-NoPlaceholders([string]$Text,[string]$Name){if($Text-match'\{\{[^}]+\}\}'){throw "$Name contains an unresolved placeholder: $($Matches[0])"}}

function Invoke-SelfTest {
    Assert-NoPlaceholders 'ready' 'sample'
    try{Assert-NoPlaceholders '{{TASK_PATH}}' 'sample';throw 'Placeholder gate did not fail.'}catch{if($_.Exception.Message-notmatch'unresolved placeholder'){throw}}
    'preflight self-test passed'
}

if($SelfTest){Invoke-SelfTest;exit 0}
$Root=[IO.Path]::GetFullPath($Root)
$experiment=Read-JsonFile (Join-Path $Root 'experiment.json')
$preparation=Read-JsonFile (Join-Path $Root 'state\preparation.json')
$hashes=Read-JsonFile (Join-Path $Root 'state\input-hashes.json')
if(-not$hashes.allCopiesMatch){throw 'Frozen input copies do not match their pinned sources.'}
if([string]$experiment.model-ne'gpt-5.6-terra'-or[string]$experiment.reasoningEffort-ne'high'-or[string]$experiment.subagentModel-ne'gpt-5.6-terra'-or[string]$experiment.subagentReasoningEffort-ne'high'-or[string]$experiment.operatorModel-ne'gpt-5.6-terra'-or[string]$experiment.operatorReasoningEffort-ne'high'){throw 'All candidate/operator/reviewer models must be gpt-5.6-terra/high.'}
$pairs=@(Get-SnapshotPairs $experiment);$workspaces=@((1..3|ForEach-Object{"specgen-r$_"})+@($pairs.id));if(@($workspaces|Sort-Object -Unique).Count-ne 9){throw 'Workspace identifiers are not nine-way unique.'}
$commonDirs=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase);$rows=@()
foreach($name in $workspaces){
    $worktree=Join-Path $Root "runs\worktrees\$name";$base=Join-Path $Root "state\run-bases\$name";$candidateHome=Join-Path $Root "state\codex-homes\$name\candidate";$operatorHome=Join-Path $Root "state\codex-homes\$name\operator"
    $head=Assert-FrozenGit $worktree ([string]$preparation.baselineRootCommit);Assert-FrozenGit $base ([string]$preparation.baselineRootCommit)|Out-Null
    $common=([string](Invoke-Git $worktree rev-parse --path-format=absolute --git-common-dir)).Trim();if(-not$commonDirs.Add($common)){throw "$name shares a Git common directory."}
    foreach($codexHomePath in @($candidateHome,$operatorHome)){$previous=$env:CODEX_HOME;try{$env:CODEX_HOME=$codexHomePath;$plugins=(& codex plugin list --json 2>&1|Out-String)|ConvertFrom-Json;if($LASTEXITCODE-ne 0-or@($plugins.installed).Count){throw "$name is not plugin-free."}}finally{$env:CODEX_HOME=$previous}}
    $skills=Join-Path $worktree '.experiment-skills';$visible=@(if(Test-Path $skills){Get-ChildItem $skills -Directory|Select-Object -ExpandProperty Name})
    if($name-like'specgen-*'){if(($visible-join',')-ne'brainstorming'){throw "$name must expose only brainstorming."}}elseif($visible.Count){throw "$name exposes a skill before review."}
    if(-not(Test-Path (Join-Path $worktree '.experiment-spec\task.md'))){throw "$name lacks its frozen task copy."}
    $rows+=[pscustomobject]@{workspace=$name;head=$head;commits=1;remotes=0;privateCommonDir=$true;visibleSkills=$visible;pluginFree=$true}
}
foreach($property in $experiment.phasePrompts.PSObject.Properties){$path=Resolve-RootPath $Root ([string]$property.Value);Assert-NoPlaceholders ((Get-Content -Raw $path)-replace'\{\{(?:TASK_PATH|BRAINSTORMING_SKILL_PATH|APPROVED_SPEC_PATH|CODE_REVIEW_SKILL_PATH|CODE_REVIEWER_TEMPLATE_PATH|REVIEW_REQUIREMENTS_PATH|REVIEW_RESULT)\}\}','resolved') $property.Name}
$catalog=(& codex debug models --bundled 2>&1)-join"`n";if($LASTEXITCODE-ne 0-or$catalog-notmatch[regex]::Escape([string]$experiment.model)){throw 'Configured model is absent from the local catalog.'}
Write-JsonAtomic (Join-Path $Root 'state\preflight.json') ([ordered]@{schemaVersion=1;checkedAtUtc=[DateTime]::UtcNow.ToString('o');model=$experiment.model;reasoningEffort=$experiment.reasoningEffort;network='disabled';gitHistoryCommits=1;gitRemotes=0;workspaces=$rows})
$rows|Format-Table -AutoSize
'Preflight passed without starting a model run.'
