# Superpowers critical-skills ablation v1: process report

## Executive result

On this frozen `cli/cli` task, the `brainstorming` treatment was the material quality driver. It raised the mean blind product score by 16.58 points, from roughly 82 to roughly 98, but added 13.19M reported tokens, 13.29 active minutes, 24 tool calls, and 165.07 standardized Terra-equivalent credits per trajectory.

`requesting-code-review` did not produce a measurable mean score gain at this sample size. Its factorial mean was -0.42 points while adding 3.31M tokens, 4.81 active minutes, 11 tool calls, and 40.77 credits. That negative number must not be read as harm: two terse pre/post pairs had byte-identical products but received different blind scores. The observable review mechanism was mainly stronger test evidence. Only one of six review phases, `spec-r3`, corrected a product-code defect; its score rose by 0.5.

The task-specific conclusion is therefore:

> Grounded requirement discovery converted hidden behavioral constraints into implementation quality. Independent review was useful when it had a detailed specification and a real cross-seam defect to inspect, but it was not a substitute for missing requirements.

## Design and validity

- Repository/task: frozen `cli/cli` enhancement for selected Projects fields in `gh project item-list`.
- Model: `gpt-5.6-terra`, reasoning effort `high`, for parent, GT operator, reviewer, and judges.
- Design: paired 2x2 snapshots, 3 replicates, 6 implementation trajectories, 12 scored products.
- Evaluation: 2 independent blind judges per product, 24 structured judgments total.
- Isolation: one synthetic commit, no remotes, command network disabled, web disabled, plugin-free homes.
- Treatment boundary: only pinned Superpowers 6.1.1 `brainstorming` and `requesting-code-review`; no TDD, writing-plans, verification, worktree, finishing, or other skill workflow.
- Audit: 0 forbidden skill reads, 0 parent/reviewer model deviations, 0 missing formal session evidence.

The full preregistration is in [`protocol.md`](../protocol.md). Product hashes and test hashes are frozen in [`product-state-manifest.json`](product-state-manifest.json). Treatment evidence is in [`treatment-audit.json`](treatment-audit.json).

## Formal outcomes

Post-review rows are cumulative from task start. Time is summed active trajectory time, not campaign wall time. Credits use the frozen Terra-equivalent token schedule and are not dollar estimates.

| Arm | Treatment | Quality /100 | Active min | Tokens | Tools | Credits |
|---|---|---:|---:|---:|---:|---:|
| C00 | neither | 82.17 | 10.41 | 1.56M | 20.33 | 17.27 |
| C01 | review only | 81.17 | 13.55 | 3.95M | 27.33 | 48.60 |
| C10 | brainstorming only | 98.17 | 22.03 | 13.83M | 40.33 | 172.90 |
| C11 | both | 98.33 | 28.51 | 18.06M | 55.33 | 223.11 |

Factorial mean effects:

| Metric | Brainstorming | Review | Interaction |
|---|---:|---:|---:|
| Blind score | +16.58 | -0.42 | +1.17 |
| Active minutes | +13.29 | +4.81 | +3.34 |
| Tokens | +13.19M | +3.31M | +1.84M |
| Tool calls | +24.00 | +11.00 | +8.00 |
| Credits | +165.07 | +40.77 | +18.88 |

Review cost depended strongly on the requirements supplied to the reviewer:

| Review stratum | Incremental min | Incremental tokens | Incremental tools | Incremental credits |
|---|---:|---:|---:|---:|
| Terse task | 3.14 | 2.39M | 7.0 | 31.33 |
| Approved spec | 6.48 | 4.23M | 15.0 | 50.21 |

The formal aggregation is reproducible from [`ablation-summary.json`](ablation-summary.json), [`ablation-summary.csv`](ablation-summary.csv), and [`ablation-summary.md`](ablation-summary.md).

## Replicate-level quality

| Replicate | C00 | C01 | Terse review delta | C10 | C11 | Spec review delta | Brainstorm pre-review delta |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 82.0 | 81.0 | -1.0 | 99.0 | 99.0 | 0.0 | +17.0 |
| 2 | 81.5 | 81.0 | -0.5 | 98.0 | 98.0 | 0.0 | +16.5 |
| 3 | 83.0 | 81.5 | -1.5 | 97.5 | 98.0 | +0.5 | +14.5 |

Judge disagreement was 1.00 points for C00, 3.67 for C01, 0.33 for C10, and 0 for C11. The approved-spec products were not only higher-scoring but easier for independent judges to assess consistently.

Two apparent terse review losses are known judge noise:

- `c00-r1` and `c01-r1` have identical product-diff hashes.
- `c00-r3` and `c01-r3` have identical product-diff hashes.

`terse-r2` changed only a test file after review. Therefore the -0.42 factorial review estimate is statistically and mechanistically indistinguishable from no score effect in this campaign.

## Where brainstorming gained points

Mean dimension scores show where the approved spec mattered:

| Dimension | No brainstorming, pre-review | Brainstorming, pre-review | Gain |
|---|---:|---:|---:|
| CLI surface and compatibility | 10.00 / 15 | 14.33 / 15 | +4.33 |
| Resolution and diagnostics | 13.00 / 15 | 15.00 / 15 | +2.00 |
| Query path and pagination | 8.00 / 15 | 14.83 / 15 | +6.83 |
| Field-value rendering | 22.17 / 25 | 25.00 / 25 | +2.83 |
| End-to-end table behavior | 15.00 / 15 | 14.83 / 15 | -0.17 |
| Failure safety and maintainability | 14.00 / 15 | 14.17 / 15 | +0.17 |

The largest gain was pagination, followed by CLI compatibility. Those were exactly the areas where the terse request left important behavior implicit.

## Which brainstorming interactions mattered

The three brainstorming trajectories asked 24 product questions and underwent 8 blocking design/spec reviews. Their formal stage costs were:

| Replicate | Active min | Candidate turns | Operator turns | Candidate tokens | Operator tokens | Candidate tools |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 6.15 | 12 | 11 | 7.10M | 1.82M | 8 |
| 2 | 6.96 | 10 | 9 | 8.21M | 0.88M | 9 |
| 3 | 11.98 | 13 | 12 | 15.38M | 1.66M | 18 |

The high-value interactions were not generic “think harder” prompts. They resolved concrete contract ambiguity:

1. The agent initially proposed mixing `--field` and `--field-id`; the GT operator corrected this to mutual exclusion.
2. The agent initially considered leaving formatted/JSON output unchanged when selectors were present; the operator required an explicit conflict error.
3. The operator required selection against the complete paginated field list, while preserving no extra field pagination when no selector is supplied.
4. It fixed exact rendering semantics: compact numbers, label names, PR/repository URLs, user logins, reviewer user/team names, empty unknown values, and comma-space joins.
5. It made diagnostics deterministic, including sorted ambiguity candidates and actionable available-name/ID lists.
6. It added failure safety: retrieve and resolve everything before any table output.
7. It corrected normalization details: remove carriage returns, replace newlines with spaces.
8. It required a realistic repeated-selector help example.

These interactions map directly to the four dimensions that improved. The approved spec was valuable because it carried verified information from the GT-aware operator into an implementation agent that could not see GT—not because Markdown itself has value.

## What code review actually changed

| Trajectory | Reviewer result | Product change after review | Score delta |
|---|---|---|---:|
| terse-r1 | No Critical/Important; minor display-value test breadth | None | -1.0, identical product |
| terse-r2 | No Critical/Important; minor per-type formatter coverage | +75 test lines | -0.5 |
| terse-r3 | No findings | None | -1.5, identical product |
| spec-r1 | Important: no end-to-end paginated selector/no-partial-output tests | +165 test lines; same reviewer confirmed fix | 0.0 |
| spec-r2 | Important: no end-to-end command coverage; minor header-normalization suggestion rejected as outside spec | +192 test lines | 0.0 |
| spec-r3 | Important: invalid `firstItems: 0` follow-up query, temporary credential artifacts, missing integration paths | 66 additions/6 deletions in query code plus 140 test lines; artifacts removed; same reviewer confirmed fix | +0.5 |

The review skill was most useful in `spec-r3`: it found a real GraphQL pagination failure that the implementation and focused tests had missed. With only the terse request, reviewers repeatedly declared incomplete products ready because they lacked the hidden requirements needed to identify the omissions. This is the central interaction mechanism: review quality is bounded by requirement quality.

## Skill activation evidence

- `brainstorming`: 3 assigned trajectories, 3 explicit reads of the pinned `SKILL.md`.
- `requesting-code-review`: the full pinned skill was injected into all 6 assigned review parent turns.
- Physical review-skill reads: 8 across parent/reviewer sessions. In the three terse runs both parent and inherited reviewer read it; in `spec-r1` the parent read it; in `spec-r3` the reviewer read it; `spec-r2` used the complete injected content without another disk read.
- Exactly one reviewer `thread_spawn` session exists per reviewed trajectory. Platform guardian sessions are not counted as reviewers.
- All gated parent/reviewer sessions report `gpt-5.6-terra/high`.
- Forbidden Superpowers skill reads: 0.

The distinction matters: six treatment activations were forced by full system-prompt injection, while eight is the count of observable disk reads. They are not the same metric.

## Process artifact compliance

All six parent agents waited for the reviewer and acted on its findings, but none wrote the requested `.experiment-review/reviewer-output.md` or `dispositions.md`. The harness recovered reviewer output directly from the unique raw reviewer session and marked every recovered artifact with `reviewer-output-provenance.json`.

For `c11-r1` and `c11-r3`, the convenience `reviewer-output.md` contains the last same-reviewer re-review response; the raw reviewer session contains both the initial findings and re-review. Raw sessions are therefore the authoritative transcript. Parent agent messages are the authoritative disposition record because no candidate-produced disposition file exists.

This is a real negative workflow result: the review behavior happened, but Superpowers plus the injected adapter did not reliably produce the requested audit artifacts without harness recovery.

## Evaluation overhead

The 24 formal blind judgments consumed 5.62M tokens and 130.70 standardized credits in total. Judge cost is evaluation overhead and is excluded from arm costs.

Harness-invalid attempts are also excluded from arm metrics. Unique raw sessions found only in `aborted-runs` record 1.55M tokens, 28 tool calls, and 35.20 credits. Killed judge processes reported zero tokens before termination, so that excluded-overhead total is a lower bound. See [`aborted-overhead.md`](aborted-overhead.md) and [`harness-incidents.md`](harness-incidents.md).

## Interpretation boundary

What this experiment supports:

- For this task, GT-grounded brainstorming/specification strongly improved requirement coverage.
- A detailed spec made reviewer findings more concrete and enabled one real correctness fix.
- Review mainly improved test evidence; it did not materially lift an already strong spec-based implementation score.
- Cost and latency variance in brainstorming was large even under a fixed model and prompt.

What it does not support:

- A universal +16.58 point effect for Superpowers.
- A claim that code review is harmful; identical products received different blind scores.
- A claim about the complete Superpowers bundle; this was an intentional two-skill ablation.
- A dollar-cost estimate; credits are frozen standardized estimates only.

The next useful ablation should not add more skills. Replicate this exact two-skill design on several tasks with different ambiguity/risk profiles, and score identical pre/post products once or reuse the same judgment for hash-identical diffs. That removes avoidable judge noise from the paired review contrast.
