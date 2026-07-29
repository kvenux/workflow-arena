# Preregistered protocol: critical-skills ablation v1

## Question

For one frozen `cli/cli` feature, what changes when Codex receives only the
Superpowers brainstorming workflow, only the requesting-code-review workflow,
both, or neither?

This is a 2x2 ablation of two critical workflow components. It is not a test of
the complete Superpowers bundle.

## Frozen task and environment

- Repository: `cli/cli`.
- Source baseline: `ae66a1c02e08366858f3070664f493afbe0cdf18`.
- Historical oracle: `efe3f165dd297c85fff11473dbf586f2d39fbf86`.
- Candidate-visible request: `task.md`, byte-for-byte copied from
  `forced-bootstrap-v9`.
- Hidden oracle: `ground-truth/contract.md`, rubric, evidence, and reference
  checkout, copied from `forced-bootstrap-v9`.
- Model: `gpt-5.6-terra`, reasoning effort `high`, including the operator and
  permitted reviewer subagent.
- Command network and web search are disabled. The candidate checkout has no
  remote and one synthetic baseline commit. User-level configuration is
  excluded.

The task, baseline, model, permissions, stopping rules, caches, and operator
policy are fixed. Candidate agents never receive the hidden contract, rubric,
oracle checkout, historical diff, PR material, or another run's artifacts.

## Factorial conditions

| Condition | Brainstorming | Independent code review | Frozen candidate |
| --- | --- | --- | --- |
| C00 | no | no | terse trajectory, pre-review |
| C01 | no | yes | the same terse trajectory, post-review |
| C10 | yes | no | approved-spec trajectory, pre-review |
| C11 | yes | yes | the same approved-spec trajectory, post-review |

There are three replicates. Each replicate creates two independent base
implementation trajectories: one terse and one approved-spec. Each base
trajectory yields two snapshots:

1. freeze and score the completed implementation before independent review;
2. branch from that exact snapshot, run the assigned review workflow, apply
   review-driven corrections, and freeze and score the result.

Thus the campaign contains six implementation trajectories and twelve scored
snapshots. C01 is paired with C00, and C11 is paired with C10. Post-review
snapshots are not independent reruns and must never be analyzed as such.

## Brainstorming factor

The brainstorming treatment is the complete pinned `brainstorming` skill
directory from Superpowers 6.1.1 at commit
`d884ae04edebef577e82ff7c4e143debd0bbec99`. The treatment files are copied to
`treatment-inputs/brainstorming/`, hashed, made read-only, and exposed only to
C10/C11's shared spec trajectory.

The candidate must read the full skill before repository exploration, follow
its discovery, clarification, alternative-analysis, design, written-spec, and
approval gates, and produce an approved specification before implementation.
The GT operator may inspect the hidden contract, rubric, reference checkout,
and frozen evidence to answer candidate-initiated requirement questions and to
review the submitted design/spec at the behavior level.

This is intentionally an ablation. The upstream brainstorming skill normally
transitions to `writing-plans`; that terminal transition is overridden. Once
the written specification is approved, the runner begins implementation
directly from the approved spec. No implementation plan skill or plan artifact
is permitted.

The terse trajectory receives the same frozen task and the same right to ask
candidate-initiated requirement questions, but it receives no brainstorming
skill, no mandatory design dialogue, and no approved-spec artifact.

## Review factor

After the pre-review snapshot and its evidence are frozen, the runner creates a
review branch/checkpoint from that exact state. The review treatment consists
only of the pinned `requesting-code-review` skill and its `code-reviewer.md`
template. Exactly one independent reviewer subagent is allowed. It uses the
same model and reasoning effort and receives candidate-visible requirements,
the pre-review change, and necessary repository context.

For terse trajectories, review requirements are the frozen task. For spec
trajectories, they are the frozen task plus that trajectory's approved spec.
The reviewer never receives GT, the rubric, the oracle, historical evidence,
condition labels, or sibling output. The implementing candidate handles the
review result according to the pinned review workflow, records all feedback and
changes, reruns appropriate local checks, and then produces the post-review
snapshot.

No-review snapshots are frozen before an independent reviewer is dispatched.
Ordinary agent reasoning, test writing, and inspection of its own changes are
not classified as the review treatment; the factor is the explicit independent
review workflow above.

## Explicit skill boundary

Only these skills may be exposed or invoked, and only in their assigned phase:

- `brainstorming` for C10/C11 before implementation;
- `requesting-code-review` for C01/C11 after the pre-review snapshot.

Every other Superpowers, native, system, personal, or plugin skill is forbidden.
This explicitly includes `using-superpowers`, `writing-plans`,
`test-driven-development`, `verification-before-completion`,
`finishing-a-development-branch`, `using-git-worktrees`, executing-plans,
subagent-driven-development, systematic-debugging, and all skill chains they
would trigger. Tests and final checks may be performed directly; the prohibited
item is the skill workflow, not the engineering action.

Treatment inputs contain no other Superpowers skill. A forbidden-skill read,
invocation, or injected instruction is treatment contamination and invalidates
the affected trajectory for a same-condition rerun.

## Operator boundary

All conditions have the same candidate-initiated operator channel. The
operator is the feature developer and answers from the complete local GT
reference. During brainstorming, the operator may approve or reject designs and
written specs at the observable-behavior level. In any phase, it may answer a
specific requirement question.

The operator may not reveal historical paths, symbols, code, patches, test
bodies, or implementation architecture; proactively inspect candidate code;
volunteer unasked defects; or perform implementation-phase code review. The
reviewer subagent is separate from the GT operator and cannot access GT.

Every exact question, attached candidate design/spec, answer, and timestamp is
recorded. Operator tokens, calls, active time, and cost are experimental
overhead and are reported separately from candidate and reviewer usage.

## Phase and snapshot gates

The runner expands only the templates named in `experiment.json`.

- Direct implementation ends with `PRE_REVIEW_COMPLETE`.
- Brainstorming ends with `BRAINSTORM_COMPLETE` only after written-spec
  approval.
- Spec-based implementation ends with `PRE_REVIEW_COMPLETE`.
- Review ends with `POST_REVIEW_COMPLETE` after feedback disposition and local
  checks.
- A blocking requirement question ends with `OPERATOR_QUESTION:` and resumes
  the same session after the exact operator answer.

Before review, freeze the worktree, product-only diff, commit/status, test log,
session stream, usage, timing, and spec if present. The post-review worktree
must descend from that exact frozen state. Hash or commit equality is required
before dispatching the reviewer.

## Runs, order, and stopping rules

The condition/replicate mapping and balanced base-trajectory order are frozen in
`state/replicate-map.json`. Up to four independent base trajectories may run in
parallel. A post-review phase may begin only after its paired pre-review
evidence is complete; otherwise independent trajectories may overlap.

- Implementation wall limit: 120 minutes per base trajectory, including
  brainstorming/operator waits where applicable.
- Review wall limit: 60 incremental minutes per paired review phase.
- Soft token cap: 20,000,000 reported tokens per phase; a completed turn may
  cross it, but no further turn starts.
- At most one reviewer subagent per reviewed trajectory.

Authentication/model failures, harness crashes, broken isolation, external
rate limits, snapshot mismatch, missing required treatment adoption, or
forbidden-skill contamination invalidate a trajectory. Candidate code/test
failures are product evidence, not harness invalidation.

## Evidence and accounting

Each `runs/<runId>/state.json` must include at least:

- `condition`, `replicate`, `trajectory`, and `stage` (`pre_review` or
  `post_review`);
- `baseCommit`, frozen worktree location, and test-log location;
- relative-path arrays under `accounting` for candidate, operator, spec, and
  reviewer sessions;
- `activeSeconds` split into implementation, brainstorming, operator, review,
  verification, and total.

Freeze raw sessions, prompts, operator decisions, reviewer output, timestamps,
tool events, token usage, Git status/log, product-only diff/stat, tests, and the
approved spec. Process documents are excluded from the product diff.

For post-review candidates report both cumulative cost/time (from task start)
and the incremental review cost/time. Candidate, operator, reviewer, and judge
usage remain separate. Estimated credits use the frozen `pricing.json`; dollar
cost is not inferred without a valid platform conversion.

## Evaluation and analysis

Blind judges receive only anonymous product evidence, the frozen candidate
task, hidden contract/rubric, necessary baseline context, and validation logs.
They do not receive condition labels, process documents, sessions, self-claims,
or reviewer feedback. Requirement score and validation status remain separate.

Primary outcome: blind 100-point product score.

Secondary outcomes: verified/contradicted behavior, completion, wall and active
time, turns, operator questions, reviewer findings and dispositions, tool calls,
tokens, estimated credits, changed product code, and test evidence.

Planned contrasts:

- brainstorming before review: C10 versus C00;
- paired review effect without brainstorming: C01 minus C00;
- paired review effect with brainstorming: C11 minus C10;
- interaction: `(C11 - C10) - (C01 - C00)`;
- total workflow endpoint: C11 versus C00, descriptive only.

Report all three replicate values and paired deltas; do not claim independent
sample size 12. This single-task campaign supports task-specific mechanism
evidence, not a universal causal claim about Superpowers.
