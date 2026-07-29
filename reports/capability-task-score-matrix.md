# 被测能力 × 真实任务跑分矩阵

快照时间：2026-07-27（Asia/Shanghai）

主能力包横向比较统一以 **MatrixSpec L0（Lite / 无全量基线）** 作为 MatrixSpec 代表；L1/S0/S1 仅保留为内部消融条件。这里记录的是旧 profiled 快照的历史结果，详细横向分析见 `archive/historical-matrixspec/aggregate-reports/matrixspec-l0-major-capabilities-detailed-matrix.md`。

## 口径

- 分数为冻结产品 diff 的双盲评审均分，满分 100；每个单元均为 `n=3`。
- MatrixSpec 使用 profiled 原生澄清、确认、validation、review/repair harness；Lite 与 Standard 均覆盖八项任务、每项 `n=3`，失败轨迹原样纳入盲评，不补跑替换。
- Bare、Superpowers、Grill Me、OpenSpec、Ponytail 沿用各自正式冻结报告；Rust `bat --sanitize` 为同批五臂实验。跨任务结果不是同批随机化，只适合描述当前任务面板。
- 时间为记录到的实现阶段 minutes/run；tokens 为候选 Codex session，美元成本包含候选与 GT operator，但不含统一的双盲 judge 开销。
- 美元按 [OpenAI API Pricing](https://developers.openai.com/api/docs/pricing) 中 `gpt-5.6-terra` 标准价重算：每百万非缓存输入 `$2.50`、缓存输入 `$0.25`、输出 `$15.00`。这是 API-equivalent 估算，不是 ChatGPT 订阅账单；混合模型及 MatrixSpec 嵌套 `matspec generate` / `opencode` 仍可能低估。

## 八任务能力矩阵

| 能力 / treatment | cli/cli | ESLint | pytest plugin | pytest addini | bat sanitize | SQLModel | Axum | Prom UTF-8 | 宏平均 | 覆盖 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Bare（极简提示） | 79.67 | 54.83 | 95.00 | 79.00 | 85.67 | 85.00 | 72.83 | 36.33 | 73.54 | 8/8 |
| Superpowers 6.1.1 full | **100.00** | 98.17 | 91.33 | 89.33 | 85.00 | **85.67** | 80.50 | 42.67 | 84.08 | 8/8 |
| Grill Me | 97.67 | **99.20** | 93.83 | **92.83** | 68.50 | 81.67 | **81.00** | 27.67 | 80.30 | 8/8 |
| OpenSpec core | 81.17 | 54.33 | 90.00 | 78.67 | 91.17 | 73.50 | 71.17 | 31.33 | 71.42 | 8/8 |
| Ponytail full | 80.50 | 51.00 | 90.50 | 77.33 | 92.83 | 79.17 | 67.17 | 39.33 | 72.23 | 8/8 |
| MatrixSpec Lite / no full baseline (L0) | 99.83 | **100.00** | 93.33 | 85.50 | 86.83 | 85.33 | 91.50 | **79.83** | 90.27 | 8/8 |
| MatrixSpec Lite / full baseline (L1) | 98.67 | **100.00** | 92.83 | 90.83 | 91.17 | 85.00 | 94.50 | 77.33 | **91.29** | 8/8 |
| MatrixSpec Standard / no full baseline (S0) | **100.00** | 96.17 | 84.67 | 62.00 | **96.33** | 85.00 | **95.17** | 77.83 | 87.15 | 8/8 |
| MatrixSpec Standard / full baseline (S1) | 99.50 | 80.00 | 90.17 | 34.50 | 75.33 | 85.00 | 83.33 | 50.17 | 74.75 | 8/8 |

MatrixSpec L1 在本面板取得最高八任务宏平均 91.29，L0 紧随其后为 90.27。Standard 的关键问题不是 profile 单独作用：S0 为 87.15，而 S1 降到 74.75。四个 arm 的 workflow 完成率分别为 L0 23/24、L1 21/24、S0 21/24、S1 18/24；full baseline 对 Lite 只有 +1.02 分，对 Standard 却是 -12.40 分。

## MatrixSpec 完整 2×2

| Arm | 八任务宏平均 | Workflow | Focused tests | Active min/run | Tokens/run |
|---|---:|---:|---:|---:|---:|
| L0 Lite / 无全量基线 | 90.27 | **23/24** | 13/24 | **33.41** | **8.57M** |
| L1 Lite / 全量基线 | **91.29** | 21/24 | 14/24 | 40.97 | 11.70M |
| S0 Standard / 无全量基线 | 87.15 | 21/24 | **16/24** | 43.65 | 10.65M |
| S1 Standard / 全量基线 | 74.75 | 18/24 | 12/24 | 44.30 | 11.49M |

结论是：Lite 整体仍优于 Standard；但旧的 16.54 分差主要来自“full baseline × Standard”的负向交互。去掉全量基线后，Standard 与 Lite 的差距从 16.54 收窄到 3.12 分，Standard 的分数提高 12.40，但仍更慢、tokens 更多、workflow 完成更少。对 Lite 而言，full baseline 只换来 +1.02 分，却增加约 7.56 分钟和 3.13M tokens/run。

## 质量、时间与美元成本

以下均为各能力已完成任务的等权平均；`实验总 USD` 是表内正式 `n=3` 单元的实现成本之和。

| 能力 | 覆盖 | 分数宏平均 | 分钟/run | Candidate tokens/run | Candidate+operator USD/run | 实验总 USD |
|---|---:|---:|---:|---:|---:|---:|
| Bare | 8/8 | 73.54 | **8.14** | **2.22M** | **$1.08** | **$25.92** |
| Superpowers | 8/8 | 84.08 | 58.41 | 23.44M | $9.65 | $231.62 |
| OpenSpec | 8/8 | 71.42 | 13.07 | 3.91M | $1.68 | $40.39 |
| Grill Me | 8/8 | 80.30 | 13.45 | 3.31M | $2.55 | $61.22 |
| Ponytail | 8/8 | 72.23 | 11.33 | 3.21M | $1.42 | $33.99 |
| MatrixSpec Lite L1 | 8/8 | **91.29** | 40.97 | 11.70M | $6.54 | $157.05 |
| MatrixSpec Standard S1 | 8/8 | 74.75 | 44.30 | 11.49M | $6.91 | $165.74 |

本经济表仍沿用 `capability-task-economics.csv` 中的 L1/S1 口径；L0/S0 的新鲜时间与 token 见上方完整 2×2 表。八任务上，MatrixSpec L1 比 Superpowers 高 7.21 分，同时每次少 17.44 分钟、11.74M candidate tokens 和 `$3.11`；但仍明显慢于、贵于 Grill Me。无论有无 full baseline，当前证据都不支持用 Standard 替代 Lite。

## 新增三任务同批 E2E 结果

| 能力 | SQLModel 分数 / 通过 | Axum 分数 / 通过 | Prometheus 分数 / 通过 | 三任务总 tokens | 三任务实现 USD | 澄清问题 |
|---|---:|---:|---:|---:|---:|---:|
| Bare | 85.00 / 3/3 | 72.83 / 0/3 | 36.33 / 0/3 | 14.75M | $7.92 | 0 |
| Superpowers | **85.67 / 3/3** | 80.50 / 1/3 | **42.67 / 0/3** | 127.93M | $52.58 | 49 |
| OpenSpec | 73.50 / 1/3 | 71.17 / 0/3 | 31.33 / 0/3 | 21.90M | $10.77 | 0 |
| Grill Me | 81.67 / 3/3 | **81.00 / 0/3** | 27.67 / 0/3 | 20.59M | $10.63 | 49 |
| Ponytail | 79.17 / 2/3 | 67.17 / 0/3 | 39.33 / 0/3 | 24.31M | $10.88 | 0 |

“通过”是整次隐藏测试套件通过的 run 数。Prometheus 的 Oracle 为 8/8、baseline 为 0/8，但 15 个候选均未全过，说明该任务判别力强且绝对难度高；Axum 仅 Superpowers 1/3 全过。新增三任务共执行 45 个候选、90 次盲评，candidate/operator/judge 合计 222.74M tokens，按同一 API 价格折算约 `$106.56`。

## Rust `bat --sanitize` 同批五臂结果

| 能力 | 盲评均分 | 隐藏测试通过 | 平均 wall time | Tokens/run | 实现 USD/run |
|---|---:|---:|---:|---:|---:|
| Bare | 85.67 | 2/3 | 14.9 min | 4.97M | $2.09 |
| Superpowers | 85.00 | 1/3 | 119.3 min | 50.89M | $19.43 |
| OpenSpec | 91.17 | 3/3 | 16.6 min | 6.09M | $2.50 |
| Grill Me | 68.50 | 1/3 | 18.3 min | 7.14M | $3.11 |
| Ponytail | **92.83** | **3/3** | 15.9 min | 6.04M | $2.47 |

本任务中 Ponytail 以最高均分胜出，OpenSpec 紧随且同样 3/3 通过。Superpowers 的 wall time 受 `s-r1` 超时及恢复间隔放大；即便按 active process 计，三次合计仍为 4.21 小时。

## MatrixSpec L1 与 S1（全量基线切片）

| 任务 | Lite 分数 / workflow | Standard 分数 / workflow | Lite−Standard | Lite min / tokens / USD | Standard min / tokens / USD |
|---|---:|---:|---:|---:|---:|
| `cli-item-list-fields` | 98.67 / 3/3 | 99.50 / 3/3 | -0.83 | 39.26 / 11.40M / $6.77 | 49.18 / 12.49M / $7.90 |
| `eslint-preserve-caught-error` | 100.00 / 2/3 | 80.00 / 1/3 | +20.00 | 39.35 / 10.35M / $5.94 | 40.86 / 10.97M / $6.70 |
| `pytest-plugin-entry-points` | 92.83 / 2/3 | 90.17 / 3/3 | +2.66 | 37.38 / 9.80M / $5.65 | 45.13 / 12.84M / $7.15 |
| `pytest-addini-type-expressions` | 90.83 / 3/3 | 34.50 / 1/3 | +56.33 | 45.56 / 16.17M / $7.91 | 39.79 / 12.36M / $6.74 |
| `bat-sanitize` | 91.17 / 2/3 | 75.33 / 3/3 | +15.84 | 50.16 / 16.98M / $8.63 | 56.53 / 17.02M / $9.22 |
| `sqlmodel-field-constraints` | 85.00 / 3/3 | 85.00 / 3/3 | 0.00 | 32.05 / 6.18M / $4.12 | 35.04 / 6.68M / $4.75 |
| `axum-custom-executor` | 94.50 / 3/3 | 83.33 / 3/3 | +11.17 | 36.47 / 7.40M / $4.82 | 39.32 / 7.69M / $5.09 |
| `prometheus-utf8-negotiation` | 77.33 / 3/3 | 50.17 / 1/3 | +27.16 | 47.54 / 15.30M / $8.53 | 48.56 / 11.84M / $7.70 |
| **八任务宏平均** | **91.29 / 21/24** | **74.75 / 18/24** | **+16.54** | **40.97 / 11.70M / $6.54** | **44.30 / 11.49M / $6.91** |

在全量基线切片中，Lite 在 6 个任务领先、1 个持平、1 个小幅落后。完整 2×2 补齐后可见，Standard 的主要问题集中在 S1：S0 相比 S1 在 ESLint、pytest addini、bat、Axum 和 Prometheus 均明显改善，但在 pytest plugin 退化。

## 其他正式处理条件

| 类别 | 条件 | CLI | ESLint | pytest plugin |
|---|---|---:|---:|---:|
| Prompt baseline | 完整 GT 级详细 prompt | 99.67 | 98.67 | — |
| Superpowers 消融 | requesting-code-review | 81.17 | 49.83 | — |
| Superpowers 消融 | brainstorming + GT operator | 98.17 | 100.00 | — |
| Superpowers 消融 | brainstorming + review | 98.33 | 99.67 | — |

## 正式证据来源

| 任务 / 条件 | 正式来源 |
|---|---|
| 逐任务时间、tokens、美元成本 | `reports/capability-task-economics.csv` |
| CLI MatrixSpec Lite/Standard | `campaigns/cli-fields-matrixspec-profiled-v1/reports/matrixspec-comparison.json` |
| CLI MatrixSpec L0/S0 | `campaigns/cli-fields-matrixspec-profiled-no-baseline-v1/reports/matrixspec-comparison.json` |
| ESLint MatrixSpec Lite/Standard | `campaigns/eslint-matrixspec-profiled-v1/reports/matrixspec-comparison.json` |
| ESLint MatrixSpec L0/S0 | `campaigns/eslint-matrixspec-profiled-no-baseline-v1/reports/matrixspec-comparison.json` |
| pytest plugin MatrixSpec Lite/Standard | `campaigns/pytest-plugin-entry-points-matrixspec-profiled-v1/reports/matrixspec-comparison.json` |
| pytest plugin MatrixSpec L0/S0 | `campaigns/pytest-plugin-entry-points-matrixspec-profiled-no-baseline-v1/reports/matrixspec-comparison.json` |
| pytest addini MatrixSpec Lite/Standard | `campaigns/pytest-addini-type-expressions-matrixspec-profiled-v1/reports/matrixspec-comparison.json` |
| pytest addini MatrixSpec L0/S0 | `campaigns/pytest-addini-type-expressions-matrixspec-profiled-no-baseline-v1/reports/matrixspec-comparison.json` |
| bat MatrixSpec Lite/Standard | `campaigns/bat-sanitize-matrixspec-profiled-v1/reports/matrixspec-comparison.json` |
| bat MatrixSpec L0/S0 | `campaigns/bat-sanitize-matrixspec-profiled-no-baseline-v1/reports/matrixspec-comparison.json` |
| SQLModel MatrixSpec Lite/Standard | `campaigns/sqlmodel-matrixspec-profiled-2x2-v1/reports/matrixspec-comparison.json` |
| Axum MatrixSpec Lite/Standard | `campaigns/axum-matrixspec-profiled-2x2-v1/reports/matrixspec-comparison.json` |
| Prometheus MatrixSpec Lite/Standard | `campaigns/prometheus-matrixspec-profiled-2x2-v1/reports/matrixspec-comparison.json` |
| CLI controls / Superpowers | `campaigns/detailed-bare-v1/reports/three-arm-comparison.md` |
| CLI Grill Me / OpenSpec / Ponytail | `campaigns/grill-me-v1`、`campaigns/openspec-v1`、`campaigns/ponytail-full-v1` |
| ESLint controls / Superpowers | `campaigns/eslint-error-class-names-6arm-v1/reports/six-arm-summary.json` |
| ESLint Grill Me / OpenSpec / Ponytail | `campaigns/eslint-grill-me-v1`、`campaigns/eslint-openspec-v1`、`campaigns/eslint-ponytail-full-v1` |
| pytest plugin historical arms | `campaigns/pytest-plugin-entry-points-matrix-v1/reports/matrix-comparison.json` |
| pytest addini Bare | `campaigns/pytest-addini-type-expressions-bare-v1/reports/bare-comparison.md` |
| pytest addini non-MatrixSpec arms | `campaigns/pytest-addini-type-expressions-no-matrix-v1/reports/no-matrix-comparison.json` |
| bat sanitize 五臂 | `campaigns/bat-sanitize-5arm-v1/reports/five-arm-comparison.json` |
| SQLModel field constraints 五臂 | `campaigns/sqlmodel-field-constraints-5arm-v1/reports/five-arm-comparison.json` |
| Axum custom executor 五臂 | `campaigns/axum-custom-executor-5arm-v1/reports/five-arm-comparison.json` |
| Prometheus UTF-8 negotiation 五臂 | `campaigns/prometheus-utf8-negotiation-5arm-v1/reports/five-arm-comparison.json` |

旧的 dedicated MatrixSpec campaigns 不再作为正式值；MatrixSpec 统一取 `8a6f159` profiled 的完整 L0/L1/S0/S1 报告。新增 L0/S0 五任务共 30 条候选、60 次盲评，无替换；4 条 workflow 失败原样纳入评分。bat 的 audit 正则误报修复后重新审计，候选 diff 未改变；算术无效的 judge 输出均归档并只重跑对应 judge。
