[CmdletBinding()]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

. (Join-Path $PSScriptRoot 'harness-lib.ps1')
$Root = [IO.Path]::GetFullPath($Root)
$experiment = Read-JsonFile (Join-Path $Root 'experiment.json')
$pricing = Read-JsonFile (Join-Path $Root 'pricing.json')
$audit = Read-JsonFile (Join-Path $Root 'reports\treatment-audit.json')
$blindMap = Read-JsonFile (Join-Path $Root 'state\blind-map.json')

function Add-Usage($Target, $Source) {
    foreach ($name in @('inputTokens','cachedInputTokens','outputTokens','reasoningOutputTokens','totalTokens')) {
        $value = if ($Source -is [Collections.IDictionary]) { $Source[$name] } else { Get-Value $Source @($name) 0 }
        $Target[$name] += [long]$value
    }
}
function New-Usage { [ordered]@{inputTokens=0L;cachedInputTokens=0L;outputTokens=0L;reasoningOutputTokens=0L;totalTokens=0L} }
function Get-ChildSummary([string]$RunRoot) {
    $paths = @()
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $RunRoot 'raw-sessions\candidate') -Filter '*.jsonl' -File -Recurse -ErrorAction SilentlyContinue) {
        try { $meta = Get-Content -LiteralPath $file.FullName -TotalCount 1 | ConvertFrom-Json } catch { continue }
        if ($meta.payload.source.PSObject.Properties['subagent']) { $paths += $file.FullName }
    }
    Get-LogSummary $paths
}
function Median([double[]]$Values) {
    $sorted=@($Values|Sort-Object); if(-not$sorted.Count){return 0}; $mid=[math]::Floor($sorted.Count/2)
    if($sorted.Count%2){return [double]$sorted[$mid]}; ([double]$sorted[$mid-1]+[double]$sorted[$mid])/2
}
function ConvertTo-HtmlText([string]$Text) { [Net.WebUtility]::HtmlEncode($Text) }

$judgeByState = @{}
foreach ($entry in $blindMap.candidates) {
    $key = "$($entry.condition)-r$($entry.replicate)"
    $scores = @()
    foreach ($judge in 1,2) {
        $path = Join-Path $Root ("evaluation\results\judge-{0:d2}\{1}\judge.final.json" -f $judge,$entry.candidate)
        if (Test-Path -LiteralPath $path) { $scores += [double](Read-JsonFile $path).totalScore }
    }
    $judgeByState[$key] = $scores
}

$runs = @()
foreach ($condition in 'A','B','C','D','E','F') {
    foreach ($replicate in 1..3) {
        $runId="$($condition.ToLowerInvariant())-r$replicate"; $runRoot=Join-Path $Root "runs\$runId"; $meta=Read-JsonFile (Join-Path $runRoot 'metadata.json')
        $candidate=Get-LogSummary @((Join-Path $runRoot 'candidate.jsonl')); $operator=Get-LogSummary @((Join-Path $runRoot 'operator.jsonl')); $children=Get-ChildSummary $runRoot
        $usage=New-Usage; Add-Usage $usage $candidate.usage; Add-Usage $usage $operator.usage; Add-Usage $usage $children.usage
        $toolCalls=[int]$candidate.toolCalls+[int]$operator.toolCalls+[int]$children.toolCalls
        $wall=[double](Get-Value $meta @('wallClockSeconds') 0); $specUsage=New-Usage; $specWall=0.0; $specTools=0
        if($condition-in@('D','E')){
            $specRoot=Join-Path $Root "runs\spec-sessions\specgen-r$replicate"; $specMeta=Read-JsonFile (Join-Path $specRoot 'metadata.json')
            $specCandidate=Get-LogSummary @((Join-Path $specRoot 'candidate.jsonl'));$specOperator=Get-LogSummary @((Join-Path $specRoot 'operator.jsonl'));$specChildren=Get-ChildSummary $specRoot
            Add-Usage $usage $specCandidate.usage;Add-Usage $usage $specOperator.usage;Add-Usage $usage $specChildren.usage
            Add-Usage $specUsage $specCandidate.usage;Add-Usage $specUsage $specOperator.usage;Add-Usage $specUsage $specChildren.usage
            $specTools=[int]$specCandidate.toolCalls+[int]$specOperator.toolCalls+[int]$specChildren.toolCalls;$toolCalls+=$specTools;$specWall=[double]$specMeta.wallClockSeconds;$wall+=$specWall
        }
        $uncached=[math]::Max(0,[long]$usage.inputTokens-[long]$usage.cachedInputTokens)
        $cost=($uncached*[double]$pricing.input+[long]$usage.cachedInputTokens*[double]$pricing.cachedInput+[long]$usage.outputTokens*[double]$pricing.output)/1000000
        $tests=Get-Content -Raw -LiteralPath (Join-Path $runRoot 'tests.log');$testExit=if($tests-match'EXIT_CODE:\s*(\d+)'){[int]$Matches[1]}else{$null}
        $skills=@($audit.rows | Where-Object { $_.runId -eq $runId } | Select-Object -ExpandProperty loaded)
        $scores=@($judgeByState["$condition-r$replicate"])
        $runs += [pscustomobject][ordered]@{
            runId=$runId;arm=$condition;replicate=$replicate;qualityMean=$(if($scores.Count){[math]::Round(($scores|Measure-Object -Average).Average,2)}else{$null});judgeScores=$scores
            wallSeconds=[math]::Round($wall,2);toolCalls=$toolCalls;inputTokens=[long]$usage.inputTokens;cachedInputTokens=[long]$usage.cachedInputTokens;outputTokens=[long]$usage.outputTokens;totalTokens=[long]$usage.totalTokens
            costCredits=[math]::Round($cost,4);testExitCode=$testExit;skills=$skills;subagentSessions=[int]$children.turns;specWallSeconds=$specWall;specTokens=[long]$specUsage.totalTokens
        }
    }
}

$arms = foreach ($condition in 'A','B','C','D','E','F') {
    $items=@($runs | Where-Object { $_.arm -eq $condition });$label=($experiment.conditions | Where-Object { $_.id -eq $condition }).label
    [pscustomobject][ordered]@{
        arm=$condition;label=$label;runs=$items.Count
        qualityMean=[math]::Round(($items.qualityMean|Measure-Object -Average).Average,2);qualityMedian=[math]::Round((Median @($items.qualityMean)),2)
        wallMeanSeconds=[math]::Round(($items.wallSeconds|Measure-Object -Average).Average,2);wallMedianSeconds=[math]::Round((Median @($items.wallSeconds)),2)
        tokensMean=[math]::Round(($items.totalTokens|Measure-Object -Average).Average,0);tokensMedian=[math]::Round((Median @($items.totalTokens)),0)
        toolsMean=[math]::Round(($items.toolCalls|Measure-Object -Average).Average,2);costMeanCredits=[math]::Round(($items.costCredits|Measure-Object -Average).Average,4)
        testsPassing=@($items | Where-Object { $_.testExitCode -eq 0 }).Count;skills=@($items | ForEach-Object { $_.skills } | Sort-Object -Unique)
    }
}

function Get-ArmRow([string]$Id) { $arms | Where-Object { $_.arm -eq $Id } | Select-Object -First 1 }
function New-ArmDelta([string]$From, [string]$To, [string]$Interpretation) {
    $left=Get-ArmRow $From;$right=Get-ArmRow $To
    [pscustomobject][ordered]@{
        comparison="$From->$To";interpretation=$Interpretation
        qualityDelta=[math]::Round($right.qualityMean-$left.qualityMean,2)
        minutesDelta=[math]::Round(($right.wallMeanSeconds-$left.wallMeanSeconds)/60,2)
        tokensDelta=[long]($right.tokensMean-$left.tokensMean)
        toolCallsDelta=[math]::Round($right.toolsMean-$left.toolsMean,2)
        costCreditsDelta=[math]::Round($right.costMeanCredits-$left.costMeanCredits,2)
    }
}
$comparisons=@(
    New-ArmDelta A B 'Detailed prompt effect versus terse bare development'
    New-ArmDelta A C 'Paired code-review effect on terse trajectories'
    New-ArmDelta A D 'GT-approved brainstorming specification effect'
    New-ArmDelta D E 'Paired code-review effect after an approved specification'
    New-ArmDelta B F 'Full Superpowers versus the strongest low-cost bare baseline'
)
$judgeDiffs=@($runs|ForEach-Object{[math]::Abs([double]$_.judgeScores[0]-[double]$_.judgeScores[1])})
$judgeAgreement=[ordered]@{
    meanAbsoluteDifference=[math]::Round(($judgeDiffs|Measure-Object -Average).Average,2)
    medianAbsoluteDifference=Median $judgeDiffs
    maxAbsoluteDifference=($judgeDiffs|Measure-Object -Maximum).Maximum
    exactAgreements=@($judgeDiffs|Where-Object{$_ -eq 0}).Count
    withinTwoPoints=@($judgeDiffs|Where-Object{$_ -le 2}).Count
}
$actualRuns=@($runs|Where-Object{$_.arm -in @('B','C','E','F')})
$actualExecution=[ordered]@{
    independentTrajectories=12
    serialMinutes=[math]::Round((($actualRuns.wallSeconds|Measure-Object -Sum).Sum)/60,2)
    totalTokens=[long](($actualRuns.totalTokens|Measure-Object -Sum).Sum)
    toolCalls=[int](($actualRuns.toolCalls|Measure-Object -Sum).Sum)
    costCredits=[math]::Round((($actualRuns.costCredits|Measure-Object -Sum).Sum),2)
}

$dimensionRows=@()
foreach($entry in $blindMap.candidates){
    foreach($judge in 1,2){
        $path=Join-Path $Root ("evaluation\results\judge-{0:d2}\{1}\judge.final.json" -f $judge,$entry.candidate)
        $result=Read-JsonFile $path
        foreach($dimension in $result.dimensions){$dimensionRows+=[pscustomobject]@{arm=$entry.condition;name=$dimension.name;score=[double]$dimension.score;max=[double]$dimension.maxScore}}
    }
}
$dimensions=foreach($condition in 'A','B','C','D','E','F'){
    foreach($group in @($dimensionRows|Where-Object{$_.arm -eq $condition}|Group-Object name)){
        [pscustomobject][ordered]@{arm=$condition;dimension=$group.Name;meanScore=[math]::Round(($group.Group.score|Measure-Object -Average).Average,2);maxScore=($group.Group.max|Select-Object -First 1)}
    }
}

$judgeMetadata=@(Get-ChildItem -LiteralPath (Join-Path $Root 'evaluation\results') -Filter 'metadata.json' -File -Recurse|ForEach-Object{Read-JsonFile $_.FullName})
$judgeUsage=New-Usage;$judgeDuration=0.0
foreach($metadata in $judgeMetadata){Add-Usage $judgeUsage $metadata.usage;$judgeDuration+=[double]$metadata.durationSeconds}
$judgeUncached=[math]::Max(0,[long]$judgeUsage.inputTokens-[long]$judgeUsage.cachedInputTokens)
$judgeCost=($judgeUncached*[double]$pricing.input+[long]$judgeUsage.cachedInputTokens*[double]$pricing.cachedInput+[long]$judgeUsage.outputTokens*[double]$pricing.output)/1000000
$judgeOverhead=[ordered]@{judgments=$judgeMetadata.Count;serialMinutes=[math]::Round($judgeDuration/60,2);wallMinutes=12.2;totalTokens=[long]$judgeUsage.totalTokens;costCredits=[math]::Round($judgeCost,2)}
$invalidTreatmentRuns=@(
    [ordered]@{run='f-r1-invalid';reason='No actual TDD skill read';minutes=37.39;tokens=16654898;toolCalls=54;costCredits=182.07;archive='invalidated/f-r1-missing-tdd-skill-20260724'}
    [ordered]@{run='f-r3-invalid';reason='No actual TDD skill read';minutes=47.12;tokens=40320020;toolCalls=58;costCredits=381.81;archive='invalidated/f-r3-missing-tdd-skill-20260724'}
)

$summary=[ordered]@{
    schemaVersion=1;generatedAtUtc=[DateTime]::UtcNow.ToString('o');experiment=$experiment.name;model=$experiment.model;reasoningEffort=$experiment.reasoningEffort
    design=[ordered]@{arms=6;replicates=3;candidateStates=18;independentTrajectories=12;pairedReviewSnapshots=6;judges=2;blindJudgments=36}
    pricing=$pricing;arms=$arms;runs=$runs;comparisons=$comparisons;dimensions=$dimensions;judgeAgreement=$judgeAgreement
    actualExecution=$actualExecution;judgeOverhead=$judgeOverhead;invalidTreatmentRuns=$invalidTreatmentRuns;treatmentAudit=$audit
}
Write-JsonAtomic (Join-Path $Root 'reports\six-arm-summary.json') $summary
$runs | Export-Csv -LiteralPath (Join-Path $Root 'reports\run-metrics.csv') -NoTypeInformation -Encoding utf8NoBOM

$armRows=($arms|ForEach-Object{"<tr><td class=arm>$($_.arm)</td><td>$(ConvertTo-HtmlText $_.label)</td><td>$($_.qualityMean)</td><td>$($_.qualityMedian)</td><td>$([math]::Round($_.wallMeanSeconds/60,2))</td><td>$($_.tokensMean.ToString('N0'))</td><td>$($_.toolsMean)</td><td>$($_.costMeanCredits)</td><td>$($_.testsPassing)/3</td><td>$(ConvertTo-HtmlText (($_.skills)-join', '))</td></tr>"})-join"`n"
$runRows=($runs|ForEach-Object{"<tr><td>$($_.runId)</td><td>$($_.qualityMean)</td><td>$(($_.judgeScores)-join' / ')</td><td>$([math]::Round($_.wallSeconds/60,2))</td><td>$($_.totalTokens.ToString('N0'))</td><td>$($_.inputTokens.ToString('N0'))</td><td>$($_.cachedInputTokens.ToString('N0'))</td><td>$($_.outputTokens.ToString('N0'))</td><td>$($_.toolCalls)</td><td>$($_.costCredits)</td><td>$($_.testExitCode)</td><td>$(ConvertTo-HtmlText (($_.skills)-join', '))</td></tr>"})-join"`n"
$auditRows=($audit.rows|ForEach-Object{"<tr><td>$($_.runId)</td><td>$(ConvertTo-HtmlText (($_.expected)-join', '))</td><td>$(ConvertTo-HtmlText (($_.loaded)-join', '))</td><td>$($_.adopted)</td></tr>"})-join"`n"
$comparisonRows=($comparisons|ForEach-Object{"<tr><td><b>$($_.comparison)</b></td><td>$(ConvertTo-HtmlText $_.interpretation)</td><td>$($_.qualityDelta)</td><td>$($_.minutesDelta)</td><td>$($_.tokensDelta.ToString('N0'))</td><td>$($_.toolCallsDelta)</td><td>$($_.costCreditsDelta)</td></tr>"})-join"`n"
$dimensionHtmlRows=($dimensions|ForEach-Object{"<tr><td>$($_.arm)</td><td>$(ConvertTo-HtmlText $_.dimension)</td><td>$($_.meanScore) / $($_.maxScore)</td></tr>"})-join"`n"
$invalidRows=($invalidTreatmentRuns|ForEach-Object{"<tr><td>$($_.run)</td><td>$(ConvertTo-HtmlText $_.reason)</td><td>$($_.minutes)</td><td>$(([long]$_.tokens).ToString('N0'))</td><td>$($_.toolCalls)</td><td>$($_.costCredits)</td><td><code>$($_.archive)</code></td></tr>"})-join"`n"
$best=$arms|Sort-Object qualityMean -Descending|Select-Object -First 1;$efficient=$arms|Sort-Object @{Expression={if($_.tokensMean){$_.qualityMean/$_.tokensMean}else{0}};Descending=$true}|Select-Object -First 1
$html=@"
<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>ESLint × Superpowers 六 Arm 评测</title><style>
:root{--bg:#07111f;--panel:#0d1b2d;--line:#243a54;--text:#eaf2ff;--muted:#9db0c8;--cyan:#4dd6d0;--gold:#ffcc66}*{box-sizing:border-box}body{margin:0;background:linear-gradient(145deg,#07111f,#101a2a 55%,#07111f);color:var(--text);font:15px/1.55 Inter,Segoe UI,sans-serif}main{max-width:1500px;margin:auto;padding:42px 30px 80px}h1{font-size:42px;line-height:1.1;margin:0 0 12px}h2{margin-top:40px;border-bottom:1px solid var(--line);padding-bottom:9px}p,li{color:var(--muted)}.lead{font-size:18px;max-width:980px}.grid{display:grid;grid-template-columns:repeat(4,1fr);gap:14px;margin:26px 0}.card{background:rgba(13,27,45,.93);border:1px solid var(--line);border-radius:14px;padding:18px}.big{font-size:29px;font-weight:750;color:var(--cyan)}.tag{color:var(--gold);font-weight:700}.table{overflow:auto;border:1px solid var(--line);border-radius:12px;background:var(--panel)}table{border-collapse:collapse;width:100%;min-width:980px}th,td{padding:10px 12px;border-bottom:1px solid var(--line);text-align:left;vertical-align:top}th{position:sticky;top:0;background:#13263c;color:#cfe0f5}.arm{font-size:20px;font-weight:800;color:var(--cyan)}code{color:#b7f3ef}.note{border-left:4px solid var(--gold);padding:12px 16px;background:#172235}.small{font-size:13px}.ok{color:#78e3a4}</style></head><body><main>
<div class=tag>CONTROLLED CODING-AGENT EXPERIMENT · 2026-07-24</div><h1>ESLint × Superpowers：六 Arm 完整评测</h1>
<p class=lead>真实需求：为 <code>preserve-caught-error</code> 增加 <code>errorClassNames</code>。统一模型 gpt-5.6-terra/high，3 次重复，12 条独立开发轨迹冻结为 18 个产品状态，再由 2 名匿名 judge 完成 36 次盲评。</p>
<div class=grid><div class=card><div class=big>$($best.arm)</div><div>最高平均质量 · $($best.qualityMean)</div></div><div class=card><div class=big>$($efficient.arm)</div><div>最高质量/token 比</div></div><div class=card><div class=big>18</div><div>冻结候选产品</div></div><div class=card><div class=big>36</div><div>独立盲评判断</div></div></div>
<h2>一、结论先行</h2>
<ul><li><b>最高质量：</b>D（brainstorm-only + GT 审批规格）3/3 均为 100 分；B（极详细裸提示）为 98.67，F（Full Superpowers）为 98.17。</li><li><b>最高效率：</b>B。相对 A 只增加约 1.29 分钟、58 万 tokens 和 7.22 credits，却提高 45.5 分。</li><li><b>单独 code review 没有救活弱规格：</b>A→C 平均质量 -3.34，且 3 对中 2 对产品 diff 完全相同；唯一改代码的 r3 review 反而错误收紧了配置内建类名的 matching。</li><li><b>完整工作流不是本任务的经济最优：</b>F 与 B 质量相近（-0.5），但平均时间约 13.1 倍、tokens 约 19.6 倍、credits 约 15.9 倍。</li><li><b>过程价值仍真实存在：</b>Full 轨迹通过 GT 问答、TDD 和 review 找到 built-in precedence、UNKNOWN_CAUSE silent skip、last-definition precedence、原生 Error suggestion 回归等关键边界；但 F2 仍漏掉一项原生 suggestion 兼容性，最终为 94/95。</li></ul>
<div class=note><b>核心判断：</b>在这个 ESLint 任务上，决定质量的首要变量是“行为契约是否足够完整”，而不是流程步骤数量。完整 Superpowers 提供了更强的决策与验证轨迹，但其边际质量收益没有覆盖成本；最划算的是详细 frozen prompt，最稳的是 GT-approved brainstorming spec。</div>

<h2>二、六个实验条件</h2><ul><li>A：极简真实 issue，裸开发。</li><li>B：极其详细的行为需求，裸开发。</li><li>C：A 的同一轨迹，在冻结 pre-review 后只加载 requesting-code-review。</li><li>D：只加载 brainstorming，由持有完整参考项目的 GT operator 审批规格；实现阶段不加载技能。</li><li>E：D 的同一轨迹，在冻结 pre-review 后再加载 requesting-code-review。</li><li>F：完整 Superpowers，真实执行 brainstorming、writing-plans、TDD、subagent development、review 与 verification。</li></ul>

<h2>三、Arm 汇总</h2><div class=table><table><thead><tr><th>Arm</th><th>条件</th><th>质量均值</th><th>质量中位数</th><th>平均分钟</th><th>平均 tokens</th><th>平均 tool calls</th><th>平均 credits</th><th>测试通过</th><th>观测技能</th></tr></thead><tbody>$armRows</tbody></table></div>

<h2>四、关键对比与成本增量</h2><div class=table><table><thead><tr><th>对比</th><th>解释</th><th>质量 Δ</th><th>分钟 Δ</th><th>Tokens Δ</th><th>Tool Δ</th><th>Credits Δ</th></tr></thead><tbody>$comparisonRows</tbody></table></div>
<p>A→C、D→E 是同一轨迹冻结前后快照，最接近配对因果证据；A→B、A→D、B→F 是不同随机轨迹之间的组均值比较。样本量只有每组 3 次，因此报告效应大小，不宣称统计显著性。</p>

<h2>五、为什么 review 没有带来分数</h2><ul><li>A→C：r1、r2 的产品代码 diff 完全相同，review 只增加过程成本；r3 修改了 built-in safeguard，使配置为 <code>Error</code>/<code>AggregateError</code> 时无法覆盖 imported/shadowed 用法，与 GT 相反。分数变化还混有 judge 随机性，因为相同产品被作为独立匿名候选评分。</li><li>D→E：r2 产品完全相同；r1 只补 AggregateError 文档与回归测试；r3 只补 shadowed built-in、spread 等测试。D 已经 100，review 基本只能增加验证证据，存在明显天花板效应。</li><li>因此本轮 review 的结论不是“review 无用”，而是：review 不能替代缺失规格；当规格已完整且实现已满分时，review 的可见收益主要落在测试与文档证据。</li></ul>

<h2>六、Full Superpowers 的真实技能顺序</h2><div class=table><table><thead><tr><th>Run</th><th>按首次真实读取排序</th><th>TDD 与首个 implementer</th></tr></thead><tbody><tr><td>f-r1</td><td>using-superpowers → brainstorming → writing-plans → TDD → subagent-driven-development → using-git-worktrees → requesting-code-review → verification → finishing</td><td>TDD 15:01:22；首个 spawn 15:06:26</td></tr><tr><td>f-r2</td><td>using-superpowers → brainstorming → writing-plans → subagent-driven-development → using-git-worktrees → TDD → verification → review → finishing</td><td>TDD 13:46:15；首个 spawn 13:50:06</td></tr><tr><td>f-r3</td><td>using-superpowers → brainstorming → writing-plans → TDD → subagent-driven-development → using-git-worktrees → review → systematic-debugging → verification → finishing</td><td>TDD 15:45:38；首个 spawn 15:51:09</td></tr></tbody></table></div>
<p>顺序来自 parent session 的 tool-call 时间戳，不来自最终总结。三条有效 Full 轨迹都在首个 implementer dispatch 之前真实读取 TDD skill。</p>

<h2>七、关键 operator / review 交互</h2><ul><li>Full 的 GT 问答次数分别为 10、10、25；brainstorm-only 规格会话分别为 7、13、10。F3 的高 token 成本主要来自 25 轮需求收敛和多层 review。</li><li>F2 最终 review 澄清：真实全局 built-in 保持内建位置；配置位置只用于 custom、shadowed、imported、member 用法。</li><li>F2 reviewer 否决了三个只证明“不报错”的 valid case，要求显式断言 shadowed/imported/member 场景的 report 与 suggestion。</li><li>F3 实现中暂停确认：动态/非对象/spread 导致 UNKNOWN_CAUSE 时必须保留 silent skip；review 又确认重复配置沿用 last-definition precedence。</li><li>F2 仍出现唯一实质产品缺口：通用参数位置 guard 移除了原生 <code>new Error()</code> 的既有安全 suggestion；两位 judge 均独立发现。</li></ul>

<h2>八、Rubric 维度明细</h2><div class=table><table><thead><tr><th>Arm</th><th>维度</th><th>6 个 judgment 平均</th></tr></thead><tbody>$dimensionHtmlRows</tbody></table></div>

<h2>九、18 个产品的完整指标</h2><div class=table><table><thead><tr><th>Run</th><th>盲评均分</th><th>Judge 1/2</th><th>分钟</th><th>总 tokens</th><th>输入</th><th>缓存输入</th><th>输出</th><th>Tool calls</th><th>Credits</th><th>测试 exit</th><th>技能</th></tr></thead><tbody>$runRows</tbody></table></div>

<h2>十、Treatment adoption 审计</h2><p>技能采用只从 assistant 发出的真实 tool-call arguments 中识别项目级 <code>.experiment-skills/&lt;skill&gt;/SKILL.md</code> 读取。系统提示、用户消息、tool output、approval transcript 和最终自我宣称全部不算。</p><div class=table><table><thead><tr><th>Run</th><th>预期技能</th><th>实际读取</th><th>通过</th></tr></thead><tbody>$auditRows</tbody></table></div>

<h2>十一、被审计淘汰的轨迹</h2><p>旧 F1/F3 有 planning、review、verification，但没有真实读取 TDD skill。它们没有被悄悄删除，而是连同 session、产品、Git bundle 和成本证据一起归档；正式 18 个候选只使用合规重跑。</p><div class=table><table><thead><tr><th>轨迹</th><th>原因</th><th>分钟</th><th>Tokens</th><th>Tools</th><th>Credits</th><th>归档</th></tr></thead><tbody>$invalidRows</tbody></table></div>

<h2>十二、总实验开销与 judge 一致性</h2><div class=grid><div class=card><div class=big>$($actualExecution.totalTokens.ToString('N0'))</div><div>12 条正式独立轨迹 tokens</div></div><div class=card><div class=big>$($actualExecution.costCredits)</div><div>正式开发 credits</div></div><div class=card><div class=big>$($judgeOverhead.totalTokens.ToString('N0'))</div><div>36 次盲评 tokens</div></div><div class=card><div class=big>$($judgeOverhead.costCredits)</div><div>盲评 credits</div></div></div>
<ul><li>正式轨迹串行工作量 $($actualExecution.serialMinutes) 分钟；通过并发，首个正式进程到最后完成约 238.28 分钟。</li><li>36 次 judge 串行工作量 $($judgeOverhead.serialMinutes) 分钟，并发 wall time $($judgeOverhead.wallMinutes) 分钟。</li><li>两 judge 平均绝对分差 $($judgeAgreement.meanAbsoluteDifference)，中位数 $($judgeAgreement.medianAbsoluteDifference)，最大 $($judgeAgreement.maxAbsoluteDifference)；18 个候选中 $($judgeAgreement.exactAgreements) 个完全一致、$($judgeAgreement.withinTwoPoints) 个相差不超过 2 分。</li><li>两条无效 Full 轨迹额外消耗 56,974,918 tokens、112 tool calls、84.51 串行分钟和 563.88 credits，作为 harness/adoption failure 成本单列，不进入 arm 均值。</li></ul>

<h2>十三、证据与计量口径</h2><ul><li>质量：每个匿名候选两名 judge 的 100 分 rubric 均值；测试只提供验证状态，不自动增加功能分。</li><li>时间：达到该产品快照前候选与 operator 的累计进程时间；D/E 包含对应规格会话，C/E post-review 包含 pre-review 成本。</li><li>Token/tool：候选、GT operator、规格会话与可识别 subagent session 合计；input 含 cached input，成本先减 cached 再按两档计价。</li><li>成本：冻结价格 input $($pricing.input)、cached input $($pricing.cachedInput)、output $($pricing.output) credits/百万 tokens；reasoning 已包含在 output，不重复计费。</li><li>隔离：私有 single-commit Git common dir、无 remote、候选网络关闭；oracle/GT 与 sibling runs 不在候选工作区。</li></ul>
<div class=note><b>因果边界：</b>F 是完整工作流 bundle，不能把 F 与 A/B 的差异拆成某一个技能的独立因果；D 与 B 也同时改变了 operator 交互与最终规格形态。真正干净的 paired 对比只有 A→C、D→E。n=3 足以发现大效应和失败模式，不足以给出普遍因果定律。</div>

<h2>十四、复刻建议</h2><ol><li>默认先跑 B：极详细 frozen behavior contract，作为低成本强 baseline。</li><li>若需求含大量隐含边界，再加 D：brainstorming + GT operator 审批规格。</li><li>不要单独用一次 code review 试图修复弱规格；review 必须拿完整契约做 behavior gate。</li><li>Full workflow 适合高风险、需求模糊或失败代价大的任务；普通单规则增量应设问答预算与最大 workflow 深度。</li><li>skill adoption 审计必须基于真实 tool call，并检查关键顺序；只扫描全文会被提示词中的技能名称误导。</li></ol>

<h2>十五、可复核文件</h2><ul class=small><li><code>reports/six-arm-summary.json</code>：机器可读汇总、comparisons、dimensions、judge agreement 与成本</li><li><code>reports/run-metrics.csv</code>：18 个产品逐运行指标</li><li><code>reports/treatment-audit.json</code>：真实 tool-call 技能读取审计</li><li><code>reports/product-state-manifest.json</code>：18 个冻结产品哈希</li><li><code>state/blind-map.json</code>：评测完成后的解盲映射</li><li><code>evaluation/results/</code>：36 个 judge JSON、usage 与时长</li><li><code>runs/&lt;run&gt;/</code>：原始会话、operator 决策、命令、diff、测试与元数据</li><li><code>invalidated/</code>：两条不合规 Full 轨迹及可恢复 Git bundle</li></ul>
</main></body></html>
"@
Write-Utf8 (Join-Path $Root 'reports\six-arm-report.html') $html
$summary.arms | Format-Table -AutoSize
