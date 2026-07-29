# Superpowers 综合评价：真正有价值的是需求信息，不是流程密度

> 评估对象：[obra/superpowers](https://github.com/obra/superpowers)  
> 本地固定版本：`d884ae04edebef577e82ff7c4e143debd0bbec99`  
> 评估日期：2026-07-27  
> 证据范围：14 个 skill 全文、8 个真实仓库任务的受控实验、候选 session trajectory、项目 issue、Reddit/X 原始讨论及 Anthropic 公开材料

## 结论

Superpowers 不是没有用。它最重要的贡献，是把 AI coding 中几条真正有效的工程原则写成了可复用流程：先澄清需求、先定位根因、用测试约束行为、完成前取得新鲜验证证据。

但 Full Superpowers 的默认工作流已经过重。它把本来应该按风险触发的工程手段，变成了几乎无条件执行的固定流水线。对明确、局部、可逆的任务，这套流程反复生成 spec、plan、subagent brief、review 和 verification，增加了大量 token 与时间，却没有持续增加关于正确答案的新信息。

八任务正式面板中，Superpowers 的宏平均质量从 bare 的 73.54 提升到 84.08，但代价是每次运行从 8.14 分钟、2.22M candidate tokens 上升到 58.41 分钟、23.44M tokens。质量提升是真实的，成本膨胀也同样真实。更关键的是，内部消融表明：大部分增益来自需求澄清；完整流水线从未超过更轻的最佳处理。

因此，本报告的核心判断是：

> Superpowers 有价值的部分是一组按条件触发的工程原语；它的问题是把这些原语编排成了一条拒绝判断任务复杂度的强制流水线。

如果只保留一个 skill，应当保留 `brainstorming`；如果保留一组最小核心，应当是：歧义检测与需求澄清、`systematic-debugging`、风险边界测试、一次 `verification-before-completion`。其余流程应该由任务风险显式触发，而不是自动串联。

## 证据强度与边界

本报告使用四级证据。不同证据不能混成同一种结论。

| 级别 | 证据 | 能回答什么 | 不能回答什么 |
|---|---|---|---|
| A | 冻结任务、重复运行、盲评、隐藏验收 | 当前模型和当前任务下的质量、成本与可靠性 | 所有模型、所有仓库上的普遍因果规律 |
| B | 原始 session trajectory、命令、diff、测试日志 | token 花在哪里、流程如何展开、哪里重复 | 单条案例不能证明平均因果效应 |
| C | Superpowers 源码、release notes、GitHub issues | 设计意图、规则冲突、真实用户复现的问题 | issue 是自选样本，不代表总体发生率 |
| D | Reddit/X 讨论 | 用户体验、共同痛点、值得检验的假设 | 社交媒体热度、点赞和个案不是受控实验 |

本报告的最终判断以 A/B 证据为主，用 C 解释机制，用 D 检查这些机制是否也出现在真实用户体验中。

## Superpowers 到底是什么

Superpowers 不只是一个提示词，也不只是一个 planning skill。它是由 14 个 skill 组成的软件开发方法论，把开发过程拆成四类动作：

1. 需求和设计：`brainstorming`、`writing-plans`；
2. 执行和隔离：`using-git-worktrees`、`executing-plans`、`subagent-driven-development`、`dispatching-parallel-agents`；
3. 正确性控制：`test-driven-development`、`systematic-debugging`、`requesting-code-review`、`receiving-code-review`、`verification-before-completion`；
4. 收尾和元流程：`finishing-a-development-branch`、`writing-skills`、`using-superpowers`。

本地固定版本共有 14 个 `SKILL.md`，合计 3,322 行、125,392 字节。它本质上是一套通过上下文指令约束模型行为的 harness，不会给模型增加新的编译器、静态分析器或领域数据库。

它的工作流大致是：

```text
using-superpowers
  -> brainstorming
  -> design spec
  -> writing-plans
  -> worktree / execution strategy
  -> TDD implementation
  -> per-task spec review
  -> per-task quality review
  -> fixes and re-reviews
  -> whole-branch review
  -> final verification
  -> branch finishing
```

这条流水线的优点是稳定、可解释、适合交接；缺点是每一层都会读取或重述前序信息。在任务已经明确时，新增步骤主要增加过程置信度，不一定增加结果正确性。

## 第一性原理：一个 workflow 到底靠什么提升开发质量

如果把开发任务拆到底，失败主要来自三类不确定性：

1. **需求不确定性**：模型不知道用户真正要什么；
2. **实现不确定性**：需求已知，但模型不知道代码应如何修改；
3. **验证不确定性**：代码已写，但不知道它是否满足真实验收。

不同 skill 的价值取决于它是否减少了其中一种不确定性。

`brainstorming` 可以向用户获取仓库里没有的信息，因此可能真正改变模型所知道的事实。`systematic-debugging` 可以通过复现、对照和实验获得新的失败证据。测试可以在验收契约已知时排除错误实现。

而 plan、review 和重复 verification 通常不创造新的外部信息。它们主要重新组织或重新检查已有信息。如果候选和 reviewer 共享同一个错误前提，review 只能提高错误方案的一致性。Prometheus trajectory 正好展示了这一点：候选和 reviewer 都不知道完整公共 API 与 fallback 语义，增加 review 没有恢复隐藏契约。

可以用一个简单的判断式描述 workflow 的净价值：

```text
净价值
= 新获得的正确任务信息
+ 避免错误实现的期望损失
+ 降低结果方差的价值
- 上下文重建成本
- 重复验证成本
- 人类等待和监督成本
```

Superpowers 的问题不是右侧成本存在，而是默认假设左侧收益在每个任务上都足够大。

## 八任务正式结果

正式面板覆盖 Go、JavaScript、Python 和 Rust 任务。每个能力单元使用冻结报告中的三次运行结果。

| Treatment | cli/cli | ESLint | pytest plugin | pytest addini | bat sanitize | SQLModel | Axum | Prometheus | 宏平均 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Bare | 79.67 | 54.83 | **95.00** | 79.00 | **85.67** | 85.00 | 72.83 | 36.33 | 73.54 |
| Full Superpowers | **100.00** | **98.17** | 91.33 | **89.33** | 85.00 | **85.67** | **80.50** | **42.67** | **84.08** |

来源：[能力—任务矩阵](./capability-task-score-matrix.md#八任务能力矩阵)。

从质量看，Full Superpowers 在 CLI、ESLint、pytest addini、Axum 和 Prometheus 上高于 bare；在简单 pytest 和 bat 上低于 bare，在 SQLModel 上接近持平。因此它不是稳定负收益，也不是稳定正收益。

成本差异更加一致：

| Treatment | 分钟/run | Candidate tokens/run | Candidate+operator USD/run |
|---|---:|---:|---:|
| Bare | **8.14** | **2.22M** | **$1.08** |
| Full Superpowers | 58.41 | 23.44M | $9.65 |

来源：[质量与成本表](./capability-task-score-matrix.md#质量时间与美元成本)。

Full Superpowers 约为 bare 的 7.2 倍时间、10.6 倍 candidate tokens 和 8.9 倍实现成本。既然成本差异比质量差异稳定得多，真正需要证明的不是“它是否偶尔有帮助”，而是“哪些步骤值得持续支付”。

## 关键 skill 消融：价值主要来自哪里

补充实验把 Full Superpowers 拆成：

- B：bare；
- D：只使用 brainstorming，并允许向 Ground Truth operator 澄清；
- E：brainstorming + targeted code review；
- S：Full Superpowers。

| 任务 | Bare | Brainstorm | Brainstorm + review | Full Superpowers |
|---|---:|---:|---:|---:|
| pytest simple | **95.00 / 1.385M** | 92.25 / 1.759M | **100.00 / 3.716M** | 91.33 / 9.461M |
| bat sanitize | 85.67 / 4.974M | **96.25 / 4.962M** | 90.75 / 8.066M | 85.00 / 50.893M |
| Prometheus | 36.33 / 2.153M | **44.50 / 1.797M** | 41.75 / 6.291M | 42.67 / 17.803M |

单元格式为“盲评分 / session tokens”。来源：[Superpowers 必要性消融补充](./superpowers-necessity-ablation-supplement.md#results)。

这组结果给出三个关键判断。

### Brainstorming 有用，但不是无条件有用

bat 上，brainstorming 以与 bare 几乎相同的 token 获得 10.58 分提升；Prometheus 上提升 8.17 分；简单 pytest 上则下降 2.75 分。它的价值随“未解决的需求信息”变化，而不是随代码行数或语言变化。

CLI 的 2×2 消融更直接：无 brainstorming、无 review 的 C00 为 82.17；只增加 review 的 C01 为 81.17；增加 brainstorming 的 C10 为 98.17；brainstorming 再加 review 的 C11 为 98.33。大部分质量增益来自需求澄清，review 的边际增益接近零。

来源：[CLI critical-skills ablation](../campaigns/critical-skills-ablation-v1/reports/ablation-summary.md)。

### Review 是保险，不是默认质量引擎

在三个新任务里，review 每次都增加时间与 token：pytest 增加 111%，bat 增加 63%，Prometheus 增加 250%。它只在 pytest 提高均分，在 bat 和 Prometheus 上反而下降。

这不说明 review 无用。pytest 的 E arm 把两个 run 都稳定到 100，说明它可以降低尾部风险；bat reviewer 也发现了真实的 DEC/ISO-2022 parser 缺口。问题在于同一个 reviewed run 仍然漏掉隐藏的 8-bit C1 路径。Review 可以发现局部问题，却不能替代正确 oracle。

### Full workflow 没有证明其必要性

三个任务上，Full Superpowers 从未超过更轻的最佳 treatment。与 E 相比，Full 的 token 分别为 pytest 的 2.5 倍、bat 的 6.3 倍、Prometheus 的 2.8 倍，没有对应的质量优势。

最值得保留的不是完整流程，而是一个小内核：歧义检测、只问阻塞性问题、具体验收契约、风险边界 focused tests、一次新鲜最终验证。

## 真实 trajectory：token 花在了哪里

对七个近期任务的 21 条 Full session 以及 CLI 的三条强制 Full session 做保守扫描后，可以看到 skill 的实际使用并不均匀。

| Skill | 约覆盖 run 数 | 观察 |
|---|---:|---|
| `requesting-code-review` | 24/24 | 几乎成为无条件步骤 |
| `brainstorming` | 23/24 | 核心入口 |
| `writing-plans` | 23/24 | 设计后重复生成实施细节 |
| `finishing-a-development-branch` | 23/24 | 在实验 worktree 中多为收尾开销 |
| `verification-before-completion` | 23/24 | 有价值，但与前序测试经常重复 |
| `executing-plans` | 20/24 | 流程调度，不直接增加 oracle |
| `using-git-worktrees` | 18/24 | harness 已隔离时属于重复安全检查 |
| `test-driven-development` | 17/24 | 有已知行为契约时有价值 |
| `receiving-code-review` | 8/24 | 只在 review 反馈循环中出现 |
| `subagent-driven-development` | 7/24 | 是长尾 token 与上下文重建的重要来源 |
| `systematic-debugging` | 4/24 | 真正失败驱动，出现次数反而较少 |
| `dispatching-parallel-agents` | 0/24 | 当前任务没有形成独立并行域 |
| `writing-skills` | 0/24 | 与产品开发任务无关 |

这里的“覆盖”是基于显式 skill 读取和可恢复 session 的保守统计，不等于精确的 per-skill token attribution。多个 skill 同时存在，除 brainstorming/review 消融外，不能把 Full arm 的总成本直接分摊为单个 skill 的因果成本。

### CLI：完整需求几乎替代了完整流程

同一冻结 CLI 任务上：

| Arm | 分数 | 时间/run | Candidate tokens/run | Tool calls/run |
|---|---:|---:|---:|---:|
| Terse bare | 79.67 | 7.47 min | 1.99M | 29.0 |
| Detailed bare | 99.67 | 11.32 min | 3.16M | 41.0 |
| Forced Superpowers | 100.00 | 44.38 min | 23.45M | 228.7 |

来源：[CLI three-arm comparison](../campaigns/detailed-bare-v1/reports/three-arm-comparison.md)。

Detailed bare 没有写 design/spec/plan，没有 GT operator，没有正常 workflow subagent，也没有外部 review 循环，却只比 Forced Superpowers 低 0.33 分。Full 为最后 0.33 分支付了 3.92 倍时间和 7.42 倍 candidate tokens。

#### 新增对比维度：子 Agent 调度成本

只比较总 token 会把“子 Agent 真正在实现”和“ROOT 反复调度、轮询”混在一起。对代表性 `run-01` 的 ROOT 原始 rollout 逐个关联 tool call 与其后的 `last_token_usage` 后，可以单独得到下面这笔账：

| 调度维度 | Detailed bare | Forced Superpowers 平均/run | 代表性 run-01 |
|---|---:|---:|---:|
| 显式 workflow subagent 调度调用 | 0 | 43.33 次 | 74 次 |
| 纯等待：`wait_agent` + `list_agents` | 0 | 3.534M tokens / 25.38 credits / **$1.02 等价** | 6.067M / 40.28 / **$1.61** |
| 完整调度：spawn + send + wait + list | 0 | 4.701M tokens / 33.99 credits / **$1.36 等价** | 7.893M / 53.40 / **$2.14** |
| 调度费用占 candidate | 0% | **14.26%** | **23.61%** |

| Forced run | 纯等待 | 完整调度 | 调度费用占比 |
|---|---:|---:|---:|
| run-01（SDD） | 6.067M / 40.28 credits | 7.893M / 53.40 credits | 23.61% |
| run-04（inline） | 0.116M / 0.78 credits | 0.359M / 2.62 credits | 1.15% |
| run-06（SDD） | 4.419M / 35.10 credits | 5.850M / 45.96 credits | 18.03% |

run-01 的完整调度包含 8 次 `spawn_agent`、9 次 `send_message`、55 次 `wait_agent`、2 次 `list_agents`；不包含子 Agent 真正实现代码的 token、普通 shell/patch、父 Agent 叙述，也排除了等待本地进程的普通 `wait`，因此仍是保守口径。该 run 的 Full candidate 全 session 为 22.631M tokens、226.14 credits（约 $9.05 等价）。换句话说，**在采用 SDD 的代表性运行里，近四分之一费用不是花在实现、测试或审查内容上，而是花在 ROOT 管理子 Agent。** run-04 选择 inline 后调度占比仅 1.15%，说明这笔成本不是“Full 必然税”，而是 SDD 路由选择直接制造的成本。

其中纯等待的输入 cache 命中率约 99.54%。问题不是 cache 失效，而是 57 次状态轮询反复读取长上下文：便宜十倍的重复读取，累积后仍占整条费用的 17.81%。此前只统计 SDD 主阶段得到的 34.96 credits 是该完整等待口径的子集；加入最终 reviewer/fixer 后为 40.28 credits。

证据：[调度成本 JSON](./assets/superpowers-trajectory/cli-subagent-scheduling-cost.json) · [run-01 metrics](../campaigns/forced-bootstrap-v9/reports/metrics.json) · [冻结价格](../campaigns/forced-bootstrap-v9/pricing.json)。美元仅按 GPT-5.6 Terra 标准 token 价折算；套餐内额度的现金增量可能为 0。

这说明 CLI 的主要瓶颈是任务契约缺失，而不是模型缺乏通用开发纪律。Superpowers 的 brainstorming 帮助找到了契约；后续完整流程主要重复处理契约。

### bat：review 找到了真问题，却仍未覆盖真实验收

brainstorm-only 的两条 bat run 都通过隐藏 focused tests，平均 96.25。reviewer 发现一个真实的 `ESC ( 0` DEC/ISO-2022 缺口，但 reviewed run 仍失败于隐藏的 8-bit C1 CSI 路径，而且在失败前声明 focused verification 为绿色。

这不是“review 完全没用”，而是说明 review 只能检查 reviewer 想到的风险。重复完整测试不会自动扩展 oracle。

来源：[bat trajectory findings](./superpowers-necessity-ablation-supplement.md#bat-sanitize)。

### Prometheus：两个不知道答案的 agent 不能互相 review 出答案

四条新 D/E run 全部未通过隐藏套件。review 没能恢复缺失的公共常量、直接 generator API、escaping 语义和 negotiation fallback。E 比 D 多使用 250% tokens，均分反而更低。

来源：[Prometheus trajectory findings](./superpowers-necessity-ablation-supplement.md#prometheus)。

## 14 个 skill 的逐项评价

### 1. `using-superpowers`：最大的问题来源

源文件：[using-superpowers/SKILL.md](../tools/superpowers/skills/using-superpowers/SKILL.md)。

它要求只要有 1% 可能适用就必须调用，并把“这可能太重”定义为需要停止的 rationalization。该规则消除了按成本、可逆性和任务复杂度做判断的空间。

作为 skill router，它预先禁止“不使用 skill”这个选择，相当于让推销者兼任采购审批。它是整个工作流成本失去弹性的总开关。

建议：改成风险分类器，而不是强制 bootstrap。至少支持 `quick / normal / risky` 三种模式。

### 2. `brainstorming`：最有价值，但目标产物过重

源文件：[brainstorming/SKILL.md](../tools/superpowers/skills/brainstorming/SKILL.md)。

它的访谈原语有效：探索上下文、一次问一个问题、给出备选方案、在实现前确认设计。它能把用户持有而仓库中不存在的信息注入 session，这是其他大部分 skill 做不到的。

问题是它不止负责澄清，还强制生成 design doc、commit、自审、用户复审，并只允许转入 `writing-plans`。这使一个有价值的访谈机制与昂贵的规格生产流程绑定。

建议：拆成 `clarify-requirements` 和 `produce-reviewed-spec`。前者按歧义触发，后者只在需要持久交接时触发。

### 3. `writing-plans`：容易重复生成代码

源文件：[writing-plans/SKILL.md](../tools/superpowers/skills/writing-plans/SKILL.md)。

它要求假设执行者不了解仓库，并写出准确文件、完整代码、命令、预期输出和 2–5 分钟粒度步骤。对跨 session 交接有价值，但在同一强模型、同一上下文中，它常常是在实现前再生成一遍实现。

建议：只保留决策、风险、文件范围和验收，不在 plan 中复制完整代码。

### 4. `test-driven-development`：原则有用，普遍铁律有害

源文件：[test-driven-development/SKILL.md](../tools/superpowers/skills/test-driven-development/SKILL.md)。

已知行为契约、bug regression、公共 API 和边界条件适合 tests-first。它能迫使模型观察红灯，防止写出只验证实现细节的测试。

但“先写代码就删除重来”以及对所有功能一刀切，会把纪律置于工程判断之上。测试也不能创造未知 oracle；自写测试全绿只说明实现符合自己选择的契约。

建议：保留 regression-first 与 risky-seam tests；配置、文档、机械迁移不强制完整红绿重构循环。

### 5. `systematic-debugging`：最值得默认保留

源文件：[systematic-debugging/SKILL.md](../tools/superpowers/skills/systematic-debugging/SKILL.md)。

它要求先复现、收集证据、比较模式、提出单一假设、做最小实验，再修改代码。该流程直接增加关于失败原因的新信息，而且只在真实问题出现时触发。

建议：作为 bug/failure 的默认入口保留，但对明显编译错误允许缩短流程。

### 6. `verification-before-completion`：低成本、高价值的完成门禁

源文件：[verification-before-completion/SKILL.md](../tools/superpowers/skills/verification-before-completion/SKILL.md)。

它要求在声明完成前运行新鲜验证并阅读结果。这能抑制无证据的“应该好了”。

边界是：它验证的是被选中的命令，不保证命令覆盖真实需求。正确做法是保留一次高信息量最终验证，删除与 TDD/review/finishing 重复的全套运行。

### 7. `requesting-code-review`：应当是风险保险，而不是默认步骤

源文件：[requesting-code-review/SKILL.md](../tools/superpowers/skills/requesting-code-review/SKILL.md)。

“Review early, review often”对安全、并发、公共 API 和大范围集成有意义；对已完全指定的机械任务，冷启动 reviewer 常常只会发现风格偏好或不可能发生的边界。

建议：要求一个明确的 risk hypothesis，例如“检查路径穿越”“检查跨线程取消语义”。没有风险假设，不启动独立 review。

### 8. `receiving-code-review`：好的行为准则，增量能力有限

源文件：[receiving-code-review/SKILL.md](../tools/superpowers/skills/receiving-code-review/SKILL.md)。

“先验证意见，不表演式赞同，必要时技术性反驳”是正确原则。但现代强模型通常已有这一能力，213 行 skill 的增量收益有限。

建议：压缩成短 checklist，按收到真实 review 时加载。

### 9. `subagent-driven-development`：复杂任务可能有用，简单任务成本爆炸

源文件：[subagent-driven-development/SKILL.md](../tools/superpowers/skills/subagent-driven-development/SKILL.md)。

它通过 fresh implementer、spec review、quality review 和 final review 降低单个 agent 的偏见。但每个 fresh agent 都必须重新读取计划、代码和前序决定。

Superpowers 自身的 [Issue #1120](https://github.com/obra/superpowers/issues/1120) 给出了典型复现：一个 5 行文件触发 6–7 次 agent 调用，成本约为直接写入的 10–15 倍；根因正是缺少 task complexity gate。

建议：只对能独立交付、需要判断、blast radius 较大的任务启用。机械任务由 controller 直接完成。

### 10. `executing-plans`：流程胶水，不是质量来源

源文件：[executing-plans/SKILL.md](../tools/superpowers/skills/executing-plans/SKILL.md)。

它负责读取 plan、逐项执行和进入 finishing。它能维持长任务状态，但不直接增加需求、实现或验证 oracle。

建议：计划已经足够短且在同一 session 时省略；跨 session 或多人交接时保留。

### 11. `dispatching-parallel-agents`：省 wall time，不省总 token

源文件：[dispatching-parallel-agents/SKILL.md](../tools/superpowers/skills/dispatching-parallel-agents/SKILL.md)。

多个独立故障域适合并行，例如互不相关的测试失败或多个独立仓库调查。但并行只压缩时间，不会消除每个 agent 的上下文成本；共享文件和共享决策还会带来冲突。

建议：先证明任务独立，再并行。不要把任务列表长度误认为并行性。

### 12. `using-git-worktrees`：有价值的安全工具，但经常由 harness 重复提供

源文件：[using-git-worktrees/SKILL.md](../tools/superpowers/skills/using-git-worktrees/SKILL.md)。

普通本地开发中，隔离工作区、检查 ignore、验证 clean baseline 都有价值。本实验 harness 已经为每条 run 创建冻结 worktree，再执行相同流程不会提升产品正确性。

建议：先检测平台是否已经隔离；若已隔离，立即退出，不继续安装依赖或重复完整 baseline。

### 13. `finishing-a-development-branch`：真实 Git 工作流有用，自动实验中多余

源文件：[finishing-a-development-branch/SKILL.md](../tools/superpowers/skills/finishing-a-development-branch/SKILL.md)。

合并、PR、保留和丢弃菜单适合互动开发。但在 detached、harness-owned、无需发布的实验 worktree 中，这不是产品质量步骤。

建议：检测自动化环境后只运行一次最终验证并返回结果，不进入集成菜单。

### 14. `writing-skills`：只适合 skill 作者

源文件：[writing-skills/SKILL.md](../tools/superpowers/skills/writing-skills/SKILL.md)。

它要求用 pressure scenarios、subagents 和多轮 micro-tests 测试流程文档。对编写高约束 skill 有参考价值，与普通产品开发无关。它本身长达 689 行，也暴露了 Superpowers 倾向通过重复说明换取遵循率的设计风格。

建议：保持完全按需，不进入产品开发 catalog 的常规决策路径。

## 项目自身 issue 已经暴露的弱点

社交媒体吐槽不是唯一证据。Superpowers 自己的 issue 中已经出现了与实验相同的机制。

### Token 与 review loop

- [Issue #750：Superpowers consume a lot of tokens in OpenCode with Codex](https://github.com/obra/superpowers/issues/750)：用户报告跳过 spec review 后用量下降约 50%，并认为强制 subagent development 更贵、结果更差；维护者指出用户指令应优先，但这也说明默认耦合给用户造成了真实摩擦。
- [Issue #1120：simple task 可跳过 reviews](https://github.com/obra/superpowers/issues/1120)：5 行文件触发 6–7 个 cold-start agents，约 10–15 倍成本；issue 明确把根因归为缺少 complexity gate。
- [Issue #350：Codex subagents 再次使用 Superpowers](https://github.com/obra/superpowers/issues/350)：主 agent 已有计划，子 agent 又重新规划并询问执行方式，形成嵌套工作流和 token 浪费。

### 与项目规则和用户选择冲突

- [Issue #939：brainstorming 忽略 CLAUDE.md 输出路径](https://github.com/obra/superpowers/issues/939)：具体、靠近当前动作的硬编码路径压过了早先加载的用户路径偏好。
- [Issue #992：executing-plans 静默切换 subagent-driven-development](https://github.com/obra/superpowers/issues/992)：用户明确选择 executing plans，skill 因检测到 subagent 能力而改走另一条路线。

这两类问题的共同机制是 instruction salience：文档虽然声明“用户规则优先”，但强命令、更具体的路径和紧邻动作的规则更容易赢得模型注意力。理论优先级不等于实际遵循率。

### 跨 harness 适配成本

- [Issue #647：Codex review workflow 假设不存在的 Task/subagent dispatch](https://github.com/obra/superpowers/issues/647)。
- [Issue #237：Claude Code subagents 缺失 bootstrap context](https://github.com/obra/superpowers/issues/237)。
- [Issue #1077：review skill 被误当 agent type](https://github.com/obra/superpowers/issues/1077)。

Superpowers 试图跨 Claude Code、Codex、OpenCode 等环境复用同一方法论。覆盖面越大，skill 就越需要平台分支和兼容说明；这些说明又继续增加上下文和维护成本。

## Reddit 原始讨论

Reddit 讨论不是受控实验，但多个独立用户重复描述了与 trajectory 相同的问题。

### 正面经验

- [A Rave Review of Superpowers](https://www.reddit.com/r/ClaudeAI/comments/1sastem/a_rave_review_of_superpowers_for_claude_code/)：作者认为 brainstorming、方案比较和设计对齐明显优于默认 plan mode；评论同时批评重复问题和流程时间。
- [Does anyone still use superpower?](https://www.reddit.com/r/ClaudeAI/comments/1u699kg/does_anyone_still_use_superpower_is_it_still/)：有用户通过 brainstorming 的 A/B UI mockup 迭代出更好的设计语言，也有人明确表示只长期使用 brainstorming。
- [Claude Code's Superpowers plugin actually delivers](https://www.reddit.com/r/ClaudeCode/comments/1r9y2ka/claude_codes_superpowers_plugin_actually_delivers/)：支持者认为 brainstorming 能填补模糊需求中的空白，评论中也有人把 brainstorming 与 systematic debugging 称为真正的 game changers。
- [Are Superpowers overkill for Opus?](https://www.reddit.com/r/ClaudeAI/comments/1sy1zzf/are_superpowers_overkill_for_opus_47/)：较成熟的观点不是全开或全关，而是普通任务裸跑、隐藏复杂度用 brainstorming、合规高风险功能才使用完整 SDLC harness。

这些正面案例的共同点不是“流程越多越好”，而是需求存在真实歧义、用户愿意参与决策、错误方向的返工成本较高。

### 负面经验

- [Why I removed Superpowers from Claude](https://www.reddit.com/r/ClaudeCode/comments/1upt8mr/why_i_removed_superpowers_from_claude/)：作者认为小中型任务被迫写完整 spec，subagent 为每个任务重建 context，最终在两天内卸载；高赞评论直接指出 Superpowers 自身缺少 context-aware mode selection。
- [Superpowers burned through my limit](https://www.reddit.com/r/claude/comments/1rzm394/superpowers_burned_through_my_limit/)：用户把消耗归因于 plan、agent review、fix 和 repeated review；有人最后只保留 brainstorm mode。
- [Is Superpowers worth it on a Pro plan?](https://www.reddit.com/r/ClaudeAI/comments/1uatdmp/is_the_superpowers_skill_worth_it_on_a_pro_plan/)：支持者认为前置 token 可减少返工，反对者认为它过于通用、不适配具体代码库；较平衡的建议是只在复杂任务启用需要的阶段。
- [obra/superpowers overkill](https://www.reddit.com/r/ClaudeCode/comments/1uyy7y1/obrasuperpowers_overkill/)：用户抱怨简单任务也自动进入 brainstorming、spec 和 review；评论建议按“复杂且架构性”与“局部可逆修改”区分。
- [Superpowers and Reviewing](https://www.reddit.com/r/ClaudeAI/comments/1tlvwfi/superpowers_and_reviewing/)：用户发现 spec/plan 反复 review 仍持续发现新问题。这既说明 review 能找问题，也说明“再 review 一次”没有自然终点。
- [How do you handle the review workflow?](https://www.reddit.com/r/ClaudeAI/comments/1qj1zjg/using_claude_code_obrasuperpowers_how_do_you/)：长时间不可见执行、权限请求和过早 PR 是主要摩擦；有用户直接关闭 code review，以换取更快反馈。

Reddit 上最接近本实验结论的说法是：只保留 brainstorming，subagent execution 是 token hog；或者从项目中抽取真正有用的原则，写成触发范围更窄的自定义 skill。

## X 原始讨论

X 的搜索结果更偏传播性内容，正面帖子常把“方法论完整”直接等同于“结果更可靠”；负面帖子更分散，部分中文转述缺少可稳定访问的原始 status。以下只列本次能够追到的直链。

### 能核验的原始链接

- [Srishti：把 Superpowers 描述成“actual engineers”](https://x.com/NieceOfAnton/status/2035014556645564446)：重点宣传 spec-first、每项 2–5 分钟、fresh subagent、双 review、tests-before-code。它准确描述了流程，却没有给出与 bare 的对照成本或隐藏验收。
- [Rituraj：称其为 mandatory infrastructure](https://x.com/RituWithAI/status/2033895172237574571)：把 agent 类比为需要强制 TDD 的 chaotic junior developer。这代表早期正面叙事：流程纪律本身被视为主要价值。
- [nazha：Superpowers “想法挺好，但是 not work”](https://x.com/xiaokedada/status/1999130871505592344)：讨论的重点是 skill 自动激活不可靠，并链接 Claude Code issue 和自动激活方案。这指出的是 Markdown skill 的概率性触发问题。
- [Neo：将 Superpowers 列入精选开发技能](https://x.com/code_87k/status/2035877130874351939)：典型工具清单式传播，能说明知名度，不能说明净效果。

### 无法独立核验的转述

本次未在公开搜索结果中找到以下原话对应的稳定 X status，因此不把它们作为事实证据：

- “I just say hi, don't load the superpowers skill, O, my token”；
- brainstorming 用 311 秒只问出第一个问题的对照；
- Opus 5 + Superpowers 运行 8 小时且因“test everything”失败；
- “Superpowers 这类 skill，该退环境了”的具体原始帖子。

这些说法描述的机制与实验结果相容，但“相容”不等于“已核验”。如果后续取得原始 status URL，可以补入报告并记录发布日期、模型、任务和对照条件。

## “Claude Code 删除 80% system prompt”意味着什么

近期公开讨论称 Anthropic 对 Opus 5/Fable 5 等新模型削减了 Claude Code 超过 80% 的系统提示，并称 coding eval 没有可测下降。[一篇明确写出证据限制的汇总](https://magica.com/news/anthropic-claude-code-system-prompt-reduction)同时指出：该变化是模型特定的，部分指导转移到工具和按需 skills，而且 Anthropic 没有公开测试集、baseline 和逐项数据。

这件事支持一个方向：更强模型已经把更多行为内化到权重中，过长、过细、互相重叠的通用规则可能约束模型，而不是帮助模型。

但它不能证明“提示越短越好”。Anthropic 在 2026 年 4 月的[官方 Claude Code 质量事故复盘](https://www.anthropic.com/engineering/april-23-postmortem)中披露，一条减少 verbosity 的系统提示与其他变化组合后伤害了 coding quality，最终被撤回。

正确结论不是删除所有规则，而是使用“最小充分约束”：

- 把稳定、安全、不可违反的规则放在系统或工具边界；
- 把项目事实放在仓库上下文；
- 把任务特定流程按需加载；
- 不要用长篇通用教程重复模型已经掌握的常识。

## 综合优点

### 它把工程纪律产品化了

很多用户并不会主动要求需求澄清、回归测试、根因分析和完成验证。Superpowers 提供了开箱即用的行为模板，尤其适合没有自建 harness 的团队、新手和容易跳步的较弱模型。

### Brainstorming 能获得真实的新信息

当用户持有产品决策、兼容性边界或成功标准时，结构化提问能显著降低错误方向的概率。CLI 和 bat 消融已经证明这一点。

### Systematic debugging 和 verification 的机制稳健

这两个 skill 分别从失败证据和完成证据入手，成本与任务事件绑定，而不是无条件生成文档。它们是最接近“低成本通用增益”的部分。

### 对高风险、长周期、多人交接任务有意义

在金融、合规、安全、数据迁移、大型公共 API 等错误成本高的环境中，spec、review、可追溯 commit 和阶段门禁可能值得其成本。这里的目标不是最快写出 patch，而是降低交付方差并形成审计记录。

## 综合弱点

### 缺少复杂度和可逆性分类

这是最根本的弱点。一个 5 行机械文件和复杂集成可以进入相同 review loop。任务越简单，固定流程税占比越高。

### 把信息获取与文档生产绑定

Brainstorming 的有效部分是问出缺失信息；强制 design doc、commit、复审和 writing plan 是另一种需求。二者绑定后，用户无法只购买前者。

### 多 agent review 存在冷启动乘数

Fresh context 避免了污染，也丢失了共享理解。每个 implementer/reviewer 都重新读取计划和代码。除非 reviewer 引入不同模型、不同工具或明确风险假设，否则独立性不等于新信息。

### 自写测试容易形成自洽闭环

模型选择契约、写实现、再写测试验证该契约，可能得到大量绿色测试，却仍偏离隐藏需求。Prometheus 是最明显案例。

### 通用规则与强模型、项目规范发生边际重叠

强模型已经掌握 TDD、worktree 和基本 review 常识；成熟仓库也已有 AGENTS.md、CI 和 review 规范。Superpowers 的增量价值随模型和仓库成熟度下降，冲突面却上升。

### “非协商”语言削弱了工程判断

把 overkill 判断定义成 rationalization，可以提高旧模型遵循率，也会阻止新模型根据风险和成本主动缩短流程。纪律 skill 最终压过了判断力。

## 哪些场景应该使用

### 推荐使用完整或接近完整流程

- 需求跨多个子系统，存在真实架构权衡；
- 公共 API、数据库迁移、安全、并发、支付或合规功能；
- 错误代价高、回滚困难；
- 需要跨 session、跨人员或跨模型交接；
- 用户希望获得 design/spec/plan 作为长期项目资产；
- 使用较弱、容易跳步的模型，且 token 成本不是主要约束。

### 推荐只使用 brainstorming

- 用户表达的是目标而不是验收契约；
- 存在两个以上合理解释；
- 用户掌握仓库外的产品决策；
- UI、交互、数据语义或兼容策略需要选择；
- 选错方向后的返工明显大于十分钟问答成本。

### 推荐裸跑或轻流程

- 修改小、明确、局部、可逆；
- 验收已经完整写在 issue 或测试里；
- 机械重命名、配置更新、文档、小型 bug fix；
- harness 已提供 worktree、测试、审查和发布门禁；
- 强模型熟悉代码库，用户能够快速检查 diff。

## 建议的 Superpowers Lite

如果要把 Superpowers 改成适合当前强模型的版本，入口不应是“有 1% 可能就调用”，而应先分类。

```text
1. 任务是否存在需求歧义？
   是 -> brainstorming，直到验收契约稳定

2. 是否已经有真实失败？
   是 -> systematic debugging

3. 修改是否高 blast radius 或难回滚？
   是 -> short plan + targeted review

4. 是否有多个真正独立的执行域？
   是 -> selective parallel/subagents

5. 否则
   -> 直接实现 + focused tests + 一次 final verification
```

具体应删减：

- 删除 `using-superpowers` 的 1% 强制规则；
- brainstorming 默认只输出共同理解，不强制落盘；
- 只有需要交接时才生成 design spec；
- plan 不复制完整代码；
- review 必须绑定明确风险假设；
- mechanical task 跳过 cold-start reviewers；
- harness 已隔离时跳过 worktree setup；
- full suite 最多在最终门禁运行一次；
- 把 model capability 和 project maturity 纳入 routing。

## 最终评价

Superpowers 解决过一个真实问题：早期 coding agent 太容易直接写代码、遗漏约束、跳过测试，并在没有证据时宣布完成。它用高密度、重复编码的流程规则换取了稳定遵循。这也是它流行的原因。

但模型能力、原生 agent harness 和仓库规范都在快速进化。原来用于扶住模型的外部流程，会逐渐与模型自身能力重叠。此时继续无条件执行全部步骤，得到的不是更多正确性，而是更多过程产物、更多冷启动上下文和更昂贵的自信。

因此，Superpowers 不应被简单判为“有用”或“过时”。更准确的评价是：

> 它的工程原则仍然有价值；它的默认路由策略已经落后于强模型时代。Brainstorming 是发动机，systematic debugging 和 verification 是安全带，完整 spec-plan-subagent-review 流水线则应当成为高风险任务的选装件，而不是每次启动都必须背上的车架。

对于当前使用强模型的工程师，最佳实践不是原样安装后宗教式执行，也不是完全卸载，而是读完 skill，保留真正减少不确定性的部分，把其余步骤改成由风险、歧义、可逆性和交接需要触发。

## 证据索引

### 本地实验

- [八任务能力—任务矩阵](./capability-task-score-matrix.md)
- [Superpowers 必要性消融补充](./superpowers-necessity-ablation-supplement.md)
- [CLI detailed bare vs Forced Superpowers](../campaigns/detailed-bare-v1/reports/three-arm-comparison.md)
- [CLI critical-skills ablation](../campaigns/critical-skills-ablation-v1/reports/ablation-summary.md)
- [ESLint six-arm report](../campaigns/eslint-error-class-names-6arm-v1/reports/six-arm-summary.json)

### Superpowers 项目

- [obra/superpowers](https://github.com/obra/superpowers)
- [Release notes](https://github.com/obra/superpowers/blob/main/RELEASE-NOTES.md)
- [Issue #750：token usage](https://github.com/obra/superpowers/issues/750)
- [Issue #1120：simple tasks review spiral](https://github.com/obra/superpowers/issues/1120)
- [Issue #350：nested subagent workflow](https://github.com/obra/superpowers/issues/350)
- [Issue #939：CLAUDE.md path override](https://github.com/obra/superpowers/issues/939)
- [Issue #992：execution strategy override](https://github.com/obra/superpowers/issues/992)

### Reddit

- [Rave review](https://www.reddit.com/r/ClaudeAI/comments/1sastem/a_rave_review_of_superpowers_for_claude_code/)
- [Is it worth it on Pro?](https://www.reddit.com/r/ClaudeAI/comments/1uatdmp/is_the_superpowers_skill_worth_it_on_a_pro_plan/)
- [Overkill for Opus?](https://www.reddit.com/r/ClaudeAI/comments/1sy1zzf/are_superpowers_overkill_for_opus_47/)
- [Still needed?](https://www.reddit.com/r/ClaudeAI/comments/1u699kg/does_anyone_still_use_superpower_is_it_still/)
- [Why I removed it](https://www.reddit.com/r/ClaudeCode/comments/1upt8mr/why_i_removed_superpowers_from_claude/)
- [Burned through my limit](https://www.reddit.com/r/claude/comments/1rzm394/superpowers_burned_through_my_limit/)
- [Overkill](https://www.reddit.com/r/ClaudeCode/comments/1uyy7y1/obrasuperpowers_overkill/)
- [Review workflow](https://www.reddit.com/r/ClaudeAI/comments/1qj1zjg/using_claude_code_obrasuperpowers_how_do_you/)

### X

- [Srishti：spec-first / fresh subagents / double review](https://x.com/NieceOfAnton/status/2035014556645564446)
- [Rituraj：mandatory infrastructure / TDD](https://x.com/RituWithAI/status/2033895172237574571)
- [nazha：skill activation criticism](https://x.com/xiaokedada/status/1999130871505592344)
- [Neo：工具清单式推荐](https://x.com/code_87k/status/2035877130874351939)

### Anthropic 与系统提示讨论

- [Anthropic：Claude Code quality postmortem](https://www.anthropic.com/engineering/april-23-postmortem)
- [80% system-prompt reduction：带证据限制的整理](https://magica.com/news/anthropic-claude-code-system-prompt-reduction)
