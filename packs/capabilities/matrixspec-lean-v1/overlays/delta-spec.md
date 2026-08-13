---
changeId: <controller-provided-change-id>
baseRevision: <controller-provided-base-revision>
---

# Change Spec

## 1. 目标、范围与非目标

- 目标：<本次变更要达成的可观察结果>
- 允许改变的合同表面或消费者：<CLI/API/export/event/schema/user-visible interaction 等>
- 非目标：<明确不得扩大的范围>

## 2. 变更义务

### REQ-<stable-id>

- 变更类型：<added | modified | removed>
- 受影响合同表面或消费者：<真实 public surface / consumer>
- 公开名称/签名：<精确 API/CLI/export/event/schema 名称或签名；若具体名称不属于产品合同，写 not-product-contract: 真实理由>
- 修改后的有效行为：<完整的新行为，不只是差异片段>
- 端到端观测路径：<入口 → 必要 consumer/seam → 可观察输出>
- 可观察验收：<可明确判定 pass/fail 的输入/结果或条件/结果>
- 验证：{"category":"<obligation kind>","argv":["<executable>","<arg>"],"env":{},"cwd":".","timeoutSeconds":600}

<!-- 每个 REQ 至少一条验证；按需重复验证或 REQ 块。验证由 Controller 以 shell=false 逐项执行；禁止 sh -c、cmd /c、pwsh -Command 等 command-string 模式，允许 pwsh -File。 -->
<!-- 固定章节与字段标签是机器合同，不得翻译。仅当你认为 Change Spec 已完成、准备请求最终 Operator 确认时，运行 .agents/skills/matspec/scripts/validate-lean-change-spec.ps1；非零时按公开诊断自行修复并重跑。exit 0 只表示结构有效，不表示产品语义已确认。 -->

## 3. 必须保持不变的行为

- <逐项写出相邻 public surface/consumer 及必须保持的行为；不能只写“其他行为保持不变”>

## 4. 跨义务语义

- 适用于：<REQ-* 或 contract surface>
- 共享语义：<写清本次适用的输入/空值、默认、顺序、优先级/冲突、失败、fallback、docs/changelog 决定；不适用时可简短说明理由>

## 5. 决策闭合

- 开放决策：<无；或列出仍会改变实现结果的问题。存在开放决策时不得确认>
- 已知合同冲突：无
