# Agentic Coding 工作流的质量、成本与轨迹：一项多任务探索性实证研究

> 中文技术母稿 v0.2 · 2026-07-28  
> 深入案例：Superpowers 6.1.1；参照条件：Bare、Grill Me、OpenSpec、Ponytail；探索性替代方案：MatrixSpec L0  
> 研究定位：基于冻结实验与历史 campaign 的探索性经验报告，不是随机化因果研究，也不是已完成同行评审的正式论文。

## 摘要

Agentic coding 能力包把需求澄清、规格、计划、测试、子 Agent 执行和代码审查组织为可复用工作流，但这些步骤的质量收益与计算成本仍缺少细粒度证据。本文在八个冻结代码任务上比较六种代表配置，每格独立运行三次，并对 Superpowers 追加小样本消融与 Return-aware trajectory 分析。八任务诊断面板中，Superpowers 的处理标签盲化评分由 Bare 的73.54提高到84.08，已记录 candidate-session tokens 则由2.22M/run增至23.44M/run；三个消融任务未显示Full具有稳定的额外质量收益。一条CLI subagent-driven轨迹中，与显式协作动作相关的ROOT回合用量占candidate费用的23.61%，显示控制面成本不可忽略。MatrixSpec L0的连续评分更高、已记录Token更低，但完整hidden-suite通过数为13/24，少于Superpowers的16/24；两者operator协议不同，且L0是观察2×2结果后事后选取、尚无held-out验证的代表arm。本文因而不判定某一能力包普遍获胜，而提出一个待验证的解释：工作流的净价值更可能来自新增任务信息、失败证据与明确风险控制，而不是固定步骤数量本身。

**关键词：** Agentic Coding；AI Coding Workflow；Superpowers；Multi-Agent；Token Cost；Trajectory；Ablation Study；Specification-driven Development

## 1. 引言

代码 Agent 的能力正在从单轮补丁生成扩展到多阶段工作流。一个常见做法是把需求澄清、规格、计划、测试驱动实现、子 Agent 分工、审查和最终验证串联起来，希望用软件工程纪律减少遗漏与过早完成。这种方向有现实基础：代码任务的失败经常不是语法错误，而是需求契约缺失、验证证据不足或修改过程失控。

现有研究主要从两个方向推进。一类工作通过更好的代码环境与搜索策略提高问题解决率；另一类工作开始测量长轨迹、多 Agent 编排和上下文积累带来的开销。然而，对于同一个强模型，完整流程相对轻量澄清究竟增加了什么、哪些环节只是重复已有信息，以及控制面 Token 如何进入总成本，公开证据仍然有限。

本文把 Superpowers 作为深入案例。它把完整软件工程流程表达得较系统，因此适合观察流程收益、失败方式与计算成本。Bare、Grill Me、OpenSpec 和 Ponytail 提供不同强度的参照坐标；MatrixSpec L0 则作为一个包含不同文档、阶段和 operator 协议的探索性复合配置。这里的目标不是排出“能力包排行榜”，而是分析质量、精确验收和资源消耗何时给出一致或冲突的信号。

研究使用八个冻结的真实代码任务。核心矩阵包含六种代表配置、每格三次独立运行；补充实验包含 Superpowers 三任务必要性消融、CLI brainstorming × review 2×2，以及由原始 rollout 重建的 Return-aware session tree。所有失败、超时和未完成轨迹均保留。由于核心矩阵汇总自多个历史 campaign、重复数较少，MatrixSpec 又可能受开发面板适配影响，本文把结果定位为描述性、探索性证据，而不是总体性能估计或组件级因果结论。

全文的中心问题是：**工作流新增的计算，是否同时带来了新的任务信息、失败证据或明确风险控制？** 本文先报告质量、hidden tests 与成本的完整矩阵，再用消融与轨迹解释 Superpowers 的收益和开销，最后讨论 MatrixSpec 这一复合配置为何在部分任务上呈现不同的质量—成本形态，以及现有实验还不能证明什么。

主要发现与贡献如下：

1. Superpowers相对Bare的面板连续评分高10.54分，但已记录candidate-session tokens为10.6倍；24条运行的完整hidden-suite通过数为16。
2. 三任务小样本消融中，包含operator澄清的brainstorming treatment信号最强，targeted review结果不一致；这只形成轻量内核假设，不能据此判定其余skills无效。
3. Return-aware session tree显示父协调器统计会漏掉子树，多Agent协作相关ROOT回合与上下文回放形成不可忽略的记录成本。
4. MatrixSpec L0呈现另一种探索性权衡，但连续评分、精确验收、operator信息预算和事后选arm阻止简单胜负结论。

## 2. 相关工作与研究定位

### 2.1 代码 Agent 的任务、接口与执行环境

[SWE-bench](https://arxiv.org/abs/2310.06770)把真实 GitHub issue 与仓库级修改组织成可复现实验任务；[SWE-agent](https://arxiv.org/abs/2405.15793)进一步说明 Agent—Computer Interface 会直接影响模型使用仓库和工具的能力；[OpenHands](https://arxiv.org/abs/2407.16741)则把代码编辑、命令执行、网页与多 Agent 协作放进开放平台。这些工作说明，代码能力的测量对象不是裸模型，而是模型、接口、工具和控制策略组成的系统。

### 2.2 简单流程与复杂编排

[Agentless](https://arxiv.org/html/2407.01489)展示了定位、修复与验证构成的简单三阶段流程也能在仓库级任务上取得竞争力，提示系统复杂度并不自动等于效果。[Anthropic 的工程总结](https://www.anthropic.com/engineering/building-effective-agents)与[OpenAI 的实践指南](https://openai.com/business/guides-and-resources/a-practical-guide-to-building-ai-agents/)都建议从最简单可行方案开始，只在任务确实需要时增加 evaluator、orchestrator 或多 Agent。本文把这一工程判断转化为可观察问题：新增流程的质量收益是否覆盖其上下文、调用与协调成本。

[Reflexion](https://arxiv.org/abs/2303.11366)利用外部或模拟反馈和语言记忆迭代改进代码与推理；[CodeCoR](https://arxiv.org/abs/2501.07811)让多个角色生成代码、测试和修复建议，并以执行结果筛选候选。这些工作说明reflection、review和角色分工在特定基准上可能有效，但研究对象主要是算法题或生成任务，通常没有同时回答仓库级工作流的operator信息预算、完整session-tree Token和固定流程必要性。本文的RQ2因此关注完整workflow相对轻量处理的增量，而不是否定review或multi-agent本身。

### 2.3 轨迹长度与 Token 效率

[AgentDiet](https://arxiv.org/html/2509.23586)把长轨迹中的历史积累视为成本与性能瓶颈，并研究轨迹压缩；[Tokenomics](https://arxiv.org/html/2601.14470)从软件工程 Agent 轨迹中分析 Token 在不同阶段的分布。这些研究关注“用了多少 Token”以及“Token 花在哪个阶段”。本文进一步区分父协调器、完整 session tree 和显式协作调度回合，并把它们与任务级质量、hidden suite 和 operator 交互并列观察。

### 2.4 本文的证据边界

本文不是对所有 Agent 框架的综合 benchmark。它是一份以 Superpowers 为重点案例、以六种配置为坐标、以 MatrixSpec 为探索性复合对照的经验报告。研究单位是一次独立候选运行；各任务均值与八任务宏平均只描述当前预选诊断面板。后文的轨迹解释用于提出机制假设，不能替代组件级随机消融。

## 3. 研究问题

本文提出四个研究问题。

### RQ1：完整 Agentic coding workflow 是否提高实现质量，代价是什么？

比较六个代表条件在八个任务上的处理标签盲化评分、隐藏测试、campaign-recorded implementation duration、candidate session-tree tokens、工具调用和 API-equivalent 成本。重点报告 Superpowers 相对 Bare 的逐任务质量差异与资源点估计，不用宏平均替代运行级不确定性。

### RQ2：Superpowers 的质量增益来自哪些步骤？

比较 Bare、brainstorming-only、brainstorming + targeted review 与 Full Superpowers，并结合 CLI brainstorming × review 2×2，区分信息获取、风险保险与固定流程税。

### RQ3：Superpowers 的 Token 花在了哪里？

从四条代表性 Return-aware session tree 分析 ROOT 与子 Agent 的过程结构；从 token events 分离父协调器、完整候选 session tree、显式 spawn/send/wait/list 调度，以及缓存输入、非缓存输入、输出和 reasoning output。

### RQ4：不同工作流组织方式呈现何种质量—可靠性—成本权衡？

使用 MatrixSpec L0 作为探索性复合对照，比较其连续盲评分、hidden-suite 完整通过率、Token 结构和任务敏感性；轨迹只用于判断结果是否与 artifact confirmation、阶段状态、上下文旋转和 bounded review 等机制解释一致，不用于识别单个组件的因果贡献。

## 4. 分析维度与操作性定义

如果把代码任务拆到底，候选失败主要来自三类不确定性：

1. **需求不确定性**：模型不知道用户真正要什么，包括公共 API、兼容策略、错误语义、分页与边界行为。
2. **实现不确定性**：需求已知，但模型没有找到正确代码路径、抽象或修改方法。
3. **验证不确定性**：实现已完成，但系统不知道它是否满足真实验收，或者自写测试只覆盖了自选契约。

本文把工作流可能产生的直接质量增益归纳为三个分析维度。这是后验解释框架，不是穷尽性定理：

- **获得新需求信息**：向用户或 Ground Truth operator 询问仓库里不存在的产品决定。
- **获得新失败信息**：通过复现、对照、最小实验、真实测试或运行时证据发现错误。
- **降低实现方差**：在契约已知时，用 TDD、明确风险 review 和新鲜最终验证降低偶发失败。

结果部分将据此区分新增信息、验证证据和过程开销；讨论部分再回到下面的启发式核算式：

```text
工作流净价值
= 新获得的正确任务信息
+ 新获得的失败证据
+ 避免错误实现的期望损失
+ 降低结果方差的价值
- 上下文重建与回放
- 重复验证
- 子 Agent 调度与等待
- 人类监督和交互成本
```

plan、review 与 verification 不是天然无效；问题在于它们是否引入了不同 oracle、不同工具、不同风险假设或新的运行证据。如果 candidate 与 reviewer 共享同一份不完整 spec，review 可能提高内部一致性，却不能凭空创造缺失的公共 API 和 fallback 语义。

## 5. 研究对象

### 5.1 Bare

Bare 使用冻结任务提示和仓库自身说明直接实现，不注入外部能力包。它不是“无工程能力”的模型，而是强模型在原生 CLI、仓库规范和 harness 约束下的表现。Bare 因此测量的是能力包相对现代强模型与成熟仓库的增量价值，而不是相对一个不会测试、不会 review 的空白模型。

### 5.2 Superpowers 6.1.1 Full

固定版本为提交 `d884ae04edebef577e82ff7c4e143debd0bbec99`。本地快照包含 14 个 `SKILL.md`，合计 3,322 行、125,392 字节。主要流程为：

```text
using-superpowers
  → brainstorming
  → design spec
  → writing-plans
  → worktree / execution strategy
  → TDD implementation
  → per-task spec review
  → per-task quality review
  → fixes and re-reviews
  → whole-branch review
  → final verification
  → branch finishing
```

Superpowers 本质上是一个通过上下文指令约束模型行为的 workflow harness。它提供工程方法和路由，不提供新的编译器、静态分析器或领域数据库。其优势是稳定、显式和可交接；本实验测量的Forced Full treatment则在不同任务复杂度上都执行完整链条。

### 5.3 Grill Me、OpenSpec 与 Ponytail

- **Grill Me** 代表轻量、强制性的需求拷问，重点在实现前暴露模糊点。
- **OpenSpec core** 代表 propose/apply 式规格驱动流程。
- **Ponytail full** 代表更强调实现纪律、代码节省与局部约束的能力包。

三者用于定位“轻量澄清”“规格产物”和“实现约束”相对 Bare 与 Full Superpowers 的位置。本文不对其内部机制做与 Superpowers 同等深度的源码审计。

### 5.4 MatrixSpec L0

固定快照为 `tools/matrixspec-profiled` 提交 `8a6f159d5766bdd59eaff7d8ccd12a35b4f1136d`，npm包名为 `matspec-community`、CLI显示名为 MatSpec、版本为 `0.4.1-beta.3`。为与仓库和campaign命名一致，本文统一称该系统为 MatrixSpec；配置名采用manifest中的 `light`，简写为L。L0表示Light profile、实现前无预生成全量 `spec.md/design.md`。主要阶段为：

```text
proposal → delta-spec → tasks → implementation → review → done
```

文档阶段要求 product operator 对当前完整 artifact 做确认，而不是只回答候选主动想到的问题。阶段内复用 thread，阶段边界旋转 thread，以 confirmed artifacts 传递跨阶段状态。实现后进行有上限的独立 review/repair，最后 `done` 才把接受的 delta 与最终代码同步到全量文档。

### 5.5 冻结版本索引

| 配置 | 仓库/包 | 冻结版本 |
|---|---|---|
| Superpowers Full | `obra/superpowers` | commit `d884ae0`，release 6.1.1 |
| Grill Me | `mattpocock/skills` | commit `ed37663` |
| OpenSpec core | `Fission-AI/OpenSpec` | commit `19d4171`，version 1.6.0 |
| Ponytail full | `DietrichGebert/ponytail` | commit `16f2980`，declared 4.8.4 |
| MatrixSpec L0 | `OpenMatrix/MatrixSpec` / `matspec-community` | commit `8a6f159`，0.4.1-beta.3-profiled |

Bare不注入外部能力包。完整commit与安装规则保存在各 `packs/capabilities/*/capability.json`。

## 6. 实验设计

### 6.1 任务面板

八个任务覆盖四种语言和多类风险：

| 任务 | 语言/仓库 | 主要难点 | 面板角色 |
|---|---|---|---|
| CLI item-list fields | Go / cli | flag 冲突、分页、渲染、错误语义 | 高需求歧义 |
| ESLint caught error class names | JavaScript | 行为边界与兼容约束 | 需求枚举 |
| pytest plugin entry points | Python | 小而明确的路径复用 | 低歧义负对照 |
| pytest addini type expressions | Python | 类型表达式、兼容和文档 | 中等复杂度 |
| bat sanitize | Rust | ANSI/C1、安全边界、CLI/API | 安全敏感 parser |
| SQLModel field constraints | Python | schema/API 兼容 | 中等公共契约 |
| Axum custom executor | Rust | 公共 trait、HTTP/2、builder composition | 跨模块公共 API |
| Prometheus UTF-8 negotiation | Python | 四种 escaping、版本协商、fallback | 高隐藏契约 |

每个 task × representative capability 单元为三次运行。六个代表能力条件因此形成 `8 × 6 × 3 = 144` 条核心候选轨迹。MatrixSpec 完整 2×2 为 `8 × 4 × 3 = 96` 条，其中 L0 的24条已包含在核心矩阵；L1/S0/S1 额外提供72条内部消融轨迹。

### 6.2 冻结与隔离

候选仓库遵循以下约束：

- 单一冻结 baseline commit；
- 候选 worktree 无 remote 和上游历史；
- 候选网络与 web search 禁用；
- 每条 run 使用隔离 `CODEX_HOME`；
- capability 以固定本地快照安装，不依赖用户全局状态；
- Ground Truth、参考实现、rubric 与隐藏 focused tests 对候选不可见；
- operator 在只读参考工作区中回答产品问题，不提供代码、路径、符号、补丁或测试答案。

### 6.3 Ground Truth operator

需要澄清的处理条件可以向独立 operator 提问。operator 拥有完整冻结 task、contract、rubric 与参考实现，只返回行为层答案。operator tokens、时间和 credits 单独记录，不混入 candidate session-tree tokens。

这是实验设计中最重要也最需要约束解释的部分。operator 模拟“知道产品真实意图的人”，不是自动生成隐藏测试提示。Superpowers 的 operator 主要回答候选问题；MatrixSpec 的 operator 还审核当前阶段 artifact 是否完整记录相关 Ground Truth。因此，两者比较包含 workflow 如何使用同一个 oracle 的差异，而不仅是文档模板差异。

### 6.4 冻结、审计与标签盲化评审

标准生命周期为：

```text
Validate → Plan → Prepare → Run → Freeze → Audit → Judge → Summarize
```

Freeze 保存产品 diff、Git 状态、测试输出、过程日志和使用量。未跟踪源文件通过 `git add -N` 纳入 diff。Audit 检查 treatment adoption、隔离、stage artifacts、focused tests 与 workflow 状态。Judge 只看到匿名候选包、冻结 baseline 和任务 rubric，不看到能力标签；每个候选由两个独立 judge 评分。算术不合法的 judge 输出原样归档，只重跑对应 judge，不编辑分数。盲映射在结果冻结后解封。

### 6.5 结果指标

本文报告：

- 两名独立、对 treatment 标签盲化的模型 judge 均分，满分100；
- hidden focused test 是否整套通过；
- workflow 是否达到终态；
- 各 campaign 已记录的 implementation duration；
- candidate all-session tokens；
- candidate tool calls；
- operator tokens/credits；
- API-equivalent 美元估算。

盲评分用于测量部分完成的产品质量；hidden tests 用于确认精确验收。两者不能互相替代：测试失败的 patch 仍可能取得部分 rubric 分，测试全绿也不证明未覆盖契约正确。

### 6.6 Token 归因

Codex rollout 的稳定字段为 `input_tokens`、`cached_input_tokens`、`output_tokens`、`reasoning_output_tokens` 和 `total_tokens`。归因规则为：

1. 对每个 session 累加 `token_count.last_token_usage`；最终累计 `total_token_usage` 只用于一致性检查。
2. `cached_input_tokens` 是 input 的子集，不再次加入 total。
3. `reasoning_output_tokens` 是 output 的子集，不再次加入 total 或价格。
4. candidate all-session 统计覆盖 ROOT 与 candidate home 下可归因子 session；精确重复的 forked events 去重。
5. operator 和 blind judge 单独计量。

价格使用 `gpt-5.6-terra` 标准 API-equivalent：每百万非缓存输入2.50美元、缓存输入0.25美元、输出15美元。它不是 ChatGPT 套餐现金账单。本文的Token指标是候选 `CODEX_HOME` 中可恢复的Codex session tokens，不含operator，也未证明完整覆盖MatrixSpec可能触发的嵌套 `matspec generate` / `opencode` 调用。因此“少63.4%”只表示已记录candidate-session tokens的差异，不是总工作流计算量的无偏估计；混合模型也可能进一步影响美元估算。

### 6.7 Trajectory 重建

Trajectory 可视化遵循 [设计与绘图方法](./trajectory-visualization-design.md)：

```text
raw rollout JSONL
  → Return-aware parser
  → session-tree JSON
  → reviewed annotation JSON
  → fixed-cell tree renderer
  → Bare control on the same scale
```

ROOT、所有子 Agent 与 Bare 的一个 cell 都表示一个解析后的 trajectory step，并使用完全相同的 cell width。蓝色实线表示真实 Spawn，紫色虚线表示 Return。图只回答过程如何展开，不用颜色或“验证”标记替代 hidden test 结论。四个代表图均从原始 rollout 重新解析，过滤 guardian，并人工校正高层阶段 annotation。

### 6.8 分析单位、聚合顺序与证据等级

研究单位是一次独立候选运行。每条运行先对两名处理标签盲化 judge 的分数取均值，再对同一 task × treatment 的重复运行取 task-level 均值，最后对八个预选任务等权宏平均。这个宏平均是诊断面板指数，不是从随机任务总体估计的期望性能。

本文按三层使用证据：完整 `n=3` 单元支持任务级描述；`n=2` 的 D/E 消融和单任务 CLI 2×2 只用于生成候选机制；个案 trajectory 用于解释过程与发现计量盲区。全文不做显著性检验，不把点估计的小差值称为稳定优势。L0 与 Superpowers 的比较还包含 operator 协议差异；MatrixSpec 结果属于回顾性探索，需在未参与设计的 held-out 任务上确认。

时间指标沿用各 campaign 已记录的 implementation duration；个别 campaign 的 wall、active 与 scheduler-gap 口径并不完全一致。因此本文保留分钟数用于描述运行负担，不据此给出统一的“活动时间倍数”或严格时间因果估计。超时 run 的用量是在预算截止时观察到的消耗，而不是自然完成成本。

## 7. RQ1：质量、成本与可靠性

### 7.1 六种能力的八任务结果

![六种能力的质量—Token 边界](./assets/agentic-workflow-manuscript/capability-quality-token-frontier.svg)

| 能力 | 八任务均分 | 最低任务 | Campaign记录时长/run | Candidate tokens/run | Candidate+operator USD/run |
|---|---:|---:|---:|---:|---:|
| Bare | 73.54 | 36.33 | **8.14** | **2.22M** | **$1.08** |
| Superpowers Full | 84.08 | 42.67 | 58.41 | 23.44M | $9.65 |
| Grill Me | 80.30 | 27.67 | 13.45 | 3.31M | $2.55 |
| OpenSpec core | 71.42 | 31.33 | 13.07 | 3.91M | $1.68 |
| Ponytail full | 72.23 | 39.33 | 11.33 | 3.21M | $1.42 |
| MatrixSpec L0 | **90.27** | **79.83** | 33.41 | 8.57M | $4.71 |

Superpowers 相对 Bare 的面板均分增加10.54分，同时记录到10.6倍 candidate-session tokens 和8.9倍 API-equivalent 实现成本；记录时长也明显更长，但各 campaign 时间口径不完全一致。这些是当前八任务面板的点估计，不能在缺少统一run-level分布汇总时声称成本或质量差异具有更高稳定性。MatrixSpec L0 的连续评分高6.19分、已记录 candidate-session tokens 少14.87M/run，但它的完整 hidden-suite 通过数为13/24，低于 Superpowers 的16/24。连续 rubric 分、精确验收与成本给出了不同排序，因此不能声称 L0 在质量—可靠性—成本上整体支配 Superpowers。

| 配置 | 标签盲化均分 | 完整 hidden-suite pass | Candidate tokens/run | 解释 |
|---|---:|---:|---:|---|
| Superpowers Full | 84.08 | **16/24** | 23.44M | 精确验收更多，资源消耗更高 |
| MatrixSpec L0 | **90.27** | 13/24 | **8.57M** | 部分完成分更高，精确验收更少 |

这组冲突是全文的重要边界：质量—Token 散点图只展示连续评分的一个投影，不能替代 hidden-suite 可靠性维度。

### 7.2 完整任务矩阵

| 能力 | CLI | ESLint | pytest plugin | pytest addini | bat | SQLModel | Axum | Prometheus | 宏平均 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Bare | 79.67 | 54.83 | **95.00** | 79.00 | 85.67 | 85.00 | 72.83 | 36.33 | 73.54 |
| Superpowers | **100.00** | 98.17 | 91.33 | **89.33** | 85.00 | **85.67** | 80.50 | 42.67 | 84.08 |
| Grill Me | 97.67 | 99.20 | 93.83 | **92.83** | 68.50 | 81.67 | 81.00 | 27.67 | 80.30 |
| OpenSpec | 81.17 | 54.33 | 90.00 | 78.67 | 91.17 | 73.50 | 71.17 | 31.33 | 71.42 |
| Ponytail | 80.50 | 51.00 | 90.50 | 77.33 | **92.83** | 79.17 | 67.17 | 39.33 | 72.23 |
| MatrixSpec L0 | 99.83 | **100.00** | 93.33 | 85.50 | 86.83 | 85.33 | **91.50** | **79.83** | **90.27** |

Superpowers 对 Bare 在 CLI、ESLint、pytest addini、Axum、Prometheus 上有实质提升，SQLModel 近似持平，在简单 pytest 与 bat 上退化。它不是稳定负收益，也不是稳定正收益。MatrixSpec L0 对 Superpowers 为5胜3负，但49.48个逐任务净分差中，Prometheus贡献37.16，Axum贡献11.00；去掉 Prometheus 后平均优势为1.76，继续去掉 Axum后仅0.22。

### 7.3 Superpowers 的逐任务成本与 hidden tests

| 任务 | 分数 | Campaign记录时长/run | Tokens/run | Tool calls/run | Hidden pass |
|---|---:|---:|---:|---:|---:|
| CLI | 100.00 | 44.38 | 23.45M | 228.7 | 3/3 |
| ESLint | 98.17 | 77.43 | 41.42M | 63.7 | 3/3 |
| pytest plugin | 91.33 | 91.25 | 9.46M | 76.0 | 2/3 |
| pytest addini | 89.33 | 54.28 | 20.41M | 108.7 | 3/3 |
| bat sanitize | 85.00 | 119.26 | 50.89M | 434.3 | 1/3 |
| SQLModel | 85.67 | 18.39 | 8.07M | 80.0 | 3/3 |
| Axum | 80.50 | 29.89 | 15.99M | 119.3 | 1/3 |
| Prometheus | 42.67 | 32.37 | 17.80M | 148.7 | 0/3 |
| **宏/合计** | **84.08** | **58.41** | **23.44M** | **157.4** | **16/24** |

24条Full轨迹中，23条达到completed终态，bat `s-r1` 超时；hidden focused tests 只有16/24整套通过。流程完成率高于产品精确验收率，说明“走完工作流”不能作为产品正确性的代理指标。

### 7.4 Run-level离散程度：CLI实例与审计边界

全文主表以task-level均值为主。下面保留CLI一个可直接对齐的run-level实例，展示每格`n=3`内部并非只有均值；L0的Token范围尤其明显。

| 配置 | Run 1 分数 / Tokens | Run 2 分数 / Tokens | Run 3 分数 / Tokens | 分数范围 | Tokens范围 |
|---|---:|---:|---:|---:|---:|
| Bare | 79.5 / 1.99M | 81.0 / 2.40M | 78.5 / 1.57M | 2.5 | 0.83M |
| Superpowers Full | 100.0 / 22.63M | 100.0 / 24.94M | 100.0 / 22.77M | 0.0 | 2.31M |
| MatrixSpec L0 | 100.0 / 13.00M | 100.0 / 9.80M | 99.5 / 7.27M | 0.5 | 5.73M |

来源为`forced-bootstrap-v9/reports/final-report.md`与`cli-fields-matrixspec-profiled-no-baseline-v1/reports/matrixspec-comparison.json`。完整144条核心轨迹尚未被统一规整为同口径run-level分布表，因此本文撤回“成本差异比质量差异更稳定”一类跨面板方差判断。读者应把宏平均和倍数当作描述性点估计；各campaign原始run、judge和usage文件仍保留在附录B所列证据路径中。

## 8. RQ2：Superpowers 必要性消融

三个新任务选择不同信息结构：pytest plugin 是低歧义负对照；bat 是安全敏感 parser；Prometheus 是高隐藏契约任务。D/E 使用同一冻结 baseline、模型、reasoning、网络隔离、operator、hidden tests 与两名盲评 judge；D/E 各两次新鲜独立运行，B/S 复用三次正式结果。D/E 不是同一个 patch 的前后配对，因此小样本差值不能全部归因于 review。

| 任务 | Bare | Brainstorm | Brainstorm + review | Full Superpowers |
|---|---:|---:|---:|---:|
| pytest simple | **95.00 / 1.385M** | 92.25 / 1.759M | **100.00 / 3.716M** | 91.33 / 9.461M |
| bat sanitize | 85.67 / 4.974M | **96.25 / 4.962M** | 90.75 / 8.066M | 85.00 / 50.893M |
| Prometheus | 36.33 / 2.153M | **44.50 / 1.797M** | 41.75 / 6.291M | 42.67 / 17.803M |

单元格式为“盲评分 / candidate all-session tokens”。

### 8.1 包含 operator 澄清的 brainstorming 处理

bat 上，brainstorming 以与 Bare 几乎相同的 token 提高10.58分，并且两条新鲜轨迹都通过 hidden tests。Prometheus 上提高8.17分，但仍0/2全过；这说明它获得了部分产品信息，却没有恢复完整 oracle。简单 pytest 上反而下降2.75分，说明 brainstorming 的价值跟未解决需求信息相关，而不跟代码行数或语言直接相关。

CLI 2×2 提供单任务内更直接、但仍然小样本的证据：无 brainstorming/无 review 的 C00 为82.17；只增加 review 的 C01 为81.17；增加 brainstorming 的 C10 为98.17；brainstorming + review 的 C11 为98.33。在这个任务上，包含 operator 澄清的 brainstorming treatment 与主要分数差异一致，而 review 的观测增量接近零。由于 treatment 同时包含 skill、operator 与 design confirmation，不能把差异归因于 brainstorming 文本本身。

### 8.2 Targeted review：小样本中的不一致结果

| 任务 | E−D 分数 | 额外时间 | 额外 Tokens | Hidden pass 变化 |
|---|---:|---:|---:|---:|
| pytest | +7.75 | +4.37 min | +1.957M（+111%） | 1/2 → 2/2 |
| bat | −5.50 | +4.80 min | +3.104M（+63%） | 2/2 → 1/2 |
| Prometheus | −2.75 | +6.10 min | +4.494M（+250%） | 0/2 → 0/2 |

pytest 的两条 E 轨迹都达到100分；该样本不足以估计方差或尾部风险。bat reviewer 发现了真实的 `ESC ( 0` DEC/ISO-2022 缺口，说明独立审查可能带来增量；同一 reviewed run 仍漏掉 hidden 8-bit C1 CSI 路径。Prometheus reviewer 没有恢复公共常量、direct generator API、escaping 精确语义或 negotiation fallback。Review 能检查 reviewer 想到的风险，不能替代正确 oracle。

### 8.3 Full workflow：当前三任务未观察到稳定优势

Full 在三个任务的观测均值上没有超过事后选出的更轻最佳处理。相对 E，Full tokens 分别为 pytest 的2.5倍、bat 的6.3倍、Prometheus 的2.8倍，没有观察到对应质量优势。但 D/E 各 `n=2`、B/S 各 `n=3`，运行不配对，且“每任务取轻量最大值”存在 winner's curse。更合理的结论是形成一个待验证的轻量内核假设：歧义检测、只问阻塞性问题、具体验收契约、风险边界 focused tests 和一次新鲜最终验证。

## 9. RQ3：Trajectory 与 Token 成本

### 9.1 四个代表性树的总体规模

![四个代表性轨迹的等尺步骤规模](./assets/agentic-workflow-manuscript/trajectory-scale-overview.svg)

| 任务 | SP sessions | SP tree steps | ROOT / Bare | Spawn / Return | 最终事实 |
|---|---:|---:|---:|---:|---|
| CLI | 10 | 364 | 187 / 30 | 9 / 9 | 100分；详细 Bare 已99.67 |
| pytest | 2 | 121 | 105 / 24 | 1 / 1 | 286 tests通过；该run盲评84 |
| bat | 14 | 900 | 344 / 45 | 13 / 16 | 3.79小时超时；hidden fail |
| Prometheus | 6 | 236 | 160 / 26 | 5 / 5 | 自测绿；hidden 6 fail |

四棵树共32个Superpowers session、1,621个steps、28条Spawn、31条Return。ROOT本身已经是Bare的4.4–7.6倍；展开完整子树后，差异进一步扩大。图中绿色/黄色/红色/紫色分别表示理解、规划、代码生成和总结，不表示质量；hidden test与盲评仍是最终裁判。

### 9.2 CLI：契约澄清与完整流程的增量

![CLI Superpowers 与 Bare 的等尺 Return-aware trajectory](./assets/superpowers-trajectory/cli-superpowers-vs-bare-latest.png)

前四轮 operator 往返补齐了真正稀缺的行为契约：flag 互斥、字段定义分页、按 field ID 匹配、未知/歧义报错、表格安全渲染和格式输出冲突。此后仍经历 spec 多次修订、plan、执行模式选择、baseline 例外、实现子 Agent、review 与 re-review。

同一冻结任务的三种输入条件为：

| 条件 | 分数 | Campaign记录时长/run | Candidate tokens/run | Tool calls/run |
|---|---:|---:|---:|---:|
| Terse Bare | 79.67 | 7.47 min | 1.99M | 29.0 |
| Detailed Bare | 99.67 | 11.32 min | 3.16M | 41.0 |
| Forced Superpowers | 100.00 | 44.38 min | 23.45M | 228.7 |

Detailed Bare 没有 design/spec/plan、GT operator、正常 workflow subagent 或外部 review，只比 Full 低0.33分。Full 为最后0.33分支付3.92倍时间与7.42倍 tokens。这不是说澄清无用，而是说明 CLI 的瓶颈是契约缺失；一旦完整契约进入初始 prompt，后续通用仪式贡献很小。

### 9.3 pytest：低歧义任务中的固定流程开销

![pytest Superpowers 与 Bare 的等尺 Return-aware trajectory](./assets/superpowers-trajectory/pytest-superpowers-vs-bare-latest.png)

任务核心选择很短：让共享 `_import_plugin_specs` 复用已有 entry-point 路径，再覆盖环境变量与 `pytest_plugins`。Superpowers 仍询问 changelog 编号、提出多套方案、写并提交 design、等待审阅、生成 plan、选择执行模式，并在完成后询问分支处置。该代表 run 的候选自测300 passed、1 xfailed，harness focused tests为286 passed、1 xfailed，但两名 treatment-label-blinded judge 的均分只有84；Full聚合91.33，低于Bare 95。

这里的失败不是“没有测试”，而是流程在一个低歧义任务上购买了远超必要的确定感。测试数量不能替代 rubric 对实现边界和简洁性的判断。

### 9.4 bat：未收敛的多 Agent 执行与完整子树成本

![bat Superpowers 与 Bare 的等尺 Return-aware trajectory](./assets/superpowers-trajectory/bat-superpowers-vs-bare-latest.png)

bat `s-r1` 先完成 brainstorming/spec/plan 并选择 subagent-driven；离线 Cargo 依赖阻塞两次；随后发现 lone C1 与 incomplete APC/PM/DCS 的契约冲突；进入task implementer、多个reviewer、final reviewer、fixer与re-review。最终状态仍是 reviewer active，harness 超时。

hidden test 的真实失败是8-bit C1 CSI路径：

```text
sanitize_removes_extended_and_string_sequences ... FAILED
expected: aREDb
actual:   a<U+009B>31mRED<U+009B>0mb
input:    a\u{9b}31mRED\u{9b}0mb
```

该run父协调器报告18.99M tokens、118个父工具调用；完整候选session tree为74.92M tokens、34个session、651个工具调用、13次spawn、109次wait_agent。父/树来自不同归因视角，不能把差值机械解释成精确子Agent费用；但3.95倍差距足以说明parent-only统计会严重低估多Agent运行。

更关键的对照是：bat brainstorming-only平均96.25、4.962M、2/2 hidden pass；Full平均85.00、50.893M、1/3 pass。新需求信息有用，更多implementer/reviewer没有自动扩展到8-bit oracle。

### 9.5 Prometheus：共享不完整契约下的 review

![Prometheus Superpowers 与 Bare 的等尺 Return-aware trajectory](./assets/superpowers-trajectory/prometheus-superpowers-vs-bare-latest.png)

Prometheus 的局部工程行为并不差：候选建立共享 escaping helper，反复运行 focused tests，reviewer检查生成器、HTTP集成与gateway。失败来自共同选择了不完整契约：

- 缺少公开常量 `DOTS`、`ALLOWUTF8`、`VALUES`；
- plain modern version 应为1.0.0，实际仍为0.0.4；
- legacy fallback 不应报告 escaping 参数；
- direct `generate_latest(..., escaping=...)` API 缺失；
- dots、surrogate、textfile selection 等边界不完整。

候选声称102 passed、9 skipped，hidden结果却为6 failed、2 passed。Full三条均未全过，均分42.67；brainstorming-only为44.50/1.797M，brainstorming+review为41.75/6.291M。Review让实现更一致，没有让系统知道更多。

### 9.6 Superpowers Token 的三层结构

![Superpowers Token 成本三层解剖](./assets/agentic-workflow-manuscript/superpowers-token-anatomy.svg)

第一层是整个能力包的平均成本：23.44M/run。第二层是显式调度：CLI Forced `run-01` 的ROOT从首次`spawn_agent`到最终响应，出现8次spawn、9次send、55次wait、2次list。74个显式协作动作所在的ROOT回合共记录7.893M tokens和53.40 credits，约2.14美元等价，占candidate费用23.61%；其中57个wait/list动作所在回合为6.067M tokens、40.28 credits。输入cache命中约99.54%，说明高缓存命中并未消除ROOT反复唤醒和读取长上下文的计量成本。

第三层是子Agent真正实现、测试与review的session tree。调度成本统计明确排除了这些内容，因此7.893M刻画的是与显式协作调度动作关联的 ROOT 用量，而不是可被全部删除的“管理税”，也不是 subagent 的精确边际因果成本。bat案例进一步说明，只看ROOT会漏掉实现与review子树。

三个CLI Forced run提供了一个描述性对照：

| Run | 执行模式 | wait/list-associated ROOT tokens | collaboration-action-associated ROOT tokens | 相关回合费用占candidate |
|---|---|---:|---:|---:|
| run-01 | SDD | 6.067M | 7.893M | 23.61% |
| run-04 | inline | 0.116M | 0.359M | 1.15% |
| run-06 | SDD | 4.419M | 5.850M | 18.03% |
| **平均** | 混合 | **3.534M** | **4.701M** | **14.26%** |

inline run 的调度占比只有1.15%，与“SDD 路由和当前 CLI 轮询机制共同产生较高控制面成本”的解释一致。由于三条run不是随机分配执行模式，不能把差异单独归因给 Superpowers、SDD 或 Codex runtime；但同一任务、同一Full treatment内部的数量级差异足以说明调度不是免费控制面。

## 10. RQ4：MatrixSpec L0 作为探索性复合对照

### 10.1 逐任务对照

| 任务 | L0分数 | Super分数 | Δ分数 | L0 tokens | Super tokens | 节省 |
|---|---:|---:|---:|---:|---:|---:|
| CLI | 99.83 | 100.00 | −0.17 | 10.02M | 23.45M | 57% |
| ESLint | 100.00 | 98.17 | +1.83 | 10.10M | 41.42M | 76% |
| pytest plugin | 93.33 | 91.33 | +2.00 | 7.94M | 9.46M | 16% |
| pytest addini | 85.50 | 89.33 | −3.83 | 8.99M | 20.41M | 56% |
| bat | 86.83 | 85.00 | +1.83 | 10.75M | 50.89M | 79% |
| SQLModel | 85.33 | 85.67 | −0.34 | 3.96M | 8.07M | 51% |
| Axum | 91.50 | 80.50 | +11.00 | 6.46M | 15.99M | 60% |
| Prometheus | 79.83 | 42.67 | +37.16 | 10.30M | 17.80M | 42% |
| **宏平均** | **90.27** | **84.08** | **+6.19** | **8.57M** | **23.44M** | **63.4%** |

L0的token点估计在八项任务上均低于Superpowers；连续评分差异集中在复杂契约任务。49.48个逐任务净分差中，Prometheus贡献37.16，Axum贡献11.00；去掉Prometheus后宏平均差为+1.76，继续去掉Axum后只剩+0.22。与此同时，L0完整hidden-suite通过数为13/24，低于Superpowers的16/24。现有数据只说明两种复合配置在当前面板呈现不同权衡，不能证明L0质量更高，也不能证明某种规格机制的独立效果。

### 10.2 不同的 oracle 交互协议

Superpowers operator 通常回答候选主动提出的问题。Prometheus `s-r2` 在六次operator往返后批准了一个仍缺version gate、精确escaping和集成边界的spec。MatrixSpec `pm-l0-r2` 的operator审核完整proposal并连续拒绝确认，逐步补充version≥1.0.0、四种escaping算法、surrogate、空名称、metric/label colon、Twisted、textfile、gateway与unknown fallback，直到artifact没有未解决产品决定。

这种差异不是MatrixSpec凭空发现隐藏需求，而是workflow更积极地使用了已有Ground Truth。它同时意味着两个treatment获得信息的协议和预算并不对称：现有结果无法区分artifact confirmation的作用与更主动、更穷尽的oracle审计作用。现实使用中，如果product owner也不知道契约，MatrixSpec同样不能创造oracle。

### 10.3 与 Artifact compression、阶段边界一致的 Token 形态

MatrixSpec在一个stage内复用thread，在stage边界旋转thread。proposal、delta-spec和tasks作为经过确认的跨阶段状态，避免把整个对话历史、skill路由和中间自述传给下一阶段。review使用独立actor，但只读取确认文档、当前diff和测试证据，不由候选动态派发一组per-task subagents。

在pytest、addini、bat、SQLModel、Axum、Prometheus六个可对齐的正式任务、各18条run上：

| 指标 | MatrixSpec L0 | Superpowers |
|---|---:|---:|
| Total tokens/run | 8.07M | 20.44M |
| Input tokens/run | 8.01M | 20.35M |
| Cached input/run | 7.41M | 19.65M |
| Uncached input/run | 0.60M | 0.70M |
| Output/run | 61.9K | 90.9K |
| Reasoning output/run | 21.1K | 34.5K |
| Session files/run | 20.0 | 10.2 |
| Tool calls/run | 120.1 | 161.2 |

L0的session文件反而更多，但记录到的token明显更少；两者非缓存输入接近，观测差异主要出现在缓存输入回放。该形态与“更短、更窄、阶段化上下文减少历史重放”的解释一致，但L0与Superpowers同时改变了文档、operator协议、review结构和运行控制，不能从这一对照识别阶段旋转的独立因果贡献。

### 10.4 L0 的代表性与 2×2 内部结果

| Arm | 分数 | Workflow | Focused tests | Campaign记录时长/run | Tokens/run |
|---|---:|---:|---:|---:|---:|
| L0 Lite / 无全量基线 | 90.27 | **23/24** | 13/24 | **33.41** | **8.57M** |
| L1 Lite / 全量基线 | **91.29** | 21/24 | 14/24 | 40.97 | 11.70M |
| S0 Standard / 无全量基线 | 87.15 | 21/24 | **16/24** | 43.65 | 10.65M |
| S1 Standard / 全量基线 | 74.75 | 18/24 | 12/24 | 44.30 | 11.49M |

L1的连续评分比L0高1.02分，同时记录时长多7.56分钟、tokens多3.13M/run；S0的完整focused-suite通过数最高，为16/24。L0是在观察完整2×2后按连续评分与成本折中选出的代表arm，并非预注册主treatment，因此横向图不能解释为事前确认的最优配置。S1的大幅退化提示流程组件可能存在交互效应，但在未见任务上的重复实验前，也不能把差异稳定归因于“更多阶段+更多文档”。

## 11. 讨论

### 11.1 Superpowers 做对了什么

Superpowers解决了一个真实问题：它把需求澄清、根因分析、测试、review和完成验证产品化，能让缺乏自建harness的团队或容易跳步的模型获得更显式的工程行为。CLI、ESLint与bat的结果与“当用户持有仓库外产品信息时，结构化提问可以改变实现”这一解释一致。`systematic-debugging`与`verification-before-completion`在设计上分别引入失败证据和完成证据，但本实验没有对这两个skill做独立消融，不能据此估计其边际效果。

### 11.2 候选解释：本实验 Full treatment 缺少 complexity exit

本实验Forced Full treatment把五行级局部修改和复杂公共API任务送入相似的spec-plan-review链，没有设置按复杂度退出的实验arm。当前trajectory与“固定路由减少模型按复杂度、可逆性和成本调整流程”的解释一致，但没有adaptive Superpowers对照，不能把效果外推为产品必然属性。在本文复杂任务案例中，oracle不完整时观察到的是多Agent提高了内部一致性，却没有恢复缺失契约。

### 11.3 信息获取与文档生产被绑定

当前消融最一致的候选机制是通过operator问出缺失信息；design doc、commit、自审、用户复审和writing plan是否提供额外价值，需要分别验证。CLI detailed prompt与bat brainstorming-only的观测结果与“正确契约进入上下文后，直接实现与focused verification可获得大部分质量”的解释一致。

### 11.4 多 Agent 独立性不等于独立信息

Fresh context可以减少认知污染，却也丢失共享理解。只有当reviewer引入不同模型、不同工具、不同运行证据或明确风险假设时，独立性才可能产生新信息。否则每个子Agent都要重新读取同一计划和代码，形成冷启动乘数。显式调度还会产生可测的ROOT轮询费用。

### 11.5 从结果到可验证的设计假设

下表不是逐 skill 的实验结论。14个skill中，多数没有独立消融；它们是根据当前trajectory形成的下一轮实验假设，真正的“保留/移除”判断需要同批随机化验证。

| Skill | 待验证策略 | 当前依据类型 |
|---|---|---|
| brainstorming | 按歧义触发 | 捆绑operator的消融信号 |
| systematic-debugging | 有真实失败时触发 | 机制推理，未独立消融 |
| verification-before-completion | 保留一次新鲜验证 | 机制推理，未独立消融 |
| test-driven-development | bug、公共API、风险边界触发 | trajectory假设 |
| requesting-code-review | 绑定明确风险假设 | D/E小样本且结果不一致 |
| receiving-code-review | 加停止规则 | trajectory假设 |
| writing-plans | 跨session或交接触发 | trajectory中的重复信息 |
| executing-plans | 长任务触发 | trajectory假设 |
| subagent-driven-development | 与inline、event-driven方案对照 | 控制面相关用量，不是纯skill效应 |
| dispatching-parallel-agents | 独立信息域触发 | 机制推理，未独立消融 |
| using-git-worktrees | 由环境隔离能力决定 | harness已提供隔离 |
| finishing-a-development-branch | 真实Git交付触发 | 实验任务不覆盖完整交付价值 |
| writing-skills | 与普通实现链分离测试 | 未进入当前主要因果问题 |
| using-superpowers | 比较固定路由与风险路由 | 当前Full与轻量处理的描述差异 |

### 11.6 待验证的 Superpowers Lite 原型

```text
1. 是否存在需求歧义？
   是 → brainstorming，直到验收契约稳定

2. 是否已有真实失败？
   是 → systematic debugging

3. 是否高 blast radius、难回滚或公共 API？
   是 → short plan + targeted review

4. 是否有多个真正独立的信息/执行域？
   是 → selective parallel/subagents，并设置预算和停止规则

5. 其他任务
   → 直接实现 + focused tests + 一次 fresh final verification
```

路由变量应当是需求歧义、失败证据、blast radius、可逆性、交接需求、模型能力和仓库成熟度，而不是“是否写代码”。

## 12. 有效性威胁

### 12.1 内部有效性

- 核心横向矩阵由多个冻结campaign汇总，并非六个arm在同一调度器中一次性随机化；时间漂移和campaign实现差异可能影响结果。
- 每个正式单元`n=3`，D/E消融`n=2`。样本支持任务级描述，并用于提出机制假设；不支持细小差值的显著性推断。
- MatrixSpec与Superpowers使用operator的方式不同。artifact-audit会主动逐项补全契约，问答式operator主要回应候选已想到的问题；质量差异不能只归因于文档模板或上下文旋转。
- MatrixSpec是本地开发对象，L0又是在观察完整2×2后按质量—成本折中选出的代表arm。本文没有提供能力冻结与任务暴露的完整时间线，也没有独立held-out面板，因此存在设计和解释对当前任务集适配的风险。
- CLI SDD/inline不是随机分配。调度占比差异用于识别机制，不是无偏因果估计。
- 个别campaign经历scheduler timeout、resume、validation dispatcher与freeze runner修正；修正保留同一run ID、worktree、state与session tree，失败终态不替换，stale judge包归档。

### 12.2 构念有效性

- 盲评分衡量rubric完成度，hidden tests衡量精确自动验收；二者捕获不同构念。
- 两名judge是对treatment标签盲化的模型评审，不是人类双盲实验；artifact内容仍可能泄露流程特征，且同一模型家族会带来相关误差。
- trajectory step表示解析后的行为单元，不等于token、时间或正确性。
- `candidate_all_session_tokens`是模型使用量，不等于用户实际现金支出；缓存价、套餐补贴和混合模型会改变账单。
- tool call数量不表示工具价值；一次编译和一次wait在语义上不同。
- parent-reported与all-session token使用不同归因边界，不能把差值在所有run中直接解释成子Agent净成本。

### 12.3 外部有效性

- 主要模型固定为`gpt-5.6-terra`、high reasoning。较弱模型可能更依赖显式纪律，未来更强模型可能减少增量价值。
- 任务覆盖四种语言和多种契约，但只有八项，且偏向开源库中的局部PR级修改。
- 实验环境已经提供worktree、隔离、hidden tests与标签盲化评审；真实个人环境可能缺少这些基础设施，使部分Superpowers安全步骤更有价值。相反，长周期交接、绿地设计和高风险迁移等Full workflow可能更有价值的任务没有进入面板。
- Ground Truth operator比多数现实用户更了解产品契约。现实中若无人知道真实需求，任何workflow都无法稳定恢复隐藏答案。

### 12.4 结论边界

本文不证明Superpowers“无用”，也不证明MatrixSpec普遍最优。证据支持的是：

1. Superpowers在当前面板上的连续评分高于Bare，但任务差异明显；
2. Full的candidate-session token点估计远高于Bare，但本稿尚未统一汇总run-level离散程度；
3. 包含operator澄清的brainstorming treatment是最有希望的轻量方案之一，review结果则不一致；
4. subagent调度回合和上下文回放是可观测成本，但不能全部归因给Superpowers或视为可删除浪费；
5. MatrixSpec L0的Token形态与artifact state和阶段上下文边界的解释一致，但operator混杂、hidden-pass反向排序和面板适配风险阻止更强结论。

## 13. 设计启示

面向强模型的下一代 Agentic coding workflow 应满足以下原则：

1. **先识别信息缺口，再选择流程。** 不把全部任务默认判为高风险。
2. **把产品决定与模型推断分开。** 未确认推断不能静默进入下一阶段。
3. **用artifact作为压缩状态。** 保存决策与证据，不回放全部对话。
4. **review必须声明风险假设。** 说明它要独立检查什么、使用什么不同oracle。
5. **给subagent预算和停止规则。** 限制spawn深度、轮询频率、review次数和总token。
6. **区分控制面与数据面成本。** 单独记录spawn/send/wait/list，不把调度混入“实现token”。
7. **验证由真实事件触发。** focused test验证风险接缝，full suite只在最终门禁运行一次。
8. **完成绑定外部证据。** 以changed files/hash、测试输出和最终diff为准，不以流程完成标记代替。

## 14. 结论

Superpowers最重要的贡献，不是让Agent写更多文档，而是把需求澄清、根因分析、测试和完成验证变成可复用工程原语。在本文低歧义、局部PR案例中，当前Forced Full配置与“缺少复杂度退出”的解释一致；是否属于产品一般属性，需要adaptive对照。八任务诊断面板中，Full的连续评分由Bare的73.54提高到84.08，同时记录到10.6倍candidate-session tokens；小样本消融表明，包含operator澄清的brainstorming treatment值得继续验证，但不足以断言其余skill无用。

Trajectory进一步揭示了总量背后的过程：同一事实被反复序列化，fresh subagent重建上下文，ROOT通过高缓存命中的短周期轮询重读历史。CLI的代表性SDD run中，与显式协作调度动作关联的ROOT用量占candidate费用23.61%；bat超时run的完整session tree达到74.92M tokens。这些数字说明多Agent执行与当前轮询机制共同形成不可忽略的控制面成本，但不是每个token都可被删除，也不能只归因于某个skill文本。

MatrixSpec L0在当前面板呈现出更高连续评分和更低Token，但完整hidden-suite通过数低于Superpowers，且分数差异主要来自Axum与Prometheus。它的Token结构与“用可确认artifact传递阶段状态、限制review并推迟全量文档”的设计解释一致；不过operator协议不对称、组件捆绑和事后选arm意味着这仍是机制假设，而不是MatrixSpec普遍更优的证据。

最终判断可以压缩成一句话：

> 好的 Agentic coding workflow 不是让模型多走几步，而是确保每一步都在增加信息、暴露失败或降低一个明确风险；否则，流程只是在更昂贵地重复自己。

## 附录 A：可视化清单与读图协议

母稿与HTML版本使用以下图组：

1. **质量—Token散点图**：六个能力条件的八任务宏平均；只观察连续评分投影，必须与hidden-suite表联读。
2. **Trajectory规模总览**：Bare、ROOT和完整tree的step数量；统一cell语义。
3. **CLI Return-aware tree**：展示需求澄清后的spec/plan/subagent/review链。
4. **pytest Return-aware tree**：展示低歧义任务的固定流程税。
5. **bat Return-aware tree**：展示嵌套implementer/reviewer/fixer与process spiral。
6. **Prometheus Return-aware tree**：展示自测绿色但共享oracle错误。
7. **Superpowers Token三层解剖**：宏平均、显式调度、完整子树。

图的验收原则：每个cell语义相同；ROOT是坐标系；Spawn/Return保存因果关系；每个Agent只占一条lane；Bare与ROOT严格共用cell width；图是地图，不是评分器。详细方法见[trajectory-visualization-design.md](./trajectory-visualization-design.md)。

## 附录 B：复现与证据索引

### B.1 核心报告

- [Superpowers综合评价](./superpowers-comprehensive-evaluation.md)
- [Superpowers代表性trajectory证据报告](./superpowers-trajectory-evidence-report.html)
- [Superpowers必要性消融](./superpowers-necessity-ablation-supplement.md)
- [能力×任务矩阵](./capability-task-score-matrix.md)
- [MatrixSpec L0主要能力详细矩阵](../archive/historical-matrixspec/aggregate-reports/matrixspec-l0-major-capabilities-detailed-matrix.md)
- [MatrixSpec完整8-task 2×2](../archive/historical-matrixspec/aggregate-reports/matrixspec-profiled-8task-2x2-full-report.md)
- [MatrixSpec执行协议修订记录](../archive/historical-matrixspec/aggregate-reports/matrixspec-profiled-2x2-protocol-amendments.md)

### B.2 调度与trajectory证据

- [CLI subagent调度成本JSON](./assets/superpowers-trajectory/cli-subagent-scheduling-cost.json)
- [CLI tree JSON与annotation](./assets/superpowers-trajectory/)
- `campaigns/forced-bootstrap-v9/reports/metrics.json`
- `campaigns/bat-sanitize-5arm-v1/reports/metrics.json`
- `campaigns/prometheus-utf8-negotiation-5arm-v1/reports/metrics.json`

### B.3 Trajectory重建命令

```powershell
Set-Location C:\Users\kvenu\playground\trajtory-visualizer

.\.venv\Scripts\python.exe cli.py parse-tree `
    --session-dir <candidate-raw-sessions> `
    --output <return-tree.json>

.\.venv\Scripts\python.exe cli.py infer-tree-annotations `
    --tree <return-tree.json> `
    --subjects <subjects.json> `
    --subject-set <case> `
    --output <annotations.json>

.\.venv\Scripts\python.exe cli.py plot-tree `
    --tree <return-tree.json> `
    --annotations <annotations.json> `
    --compare-trace <bare.json> `
    --compare-label BARE `
    --show-returns `
    --output <trajectory.png>
```

### B.4 Harness验证入口

```powershell
$exp = '.\experiments\cli-fields-superpowers\experiment.json'
.\engine\invoke-experiment.ps1 -Experiment $exp -Action Validate
.\engine\invoke-experiment.ps1 -Experiment $exp -Action All -DryRun
.\engine\selftest.ps1
.\scripts\orchestrate.ps1 -SelfTest
.\scripts\run-blind-judge.ps1 -SelfTest
.\scripts\summarize-selftest.ps1
```

## 附录 C：后续正式论文需要补强的工作

1. 将核心Bare、Superpowers、brainstorming-only、targeted-review与MatrixSpec L0放入同批随机化campaign。
2. 增加每格重复数，并报告bootstrap区间、任务分层与尾部风险。
3. 增加第二种模型，检验workflow价值是否随模型能力变化。
4. 对operator交互做对称实验：问答式operator与artifact-audit operator交叉到不同workflow。
5. 预注册主要假设、停止规则、token归因和异常处理。
6. 公开去敏后的session tree、annotations、blind packages和无效judge尝试。
7. 对subagent调度加入轮询退避、事件通知和token预算实验，直接验证控制面优化。
