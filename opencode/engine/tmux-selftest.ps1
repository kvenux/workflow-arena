Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-TestTmux([string]$Namespace,[string[]]$Arguments) {
    $output=@(& tmux -L $Namespace @Arguments 2>&1)
    if($LASTEXITCODE-ne 0){throw "tmux failed: $($output -join [Environment]::NewLine)"}
    $output
}

$root=Join-Path ([IO.Path]::GetTempPath()) ('workflow-arena-tmux-'+[guid]::NewGuid().ToString('n'))
[IO.Directory]::CreateDirectory($root)|Out-Null
$namespaces=@(('arena-selftest-a-'+$PID),('arena-selftest-b-'+$PID))
try{
    foreach($namespace in $namespaces){Invoke-TestTmux $namespace @('new-session','-d','-s','candidate','--','pwsh','-NoLogo','-NoProfile')|Out-Null}
    for($index=0;$index-lt 2;$index++){
        $marker="__TMUX_NAMESPACE_$index`_$([guid]::NewGuid().ToString('n'))__"
        $buffer=Join-Path $root "buffer-$index.txt"
        [IO.File]::WriteAllText($buffer,"Write-Output '$marker'",[Text.UTF8Encoding]::new($false))
        Invoke-TestTmux $namespaces[$index] @('load-buffer',$buffer)|Out-Null
        Invoke-TestTmux $namespaces[$index] @('paste-buffer','-t','candidate')|Out-Null
        Invoke-TestTmux $namespaces[$index] @('send-keys','-t','candidate','Enter')|Out-Null
        $deadline=[DateTime]::UtcNow.AddSeconds(10);$pane=''
        do{$pane=(@(& tmux -L $namespaces[$index] capture-pane -p -t candidate 2>$null)-join "`n");if($pane-match [regex]::Escape($marker)){break};Start-Sleep -Milliseconds 100}while([DateTime]::UtcNow-lt$deadline)
        if($pane-notmatch [regex]::Escape($marker)){throw "Namespace $index did not receive its marker."}
        $otherNamespace=if($index-eq 0){$namespaces[1]}else{$namespaces[0]}
        $other=(@(& tmux -L $otherNamespace capture-pane -p -t candidate 2>$null)-join "`n")
        if($other-match [regex]::Escape($marker)){throw 'tmux namespaces shared pane or buffer state.'}
    }
    'OpenCode tmux namespace self-test passed.'
}finally{
    foreach($namespace in $namespaces){$null=& tmux -L $namespace kill-server 2>$null}
    if(Test-Path -LiteralPath $root){Remove-Item -LiteralPath $root -Recurse -Force}
}
