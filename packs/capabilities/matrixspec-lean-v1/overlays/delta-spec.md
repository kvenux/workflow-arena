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
- 受影响合同表面或消费者：<public surface / real consumer>
- 修改后的有效行为：<完整的新行为，不只是差异片段>
- 端到端观测路径：<入口 → 必要 consumer/seam → 可观察输出>
- 可观察验收：<可明确判定 pass/fail 的输入/结果或条件/结果>

<!-- 按需重复 REQ-* 块；可在块内增加背景、例子、表格和解释。 -->

## 3. 必须保持不变的行为

- <列出受影响表面的 preserved behavior；若无额外项，明确写明除 REQ 修改外保持不变>

## 4. 跨义务语义

- 适用于：<REQ-* 或 contract surface>
- 共享语义：<输入/空值、默认、顺序、优先级/冲突、失败、fallback；不适用时写明 N/A 及理由>

## 5. 决策闭合

- 开放决策：无
- 已知合同冲突：无
