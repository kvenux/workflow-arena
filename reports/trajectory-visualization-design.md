# Agent Trajectory 树形可视化：最新设计思想与绘图方法

> 状态：2026-07-28 已在 CLI、pytest、bat、Prometheus 四个 Superpowers 真实 session tree 上验证。  
> 实现仓库：`C:\Users\kvenu\playground\trajtory-visualizer`  
> 代表报告：[Superpowers trajectory evidence report](./superpowers-trajectory-evidence-report.html)

## 1. 这张图到底要回答什么

Trajectory 图不是用来展示“agent 很忙”，而是回答四个可审计问题：

1. 主 Agent 的整个开发过程分成了哪些高层阶段？
2. 子 Agent 究竟在哪一步被 spawn，又在哪一步返回？
3. 计算量是真正用于探索、实现和验证，还是消耗在调度、等待、复审和流程门禁？
4. 与 Bare 对照时，更长的轨迹是真实数据，还是因为两条轨迹被各自拉伸到了相同宽度？

因此，设计的核心不是“美观”，而是保存因果关系、统一测量尺度、压缩业务细节、暴露过程成本。

## 2. 六条第一性原则

### 2.1 每一格代表相同的事物

所有 lane 中的一个 cell 都代表一个解析后的 trajectory step。ROOT、subagent 和 Bare 必须使用完全相同的 cell width。

只有这样，行长才可以直接解读为步数，而不是绘图程序自动缩放后的视觉幻象。

### 2.2 ROOT 是坐标系，不是普通的第一行

ROOT 占满基准画布宽度，它的步数决定全图 cell width。子 Agent 的时间位置必须从 ROOT 或父 Agent 的真实 spawn step 导出，不能在下方从零开始随意排列。

### 2.3 Spawn 和 Return 是因果边，不是装饰线

- 蓝色实线箭头：父 Agent 在某一真实 step spawn 子 Agent。
- 紫色虚线箭头：子 Agent 的结果在某一真实父 step 返回或被 join。

一个子 Agent 如果同时有 spawn 和 return 证据，它应尽量居中于这两个事件之间，使两条边形成近似等腰梯形。这不是美术偏好，而是在不伪造绝对时间的前提下，同时表达“从哪里去”和“回到哪里”。

### 2.4 每个 Agent 只占一条 lane

主 Agent 不换行、不包装成多段流程图。每个子 Agent 也只占一行。lane 之间用水平分隔线分开，左侧只保留必要身份：

- `ROOT`
- 子 Agent：第一行真实 nickname，第二行简化 task name
- `BARE` / `control`

不再显示 A0/A1、父引用、完整 agent path、大括号或左侧阶段说明，因为这些信息会浪费左侧宽度，而且多数已经由连接线和标记表达。

### 2.5 标记说明“在做什么”，不复述每一步

cell 颜色已经表达问题理解、方案规划、代码生成和最终总结。高层标记必须提供另一层信息：

- ROOT：当前位于 Superpowers 的哪个阶段，例如 `brainstorming`、`writing-plans`、`subagent-driven-development`、`requesting-code-review`。
- 短子 Agent（20 steps 以内）：只显示该 Agent 的整体目标。
- 长子 Agent：按探索、实现、审查、修复、验证等稳定里程碑拆分。
- Bare：一个整体标记 `Bare：直接实现与验证`，避免把短对照轨迹切成一排不可读小框。

用户关心的是开发行为类型，不是字段名、函数名或具体业务契约。过长业务文字应保留在 annotation JSON 和原始 session 中，不应塞进主图。

### 2.6 图是地图，不是评分器

trajectory 图可以证明过程如何展开，但不能单独证明实现正确。图中的自测通过、review 返回和验证密度，都必须与冻结 hidden test、盲评和 harness 状态分开解读。

## 3. 数据链：“最新图”不只是最新 renderer

一张完整图由五层输入共同决定：

```text
raw rollout JSONL
  → Return-aware parser
  → session-tree JSON
  → reviewed annotation JSON
  → fixed-cell tree renderer
  → optional Bare comparison trace
```

因此，“使用最新绘图”必须同时满足：

1. 从原始 rollout 重新解析，不复用无 Return 的旧 tree JSON。
2. 使用与新 step 序列对齐的 annotation JSON。
3. 使用当前 fixed-cell renderer。
4. 启用 `--show-returns`。
5. 用 `--compare-trace` 将 Bare 加入同一坐标系。

只用最新 renderer 重画旧 tree，会得到“新外观、旧语义”的图。这是本轮最重要的失败教训。

## 4. 坐标和尺度

设基准画布宽度为 `W`，ROOT 有 `N_root` 个 steps，则全图唯一的 cell width 为：

```text
cell_width = W / N_root
```

对任意 Agent `a`：

```text
lane_width(a) = N_a × cell_width
```

### 4.1 子 Agent 的水平位置

如果只有 spawn：

```text
x_child = spawn_center - cell_width / 2
```

如果同时有 spawn 和 return：

```text
child_width = N_child × cell_width
x_child = (spawn_center + return_center - child_width) / 2
```

然后将 `x_child` clamp 到基准画布范围内。当子 Agent 本身比 ROOT 宽时，画布向右扩展，而不压缩该 Agent。

### 4.2 Bare 的公平对比

Bare 是独立 control，不连入 spawn tree，其起点固定为零：

```text
x_bare = 0
bare_width = N_bare × cell_width
bare_width / root_width = N_bare / N_root
```

这个等式是对比公平性的核心验收条件。例如 CLI 中 ROOT 为 187 steps，Bare 为 30 steps，所以 Bare 行宽应为 ROOT 的 `30 / 187 = 16.04%`。

## 5. 视觉语法

| 视觉元素 | 语义 | 当前规则 |
|---|---|---|
| 绿色 cell | 问题理解 / 读取 / 定位 | 只表示 step 类型，不表示正确性 |
| 黄色 cell | 方案规划 | design、approach、plan、需求澄清归入此类 |
| 红色 cell | 代码生成 / 修改 | 包括 patch、write、edit |
| 紫色 cell | 最终总结 / review 结论 | 不等于 hidden test 通过 |
| 蓝色实线箭头 | Spawn | 起点是父 Agent 的真实 spawn cell |
| 紫色虚线箭头 | Return | 起点是 child 末端，终点是父 Agent 的真实 return cell |
| 浅色标记带 | high-level interval | ROOT 放 cell 上方，subagent 放 cell 下方 |
| 水平线 | Agent 边界 | 每个 Agent 之间贯穿整图 |
| 右侧数字 | session step count | 不使用 Pass/Fail badge 占用边界 |

主图不显示 title。任务名、得分、hidden test 和案例结论属于报告容器，不应在轨迹图内重复。

## 6. 标记密度与文字规则

### 6.1 标记是一个完整 item

背景框和文字必须由同一段 layout 计算产生，共享 `box_x`、`box_width` 和 `height`。不允许先画一个固定框，再另外放一段文字，否则会出现“两个叠加 item”的视觉错位。

### 6.2 最多两行

- step 范围和标记正文必须连在一起，例如 `[1-28]brainstorming`。
- 不能在 `brainstorming` 前无意义换行。
- 文字最多换行一次。
- 英文 skill name 优先在空格、`-` 或 `/` 处分割。
- 如果区间极窄，降级为 `[start-end]探索/规划/改码/验证/审查/结论`，不允许只剩步数。

当前默认参数：

```yaml
tree:
  columns: 48
  figure_width: 20
  label_width: 5.2
  cell_height: 0.55
  annotated_row_pitch: 1.35
  annotation_fontsize: 9.2
  annotation_height: 0.46
```

### 6.3 必要时合并 ROOT 阶段

不要为了追求“每个 skill 都单独一框”而制造无法阅读的窄标记。对短且相邻的阶段，可合并为：

```text
brainstorming → writing-plans
executing-plans + review · task 2
requesting-code-review · fix loop
```

合并只改变高层标记，不删除底层 cells、Spawn 或 Return。

## 7. 从原始 session 生成图

```powershell
$visualizer = 'C:\Users\kvenu\playground\trajtory-visualizer'
$asset = 'C:\Users\kvenu\playground\sdd-exp\reports\assets\superpowers-trajectory'
$raw = '<candidate raw-sessions directory>'

Set-Location $visualizer

# 1. 必须从 raw rollout 重新生成 Return-aware tree
.\.venv\Scripts\python.exe cli.py parse-tree `
    --session-dir $raw `
    --output "$asset\case-superpowers-return-tree.json"

# 2. 生成可编辑初稿，然后人工审查 ROOT 阶段和长子 Agent 里程碑
.\.venv\Scripts\python.exe cli.py infer-tree-annotations `
    --tree "$asset\case-superpowers-return-tree.json" `
    --subjects "$asset\superpowers-annotation-subjects.json" `
    --subject-set case `
    --output "$asset\case-superpowers-return-annotations-v2.json"

# 3. 用同一坐标系绘制 tree + Bare
.\.venv\Scripts\python.exe cli.py plot-tree `
    --tree "$asset\case-superpowers-return-tree.json" `
    --annotations "$asset\case-superpowers-return-annotations-v2.json" `
    --compare-trace "$asset\case-bare.json" `
    --compare-label BARE `
    --show-returns `
    --output "$asset\case-superpowers-vs-bare-latest.png"
```

annotation JSON 的稳定接口是：

```json
{
  "thread_id": "...",
  "start_step": 1,
  "end_step": 30,
  "kind": "plan",
  "label": "brainstorming → writing-plans",
  "status": "neutral",
  "source": "manual-v2",
  "evidence": ["steps 1-30"]
}
```

renderer 必须拒绝未知 thread、越界区间、重叠区间和空标记。

## 8. 验收清单

### 8.1 数据正确性

- [ ] tree 是否从指定 raw rollout 重新解析，而不是旧 JSON 重画？
- [ ] session、step、Spawn、Return 计数是否与 JSON 一致？
- [ ] guardian 是否被过滤？
- [ ] annotation 是否与新 step 序列对齐？

### 8.2 几何正确性

- [ ] ROOT、所有子 Agent 和 Bare 的 `cell_width` 是否严格相等？
- [ ] Bare 宽度比是否等于 `N_bare / N_root`？
- [ ] child 是否从真实 spawn 位置展开？
- [ ] 有 Return 时 child 是否尽量位于 spawn-return 区间中心？
- [ ] 任何 cell、步数或箭头是否超出画布右边界？

### 8.3 视觉正确性

- [ ] 图内是否没有多余 title？
- [ ] 左侧空白是否已压缩到只够放 lane label？
- [ ] 每个 Agent 是否只占一行？
- [ ] ROOT 标记是否明确说明 Superpowers 阶段？
- [ ] 子 Agent 标记是否以目标和高层行为为主，而不是业务细节？
- [ ] 标记是否最多两行，且 `[start-end]` 后没有立即换行？
- [ ] 背景框和文字是否视觉上为同一 item？
- [ ] 四张 PNG 是否逐张打开查看，而不是只看命令成功？

### 8.4 回归验证

```powershell
Set-Location C:\Users\kvenu\playground\trajtory-visualizer
.\.venv\Scripts\python.exe -m pytest -q tests\test_codex_tree.py
```

至少必须覆盖：

- 子 Agent 在 spawn-return 之间居中。
- Bare 与 ROOT 严格共用 cell width。
- annotation 越界和重叠校验。
- step 前缀不被拆到独立一行。
- 短子 Agent 不退化为只显示数字。

## 9. 已验证的四张最新图

| 任务 | SP sessions | SP tree steps | ROOT / Bare | Spawn / Return | 图 |
|---|---:|---:|---:|---:|---|
| CLI | 10 | 364 | 187 / 30 | 9 / 9 | [PNG](./assets/superpowers-trajectory/cli-superpowers-vs-bare-latest.png) |
| pytest | 2 | 121 | 105 / 24 | 1 / 1 | [PNG](./assets/superpowers-trajectory/pytest-superpowers-vs-bare-latest.png) |
| bat | 14 | 900 | 344 / 45 | 13 / 16 | [PNG](./assets/superpowers-trajectory/bat-superpowers-vs-bare-latest.png) |
| Prometheus | 6 | 236 | 160 / 26 | 5 / 5 | [PNG](./assets/superpowers-trajectory/prometheus-superpowers-vs-bare-latest.png) |

当前四张图共覆盖 32 个 Superpowers session、1,621 个 steps、28 条 Spawn 和 31 条 Return。

## 10. 这套方法不做什么

- 不把 token 数强行当成横坐标。cell 代表 trajectory step，token 和美金成本应作为报告中的独立比较维度。
- 不将每个工具调用的原始文字塞入图中。原始证据保留在 JSONL 和 annotation evidence 中。
- 不用图中的绿色或“验证”标记替代 hidden test 结论。
- 不把 Bare 伪装成 ROOT 的子 Agent。Bare 是并列的实验对照。
- 不为了让图看起来对称而篡改步数、压缩长子 Agent 或拉伸短 Bare。

## 11. 最终判断

好的 trajectory 图不是一张“过程很丰富”的流程宣传图。它应该让人一眼看出：

- 什么时候获得了新信息；
- 什么时候在真正实现；
- 什么时候只是等待、复审和流程自循环；
- 相比 Bare，这些额外步骤到底换来了什么。

所以，最新绘图方法的本质可以概括为一句话：**用统一尺度保存真实轨迹，用树形连接保存因果关系，用高层标记删掉无用细节。**
