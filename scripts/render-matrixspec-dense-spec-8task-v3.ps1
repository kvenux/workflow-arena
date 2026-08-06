[CmdletBinding()]
param(
    [string]$InputJson = '',
    [string]$OutputHtml = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (-not $InputJson) { $InputJson = Join-Path $workspace 'reports\matrixspec-dense-spec-8task-v3.json' }
if (-not $OutputHtml) { $OutputHtml = Join-Path $workspace 'reports\matrixspec-dense-spec-8task-v3.html' }
if (-not (Test-Path -LiteralPath $InputJson -PathType Leaf)) { throw "Missing aggregate report: $InputJson" }

$data = Get-Content -Raw -LiteralPath $InputJson | ConvertFrom-Json
if (@($data.runs).Count -ne 48) { throw "Expected 48 runs; found $(@($data.runs).Count)." }

function Encode-Html([object]$Value) {
    [Net.WebUtility]::HtmlEncode([string]$Value)
}

function Format-Delta([object]$Value, [string]$Suffix = '') {
    if ($null -eq $Value) { return 'n/a' }
    $number = [double]$Value
    $prefix = if ($number -gt 0) { '+' } else { '' }
    "$prefix$number$Suffix"
}

function Get-DeltaClass([object]$Value, [bool]$HigherIsBetter = $false) {
    if ($null -eq $Value -or [double]$Value -eq 0) { return 'neutral' }
    $improved = if ($HigherIsBetter) { [double]$Value -gt 0 } else { [double]$Value -lt 0 }
    if ($improved) { 'good' } else { 'bad' }
}

$macroL0 = @($data.macro | Where-Object arm -eq 'L0')[0]
$macroL1 = @($data.macro | Where-Object arm -eq 'L1')[0]
$effect = $data.macroEffect
$taskEffects = @($data.effects)
$scoreUp = @($taskEffects | Where-Object { [double]$_.scoreDelta -gt 0 }).Count
$scoreDown = @($taskEffects | Where-Object { [double]$_.scoreDelta -lt 0 }).Count
$scoreTied = $taskEffects.Count - $scoreUp - $scoreDown
$tokenDown = @($taskEffects | Where-Object { [double]$_.adjustedTokenPercent -lt 0 }).Count
$toolDown = @($taskEffects | Where-Object { [double]$_.actionToolPercent -lt 0 }).Count
$qualityTokenFrontier = @($taskEffects | Where-Object { [double]$_.scoreDelta -gt 0 -and [double]$_.adjustedTokenPercent -le 0 }).Count
$verdict = if ([double]$effect.scoreDelta -gt 0) {
    "L1 的宏观盲评分提高 $(Format-Delta $effect.scoreDelta) 分，但是否值得采用仍要结合 $($effect.adjustedTokenPercent)% token 与 $($effect.actionToolPercent)% action-tool 变化。"
} elseif ([double]$effect.scoreDelta -lt 0) {
    "L1 的宏观盲评分下降 $([math]::Abs([double]$effect.scoreDelta)) 分；在本组任务上，现有证据不支持把 dense Spec 当作默认质量增益器。"
} else {
    'L1 与 L0 的宏观盲评分持平；它的价值只能从特定任务类型或成本结构中判断。'
}
$effectRows = foreach ($row in @($data.effects | Sort-Object task)) {
    "<tr><td>$((Encode-Html $row.task))</td><td class='$(Get-DeltaClass $row.scoreDelta $true)'>$(Format-Delta $row.scoreDelta)</td><td class='$(Get-DeltaClass $row.activePercent)'>$(Format-Delta $row.activePercent '%')</td><td class='$(Get-DeltaClass $row.turnPercent)'>$(Format-Delta $row.turnPercent '%')</td><td class='$(Get-DeltaClass $row.reviewAttemptDelta)'>$(Format-Delta $row.reviewAttemptDelta)</td><td class='$(Get-DeltaClass $row.adjustedTokenPercent)'>$(Format-Delta $row.adjustedTokenPercent '%')</td><td class='$(Get-DeltaClass $row.novelTokenPercent)'>$(Format-Delta $row.novelTokenPercent '%')</td><td class='$(Get-DeltaClass $row.actionToolPercent)'>$(Format-Delta $row.actionToolPercent '%')</td><td class='$(Get-DeltaClass $row.adjustedCreditPercent)'>$(Format-Delta $row.adjustedCreditPercent '%')</td></tr>"
}

$dimensionRows = foreach ($row in @($data.dimensionEffects | Sort-Object task,dimension)) {
    "<tr><td>$((Encode-Html $row.task))</td><td>$((Encode-Html $row.dimension))</td><td>$($row.maxScore)</td><td>$($row.l0)</td><td>$($row.l1)</td><td class='$(Get-DeltaClass $row.delta $true)'>$(Format-Delta $row.delta)</td></tr>"
}

$runRows = foreach ($run in @($data.runs | Sort-Object task,arm,runId)) {
    $statusClass = if ($run.status -eq 'completed') { 'pill ok' } else { 'pill fail' }
    $auditClass = if ($run.auditPassed) { 'pill ok' } else { 'pill fail' }
    $testClass = if ($run.focusedTestsPassed) { 'pill ok' } else { 'pill warn' }
    "<tr><td>$((Encode-Html $run.task))</td><td>$((Encode-Html $run.arm))</td><td><code>$((Encode-Html $run.runId))</code></td><td><span class='$statusClass'>$((Encode-Html $run.status))</span></td><td><span class='$auditClass'>$($run.auditPassed)</span></td><td><span class='$testClass'>$($run.focusedTestsPassed)</span></td><td>$($run.blindScore)</td><td>$($run.candidateTurns)</td><td>$($run.reviewAttempts)</td><td>$($run.activeMinutes)</td><td>$([math]::Round([double]$run.adjustedTokens / 1000000, 2))M</td><td>$([math]::Round([double]$run.novelTokens / 1000000, 2))M</td><td>$($run.actionTools)</td><td>$($run.adjustedCredits)</td></tr>"
}

$orderRows = foreach ($order in @($data.runOrders | Sort-Object task)) {
    "<tr><td>$((Encode-Html $order.task))</td><td>$($order.seed)</td><td><code>$((Encode-Html $order.armOrder))</code></td><td><code>$((Encode-Html $order.runOrder))</code></td></tr>"
}

$excludedItems = foreach ($item in @($data.exclusionDetails)) {
    "<li><code>$((Encode-Html $item.campaign))</code> — $((Encode-Html $item.reason))</li>"
}

$generatedAt = ([DateTime]$data.generatedAtUtc).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz')
$html = @"
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>MatrixSpec L0 vs L1 · 8 任务实验</title>
<style>
:root{--bg:#f4f1e8;--paper:#fffdf7;--ink:#1e2723;--muted:#66716b;--line:#d8d5ca;--accent:#155e75;--good:#167c4b;--bad:#b13a2f;--warn:#986801}*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.55 Inter,"Segoe UI","Microsoft YaHei",sans-serif}.wrap{max-width:1440px;margin:0 auto;padding:36px 28px 72px}header{border-top:8px solid var(--ink);padding:28px 0 22px}h1{font-size:clamp(32px,5vw,64px);line-height:1.03;margin:0 0 12px;letter-spacing:-.04em}h2{font-size:25px;margin:42px 0 14px}h3{font-size:17px;margin:0 0 8px}.lede{max-width:900px;color:var(--muted);font-size:17px}.meta{display:flex;gap:20px;flex-wrap:wrap;color:var(--muted);font-size:13px}.cards{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:12px;margin:24px 0}.card{background:var(--paper);border:1px solid var(--line);padding:18px;min-height:125px}.card .label{color:var(--muted);font-size:12px;text-transform:uppercase;letter-spacing:.08em}.card .value{font-size:30px;font-weight:750;margin:8px 0 2px}.card .sub{color:var(--muted);font-size:13px}.good{color:var(--good);font-weight:650}.bad{color:var(--bad);font-weight:650}.neutral{color:var(--muted)}.panel{background:var(--paper);border:1px solid var(--line);padding:18px;margin:14px 0}.scroll{overflow:auto;border:1px solid var(--line);background:var(--paper)}table{width:100%;border-collapse:collapse;white-space:nowrap}th,td{text-align:left;padding:10px 12px;border-bottom:1px solid var(--line)}th{position:sticky;top:0;background:#ebe8de;font-size:12px;text-transform:uppercase;letter-spacing:.045em}tr:last-child td{border-bottom:0}code{font:12px/1.4 "Cascadia Mono",Consolas,monospace}.pill{display:inline-block;border-radius:999px;padding:2px 8px;font-size:12px}.pill.ok{background:#d9f2e4;color:#12613c}.pill.fail{background:#f8deda;color:#8f2d24}.pill.warn{background:#f7ebc8;color:#765004}.note{border-left:4px solid var(--accent);padding:11px 14px;background:#e8f2f4}.two{display:grid;grid-template-columns:1fr 1fr;gap:14px}.method li{margin:6px 0}footer{margin-top:46px;padding-top:18px;border-top:1px solid var(--line);color:var(--muted);font-size:12px}@media(max-width:900px){.cards,.two{grid-template-columns:1fr 1fr}}@media(max-width:580px){.wrap{padding:22px 14px 50px}.cards,.two{grid-template-columns:1fr}th,td{padding:8px}}
</style>
</head>
<body><main class="wrap">
<header>
  <div class="meta"><span>48 条候选轨迹</span><span>8 个真实开源任务</span><span>gpt-5.6-terra · high</span><span>生成于 $generatedAt</span></div>
  <h1>全量行为 Spec，<br>是否真的帮助 Agent？</h1>
  <p class="lede">MatrixSpec L0（无基线）与新 L1（任务相关、高信息密度的全量现状 Spec）的随机重复实验。每个任务、每个 arm 运行 3 次；Ground Truth operator 与基线生成成本排除在 arm 成本之外。</p>
</header>

<section class="cards">
  <div class="card"><div class="label">Blind score · L1 − L0</div><div class="value $(Get-DeltaClass $effect.scoreDelta $true)">$(Format-Delta $effect.scoreDelta)</div><div class="sub">L0 $($macroL0.blindScore) → L1 $($macroL1.blindScore)</div></div>
  <div class="card"><div class="label">Active time</div><div class="value $(Get-DeltaClass $effect.activePercent)">$(Format-Delta $effect.activePercent '%')</div><div class="sub">每条轨迹平均活跃分钟</div></div>
  <div class="card"><div class="label">30s-adjusted tokens</div><div class="value $(Get-DeltaClass $effect.adjustedTokenPercent)">$(Format-Delta $effect.adjustedTokenPercent '%')</div><div class="sub">剔除超出固定 30 秒轮询的可归因调用</div></div>
  <div class="card"><div class="label">Action tool calls</div><div class="value $(Get-DeltaClass $effect.actionToolPercent)">$(Format-Delta $effect.actionToolPercent '%')</div><div class="sub">不含纯等待调用</div></div>
</section>

<div class="note"><strong>证据边界：</strong> $((Encode-Html $data.costBoundary)) 观察账单证据保持原样；adjusted 指标只用于轮询敏感性分析，不改写真实账单。</div>

<h2>先看结论</h2>
<div class="panel"><p><strong>$((Encode-Html $verdict))</strong></p><p>按任务计，L1 得分上升 $scoreUp 个、下降 $scoreDown 个、持平 $scoreTied 个；adjusted token 降低 $tokenDown/8，action tools 降低 $toolDown/8。只有 $qualityTokenFrontier/8 个任务同时做到“得分上升且 token 不增加”。这是描述性结果，不把 3 次重复外推成普遍因果。</p><p>轨迹层面，L1 相对 L0 的平均 turns 变化为 $(Format-Delta $effect.turnPercent '%')，review 次数变化为 $(Format-Delta $effect.reviewAttemptDelta)。这两项用于判断成本来自额外探索、额外验收回路，还是单纯上下文重放。</p></div>

<h2>8 个任务的 L1 效应</h2>
<div class="scroll"><table><thead><tr><th>Task</th><th>Score Δ</th><th>Active time</th><th>Turns</th><th>Review Δ</th><th>Adjusted tokens</th><th>Novel tokens</th><th>Action tools</th><th>Adjusted credits</th></tr></thead><tbody>$($effectRows -join "`n")</tbody></table></div>

<h2>宏观结果</h2>
<div class="two">
  <article class="panel"><h3>L0 · 无基线</h3><p>盲评分 <strong>$($macroL0.blindScore)</strong>；workflow $($macroL0.workflowCompleted)/$($macroL0.runs)；audit $($macroL0.auditsPassed)/$($macroL0.runs)；focused tests $($macroL0.focusedTestsPassed)/$($macroL0.runs)。</p><p>平均 $($macroL0.candidateTurns) turns / $($macroL0.reviewAttempts) reviews，$($macroL0.activeMinutes) 分钟，$([math]::Round([double]$macroL0.adjustedTokens/1000000,2))M adjusted tokens，$($macroL0.actionTools) 次 action tools，$($macroL0.adjustedCredits) adjusted credits。</p></article>
  <article class="panel"><h3>L1 · Dense existing-behavior Spec</h3><p>盲评分 <strong>$($macroL1.blindScore)</strong>；workflow $($macroL1.workflowCompleted)/$($macroL1.runs)；audit $($macroL1.auditsPassed)/$($macroL1.runs)；focused tests $($macroL1.focusedTestsPassed)/$($macroL1.runs)。</p><p>平均 $($macroL1.candidateTurns) turns / $($macroL1.reviewAttempts) reviews，$($macroL1.activeMinutes) 分钟，$([math]::Round([double]$macroL1.adjustedTokens/1000000,2))M adjusted tokens，$($macroL1.actionTools) 次 action tools，$($macroL1.adjustedCredits) adjusted credits。</p></article>
</div>

<h2>盲评维度分解</h2>
<p class="lede">每个 run 由两名匿名 judge 按六个任务专属行为维度评分。下表显示每个维度在 3 个 run × 2 名 judge 上的均值，帮助区分“总体分数变化”究竟来自核心语义、端到端覆盖、失败安全还是验证证据。</p>
<div class="scroll"><table><thead><tr><th>Task</th><th>Dimension</th><th>Max</th><th>L0</th><th>L1</th><th>Δ</th></tr></thead><tbody>$($dimensionRows -join "`n")</tbody></table></div>

<h2>48 条 run 明细</h2>
<div class="scroll"><table><thead><tr><th>Task</th><th>Arm</th><th>Run</th><th>Status</th><th>Audit</th><th>Tests</th><th>Score</th><th>Turns</th><th>Reviews</th><th>Minutes</th><th>Adj. tokens</th><th>Novel</th><th>Action tools</th><th>Adj. credits</th></tr></thead><tbody>$($runRows -join "`n")</tbody></table></div>

<h2>实验设计与可复核性</h2>
<div class="panel method"><ul><li>唯一处理变量：是否向候选提供任务相关、高信息密度的现状行为 Spec。</li><li>固定模型与推理强度：gpt-5.6-terra / high；候选网络、搜索和 multi-agent 均禁用。</li><li>每个任务从同一 pinned 单提交基线创建隔离 worktree；每个 task-arm 重复 3 次。</li><li>候选流程包含 validator/reviewer；GT operator 和 Spec 生成不计入 arm 成本。</li><li>同时保留 observed 与 30 秒轮询归一化后的 token、等待、credits，避免通过重写 session 获得“更好看”的成本。</li><li>盲评分、workflow 完成、treatment adoption、focused tests 分开报告；测试通过数不直接替代需求得分。</li></ul></div>

<h2>随机执行顺序</h2>
<div class="scroll"><table><thead><tr><th>Task</th><th>Seed</th><th>Arm order</th><th>Run order</th></tr></thead><tbody>$($orderRows -join "`n")</tbody></table></div>

<h2>排除的证据</h2>
<div class="panel"><p>以下 campaign 因预检、容量或 operator 协议问题整组排除；原始证据仍保留，但不进入 48 条正式样本：</p><ul>$($excludedItems -join "`n")</ul></div>

<footer><p>$((Encode-Html $data.protocol))</p><p>Source: <code>reports/matrixspec-dense-spec-8task-v3.json</code></p></footer>
</main></body></html>
"@

$parent = Split-Path -Parent $OutputHtml
if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
[IO.File]::WriteAllText([IO.Path]::GetFullPath($OutputHtml), $html, [Text.UTF8Encoding]::new($false))
[pscustomobject]@{input=$InputJson;html=$OutputHtml;runs=@($data.runs).Count;status='complete'}
