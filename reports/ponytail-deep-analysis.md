# Ponytail 深入分析：它减少了代码，但没有减少开发成本

日期：2026-07-27  
范围：8 道真实仓库开发题，Ponytail 与 bare 各 3 次运行，共 48 个 candidate session  
核心证据：冻结后的 candidate 轨迹、测试结果、双盲评分、工具调用、session token、墙钟时间和产品 diff

## 结论

Ponytail 的确产生了可观察的行为变化。它不是没有生效，也不是被模型忽略了：在全部 8 道题里，它都比 bare 写了更少的新增代码，合计平均减少约 20.5%。

但它没有把这种“代码更少”稳定地转化为“开发更便宜”或“结果更正确”。与 bare 相比，Ponytail：

- 平均分从 73.54 降到 72.23，下降 1.31 分；
- 8 道题中 3 胜 5 负；
- recorded session token 增加 44.5%；
- 工具调用增加 30.6%；
- 墙钟时间增加 39.2%；
- 真正同时改善正确性和交付稳定性的明确案例，主要只有 `bat --sanitize`。

这组结果指向一个清晰判断：

> Ponytail 是 code-saving skill，不是 token-saving skill；它是实现阶段的 scope-control regularizer，不是端到端需求工程方法。

它擅长的事情，是在正确方案已经基本明确之后做减法。它不擅长发现隐藏需求、确定公开 API 契约、还原标准协议或者决定兼容性政策。把它放在错误阶段，它会把“尚未理解的需求”误判为“可以不做的复杂度”。

说得更直接一点：Ponytail 最危险的地方，不是代码短，而是它很容易把“我少做了”包装成“我想清楚了”。

## 一、我们实际测了什么

本报告只比较 Ponytail 和 bare，不把 Grill Me、OpenSpec、Superpowers 或 MatrixSpec 的结果混入主结论。

覆盖的 8 道题如下：

1. `cli/cli`：为 `gh project item-list` 增加按字段名或字段 ID 选择输出字段的能力；
2. ESLint：扩展 `preserve-caught-error` 的错误类配置和调用分析；
3. pytest simple：显式插件加载时解析 `pytest11` entry point；
4. pytest complex：让 `Parser.addini(type=...)` 支持类型表达式；
5. axum：增加可定制 executor 的公开 API 与运行时接线；
6. bat：实现 `--sanitize` 的控制序列清洗；
7. Prometheus Python client：实现 UTF-8 escaping 与 Accept negotiation；
8. SQLModel：补全 `Field` 约束参数之间的冲突校验。

每个 arm 都有 3 次运行。评分来自冻结 candidate 的双盲 judge；过程指标来自 recorded Codex candidate session。CLI 和 ESLint 的 bare 是同题历史对照，产品分使用相同任务、基线、rubric 和 judge contract，但过程指标不是同批次随机对照。复杂 pytest 的 bare 也来自独立 bare campaign。其余任务是同批次、同 sealed baseline 的新鲜运行。

因此，本报告对产品表现可以做直接的任务内比较；对 CLI、ESLint 和复杂 pytest 的 token、时间差异，应理解为强描述性证据，而不是严格的随机因果估计。

## 二、总结果：代码更少，过程更贵，质量没有提高

| 任务 | bare 分数 | Ponytail 分数 | 分差 | token 倍数 | 墙钟倍数 | 工具调用倍数 | 新增代码变化 |
|---|---:|---:|---:|---:|---:|---:|---:|
| CLI fields | 79.67 | 80.50 | +0.83 | 1.94× | 2.99× | 1.73× | -17.1% |
| ESLint caught error | 54.83 | 51.00 | -3.83 | 1.21× | 1.43× | 1.49× | -8.8% |
| pytest plugin entry points | 95.00 | 90.50 | -4.50 | 1.18× | 1.10× | 0.97× | -24.5% |
| pytest addini type expressions | 79.00 | 77.33 | -1.67 | 1.40× | 1.22× | 1.20× | -15.2% |
| axum custom executor | 72.83 | 67.17 | -5.66 | 1.44× | 1.04× | 1.30× | -36.9% |
| bat sanitize | 85.67 | 92.83 | +7.16 | 1.21× | 1.07× | 1.12× | -7.8% |
| Prometheus UTF-8 | 36.33 | 39.33 | +3.00 | 2.23× | 1.65× | 1.84× | -33.1% |
| SQLModel constraints | 85.00 | 79.17 | -5.83 | 0.86× | 0.93× | 0.90× | -24.2% |
| **总体** | **73.54** | **72.23** | **-1.31** | **1.445×** | **1.392×** | **1.306×** | **-20.5%** |

最重要的不是某一道题的输赢，而是四个指标形成了稳定方向：

1. Ponytail 在 8/8 道题里都压缩了新增代码量；
2. 它在 7/8 道题里使用了更多 token；
3. 它在 5/8 道题里得分更低；
4. 分数上升的 3 道题里，只有 bat 同时形成了清晰、可交付的成功。

Prometheus 虽然比 bare 高 3 分，但 Ponytail 三次运行仍全部失败，而且消耗了 2.23 倍 token。这不应被解释为有效胜利。CLI 的 0.83 分提升也不足以抵消接近两倍 token 和三倍墙钟时间。真正有工程意义的正向案例是 bat：分数提高 7.16，三次运行全部通过，diff 也更小。

## 三、Ponytail 到底改变了什么

Ponytail 的核心规则是一条由上而下的最小化梯子：

1. 判断需求是否真的需要存在；
2. 优先复用仓库已有代码；
3. 优先标准库；
4. 优先平台原生能力；
5. 优先已安装依赖；
6. 尝试一行解决；
7. 最后才写最少的自定义代码。

除此之外，它还有几条对实验结果影响很大的行为规则：

- 修改前先理解问题、追踪真实调用链；
- bug 要修根因，而不是只补症状；
- 用最少文件、最短 working diff；
- 复杂需求可以选择合理默认，不要因为能默认而停下来等待答案；
- 非平凡逻辑留下一个最小 runnable check，不默认建立完整测试套件。

这些规则并不等于简单的“少写几行”。它们同时施加了两个目标：

- **理解目标**：读更多代码，寻找共享路径、已有模式和根因；
- **输出目标**：减少文件、依赖、抽象、测试和新增代码。

实验说明第二个目标被稳定执行了：所有题的新增代码都减少。与此同时，第一个目标增加了搜索和工具成本。也就是说，Ponytail 不是没有 adoption；恰恰相反，token 上升和 diff 下降同时出现，本身就是它被采用的证据。

## 四、为什么代码更少，token 反而更多

### 1. 最小实现本身是一个搜索问题

bare 通常沿着一条直接路径工作：理解任务，找到入口，实现，测试。

Ponytail 还要回答更多问题：

- 仓库里是否已经有类似 helper？
- 能否把修复放到更共享的根因位置？
- 标准库或现有依赖是否足够？
- 是否可以少改一个文件？
- 当前测试是不是过量？
- 这段抽象是不是未来才需要？

这些判断不会免费发生。为了少写几十行，agent 可能要多读几千行代码、多跑几轮搜索、多比较几个实现位置。

所以“小 diff”与“低 token”不是同一个目标。前者描述最终产品，后者描述找到这个产品的计算过程。

### 2. Ponytail 压缩的是输出，不是认知过程

8 道题合计，新增代码减少约 20.5%，工具调用却增加约 30.6%。这说明 Ponytail 的主要成本不是 skill 文本本身，而是 skill 诱发的行为：更多查找、更多上下文读取、更多实现位置比较和更多局部验证。

每次工具返回的搜索结果、源码、测试输出都会进入 session 上下文。即使最后只改一个文件，前面读过的内容仍然计入开发成本。

一句话概括：

> Ponytail 用更多模型计算，购买更少的仓库代码。

这笔交易是否划算，取决于减少的代码是否真的减少了未来风险。实验显示，多数任务里并没有稳定做到。

### 3. 在需求不明确时，它会先压缩一个未经确认的解释

如果需求有多个合理解释，正确顺序应该是：

1. 找出不确定点；
2. 确认验收条件；
3. 再寻找最小实现。

Ponytail 的规则更倾向于：先选择一个合理默认，然后继续交付。24 个 Ponytail session 中没有产生 operator clarification question。这不代表每道题都没有不确定性，只说明不确定性被 agent 内部默认掉了。

一旦默认错误，后续所有“最小化”都在优化错误目标。CLI 的冲突语义、ESLint 的结构化配置、pytest 的 Union 顺序、axum 的公开 API，都属于这种情况。

这也是 YAGNI 最容易被误用的地方。YAGNI 的逻辑前提是，我们已经知道某个能力不属于当前需求。若需求边界尚未确认，所谓 YAGNI 只是把“我没有识别出来”改写成“现在不需要”。

### 4. 小实现并不意味着少返工

最小实现如果第一次就正确，成本当然低。但如果它遗漏边界，agent 会进入另一种循环：

> 搜索 → 压缩 → 测试暴露问题 → 重新读取 → 局部修补 → 再次验证

这能解释为什么某些 session 最终 diff 很小，token 却很高。Ponytail 降低了每次写入的规模，却没有降低尝试次数，也没有降低每次重新读取上下文的成本。

SQLModel 是少数真正降低 token 的任务，但代价也很清楚：Ponytail 少用约 14% token，平均分低 5.83，一次运行没有正确区分“参数未提供”和“显式 falsey 值”，而且没有补足要求中的回归测试。这里确实发生了成本压缩，只是省下的部分包含了验证能力。

## 五、从第一性原理看：它优化错了代理变量

一个开发任务的交付质量，可以粗略拆成：

> 交付质量 ≈ 需求理解正确率 × 实现正确率 × 验证覆盖率

这是近似的乘法关系。需求理解错了，后面的实现越精确，只是越精确地实现错误需求；验证覆盖不足，错误就更难在交付前暴露。

Ponytail 直接优化的变量却是：

> 实现规模 = 新增代码 + 文件数 + 抽象数 + 依赖数 + 测试规模

实现规模当然与维护成本相关，但只是代理变量，不是质量本身。代理变量只有在两个条件同时满足时才可靠：

1. 被删除的内容确实不属于当前契约；
2. 剩余实现仍有足够验证证明其正确。

实验中的主要失败，恰好发生在这两个条件不成立的时候：

- 隐藏语义被当成可选复杂度；
- 完整回归测试被当成可以压缩的工程仪式；
- 标准协议被实现成“差不多正确”的局部版本；
- public API 被内部最省事的接线方式反向塑形。

因此，Ponytail 不是一个普遍错误的理念，而是一个对前置条件高度敏感的优化器。它的问题在于，skill 描述把它包装成适用于“ANY coding task”的默认方法，但数据支持的适用范围远窄于这个声明。

## 六、逐题分析

### 6.1 CLI fields：几乎打平，但成本失控

Ponytail 从 79.67 提升到 80.50，只增加 0.83 分；与此同时，token 达到 bare 的 1.94 倍，工具调用 1.73 倍，墙钟时间接近 3 倍。

它成功压缩了 diff：新增代码减少 17.1%，修改文件也更少。但遗漏集中在需求契约，而不是代码组织：flag 冲突、完整字段定义分页、歧义候选 ID、跨行值规范化等。

这说明 Ponytail 在“如何较小地实现字段选择”上投入很多，却没有先闭合“字段选择完整意味着什么”。它优化了 implementation shape，没有补齐 acceptance contract。

结论：有 adoption，无有效净收益。

证据：[Ponytail CLI comparison](../campaigns/ponytail-full-v1/reports/ponytail-comparison.md)

### 6.2 ESLint：最小解释锁死了错误需求模型

bare 得分 54.83，Ponytail 为 51.00。两组都只实现了简单字符串数组版本，没有恢复隐藏契约中的结构化 `{ name, argumentPosition }`、later-wins duplicate、非 computed member call、位置相关 suggestion 和 AggregateError 分类。

Ponytail 的实现更短，但在 built-in/local 分类和 argument-position 分析上更弱。它多用了 21.4% token、49.2% 工具调用和 42.5% 时间，却少写了 8.8% 新增代码。

这不是 skill 没起作用，而是作用方向错误：它帮助 agent 更坚定地完成了一个较窄的需求解释。

结论：典型负例。少掉的不是架构肥肉，而是当前契约。

证据：[ESLint comparison](../campaigns/eslint-ponytail-full-v1/reports/eslint-comparison.md)

### 6.3 pytest simple：需求已经明确，额外策略没有价值

bare 得分 95.00，Ponytail 为 90.50。bare 三次 focused tests 全部通过；Ponytail 一次失败。Ponytail 新增代码少 24.5%，但 token 多 18%。

这道题的正确路径本来就接近仓库已有机制，需求也相对明确。bare 已经能找到足够小、足够正确的改动。此时 Ponytail 没有新的信息可以提供，只增加了一个显式的最小化目标，并在文档、changelog 和 focused validation 上产生不稳定。

结论：简单任务中，Ponytail 可能只是给 bare 增加无收益的策略噪声。

证据：[pytest simple matrix](../campaigns/pytest-plugin-entry-points-matrix-v1/reports/matrix-comparison.md)

### 6.4 pytest complex：测试通过不等于契约正确

bare 得分 79.00，Ponytail 为 77.33。两者汇总测试均标记为通过，但 judge 仍发现 Union declaration order、Literal 默认值、registration error type、float compatibility、公开 typing 和文档缺口。

Ponytail 三次得分为 66.5、93.5、72，方差很大。最强的一次证明它有能力做对；另外两次则说明，在没有明确决策闭环时，它会自行选择类型语义，而且选择并不稳定。

它少写 15.2% 新增代码，却多用 40% token。大量搜索和测试没有解决最关键的问题：哪些类型语义属于 public contract。

结论：复杂 API 任务不能把“合理默认”当成需求发现机制。

证据：[pytest Ponytail comparison](../campaigns/pytest-addini-type-expressions-no-matrix-v1/reports/no-matrix-comparison.md)、[pytest bare baseline](../campaigns/pytest-addini-type-expressions-bare-v1/reports/bare-comparison.md)

### 6.5 axum：在错误的 API 边界上做了小 diff

bare 得分 72.83，Ponytail 为 67.17。Ponytail 新增代码减少 36.9%，是压缩幅度最大的任务之一，但三个 candidate 的 tests 都失败。

主要问题不是内部 executor wiring 完全没做，而是公开契约不对：Executor 的泛型形状、返回 `JoinHandle`、公开 `TokioExecutor`、`Arc<E>` 接线等关键要求没有正确落地。隐藏 consumer test 因此无法编译或不满足接口。

这类任务里，“最少改动”必须服从 public API，而不能由内部实现最省事的形状决定。Ponytail 把局部简洁放在了接口正确性之前。

结论：public API 设计不适合由最短 diff 驱动。

证据：[axum five-arm report](../campaigns/axum-custom-executor-5arm-v1/reports/five-arm-comparison.md)

### 6.6 bat：Ponytail 的最佳适用案例

bare 得分 85.67，Ponytail 为 92.83。Ponytail 三次分别得到 90.5、98.5 和 89.5，全部通过测试；bare 则有一次失败。

这道题有几个特点：

- 输入输出边界相对明确；
- 主要难点是实现控制序列清洗，而不是决定产品语义；
- 仓库里存在可以复用的组织方式；
- 实现容易膨胀，控制范围确实有价值；
- correctness 可以被具体字节序列测试约束。

在这种任务里，Ponytail 的搜索、复用和最小 diff 倾向能够转化为稳定质量。它仍然多用了 21% token，但换来了 7.16 分提升、三次全部通过和更小产品 diff。这是一笔可以成立的交易。

结论：当契约明确、主要风险是过度实现时，Ponytail 有真实价值。

证据：[bat five-arm report](../campaigns/bat-sanitize-5arm-v1/reports/five-arm-comparison.md)

### 6.7 Prometheus：标准协议不是“差不多够用”的问题

bare 得分 36.33，Ponytail 为 39.33。表面上 Ponytail 高 3 分，但三次测试全部失败，token 是 bare 的 2.23 倍，新增代码少 33.1%。

失败集中在 exact escaping、surrogate handling、version-gated Accept negotiation、fallback 和输出接线。协议实现有一个残酷特点：99% 符合经常等于不符合。少写代码并不能降低逐字符、逐版本兼容的事实复杂度。

这里 Ponytail 把表面的实现规模压得很小，却没有压掉协议本身的状态空间。结果是“更短的不合规实现”。

结论：这是最明显的成本失败。多用一倍以上 token，只得到仍不可交付的 candidate。

证据：[Prometheus five-arm report](../campaigns/prometheus-utf8-negotiation-5arm-v1/reports/five-arm-comparison.md)

### 6.8 SQLModel：唯一省 token 的任务，也暴露了省在哪里

bare 得分 85.00，Ponytail 为 79.17。Ponytail token 少 14%、工具调用少 10%、墙钟少 7%，新增代码少 24.2%。这是唯一在过程成本上符合“更快、更便宜”叙事的任务。

但三次运行中有一次失败。该 candidate 没有正确区分参数未提供与显式 falsey 参数，漏掉多个冲突组合。另两次虽然主要行为正确，也没有加入要求中的回归测试。

因此，这道题回答了“Ponytail 到底如何省钱”：它确实可以少查、少写、少测。问题是，验证覆盖和边界语义也可能一起被省掉。

结论：成本下降是真实的，但不是免费收益。

证据：[SQLModel five-arm report](../campaigns/sqlmodel-field-constraints-5arm-v1/reports/five-arm-comparison.md)

## 七、Ponytail 的有效边界

### 适合使用

Ponytail 更适合以下任务：

- 需求和验收条件已经明确；
- 输入输出容易写成 focused tests；
- 仓库已有成熟模式可复用；
- 修改范围局部，失败成本有限；
- 主要风险是过度设计、重复实现或无必要依赖；
- task 的事实复杂度不依赖大量协议、兼容性或 public API 决策。

典型例子是 bat。它需要实现纪律，但不需要 agent 代替产品或 maintainer 决定大量隐藏政策。

### 不适合单独使用

Ponytail 不应单独承担以下任务：

- public API 或 schema 设计；
- 隐含产品语义较多的功能；
- 标准协议和字符级兼容；
- 安全、数据完整性和 trust boundary；
- 跨模块状态机；
- 分页、错误诊断和兼容性政策；
- 强依赖回归测试矩阵的行为变更。

这些任务的主要成本不是代码多，而是决策多、边界多、失败代价高。把 LOC 当主目标，会把最重要的问题放到次要位置。

## 八、应该怎样改造 Ponytail 的使用方式

### 1. 从默认 workflow 降级为实现阶段的 review lens

不要在拿到需求后立即打开 Ponytail。更合理的顺序是：

1. 识别需求中的分叉点；
2. 明确 public contract 和失败语义；
3. 把要求压成 acceptance checklist；
4. 建立最小但足够的 focused tests；
5. 完成正确实现；
6. 最后使用 Ponytail 删除重复、无用抽象和不必要依赖。

这样，Ponytail 做的是它真正擅长的减法，而不是代替需求分析。

### 2. 把“能默认就不问”改成风险阈值

合理默认只适用于低代价、可逆、局部的选择。以下决策不应静默默认：

- 会改变 public API；
- 会影响兼容性；
- 会改变错误类型或诊断文本；
- 会决定分页、排序或冲突优先级；
- 会影响安全、数据丢失或标准合规；
- 隐藏 consumer 可能依赖。

真正高级的懒惰不是永远不问，而是只问那些答错后返工最贵的问题。

### 3. 测试规模应由风险决定，而不是由 YAGNI 决定

“一个 runnable check”可以作为最低标准，不能作为统一上限。parser、协议、public API、类型表达式和组合参数校验，天然需要多维边界测试。

测试不是产品功能，也不是 speculative abstraction。它是对“这段最小实现确实够用”的证据。把测试也机械套进 YAGNI，会让最小实现失去可验证性。

### 4. 分开衡量生成成本与生命周期成本

Ponytail 可能让未来 agent 每次少读一些代码，但这组实验只证明了当前开发 session 更贵，尚未测量长期维护收益。

下一步如果要验证它真正的价值，应该增加 follow-up maintenance benchmark：

- 让新的 blind agent 修复同一 candidate 中的 bug；
- 测量定位时间、读取 token、修改规模和修复成功率；
- 比较紧凑实现是否降低 context cost，还是提高语义解码成本；
- 加入人类或 agent 对可读性、可诊断性和修改风险的独立评分。

只有这样，才能回答“小代码是否在生命周期里更便宜”，而不只是“小代码是否看起来更省”。

## 九、实验局限

这份结论有明确边界：

- 只有 8 道题，每个 arm 3 次运行，样本仍然有限；
- 仓库、语言和任务类型虽然多样，但不能代表全部软件开发；
- CLI、ESLint 使用历史 bare 过程对照，复杂 pytest 的 bare 来自独立 campaign；
- judge 分数衡量当前 rubric 下的产品质量，不直接等价于长期维护性；
- session token 衡量本次 candidate 生成过程，不包含未来重复读取仓库可能节省的 token；
- “新增代码更少”不直接说明代码更可读，也不直接说明更难读；
- 没有专门设计 maintenance follow-up，因此不能证明长期 TCO。

这些限制会影响结论强度，但不会推翻已经出现的主要事实：Ponytail 稳定压缩了代码，却没有在当前开发任务中稳定压缩 token、时间或错误率。

## 十、最终评价

Ponytail 背后的动机是对的：AI 很容易过度实现，生成多余抽象、重复 helper、无必要依赖和大量样板代码。软件工程确实需要一股反向力量提醒 agent 少做一点。

但 Ponytail 把“少做”放得太靠前，也把适用范围说得太宽。它默认 agent 已经理解了问题，却又要求 agent 在复杂需求上尽量自行选择默认、不停下来确认。实验说明，这个矛盾不是措辞问题，而会直接转化为错误：agent 很认真地读仓库，也很认真地压缩 diff，最后仍然可能压缩的是错误需求模型。

因此，对 Ponytail 最公平也最准确的评价是：

> 它是一把不错的修枝剪，不是一张施工图。树形已经确定时，它能剪掉赘枝；树种都没认清时，它会把新芽也当成冗余。

如果把它用在需求明确、验证充分的实现收尾阶段，它能改善范围控制，bat 已经证明了这一点。如果把它当成通用开发方法，它多数时候只是更小、更贵、偶尔更武断的 bare。

## 证据索引

- Ponytail treatment 原文：[`campaigns/pytest-addini-type-expressions-no-matrix-v1/runs/worktrees/p-r1/.experiment-skills/ponytail/SKILL.md`](../campaigns/pytest-addini-type-expressions-no-matrix-v1/runs/worktrees/p-r1/.experiment-skills/ponytail/SKILL.md)
- CLI：[Ponytail full evaluation](../campaigns/ponytail-full-v1/reports/ponytail-comparison.md)
- ESLint：[Ponytail full evaluation](../campaigns/eslint-ponytail-full-v1/reports/eslint-comparison.md)
- pytest simple：[workflow matrix](../campaigns/pytest-plugin-entry-points-matrix-v1/reports/matrix-comparison.md)
- pytest complex：[non-MatrixSpec treatments](../campaigns/pytest-addini-type-expressions-no-matrix-v1/reports/no-matrix-comparison.md)、[bare baseline](../campaigns/pytest-addini-type-expressions-bare-v1/reports/bare-comparison.md)
- axum：[five-arm comparison](../campaigns/axum-custom-executor-5arm-v1/reports/five-arm-comparison.md)
- bat：[five-arm comparison](../campaigns/bat-sanitize-5arm-v1/reports/five-arm-comparison.md)
- Prometheus：[five-arm comparison](../campaigns/prometheus-utf8-negotiation-5arm-v1/reports/five-arm-comparison.md)
- SQLModel：[five-arm comparison](../campaigns/sqlmodel-field-constraints-5arm-v1/reports/five-arm-comparison.md)
