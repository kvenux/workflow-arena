# OpenCode Superpowers Official-Plugin Results

Date: 2026-07-30

## Decision: Resume, Not Restart

The two official-plugin sessions were stopped by a harness defect, not by an
agent terminal state. Their OpenCode sessions, operator decisions, worktrees,
and intermediate specifications were intact. After aligning supervision with
the Codex campaign, the harness resumed the same sessions and required them to
continue through implementation, verification, and code review.

This preserves the valid trajectory and avoids charging a second full run.
However, the killed in-flight requests may contain provider usage absent from
OpenCode's persisted accounting. Results are therefore labeled **resumed** and
are suitable for implementation-quality analysis, but not a pristine estimate
of total resource consumption.

## Corrected Harness Behavior

The runner now distinguishes active and completed assistant turns, continues
completed nonterminal turns, rejects premature completion when required stages
are missing, answers live native questions through OpenCode's local question
API, and resumes the same worktree and session with audit provenance. An
orphaned Axum question was recovered by injecting its already-recorded operator
answer into the same session; the OpenCode database was not edited.

## Completed Results

| Task | Campaign | Hidden tests | Blind score | Active time | Candidate tokens | Tools | Questions |
|---|---|---|---:|---:|---:|---:|---:|
| SQLModel field constraints | `glm52-sqlmodel-superpowers-official-plugin-v2` | Pass | 85, 85 (mean 85) | 1,994.3 s | 8,030,954 | 123 | 3 |
| Axum custom executor | `glm52-axum-superpowers-official-plugin-v3` | Pass | 97, 97 (mean 97) | 3,914.7 s | 22,632,206 | 183 | 6 |

Both runs adopted Superpowers. SQLModel observed brainstorming, planning, TDD,
verification, and code review. Axum additionally observed execution planning,
systematic debugging, branch completion, and review-feedback handling.

## Directional Comparison with Historical Bare Runs

| Task | Superpowers mean | Bare mean | Quality delta | Token ratio | Active-time ratio |
|---|---:|---:|---:|---:|---:|
| SQLModel | 85 | 51.5 | +33.5 | 2.53x | 2.05x |
| Axum | 97 | 67.5 | +29.5 | 2.48x | 2.00x |

The historical Bare run failed hidden tests on Axum and passed only 2 of 8 on
SQLModel. Because Bare was not rerun under the corrected supervisor, this is a
directional comparison rather than a clean paired causal estimate. A fresh
paired repetition is useful later for estimating variance, but is not required
to recover these two implementations.
