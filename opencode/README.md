# OpenCode Agent Arena

This directory is an independent coding-agent evaluation lane. Its candidate is OpenCode `1.18.9` running `zai-coding-plan/glm-5.2`; it does not invoke the Codex candidate harness and its results must not be added to Codex arm tables.

The pilot estimates the effect of Superpowers within OpenCode. Each task has one Bare run and one Superpowers run with the same model, task baseline, timeout, and deterministic hidden test. There is no harness token cap: record actual usage and let the provider's five-hour allowance be the resource boundary.

Superpowers is installed only inside the treatment run. The harness copies the pinned `v6.1.1` package into the run-local candidate home and loads that package through OpenCode's `plugin` configuration. This preserves the official bootstrap and skill-registration hooks without modifying global OpenCode configuration or using the network. Bare runs use the same isolated configuration and launch flags with an empty plugin list. The runner must not use `--pure`, because that flag disables external plugins.

## Five-hour window workflow

Prepare outside the provider window:

```bash
pwsh -NoProfile -File ./opencode/scripts/bootstrap.ps1
pwsh -NoProfile -File ./opencode/scripts/run-pilot.ps1 -Stage Prepare
```

Run only one task pair at a time:

```bash
pwsh -NoProfile -File ./opencode/scripts/run-pilot.ps1 -Stage Axum
pwsh -NoProfile -File ./opencode/scripts/run-pilot.ps1 -Stage SqlModel
```

Before a formal run, verify the native interaction bridge with the Axum smoke:

```bash
pwsh -NoProfile -File ./opencode/engine/tmux-selftest.ps1
pwsh -NoProfile -File ./opencode/engine/invoke.ps1 -Experiment ./opencode/experiments/axum-superpowers-official-plugin-smoke-v2.json -Action Prepare
pwsh -NoProfile -File ./opencode/engine/invoke.ps1 -Experiment ./opencode/experiments/axum-superpowers-official-plugin-smoke-v2.json -Action Run
```

The runner leaves OpenCode's native `question` tool enabled. Each invocation must contain exactly one question, matching the Codex lane's one-question-per-turn protocol. The pending question is passed to a plugin-free, read-only Codex Ground Truth operator, then its answer is entered through the OpenCode TUI running in an isolated `tmux` namespace. The bridge does not inject a second user message: OpenCode records the answer as tool output and continues the active turn. The smoke verifies that the question reaches `completed` and that later reasoning, text, or tool activity appears in the same candidate session. Operator time, tokens, tools, and answers are recorded separately and excluded from candidate usage.

Completed Superpowers runs are valid only when all adoption skills declared by the pinned capability manifest were observed and both a design spec and implementation plan were created. A final marker without these stages is recorded as invalid.

Blind judging packages the complete repository delta from the pinned baseline, including committed changes and untracked files. It excludes only `.superpowers/` and `docs/superpowers/`, which reveal treatment assignment. Do not replace this with a task-specific path allowlist: agents may legitimately add new source or test files, and omitting those files makes the patch incomplete and biases judging toward agents that commit.

The OpenCode supervisor mirrors the Codex full-workflow runner: it answers native questions through the Ground Truth operator and sends an explicit continuation whenever a completed, nonterminal assistant turn returns control. An assistant message with no completion timestamp is active and must never be classified as idle. `-Resume` accepts audited harness interruptions and `paused_provider_limit` checkpoints while preserving the same session and worktree. Resumed process time is accumulated separately; possible unreported usage is disclosed only for cancelled in-flight requests, not clean provider-limit checkpoints.

Stop after the four pilot runs. Continue to confirmation only if Superpowers improves completion or hidden-test success, or reveals a plausible quality gain worth blind review. Confirmation should add fresh paired repetitions in later windows; do not spend quota on repetitions before the pilot direction is known.

The current eight-task result can be regenerated from preserved local evidence with:

```bash
pwsh -NoProfile -File ./opencode/scripts/summarize-8task.ps1
```

It writes `opencode/reports/glm52-superpowers-8task.{json,md}`. USD values use the frozen rates in `opencode/pricing-2026-07-30.json` and are API-equivalent estimates, not attributed subscription charges.

OpenCode lacks Codex's OS sandbox. The runner isolates OpenCode home/config, removes Git remotes, denies its web tools and common network shell commands, and records raw JSON events. This is an auditable application-level boundary, not proof that arbitrary subprocess networking is impossible.
