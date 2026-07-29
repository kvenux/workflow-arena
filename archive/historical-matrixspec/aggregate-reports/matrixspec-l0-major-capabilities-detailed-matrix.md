# MatrixSpec L0 与主要能力包详细对比矩阵

快照时间：2026-07-27（Asia/Shanghai）

## 代表条件与口径

- MatrixSpec 正式代表固定为 **L0：Lite profile、无预生成全量基线文档**。
- 对比对象为 Bare、Superpowers 6.1.1 full、Grill Me、OpenSpec core、Ponytail full、MatrixSpec L0。
- 质量分为冻结产品 diff 的双盲 judge 均分，满分 100；每个任务、每个能力均为 `n=3`。
- 每个任务等权计算八任务宏平均。失败轨迹保留并进入评分，不补样替换。
- 时间与 tokens 为候选实现阶段的每次运行均值；美元为 candidate + GT operator 的 API-equivalent 估算，不含统一双盲 judge 成本。
- MatrixSpec L0 的美元从 24 条正式 run 的 candidate/operator credits 按同一价格口径重算；其余能力沿用正式经济报告。
- 八个任务来自多批冻结 campaign，适合描述当前任务面板，不应解释成同批随机化的普遍因果效应。

## 结论总览

| 排名 | 能力 | 八任务均分 | 相对 Bare | 中位数 | 最低分 | 跨任务标准差 | ≥90 任务 | 单任务第一 | Top 2 |
|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | **MatrixSpec L0** | **90.27** | **+16.73** | **89.16** | **79.83** | **6.75** | 4/8 | **3/8** | **5/8** |
| 2 | Superpowers | 84.08 | +10.54 | 87.50 | 42.67 | 16.82 | 3/8 | 2/8 | 4/8 |
| 3 | Grill Me | 80.30 | +6.75 | 87.25 | 27.67 | 22.11 | **4/8** | 1/8 | 4/8 |
| 4 | Bare | 73.54 | 0.00 | 79.34 | 36.33 | 17.82 | 1/8 | 1/8 | 1/8 |
| 5 | Ponytail | 72.23 | -1.31 | 78.25 | 39.33 | 17.53 | 2/8 | 1/8 | 1/8 |
| 6 | OpenSpec | 71.42 | -2.12 | 76.09 | 31.33 | 18.66 | 2/8 | 0/8 | 1/8 |

MatrixSpec L0 不只是平均分最高，它的最低任务分和跨任务稳定性也最好。Superpowers 与 Grill Me 能在部分任务接近或超过它，但都存在明显的任务型崩塌；OpenSpec、Ponytail 的宏平均则低于 Bare。

## 八任务质量分矩阵

| 能力 | CLI | ESLint | pytest plugin | pytest addini | bat sanitize | SQLModel | Axum | Prom UTF-8 | 宏平均 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Bare | 79.67 | 54.83 | **95.00** | 79.00 | 85.67 | 85.00 | 72.83 | 36.33 | 73.54 |
| Superpowers | **100.00** | 98.17 | 91.33 | 89.33 | 85.00 | **85.67** | 80.50 | 42.67 | 84.08 |
| Grill Me | 97.67 | 99.20 | 93.83 | **92.83** | 68.50 | 81.67 | 81.00 | 27.67 | 80.30 |
| OpenSpec | 81.17 | 54.33 | 90.00 | 78.67 | 91.17 | 73.50 | 71.17 | 31.33 | 71.42 |
| Ponytail | 80.50 | 51.00 | 90.50 | 77.33 | **92.83** | 79.17 | 67.17 | 39.33 | 72.23 |
| **MatrixSpec L0** | 99.83 | **100.00** | 93.33 | 85.50 | 86.83 | 85.33 | **91.50** | **79.83** | **90.27** |

逐任务赢家：Superpowers 赢 CLI 与 SQLModel；MatrixSpec L0 赢 ESLint、Axum、Prometheus；Bare 赢 pytest plugin；Grill Me 赢 pytest addini；Ponytail 赢 bat sanitize。

## 逐任务名次矩阵

数字越小越好；这里按原始均分排序，没有把很小的分差解释成显著差异。

| 任务 | Bare | Superpowers | Grill Me | OpenSpec | Ponytail | MatrixSpec L0 |
|---|---:|---:|---:|---:|---:|---:|
| CLI | 6 | **1** | 3 | 4 | 5 | 2 |
| ESLint | 4 | 3 | 2 | 5 | 6 | **1** |
| pytest plugin | **1** | 4 | 2 | 6 | 5 | 3 |
| pytest addini | 4 | 2 | **1** | 5 | 6 | 3 |
| bat sanitize | 4 | 5 | 6 | 2 | **1** | 3 |
| SQLModel | 3 | **1** | 4 | 6 | 5 | 2 |
| Axum | 4 | 3 | 2 | 5 | 6 | **1** |
| Prom UTF-8 | 4 | 2 | 6 | 5 | 3 | **1** |
| **平均名次** | 3.75 | 2.63 | 3.25 | 4.75 | 4.63 | **2.00** |

MatrixSpec L0 从未跌出前三；其他能力至少有两个任务落到第四名或更差。这也是它跨任务标准差只有 6.75 的原因。

## 相对 Bare 的逐任务增益

| 能力 | CLI | ESLint | pytest plugin | pytest addini | bat sanitize | SQLModel | Axum | Prom UTF-8 | 宏平均增益 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Superpowers | +20.33 | +43.34 | -3.67 | +10.33 | -0.67 | +0.67 | +7.67 | +6.34 | +10.54 |
| Grill Me | +18.00 | +44.37 | -1.17 | +13.83 | -17.17 | -3.33 | +8.17 | -8.66 | +6.75 |
| OpenSpec | +1.50 | -0.50 | -5.00 | -0.33 | +5.50 | -11.50 | -1.66 | -5.00 | -2.12 |
| Ponytail | +0.83 | -3.83 | -4.50 | -1.67 | +7.16 | -5.83 | -5.66 | +3.00 | -1.31 |
| **MatrixSpec L0** | **+20.16** | **+45.17** | -1.67 | +6.50 | +1.16 | +0.33 | **+18.67** | **+43.50** | **+16.73** |

MatrixSpec L0 相对 Bare 为 7 胜 1 负，唯一负项是 pytest plugin（-1.67）。它在 Prometheus 和 Axum 上的增益远高于其他能力包，说明其优势主要来自复杂约束任务上的过程治理，而不是在已经容易的任务上继续堆分。

## MatrixSpec L0 两两胜负

| 对手 | L0 胜 | L0 负 | 宏平均差 | 主要失分任务 |
|---|---:|---:|---:|---|
| Bare | 7 | 1 | +16.73 | pytest plugin -1.67 |
| Superpowers | 5 | 3 | +6.19 | CLI -0.17；pytest addini -3.83；SQLModel -0.34 |
| Grill Me | 6 | 2 | +9.97 | pytest plugin -0.50；pytest addini -7.33 |
| OpenSpec | 7 | 1 | +18.85 | bat sanitize -4.34 |
| Ponytail | 7 | 1 | +18.04 | bat sanitize -6.00 |

MatrixSpec L0 的短板具有明确边界：pytest plugin/addini 的成熟测试与文档约束更适合 Bare、Grill Me 或 Superpowers；bat sanitize 则更适合 Ponytail/OpenSpec。它不是每个单任务都赢，但在任务集合上最少出现灾难性退化。

## 质量与资源矩阵

| 能力 | 分数 | 分钟/run | Candidate tokens/run | Candidate+operator USD/run | 实验总 USD | 分数增益 / 额外分钟 | 分数增益 / 额外美元 |
|---|---:|---:|---:|---:|---:|---:|---:|
| Bare | 73.54 | **8.14** | **2.22M** | **$1.08** | **$25.92** | — | — |
| Superpowers | 84.08 | 58.41 | 23.44M | $9.65 | $231.62 | 0.21 | 1.23 |
| Grill Me | 80.30 | 13.45 | 3.31M | $2.55 | $61.22 | **1.27** | 4.59 |
| OpenSpec | 71.42 | 13.07 | 3.91M | $1.68 | $40.39 | 负增益 | 负增益 |
| Ponytail | 72.23 | 11.33 | 3.21M | $1.42 | $33.99 | 负增益 | 负增益 |
| **MatrixSpec L0** | **90.27** | 33.41 | 8.57M | $4.71 | $113.09 | 0.66 | **4.61** |

“分数增益 / 额外资源”以 Bare 为基准，只用于当前八任务面板。Grill Me 是最快获得中等质量提升的方案；MatrixSpec L0 的每额外美元增益与 Grill Me 接近，但换来了更高的绝对质量、更好的最差任务表现和更低的跨任务方差。Superpowers 最重，平均分仍比 L0 低 6.19。

## MatrixSpec L0 逐任务成本

| 任务 | 分数 | Active min/run | Tokens/run | Candidate+operator USD/run |
|---|---:|---:|---:|---:|
| CLI | 99.83 | 38.71 | 10.02M | $5.49 |
| ESLint | 100.00 | 35.63 | 10.10M | $5.36 |
| pytest plugin | 93.33 | 31.65 | 7.94M | $4.36 |
| pytest addini | 85.50 | 26.67 | 8.99M | $4.70 |
| bat sanitize | 86.83 | 38.21 | 10.75M | $5.43 |
| SQLModel | 85.33 | **22.60** | **3.96M** | **$2.67** |
| Axum | 91.50 | 32.54 | 6.46M | $3.87 |
| Prom UTF-8 | 79.83 | 41.30 | 10.30M | $5.82 |
| **八任务均值** | **90.27** | **33.41** | **8.57M** | **$4.71** |

## 最终判断

如果只能选一个“大能力包”作为默认工作流，当前八任务证据支持选择 **MatrixSpec L0**：

1. 最高宏平均：90.27，比 Superpowers 高 6.19。
2. 最强下限：最低任务仍为 79.83，其他能力的最低分都低于 43。
3. 最稳定：跨任务标准差 6.75，不依赖单一任务获胜。
4. 成本可控：比 Superpowers 少 25 分钟、14.87M tokens 和 $4.94/run。
5. 全量基线不是必要默认项：L1 只比 L0 高 1.02，却多 7.56 分钟、3.13M tokens 和约 $1.83/run。

但推荐应保留两级策略：普通或高确定性任务优先 Bare/Grill Me；跨文件、隐藏约束多、需要审计与修复闭环的任务使用 MatrixSpec L0。MatrixSpec 的价值不是让每个简单任务更快，而是降低复杂任务的尾部失败风险。

## 正式来源

- 总能力矩阵：`reports/capability-task-score-matrix.md`
- MatrixSpec 完整消融：`reports/matrixspec-profiled-8task-2x2-full-report.json`
- MatrixSpec L0 五个新 campaign：`campaigns/*-matrixspec-profiled-no-baseline-v1/reports/matrixspec-comparison.json`
- MatrixSpec L0 三个既有 2×2 campaign：SQLModel、Axum、Prometheus 的 `matrixspec-comparison.json`
- 其他能力经济数据：`reports/capability-task-economics.csv`

旧 dedicated MatrixSpec campaign 不用于本报告。所有 MatrixSpec 数值统一取 commit `8a6f159` 的 profiled L0；30 条新增 L0/S0 轨迹无替换，失败轨迹原样进入双盲评分。
