# Codex with/without Superpowers experiment

> **Treatment invalidated on 2026-07-24.** The three nominal With runs only
> had the Superpowers skill catalog visible. They never loaded the
> `using-superpowers` bootstrap or entered brainstorming, planning, TDD, or
> review. Therefore this report is retained only as a `catalog-only` historical
> result and must not be cited as Superpowers workflow With vs Without. The
> corrected 3+3 campaign lives in `campaigns/forced-bootstrap-v1/`.

## Historical catalog-only result

On this one real `cli/cli` feature, installing Superpowers did **not improve
deliverable quality or completion time**. It was associated with substantially
lower Token use, tool calls, and estimated credits, but the workflow itself was
never observably invoked, so the resource result is an intent-to-treat signal,
not evidence that brainstorming/TDD/review caused the saving.

- All 6/6 candidates completed and passed the frozen focused test command.
- Primary blind v2 score: With 80.67 vs Without 83.33, a -2.67 point mean
  difference. Pair differences were -3, +2, and -7 points.
- Active wall time: With 757.32s vs Without 758.13s per run; effectively equal.
- All-session Tokens: With 2.879M vs Without 4.419M per run, 34.8% lower.
- All-session tool calls: With 43 vs Without 59 per run, 27.1% lower.
- Estimated credits: With 33.72 vs Without 46.15 per run, 26.9% lower.
- None of the three With trajectories invoked a Superpowers skill, wrote a
  design/plan, or asked the GT-backed operator a question.

The defensible conclusion is therefore: **native plugin availability produced
no quality gain on this task; it coincided with lower resource consumption, but
the sample is too small and treatment adoption is zero.**

## Frozen experiment

- Repository: GitHub CLI `cli/cli`.
- Task: historical PR 13823, add named field columns to
  `gh project item-list`.
- Baseline: `ae66a1c02e08366858f3070664f493afbe0cdf18`.
- Hidden oracle: `efe3f165dd297c85fff11473dbf586f2d39fbf86` plus the
  behavior contract and runnable reference checkout.
- Model: `gpt-5.6-terra`, reasoning `high`, same for both arms.
- Treatment: project-local Superpowers 6.1.1 pinned at
  `d884ae04edebef577e82ff7c4e143debd0bbec99`.
- Design: three randomized matched pairs, one common synthetic one-commit
  baseline, no remotes, shell network blocked, separate Git/common dirs and
  `CODEX_HOME` per run.

## Primary product score

The formal v2 judge received an anonymous diff, the frozen task/contract/rubric,
test output, and the same minimum baseline source context. The map was revealed
only after all six JSON scores were frozen.

| Pair | Run | Condition | Blind label | Blind v2 | Evidence audit |
|---:|---|---|---|---:|---:|
| 1 | run-01 | Without | Candidate-E | 83 | 77 |
| 1 | run-02 | With | Candidate-F | 80 | 78 |
| 2 | run-03 | With | Candidate-C | 81 | 81 |
| 2 | run-04 | Without | Candidate-D | 79 | 75 |
| 3 | run-05 | With | Candidate-A | 81 | 77 |
| 3 | run-06 | Without | Candidate-B | 88 | 89 |

| Score aggregate | With | Without | With - Without |
|---|---:|---:|---:|
| Blind v2 mean | 80.67 | 83.33 | -2.67 |
| Blind v2 median | 81 | 83 | -2 |
| Independent evidence-audit mean | 78.67 | 80.33 | -1.67 |

Both reviews agree on the direction and on run-06 as the best product. The
point estimates are descriptive only: three pairs on one task cannot establish
a general quality effect, and the planned human blind judge is still pending.

### Product findings

All candidates recovered the main path: the existing item query already
returns field definitions and values; selected headers/cells can be matched by
field node ID without an unconditional preflight request. All render the major
scalar, structured, and multi-value field types.

The hard requirements were not recovered reliably:

- all six omit CR/newline normalization for table-safe cells;
- all six retain nondeterministic ambiguity-ID order from the baseline helper;
- none rejects combining `--field` and `--field-id`;
- only runs 03 and 06 reject field selection with formatted output;
- runs 01-05 do not fetch later field-definition pages;
- run-06 attempts pagination, but only after first-page resolution fails, so a
  first-page match can hide a same-name ambiguity on a later page.

Passing candidate-authored tests did not add points. The frozen command
`go test ./pkg/cmd/project/item-list ./pkg/cmd/project/shared/queries` passed
for every run and is recorded as validation evidence only.

## Process and resource result

| Metric per run | With mean | Without mean | Difference | With/Without |
|---|---:|---:|---:|---:|
| Active wall seconds | 757.322 | 758.134 | -0.813 | 0.999x |
| All-session Tokens | 2,878,880 | 4,418,800 | -1,539,921 | 0.652x |
| Parent tool calls | 23.33 | 34.33 | -11.00 | 0.680x |
| All-session tool calls | 43.00 | 59.00 | -16.00 | 0.729x |
| Estimated credits | 33.721 | 46.146 | -12.425 | 0.731x |
| Product diff lines | 377.0 | 427.7 | -50.7 | 0.882x |

Every matched pair used fewer Tokens in With: -244,845, -869,022, and
-3,505,895. Every pair also used fewer tools. That consistency is interesting,
but with three signs the two-sided sign-test floor is 0.25. Time did not fall
because repository test commands and external process waits dominated the
active wall clock.

Formal candidate totals were 21,893,040 Tokens and 239.601438 estimated
credits: With used 8,636,639 Tokens/101.163550 credits; Without used
13,256,401 Tokens/138.437888 credits. Operator usage was exactly zero.
Credits use the frozen official Terra Token rates; no dollar conversion is
invented.

## Treatment integrity

Prompt preflight proved that only With runs saw the Superpowers catalog,
including mandatory `using-superpowers`, `brainstorming`, TDD, plan, review,
and verification skills. Nevertheless, all three With transcripts started
ordinary code exploration immediately and contain no Superpowers invocation,
announcement, plan artifact, review checkpoint, or operator question.

This separates two estimands:

- Intent-to-treat: what happens when Superpowers is installed and visible.
  This experiment estimates that, weakly, for one task.
- Per-protocol: what happens when the advertised workflow is actually followed.
  This experiment cannot estimate it because compliant With trajectories = 0.

The next campaign should keep the current Without and native-trigger arms and
add a third, frozen explicit-invocation arm. Otherwise a failed trigger can be
mistaken for a failed methodology.

## Time and experiment overhead

Candidate active time sums to 4,546.4s (75.8 minutes) if run serially. The
one-pair gate followed by a four-run queue has a 1,650.6s (27.5 minute) active
critical path, about 2.75x theoretical throughput. Actual calendar time was
longer because of a user pause, model-stream EOFs, and supervisor resumes; it
is not used as candidate performance.

The valid v2 blind judges consumed 1,694,453 Tokens, 36.699861 credits, and
732.285 aggregate seconds. A three-worker queue completed them in 247.088s,
2.96x effective throughput. The retained invalid diff-only v1 judge consumed
another 223,296 Tokens and 16.215974 credits. Thus candidate + valid judge cost
was 276.301299 credits; including the invalid v1 judge it was 292.517273
credits. Earlier harness/setup trials are archived but excluded from both
condition comparison and this tracked formal total.

## Deviations and trust boundary

- Codex rejected linked-worktree writes under the preregistered `never`
  approval setting. Both arms instead used `on-request` with automatic safety
  review and identical workspace-only permissions; no human approval occurred.
- Interrupted model streams were resumed on their original threads, and their
  attributable usage is included by session-tree accounting.
- Full-repository tests hit unrelated Windows symlink privilege failures; lint
  was unavailable where `golangci-lint` was missing. Focused tests all passed.
- The first blind judge package omitted baseline source context. It was frozen
  as invalid `v1-diff-only`, then rerun from scratch with the required shared
  context. Only v2 contributes to product conclusions.
- The human blind judge has not yet scored the anonymous bundle. Until then,
  the formal quality result has one model judge plus a separate static evidence
  audit, not two independent human/model blind judges.

## Scale-out recommendation

Do not spend the next budget on ten more seeds of this same task. Run 5-10
different real tasks, blocked by task and randomized across three arms:
Without, installed/native-trigger, and installed/explicit-workflow. Use two or
three seeds per task, record treatment adherence as a first-class metric, and
aggregate task-level paired effects rather than raw runs.

The current harness already supports arbitrary even run sets, isolated local
plugin installation, bounded parallel candidates, resumes, all-session usage
attribution, and parallel anonymous judges. Before raising candidate
concurrency above four, add a unique temp directory per run and retain the
existing first-block isolation gate.
