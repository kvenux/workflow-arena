[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$openCodeRoot=Split-Path $PSScriptRoot -Parent
. (Join-Path $openCodeRoot 'engine\lib.ps1')
$files=Get-ChildItem (Join-Path $openCodeRoot 'experiments\capability-arms') -Recurse -Filter '*.json' -File
$rows=foreach($file in $files){
    $context=Get-OpenCodeContext $file.FullName
    $run=$context.experiment.runs[0]
    $paths=Get-RunPaths $context ([string]$run.id)
    $state=if(Test-Path -LiteralPath $paths.state){Get-Content -Raw -LiteralPath $paths.state|ConvertFrom-Json}else{$null}
    $database=Join-Path $paths.candidateHome 'data\opencode\opencode.db'
    $parts=0
    if($null-eq$state-and(Test-Path -LiteralPath $database -PathType Leaf)){
        $parts=[int]((& sqlite3 -readonly $database 'select count(*) from part;' 2>$null|Out-String).Trim())
    }
    [pscustomobject]@{
        task=[string]$context.task.id;arm=[string]$run.treatment
        status=$(if($null-ne$state){[string]$state.status}elseif($parts-gt0){'running'}else{'pending'})
        parts=$parts
        questions=$(if($null-ne$state){[int]$state.interaction.questionParts}else{0})
        tokens=$(if($null-ne$state){[long]$state.usage.totalTokens}else{0L})
    }
}
[pscustomobject]@{
    generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    total=$rows.Count
    status=@($rows|Group-Object status|Sort-Object Name|ForEach-Object{[ordered]@{name=$_.Name;count=$_.Count}})
    byArm=@($rows|Group-Object arm|Sort-Object Name|ForEach-Object{[ordered]@{arm=$_.Name;status=@($_.Group|Group-Object status|ForEach-Object{"$($_.Name)=$($_.Count)"})}})
    active=@($rows|Where-Object{$_.status-eq'running'}|Sort-Object task,arm)
    completed=@($rows|Where-Object{$_.status-notin@('pending','running')}|Sort-Object task,arm)
}
