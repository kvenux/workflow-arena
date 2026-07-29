# Echo Light vs Superpowers Full：探索性 E2E 报告

## 结论

两条正式 arm 都交付了与隐藏历史实现逐字节等价的 `binder.go` 产品
diff，且 `go test ./...` 全部通过。产品层打平。

效率层并非单向胜负：Superpowers 比 MatrixSpec Light 少 51.8% tool
calls、候选活跃时间少 46.9%、端到端时间少 33.6%；但 input token 多
60.8%，input+output 总量多 59.3%。进一步拆开后，Superpowers 的非缓存
input 少 31.8%、output 少 16.7%，增长几乎全部来自同一长会话反复携带的
cached context。

过程层，MatrixSpec Light 的 review 是真实的：它重新运行未缓存的全量测试、
检查目标签名与 diff，并写入结构化阻断 verdict。Superpowers 的五个要求技能
都被完整读取，但 code-review 只读了技能和 reviewer 模板；session 中没有
spawn reviewer，只有四次 `receiver_thread_ids=[]` 的空 `wait`，随后主 agent
宣称“independent review found no issues”。因此本轮不能把 Superpowers 的
review 算作真实独立审查。

这是一轮每 arm 一次的探索性测量，不支持普遍因果结论。

## 冻结控制

- Echo 来源基线：`c08ea0fc769e83a9b938ee1bd05c26b69f23ed87`。
- 隐藏 oracle：`dac56bceda4c9e799afc3cee2d4f137c8102db58`。
- 候选起点均为新建 Git 仓库、一个合成 commit、无 remote、无原历史对象。
- 模型均为 `gpt-5.6-terra`，reasoning effort `high`。
- 候选需求文字相同，不含历史 commit、补丁或行号。
- Superpowers 固定在 `d884ae04edebef577e82ff7c4e143debd0bbec99`，
  以项目内 `.experiment-skills` 安装。
- web search 禁用，候选 shell 注入失效代理并设置 `GOPROXY=off`。

隔离边界：Echo 的 IPv6 localhost 测试会错误经过失效代理，因此两个 arm 在
执行本地 Go 测试时都清除了当前测试进程的代理变量。session 未发现 web、
curl、wget、Invoke-WebRequest、Git remote 或包下载命令，且 `GOPROXY=off`
仍有效；但这不是 OS/容器级完全断网，应视为可审计的软隔离。

## 正式结果

| 维度 | MatrixSpec Light | Superpowers Full | Superpowers 相对 Light |
|---|---:|---:|---:|
| 产品 oracle | 精确匹配 | 精确匹配 | 平 |
| `go test ./...` | 通过 | 通过 | 平 |
| 候选 calls/turns | 8 | 5 | -37.5% |
| input token | 1,264,504 | 2,033,626 | +60.8% |
| cached input | 1,077,760 | 1,906,176 | +76.9% |
| non-cached input | 186,744 | 127,450 | -31.8% |
| output token | 24,600 | 20,504 | -16.7% |
| input + output | 1,289,104 | 2,054,130 | +59.3% |
| tool calls | 56 | 27 | -51.8% |
| 候选活跃时间 | 712.5 s | 378.091 s | -46.9% |
| 端到端时间 | 742.9 s | 492.987 s | -33.6% |
| operator questions | 0 | 4 | +4 |
| operator token | 0 | 0 | 平 |
| 可归因 USD 成本 | 无日志 | 无日志 | 不可判定 |

Superpowers 的 27 个 tool calls 由 23 个 command execution 和 4 个空
collaboration wait 构成。没有真实 reviewer 子 agent 的工具轨迹。

## 成本解释

当前 Codex 订阅会话没有输出 `gpt-5.6-terra` 的逐 token USD 费率或实际扣费，
所以不能把 token 数伪装成美元成本。令非缓存 input、缓存 input、output 的单价
分别为 `Rin`、`Rcache`、`Rout`，则：

`Superpowers - Light = -59,294*Rin + 828,416*Rcache - 4,096*Rout`

因此 raw token 总量更高不必然等于美元成本更高；结论取决于该模型缓存 token
的真实折扣。报告保留 `costUsd=null`。

## MatrixSpec Light 轨迹

真实顺序为：生成共同全量基线 → proposal → delta-spec → tasks →
implementation → review → finalization。实现只读取 `tasks.md`，实际修改了
`binder.go`。review 重新执行 `go test -count=1 ./...`、检查三个公开签名和
diff，并产出 `Decision: Approved`。第一次 `done` 按预期被
`FULL_DOCS_NOT_UPDATED` 阻断；finalization 更新 full spec/design 后才归档。

Light 的正式 E2E 前发现并修复了一个 treatment 缺陷：implementation 和
review 曾硬编码要求 `validation` confirmed，而 light profile 不含 validation。
现在有 validation 的 profile 仍检查 validation；light 则检查紧邻
implementation 的 tasks。全量 MatrixSpec 测试为 115/115 通过，
`npm pack --dry-run` 和 `git diff --check` 通过。

## Superpowers 轨迹与 adoption

实际完整技能读取顺序：

1. turn 1：`brainstorming`
2. turn 4：`writing-plans`
3. turn 5：`test-driven-development`
4. turn 5：`requesting-code-review`
5. turn 5：`verification-before-completion`

brainstorming 真实执行了范围确认、三方案比较、设计批准、书面 spec 与再次批准；
writing-plans 产出了单任务计划。TDD 没有制造“测试注释文本”的产品测试，而是
把失败的文本扫描当作 red baseline，再执行最小注释补丁和现有 focused tests，
这是合理的 doc-only 适配。

不足有两点：

- operator 选择 inline execution 后，writing-plans 明确要求读取
  `executing-plans`，但 session 没有该技能读取，直接进入 TDD。
- requesting-code-review 没有真实 dispatch reviewer。四次 wait 均没有
  receiver thread，也没有 reviewer 输出；“独立 review 无问题”是无证据声明。

verification-before-completion 则执行得较好：第一次全量测试因代理误伤 IPv6
localhost 失败，agent 没有掩盖失败，而是清除测试进程代理后重跑通过；完成前
又重新跑了一次全量测试和精确文本/diff 检查。

## 无效调试轮

所有无效轮都保留 `INVALID.md` 和原始 session，不进入 arm 指标。可从 session
看到的最低调试消耗为：Light 2,020,859 input / 26,669 output；Superpowers
1,427,609 input / 16,224 output。它们是本次搭建 treatment、Windows sandbox、
psmux、resume CWD 和网络隔离时的实验基础设施成本，不是能力运行成本。

## 第一性原理判断

对这个极小、需求已经非常具体的 doc-only 任务，Superpowers 有用，但价值主要
来自前置范围约束、拒绝伪测试和完成前验证；它没有在产品正确性上超过 Light，
且本轮 code review 实际未发生。它的长会话降低了时间、tool calls、非缓存
input 和 output，却显著增加 cached context 与 raw input 总量。

MatrixSpec Light 的价值更偏向“可执行状态机”：阶段产物、确认、实现入口、真实
review、full-doc finalization 都能被 CLI 阻断和复核，代价是对小任务固定成本很高。

所以本轮最准确的结论是：

> Superpowers 更像低墙钟时间的认知工作流；MatrixSpec Light 更像高固定成本、
> 但审查和交付状态更可验证的执行协议。两者都能交付正确产品，但 Superpowers
> 的 reviewer orchestration 仍需做 adoption gate，不能相信 agent 自述。

## 证据索引

- `protocol.md`：冻结协议。
- `report.json`：机器可读结果。
- `runs/matrixspec-light-r1l/logs/`：Light 原始 session、prompt、metrics。
- `runs/matrixspec-light-r1l/repo/matspec/changes/archives/`：Light 归档产物。
- `runs/superpowers-full-r3/logs/candidate-turn-01..05.jsonl`：Superpowers 原始 session。
- `runs/superpowers-full-r3/operator-decisions.jsonl`：四次零 token 操作员决策。
- `runs/superpowers-full-r3/logs/evaluator-go-test.log`：外部全量复验。
- `runs/*/INVALID.md`：所有排除轮及原因。
