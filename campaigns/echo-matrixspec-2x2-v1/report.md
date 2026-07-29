# Echo MatrixSpec 2×2：Light/Standard × 有/无基线

## 结论

四格都精确命中隐藏 oracle、通过完整 Go 测试、通过 review，产品质量打平。
本任务的最优 arm 是 **Light + 无基线**：总 token、调用数、agent active time
和 E2E 时间全部最低。

| Arm | Oracle / tests | Calls | Input | Output | Input+Output | Tools | Agent active | E2E |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Light + 基线 | 通过 | 8 | 1,264,504 | 24,600 | 1,289,104 | 56 | 714.936s | 742.9s |
| **Light + 无基线** | **通过** | **6** | **1,204,284** | **23,439** | **1,227,723** | 52 | **603.472s** | **630.8s** |
| Standard + 基线 | 通过 | 9 | 1,460,138 | 27,471 | 1,487,609 | **50** | 765.825s | 817.604s* |
| Standard + 无基线 | 通过 | 7 | 1,252,395 | 25,457 | 1,277,852 | 56 | 630.829s | 661.3s |

`*` Standard + 基线的外层 wrapper 被失败 sibling 取消，E2E 使用首尾冻结证据
时间戳重建；candidate workflow、archive 和 metrics 均完整。

GT operator 四格都是 0 token，不计入成本。

## 基线效应

- Light 内，无基线相对有基线：总 token `-4.8%`，tools `-7.1%`，agent time
  `-15.6%`，E2E `-15.1%`。
- Standard 内，无基线相对有基线：总 token `-14.1%`，agent time `-17.6%`，
  E2E `-19.1%`，但 tool calls 反而 `+12.0%`。
- 两个 profile 中，无基线在非缓存输入、缓存输入和输出 token 上都更低，因此
  在任意非负 token 费率下都比同 profile 的有基线版本便宜。

基线成本在 Standard validation 中最明显：有基线 validation 使用 381,830
input token，无基线使用 184,067，相差 197,763；两者 verdict 都是 `allow`，
都没有触发修复，最终产品完全相同。

## Profile 效应

- 有基线时，Standard 相对 Light：总 token `+15.4%`，agent time `+7.1%`，
  E2E `+10.1%`。
- 无基线时，Standard 相对 Light：总 token `+4.1%`，agent time `+4.5%`，
  E2E `+4.8%`。
- Standard 唯一新增的关键决策阶段是 validation。这个小任务中它没有发现 Light
  漏掉的需求，也没有改变 implementation 或 review，因此只表现为额外成本。

这些是一次运行的观察值，不是稳定的 profile 因果效应。Standard 正式两格只在
部分时段重叠，起跑并不同时；Light 两格也来自先前冻结批次。

## 基线真正买到了什么

它没有改善本次产品正确性，但生成了更广的项目级文档：

| Arm | Final spec | Final design |
|---|---:|---:|
| Light + 基线 | 233 行 | 266 行 |
| Light + 无基线 | 54 行 | 55 行 |
| Standard + 基线 | 199 行 | 207 行 |
| Standard + 无基线 | 33 行 | 34 行 |

所以这里有两个不同效用函数：若只关心当前小需求交付，Light + 无基线胜出；若还
要建立长期项目知识资产，基线的额外成本可能有价值。但文档更长不能替代正确性，
而且本实验没有逐条审计所有项目级陈述。

## 无效尝试与并发修复

- r1：隐藏嵌套进程导致 psmux 伪终端创建失败，模型 token 为 0。
- r2：不同 session 共享 psmux 默认 server/global buffer，命令串线，模型 token 为 0。
- harness 改为每条轨迹使用 `psmux -L $Session` 独立 server namespace，并通过双
  session 并发 marker 自测。
- Standard 无基线 r3：validation 仅因预注册的 baseline 缺失而自我阻断。该轨迹
  的 548,495 input、14,528 output、22 tools 单列为无效 treatment-control overhead。
  r4 明确规定只有具体矛盾才能阻断，然后完成正式 E2E。

## 证据边界

- 每格 `n=1`，不能把百分比外推为稳定因果结论。
- Standard 有基线 r3 最初与后来被排除的无基线 r3 同时启动；正式无基线 r4 是
  treatment 修正后启动，只与 r3 后段部分重叠，因此不存在完全对称的同时起跑。
- Light 两格来自先前冻结批次。
- 网络为软隔离：web search disabled、0 remotes、失效代理、`GOPROXY=off` 和命令
  审计；不是 OS 级硬断网。
- 新 Standard 两格分别审计 41/47 条 shell 执行，未观察到外网命令。
- USD 价格不可得，不伪造成本；跨 profile 的准确美元差需要该模型的输入、缓存输入
  和输出费率。
- campaign 内所有 `auth.json` 已删除。

## Evidence

- [冻结协议](protocol.md)
- [机器可读矩阵](report.json)
- [完整过程报告](process-report.md)
- [独立复验](verification.json)
- [Standard + 基线结果](runs/matrixspec-standard-with-baseline-r3/result.json)
- [Standard + 无基线结果](runs/matrixspec-standard-no-baseline-r4/result.json)
- [Light + 基线冻结 run](../echo-light-superpowers-v1/runs/matrixspec-light-r1l/)
- [Light + 无基线冻结 run](../echo-light-baseline-ablation-v1/runs/matrixspec-light-no-baseline-r3/)
