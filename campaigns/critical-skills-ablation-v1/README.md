# Critical-skills ablation v1

Status: **prepared and hash-checked; no formal candidate run has started**.

This campaign isolates two Superpowers mechanisms on the same frozen
`cli/cli` task:

| | No independent review | Independent review |
| --- | --- | --- |
| No brainstorming | C00: terse pre-review | C01: same terse trajectory post-review |
| Brainstorming | C10: approved-spec pre-review | C11: same spec trajectory post-review |

Three replicates produce six base implementation trajectories and twelve scored
snapshots. C00→C01 and C10→C11 are paired before/after snapshots, not
independent reruns.

## Inputs

- `protocol.md`: preregistered design, validity gates, metrics, and contrasts.
- `experiment.json`: machine-readable campaign interface.
- `task.md`: candidate-visible frozen task copied byte-for-byte from v9.
- `state/replicate-map.json`: frozen condition, replicate, trajectory, and
  snapshot mapping.
- `ground-truth/`: hidden v9 behavior contract, rubric, operator guide,
  evidence, and oracle checkout.
- `evaluation/judge-prompt.md`: frozen v9 blind-judge prompt.
- `pricing.json`: frozen v9 credit-rate table.
- `treatment-inputs/`: the only permitted pinned Superpowers inputs. All files
  are read-only.
- `state/input-hashes.json`: source/destination SHA-256 verification.

## Phase templates

The runner must load template paths from `experiment.json`, expand the
placeholders below, and archive the exact expanded prompt.

| Placeholder | Meaning |
| --- | --- |
| `{{TASK_PATH}}` | candidate-local frozen task path |
| `{{BRAINSTORMING_SKILL_PATH}}` | candidate-local read-only brainstorming skill |
| `{{APPROVED_SPEC_PATH}}` | approved spec produced by that spec trajectory |
| `{{CODE_REVIEW_SKILL_PATH}}` | candidate-local read-only review skill |
| `{{CODE_REVIEWER_TEMPLATE_PATH}}` | candidate-local reviewer template |
| `{{REVIEW_REQUIREMENTS_PATH}}` | task-only or task-plus-approved-spec review bundle |
| `{{REVIEW_RESULT}}` | exact result from the one permitted reviewer |

Treatment files should be copied into a run-private, Git-excluded location in
the candidate worktree. A terse trajectory must not receive or inspect them. A
brainstorming trajectory receives only `brainstorming`; a review phase receives
only `requesting-code-review` and `code-reviewer.md`.

The brainstorming skill's normal `writing-plans` transition is deliberately
overridden by the phase prompt. Every other skill is forbidden, including the
planning chain, TDD, verification, finishing, worktree, debugging, execution,
and general Superpowers bootstrap skills. Direct testing and verification
commands remain allowed.

## Runner state contract

Each scored snapshot lives at `runs/<runId>/` and has a `state.json` containing
at least:

```json
{
  "condition": "C00",
  "replicate": 1,
  "trajectory": "terse-r1",
  "stage": "pre_review",
  "baseCommit": "...",
  "worktree": "...",
  "testsLog": "runs/c00-r1/tests.log",
  "accounting": {
    "candidateSessions": [],
    "operatorSessions": [],
    "specSessions": [],
    "reviewerSessions": []
  },
  "activeSeconds": {
    "implementation": 0,
    "brainstorm": 0,
    "operator": 0,
    "review": 0,
    "verification": 0,
    "total": 0
  }
}
```

All session paths are relative to the campaign root. Post-review snapshots also
report cumulative totals and the incremental review delta. The paired run IDs
come from `experiment.snapshotPairs[*].preRun` and `.postRun`.

## Safety boundary

Preparation did not invoke a candidate, operator, reviewer, or judge. No file
under this campaign's `scripts/` is part of the preparation scope; runner scripts
are owned separately. Before execution, rerun the preflight/hash validation and
confirm candidate isolation, treatment visibility, empty run evidence, and
pre/post snapshot identity.
