[CmdletBinding()]
param(
    [Parameter(Mandatory)][string[]]$Campaigns,
    [Parameter(Mandatory)][string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Read-ReportJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing report JSON: $Path" }
    Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
}

function ConvertTo-HtmlText($Value) {
    [Net.WebUtility]::HtmlEncode([string]$Value)
}

function Format-Number($Value, [int]$Digits = 2) {
    if ($null -eq $Value) { return '—' }
    ([double]$Value).ToString("N$Digits")
}

function Get-Mean($Values) {
    $items = @($Values)
    if (-not $items.Count) { return 0.0 }
    [double](($items | Measure-Object -Average).Average)
}

function Get-TaskName([string]$Campaign) {
    switch -Regex ($Campaign) {
        '^prometheus-' { 'Prometheus UTF-8 negotiation'; break }
        '^axum-' { 'Axum custom executor'; break }
        '^sqlmodel-' { 'SQLModel field constraints'; break }
        default { $Campaign }
    }
}

function Get-ArmLabel([string]$Treatment) {
    switch ($Treatment) {
        'light-no-baseline' { 'Light / 无基线' }
        'light-full-baseline' { 'Light / 有基线' }
        'standard-no-baseline' { 'Standard / 无基线' }
        'standard-full-baseline' { 'Standard / 有基线' }
        default { $Treatment }
    }
}

$workspace = Split-Path -Parent $PSScriptRoot
$datasets = @()
$allRuns = @()
$interventions = @()
$incidents = @()

foreach ($campaignName in $Campaigns) {
    $campaignRoot = Join-Path $workspace "campaigns\$campaignName"
    $reportPath = Join-Path $campaignRoot 'reports\matrixspec-comparison.json'
    $report = Read-ReportJson $reportPath
    $taskName = Get-TaskName $campaignName
    $datasets += [pscustomobject]@{campaign=$campaignName;task=$taskName;root=$campaignRoot;report=$report}
    foreach ($run in @($report.runs)) {
        $allRuns += [pscustomobject]@{campaign=$campaignName;task=$taskName;run=$run}
        $decisionsPath = Join-Path $campaignRoot "runs\$($run.runId)\operator-decisions.jsonl"
        if (Test-Path -LiteralPath $decisionsPath) {
            foreach ($line in [IO.File]::ReadLines($decisionsPath)) {
                try { $decision = $line | ConvertFrom-Json } catch { continue }
                if ([string]$decision.answer -match '(?i)revise|correct|must|do not treat|missing|conflict') {
                    $interventions += [pscustomobject]@{task=$taskName;run=$run.runId;stage=$decision.stage;answer=$decision.answer}
                }
            }
        }
        $errorPath = Join-Path $campaignRoot "runs\$($run.runId)\harness-error.txt"
        if (Test-Path -LiteralPath $errorPath) {
            $first = ((Get-Content -LiteralPath $errorPath -Raw).Trim() -split "`r?`n")[0]
            $incidents += [pscustomobject]@{task=$taskName;run=$run.runId;message=$first}
        }
    }
}

$treatments = @('light-no-baseline','light-full-baseline','standard-no-baseline','standard-full-baseline')
$aggregates = foreach ($treatment in $treatments) {
    $selected = @($allRuns | Where-Object { [string]$_.run.treatment -eq $treatment })
    [pscustomobject]@{
        treatment=$treatment
        label=Get-ArmLabel $treatment
        n=$selected.Count
        completed=@($selected | Where-Object { $_.run.status -eq 'completed' }).Count
        tests=@($selected | Where-Object { $_.run.focusedTestsPassed }).Count
        score=Get-Mean ($selected | ForEach-Object { $_.run.blindScore })
        active=Get-Mean ($selected | ForEach-Object { $_.run.activeMinutes })
        wall=Get-Mean ($selected | ForEach-Object { $_.run.wallClockMinutes })
        gross=Get-Mean ($selected | ForEach-Object { $_.run.grossWallClockMinutes })
        schedulerGap=Get-Mean ($selected | ForEach-Object { $_.run.schedulerGapMinutes })
        tokens=Get-Mean ($selected | ForEach-Object { $_.run.usage.totalTokens })
        tools=Get-Mean ($selected | ForEach-Object { $_.run.usage.toolCalls })
        credits=Get-Mean ($selected | ForEach-Object { $_.run.credits })
        operatorMinutes=Get-Mean ($selected | ForEach-Object { $_.run.operatorActiveMinutes })
        operatorTokens=Get-Mean ($selected | ForEach-Object { $_.run.operatorUsage.totalTokens })
        operatorTools=Get-Mean ($selected | ForEach-Object { $_.run.operatorUsage.toolCalls })
        operatorCredits=Get-Mean ($selected | ForEach-Object { $_.run.operatorCredits })
    }
}

function Find-Aggregate([string]$Treatment) {
    @($aggregates | Where-Object treatment -eq $Treatment)[0]
}

$lightNo = Find-Aggregate 'light-no-baseline'
$lightFull = Find-Aggregate 'light-full-baseline'
$standardNo = Find-Aggregate 'standard-no-baseline'
$standardFull = Find-Aggregate 'standard-full-baseline'
$effects = [ordered]@{
    'Light 基线效应'=[math]::Round($lightFull.score-$lightNo.score,2)
    'Standard 基线效应'=[math]::Round($standardFull.score-$standardNo.score,2)
    '无基线 Standard-Light'=[math]::Round($standardNo.score-$lightNo.score,2)
    '有基线 Standard-Light'=[math]::Round($standardFull.score-$lightFull.score,2)
}

$rowsAggregate = foreach ($arm in $aggregates) {
    "<tr><td>$(ConvertTo-HtmlText $arm.label)</td><td class='num'>$($arm.n)</td><td class='num'>$($arm.completed)/$($arm.n)</td><td class='num'>$($arm.tests)/$($arm.n)</td><td class='num'><b>$(Format-Number $arm.score)</b></td><td class='num'>$(Format-Number $arm.active) min</td><td class='num'>$(Format-Number $arm.wall) min</td><td class='num'>$(Format-Number ($arm.tokens/1000000))M</td><td class='num'>$(Format-Number $arm.tools 1)</td><td class='num'>$(Format-Number $arm.credits)</td></tr>"
}

$rowsOperator = foreach ($arm in $aggregates) {
    "<tr><td>$(ConvertTo-HtmlText $arm.label)</td><td class='num'>$(Format-Number $arm.operatorMinutes) min</td><td class='num'>$(Format-Number ($arm.operatorTokens/1000000))M</td><td class='num'>$(Format-Number $arm.operatorTools 1)</td><td class='num'>$(Format-Number $arm.operatorCredits)</td></tr>"
}

$taskSections = foreach ($dataset in $datasets) {
    $armRows = foreach ($arm in @($dataset.report.matrixSpecArms)) {
        "<tr><td>$(ConvertTo-HtmlText (Get-ArmLabel $arm.treatment))</td><td class='num'>$($arm.workflowCompleted)/$($arm.n)</td><td class='num'>$($arm.focusedTestsPassed)/$($arm.n)</td><td class='num'><b>$(Format-Number $arm.blindScore)</b></td><td class='num'>$(Format-Number $arm.activeMinutes) min</td><td class='num'>$(Format-Number $arm.wallClockMinutes) min</td><td class='num'>$(Format-Number ($arm.tokensPerRun/1000000))M</td><td class='num'>$(Format-Number $arm.toolCallsPerRun 1)</td><td class='num'>$(Format-Number $arm.creditsPerRun)</td></tr>"
    }
    $runRows = foreach ($run in @($dataset.report.runs | Sort-Object treatment,runId)) {
        "<tr><td>$(ConvertTo-HtmlText $run.runId)</td><td>$(ConvertTo-HtmlText (Get-ArmLabel $run.treatment))</td><td>$(ConvertTo-HtmlText $run.status)</td><td class='num'>$($run.judgeScores -join ' / ')</td><td class='num'><b>$(Format-Number $run.blindScore)</b></td><td class='num'>$(Format-Number $run.activeMinutes)</td><td class='num'>$(Format-Number $run.wallClockMinutes)</td><td class='num'>$(Format-Number ($run.usage.totalTokens/1000000))M</td><td class='num'>$($run.usage.toolCalls)</td><td class='num'>$(Format-Number $run.credits)</td></tr>"
    }
    @"
<section id='$($dataset.campaign)'>
  <h2>$(ConvertTo-HtmlText $dataset.task)</h2>
  <div class='table-wrap'><table><thead><tr><th>Arm</th><th>完成</th><th>测试</th><th>盲评分</th><th>Active/run</th><th>Wall/run</th><th>Tokens/run</th><th>Tools/run</th><th>Credits/run</th></tr></thead><tbody>$($armRows -join "`n")</tbody></table></div>
  <details><summary>展开 12 条逐次运行</summary><div class='table-wrap'><table><thead><tr><th>Run</th><th>Arm</th><th>状态</th><th>双 judge</th><th>均分</th><th>Active min</th><th>Wall min</th><th>Tokens</th><th>Tools</th><th>Credits</th></tr></thead><tbody>$($runRows -join "`n")</tbody></table></div></details>
  <p class='source'>证据：<a href='../campaigns/$($dataset.campaign)/reports/matrixspec-comparison.json'>matrixspec-comparison.json</a> · <a href='../campaigns/$($dataset.campaign)/reports/treatment-audit.json'>treatment-audit.json</a></p>
</section>
"@
}

$interventionRows = foreach ($item in @($interventions | Select-Object -First 40)) {
    "<tr><td>$(ConvertTo-HtmlText $item.task)</td><td>$(ConvertTo-HtmlText $item.run)</td><td>$(ConvertTo-HtmlText $item.stage)</td><td>$(ConvertTo-HtmlText $item.answer)</td></tr>"
}
if (-not $interventionRows) { $interventionRows = '<tr><td colspan="4">没有匹配到修订型 operator 决策。</td></tr>' }

$incidentRows = foreach ($item in $incidents) {
    "<tr><td>$(ConvertTo-HtmlText $item.task)</td><td>$(ConvertTo-HtmlText $item.run)</td><td>$(ConvertTo-HtmlText $item.message)</td></tr>"
}
if (-not $incidentRows) { $incidentRows = '<tr><td colspan="3">没有 harness-error 证据。</td></tr>' }

$effectRows = foreach ($effect in $effects.GetEnumerator()) {
    "<tr><td>$(ConvertTo-HtmlText $effect.Key)</td><td class='num'><b>$('{0:+0.00;-0.00;0.00}' -f [double]$effect.Value)</b></td></tr>"
}

$schedulerRuns = @($allRuns | Where-Object { [double]$_.run.schedulerGapMinutes -gt 0 })
$evidenceRows = foreach ($dataset in $datasets) {
    "<li>$(ConvertTo-HtmlText $dataset.task)：<a href='../campaigns/$($dataset.campaign)/reports/matrixspec-comparison.json'>汇总 JSON</a> · <a href='../campaigns/$($dataset.campaign)/reports/treatment-audit.json'>treatment audit</a> · <a href='../experiments/$($dataset.campaign)/experiment.json'>冻结 experiment manifest</a></li>"
}
$generated = [DateTimeOffset]::Now.ToString('yyyy-MM-dd HH:mm zzz')
$html = @"
<!doctype html>
<html lang='zh-CN'>
<head>
<meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>
<title>MatrixSpec 2×2 三任务真实开发评测</title>
<style>
:root{--bg:#f4f1ea;--paper:#fffdf8;--ink:#1d2733;--muted:#66717d;--line:#d9d4c8;--navy:#173f5f;--blue:#3274a1;--gold:#d49a32;--green:#2e7d62;--red:#b74d45;--soft:#edf2f4;--warn:#fbf1dc;--shadow:0 14px 40px rgba(35,45,55,.09)}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.7 system-ui,-apple-system,'Segoe UI','Microsoft YaHei',sans-serif}a{color:var(--blue)}main{max-width:1180px;margin:auto;padding:28px}header,section{background:var(--paper);border:1px solid var(--line);border-radius:18px;box-shadow:var(--shadow);padding:34px 40px;margin-bottom:24px}header{padding:48px;background:linear-gradient(140deg,#fffdf8 58%,#e9f1f5)}h1{font-size:clamp(34px,5vw,58px);line-height:1.08;margin:10px 0 18px;color:var(--navy)}h2{margin:0 0 18px;color:var(--navy)}h3{color:#254e69;margin-top:28px}.eyebrow{color:var(--gold);font-weight:800;letter-spacing:.13em;text-transform:uppercase;font-size:12px}.lede{font-size:19px;color:#41515f;max-width:850px}.pills{display:flex;gap:8px;flex-wrap:wrap}.pill{background:#e8eef2;color:var(--navy);padding:5px 10px;border-radius:999px;font-size:12px;font-weight:700}.quote,.note{padding:16px 19px;border-left:4px solid var(--gold);background:var(--warn);border-radius:6px;margin:18px 0}.good{border-color:var(--green);background:#e6f2ed}.danger{border-color:var(--red);background:#f8e9e6}.cards{display:grid;grid-template-columns:repeat(4,1fr);gap:13px;margin:20px 0}.card{background:#fff;border:1px solid var(--line);border-radius:14px;padding:17px}.card .k{font-size:12px;color:var(--muted)}.card .v{font-size:29px;font-weight:800;color:var(--navy)}.table-wrap{overflow:auto;border:1px solid var(--line);border-radius:12px;margin:15px 0 22px}table{border-collapse:collapse;width:100%;min-width:800px;background:#fff;font-size:13px}th,td{padding:10px 12px;border-bottom:1px solid #e5e1d9;text-align:left;vertical-align:top}th{background:var(--soft);color:#29495f;white-space:nowrap}.num{text-align:right;font-variant-numeric:tabular-nums}.source{font-size:12px;color:var(--muted)}details{border:1px solid var(--line);border-radius:10px;padding:0 15px;background:#fff}summary{cursor:pointer;padding:13px 0;font-weight:750;color:var(--navy)}@media(max-width:800px){main{padding:12px}header,section{padding:24px}.cards{grid-template-columns:1fr 1fr}}@media print{body{background:#fff}header,section{box-shadow:none;border:0}.cards{grid-template-columns:repeat(4,1fr)}}
</style>
</head>
<body><main>
<header><div class='eyebrow'>Fresh controlled evaluation · $generated</div><h1>MatrixSpec 2×2<br>三任务真实开发评测</h1><p class='lede'>在 Prometheus（Python）、Axum（Rust）与 SQLModel（Python）三个真实增量需求上，完整运行 Light/Standard × 无基线/有基线四个 arm，每格 3 次，共 36 条轨迹。</p><div class='pills'><span class='pill'>gpt-5.6-terra / high</span><span class='pill'>3 tasks × 4 arms × 3</span><span class='pill'>离线、无 Git 历史</span><span class='pill'>双盲 judge</span><span class='pill'>GT operator 成本排除</span></div></header>
<section><h2>执行结论</h2><div class='quote'>这里填写的是数据本身：质量由匿名双 judge 评分；focused tests、workflow completion、时间、token、tool call 和成本分别报告。GT operator 只模拟掌握参考实现的需求开发者，其资源消耗不进入 arm 成本。</div><div class='cards'><div class='card'><div class='k'>正式轨迹</div><div class='v'>$($allRuns.Count)</div><div>预注册样本，无替换</div></div><div class='card'><div class='k'>任务数</div><div class='v'>$($datasets.Count)</div><div>Python + Rust</div></div><div class='card'><div class='k'>Workflow 完成</div><div class='v'>$(@($allRuns|Where-Object{$_.run.status -eq 'completed'}).Count)/$($allRuns.Count)</div><div>与产品分开</div></div><div class='card'><div class='k'>Focused tests</div><div class='v'>$(@($allRuns|Where-Object{$_.run.focusedTestsPassed}).Count)/$($allRuns.Count)</div><div>验证状态，不直接加分</div></div></div>
<h3>跨任务总表</h3><div class='table-wrap'><table><thead><tr><th>Arm</th><th>n</th><th>完成</th><th>测试</th><th>盲评分</th><th>Active/run</th><th>Wall/run</th><th>Tokens/run</th><th>Tools/run</th><th>Credits/run</th></tr></thead><tbody>$($rowsAggregate -join "`n")</tbody></table></div>
<h3>2×2 质量效应</h3><div class='table-wrap'><table><thead><tr><th>对比</th><th>盲评分差值</th></tr></thead><tbody>$($effectRows -join "`n")</tbody></table></div></section>
$($taskSections -join "`n")
<section><h2>过程：哪些澄清或阻断改变了轨迹</h2><p>下表来自原始 operator decision log，只列匹配到修订、纠错或约束冲突的决策，最多展示 40 条；它不是从最终总结反推。</p><div class='table-wrap'><table><thead><tr><th>任务</th><th>Run</th><th>阶段</th><th>GT operator 原始回答</th></tr></thead><tbody>$($interventionRows -join "`n")</tbody></table></div></section>
<section><h2>GT operator 开销（排除在 arm 成本之外）</h2><div class='note good'>candidate arm 的 Tokens/Tools/Credits 不含 operator。这里保留 operator 的真实资源量，仅用于判断实验基础设施成本和澄清负担。</div><div class='table-wrap'><table><thead><tr><th>Arm</th><th>Operator active/run</th><th>Operator tokens/run</th><th>Operator tools/run</th><th>Operator credits/run</th></tr></thead><tbody>$($rowsOperator -join "`n")</tbody></table></div></section>
<section><h2>Harness 事故与时间校正</h2><div class='note danger'>一次外层并发调度器在 2 小时超时后被杀；完成证据未丢失，所有受影响 run 均在原 run ID、原 worktree 和原 session 证据上续跑。Wall time 从 processes.jsonl 重算，GT operator active time 与连续子进程间超过 5 分钟的调度停顿都从 candidate wall time 排除并单列；gross span 保留在 JSON。</div><p>检测到带 scheduler gap 的 run：<b>$($schedulerRuns.Count)</b>。检测到保留的 harness-error 文件：<b>$($incidents.Count)</b>。</p><div class='table-wrap'><table><thead><tr><th>任务</th><th>Run</th><th>原始错误</th></tr></thead><tbody>$($incidentRows -join "`n")</tbody></table></div></section>
<section><h2>实验边界</h2><ul><li>四个 arm 只改变 MatrixSpec profile 与 full baseline 是否在需求前存在；模型、effort、任务、代码提交、隐藏 GT、测试和 judge 协议固定。</li><li>Ground Truth 对 candidate 不可见；operator 读取完整参考 checkout，只回传行为层回答。</li><li>分数来自匿名 product diff 的两个独立 judge；测试通过仅增强结论可信度。</li><li>三任务、每格三次仍是小样本。报告任务内效应与跨任务方向，不外推成普遍因果。</li><li>所有中断、修订和失败痕迹保留；没有用新 run 替换低质量样本。</li></ul></section>
<section><h2>证据索引</h2><ul>$($evidenceRows -join "`n")<li><a href='matrixspec-profiled-2x2-protocol-amendments.md'>协议修订与 harness 事故记录</a></li></ul><p class='source'>本 HTML 由 <code>scripts/build-matrixspec-profiled-report.ps1</code> 从冻结 JSON 与原始 operator decision logs 生成。</p></section>
</main></body></html>
"@

$absoluteOutput = if ([IO.Path]::IsPathRooted($OutputPath)) { $OutputPath } else { Join-Path $workspace $OutputPath }
[IO.Directory]::CreateDirectory((Split-Path -Parent $absoluteOutput)) | Out-Null
[IO.File]::WriteAllText($absoluteOutput,$html,[Text.UTF8Encoding]::new($false))
$summaryPath = [IO.Path]::ChangeExtension($absoluteOutput,'.json')
$summary = [ordered]@{
    schemaVersion=1
    generatedAtUtc=[DateTime]::UtcNow.ToString('o')
    provenance=[ordered]@{
        campaigns='fresh-final-freeze'
        operatorCost='reported-separately-and-excluded-from-arm-cost'
        score='two-blind-judges-per-run'
    }
    campaigns=@($datasets | ForEach-Object { [ordered]@{
        campaign=$_.campaign
        task=$_.task
        arms=$_.report.matrixSpecArms
        effects=$_.report.effects
    } })
    aggregateArms=$aggregates
    aggregateEffects=$effects
    runCount=$allRuns.Count
}
[IO.File]::WriteAllText($summaryPath,(($summary | ConvertTo-Json -Depth 20) + "`n"),[Text.UTF8Encoding]::new($false))
[pscustomobject]@{output=$absoluteOutput;summary=$summaryPath;campaigns=$Campaigns.Count;runs=$allRuns.Count;bytes=(Get-Item -LiteralPath $absoluteOutput).Length}
