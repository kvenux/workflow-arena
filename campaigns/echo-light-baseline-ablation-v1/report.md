# MatrixSpec Light：有基线 vs 无基线

## 结论

在这次 Echo `MustUnixTime` 文档修正任务上，两臂都精确命中隐藏历史
oracle、通过完整 Go 测试、通过真实 review，且都没有向 GT operator 提问。
因此，本任务没有观察到实现质量收益。

无基线相对有基线：总 token 少 4.8%，tool call 少 7.1%，候选活跃时间和
E2E 墙钟时间都少 15.1%。基线的主要可见收益不是本次交付，而是最终生成的
项目级 spec/design 覆盖更广。

| 指标 | Light 有基线 | Light 无基线 | 无基线变化 |
|---|---:|---:|---:|
| Oracle 精确匹配 | 是 | 是 | 打平 |
| `go test -count=1 ./...` | 通过 | 通过 | 打平 |
| Codex 调用 | 8 | 6 | -2 / -25.0% |
| 输入 token | 1,264,504 | 1,204,284 | -60,220 / -4.8% |
| 非缓存输入 token | 186,744 | 137,532 | -49,212 / -26.4% |
| 缓存输入 token | 1,077,760 | 1,066,752 | -11,008 / -1.0% |
| 输出 token | 24,600 | 23,439 | -1,161 / -4.7% |
| 输入+输出 token | 1,289,104 | 1,227,723 | -61,381 / -4.8% |
| Tool call | 56 | 52 | -4 / -7.1% |
| 候选活跃时间 | 712.50 s | 604.76 s | -107.74 s / -15.1% |
| E2E 墙钟时间 | 742.9 s | 630.8 s | -112.1 s / -15.1% |
| Operator token | 0 | 0 | 排除在成本外 |

实际美元成本不可得，因此不伪造价格。无基线在所有计费 token 类别上都更低，
所以在任意非负费率下都更便宜；节省公式为
`49,212 × 非缓存输入费率 + 11,008 × 缓存输入费率 + 1,161 × 输出费率`。

## 控制变量与 treatment 核验

- 同一 Echo 父提交、同一隐藏 oracle、同一需求、同一 `gpt-5.6-terra/high`、同一 Light profile。
- 两者 operator 问题数和 operator token 都为 0。
- 无基线 run 跳过 `matspec generate/apply`；实现前断言 `spec.md` 和 `design.md` 均不存在。
- 无基线各阶段显式记录缺少项目级 baseline 的风险，不允许编造全局约束。
- review 后首次创建 full docs，仅用于共同的 done/archive 契约；它们没有参与实现决策。
- 无基线 review 映射全部 4 个 REQ，并真实重跑 `go test -count=1 ./...`。

## 产品与文档差异

两臂的 `binder.go` 产品 diff 都与历史实现逐字一致。无基线的 proposal、delta、
tasks 和 review 并没有明显萎缩，多个产物反而更长、更聚焦本次变更；真正显著的
差异在最终项目文档：

| 最终文档 | 有基线 | 无基线 |
|---|---:|---:|
| `spec.md` | 14,368 B / 233 行 | 3,669 B / 54 行 |
| `design.md` | 23,671 B / 266 行 | 3,392 B / 55 行 |

有基线产物覆盖 Echo 更广；无基线产物只覆盖本次 `MustUnixTime` 变更。广度本身
不等于正确性，本实验没有逐条独立审计有基线文档中的全部全局陈述。

## 第一性原理解读

对这个极小、局部、历史补丁可判定的任务，候选从源码和明确需求已经能恢复完整
行为约束。项目级 baseline 增加了生成和读取成本，却没有改变产品 diff、测试结果
或 review 结论。因此，如果目标只是完成这一个局部修正，无基线 Light 更划算。

如果目标还包括积累可复用的项目级规格记忆，基线多花约 4.8% token 和 15.1%
时间换来了显著更广的长期文档，这可能值得。但这是另一个效用函数，不能拿“文档
更长”替代本次功能正确性。

## 证据边界

- 每臂只有一次正式运行，不能把 4.8% 或 15.1% 当稳定因果效应；需要至少 3 次复现。
- 有基线 arm 复用了上一 campaign 的冻结正式 run，而不是同批随机顺序执行。
- 候选环境为无 remote、无 Web search、失效代理并审计 45 条 shell 命令；未观察到外网命令，但不是 OS 级硬断网。
- 两次无效启动已排除：r1 在候选调用前失败；r2 因只读 sandbox 失败，产生 265,964 输入、233,728 缓存输入和 2,419 输出 token。
- campaign 内 `auth.json` 已全部删除。正式结果文件的 4 行原生命令输出前缀已剥离，使其恢复为合法 JSON；指标主体未改。
- 运行准备期间误用了 PowerShell 大小写不敏感的 `$home`，导致临时文件被复制到
  `C:\Users\kvenu`。已精确删除并确认根目录的 `auth.json`、`models_cache.json`、
  `rules` 均不存在；正式 `C:\Users\kvenu\.codex\models_cache.json` 未受影响。根目录
  `models_cache.json` 在本轮命令前已存在，但原内容已经被覆盖，无法恢复，因此也如实
  记录这一操作事故。

## Evidence

- [协议](protocol.md)
- [机器可读报告](report.json)
- [独立验证](verification.json)
- [无基线正式结果](runs/matrixspec-light-no-baseline-r3/result.json)
- [无基线正式 session 日志](runs/matrixspec-light-no-baseline-r3/logs/)
- [有基线冻结报告](../echo-light-superpowers-v1/report.json)
- [有基线正式 run](../echo-light-superpowers-v1/runs/matrixspec-light-r1l/)
