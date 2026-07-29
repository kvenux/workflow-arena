# Superpowers With vs Without: formal v9 result

## Outcome

On this one `cli/cli` feature, the real Superpowers workflow improved blind product score consistently, but at a very large execution cost.

| Condition | n | Blind score mean | Active wall/run | Candidate tokens/run | Candidate tools/run | Candidate credits/run | GT operator credits/run |
|---|---:|---:|---:|---:|---:|---:|---:|
| With | 3 | **100.00** | 44.38 min | 23.45M | 228.7 | 235.98 | 16.13 |
| Without | 3 | **79.67** | 7.47 min | 1.99M | 29.0 | 25.14 | 0 |

Mean treatment effect in this sample: **+20.33/100 points**, with **5.94x** active wall time, **11.79x** candidate tokens, **7.89x** candidate tool calls, and **9.39x** candidate credits. Including GT-operator cost makes the estimated credit ratio about **10.03x**.

The paired score differences were +20.5, +19.0, and +21.5. Formal campaign elapsed time was 63.09 minutes because paired runs were executed in parallel.

## Run-level evidence

| Run | Condition | Judge scores | Mean | Wall | All-session candidate tokens | Candidate tools | Candidate credits | Operator credits |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| run-01 | With | 100 / 100 | 100.0 | 46.54 min | 22.63M | 285 | 226.14 | 17.71 |
| run-02 | Without | 81 / 78 | 79.5 | 8.02 min | 1.99M | 29 | 23.59 | 0 |
| run-03 | Without | 81 / 81 | 81.0 | 7.85 min | 2.40M | 33 | 27.34 | 0 |
| run-04 | With | 100 / 100 | 100.0 | 34.09 min | 24.94M | 140 | 226.84 | 16.03 |
| run-05 | Without | 80 / 77 | 78.5 | 6.53 min | 1.57M | 25 | 24.50 | 0 |
| run-06 | With | 100 / 100 | 100.0 | 52.50 min | 22.77M | 261 | 254.95 | 14.64 |

Credits are API-equivalent subscription credits estimated from `pricing.json`, not dollars. Candidate totals include attributed child-agent sessions; operator and judge overhead are separate.

## Product findings

All six candidates passed the same focused package tests. The tests alone therefore did not distinguish requirement completeness.

Both formal blind judges independently gave every With candidate 100. The Without candidates all implemented the visible happy path but repeatedly missed hidden contract edges:

- `--field` versus `--field-id` mutual exclusion;
- conflict with explicit formatted/JSON output;
- conditional pagination of field definitions beyond the first page;
- CR/LF normalization for safe one-row table cells;
- deterministic ordering in ambiguous diagnostics in some runs.

The result is not merely “With wrote more tests.” The With review loops directly changed the implementation: run-01 fixed deterministic ambiguity output, run-04 fixed a real multi-page pagination bug, and run-06 added command-level regression coverage after review rejection.

## Treatment integrity

The earlier campaign was invalid: installing the plugin exposed a catalog but did not prove workflow invocation. Superpowers 6.1.1's Codex manifest intentionally has no hook. Formal v9 therefore used the pinned `using-superpowers` text as official Codex `developer_instructions`, copied pinned skills into each isolated With worktree, and required the first command to read `brainstorming/SKILL.md`.

All three With trajectories then produced direct evidence of brainstorming, reviewed spec, implementation plan, TDD/RED-GREEN execution, review, and verification. See `treatment-adoption.md` for the per-run audit.

## Blinding correction

The first automated judging attempt accidentally included `docs/superpowers/specs` and `docs/superpowers/plans` in `product.diff`, which could reveal the treatment. Those 12 results were immediately invalidated and moved to `evaluation/results-contaminated-spec-paths`.

Formal judging used newly frozen `product-code.diff` files restricted symmetrically to:

- `pkg/cmd/project/item-list`
- `pkg/cmd/project/shared/queries`

A leak scan confirmed no workflow path, condition label, or run ID. Two fresh isolated judges then evaluated all six anonymous candidates. Judge disagreement was 0 for every With candidate and 0–3 points for Without candidates.

Formal judge overhead was 12 runs, 3.83M tokens, 78.23 credits, and about 5.12 minutes elapsed at six-way effective concurrency. A human blind-review slot remains prepared but unfilled.

## Causal boundary

This supports a narrow claim: for this task, model, baseline, GT operator, and harness, forcing the full Superpowers workflow produced more complete deliverables than direct development.

It does not isolate which component caused the gain. Superpowers induced more clarification, GT feedback, planning, subagents, tests, review, time, and tokens. Those are mechanisms of the workflow, but this 3+3 experiment cannot separate their individual effects. It also cannot establish generality beyond one Go repository and one feature. The two automatic judges used independent sessions but the same model family and rubric; a human blind score is still desirable.

The practical decision is therefore conditional: **use the full workflow when missing a contract edge is worth roughly 6x latency and 10x credits; use direct development for cheaper exploratory or easily reviewed work.** A follow-up ablation should keep the Superpowers plan/TDD path fixed and toggle only implementation-time review to locate the highest-value component.

## Evidence index

- `reports/metrics.json` and `metrics.csv`: execution, token, tool, diff, and credit metrics.
- `reports/product-code-diff-manifest.json`: hashes of condition-neutral judge diffs.
- `evaluation/anonymous-summary.json`: pre-deblinding formal scores.
- `evaluation/deblinded-summary.json`: run/condition mapping and effects.
- `evaluation/results/judge-01|02/`: formal judge prompts, raw JSONL, metadata, and structured verdicts.
- `evaluation/results-contaminated-spec-paths/`: explicitly excluded first judging attempt.
- `runs/run-*/`: raw candidate/operator trajectories, decisions, commands, tests, and diffs.
- `ground-truth/evidence/manifest.json`: frozen issue, PR, review, and oracle evidence hashes.
