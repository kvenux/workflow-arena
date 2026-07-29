# Scaling the experiment

## What already scales

The harness is configuration-driven rather than hard-coded to this 3+3 run:

- `experiment.json` defines arbitrary even run IDs, matched pairs, model,
  limits, and maximum parallelism;
- `scripts/prepare.ps1` builds a private one-commit Git universe and isolated
  `CODEX_HOME` for every run, installing Superpowers only for the assigned arm;
- `scripts/orchestrate.ps1` runs matched candidates concurrently, resumes a
  saved thread, freezes every trajectory, and separates candidate/operator
  evidence;
- `scripts/summarize.ps1` attributes root and subagent session usage and emits
  machine-readable CSV/JSON;
- `scripts/run-blind-judge.ps1` randomizes candidate labels once and evaluates
  anonymous bundles with bounded parallelism.

For the six formal trajectories, serial active time sums to 4,546.4 seconds
(75.8 minutes). The preregistered one-pair gate followed by four concurrent
runs has an active critical path of about 1,650.6 seconds (27.5 minutes), a
theoretical 2.75x throughput improvement before harness/API interruptions.

## Recommended next matrix

The present run should be treated as an intent-to-treat experiment:
Superpowers was available, but native triggering produced zero observable
workflow adoption. The next scale-out should separate availability from use:

| Arm | Plugin | Invocation rule | Question answered |
|---|---|---|---|
| A | absent | none | Direct Codex baseline |
| B | present | native auto-trigger only | Value of installing Superpowers |
| C | present | explicit frozen instruction to invoke the workflow | Value when the workflow is actually followed |

Do not replace B with C: both are useful. B measures real default integration;
C measures the methodology under compliance. Record an adherence vector for
every run: bootstrap invoked, design artifact, operator checkpoint, TDD
red/green evidence, review request, and verification-before-completion.

Breadth is now more valuable than more seeds on this one feature. Use 5-10
tasks from different repositories, two or three seeds per arm, blocked by task
and randomized within each block. Keep one frozen model/config per campaign.
Report task-level paired effects first, then pooled effects; never let one large
or unusually easy task dominate the headline.

## Parallel execution guardrails

1. Keep one process, worktree, Git common directory, `CODEX_HOME`, and evidence
   directory per run.
2. Add a unique temporary directory per run before raising concurrency beyond
   four; this campaign used the shared Windows temp root and observed unrelated
   temp artifacts in two worktrees.
3. Gate only the first matched block. After isolation and prompt-exposure
   checks pass, fill a worker queue up to the measured API/CPU limit.
4. Rate-limit by active candidate count, not number of tasks. Broad Go tests
   dominated wall time even when model Token use fell.
5. Treat model-stream failures and supervisor failures as harness events:
   resume the same thread, retain failed-attempt usage, and exclude downtime
   from candidate active time.
6. Freeze candidate evidence before judging. Run judges from separate,
   plugin-free, read-only homes and account for judge cost separately.

## Statistical boundary

With only three matched pairs, even all three Token differences favoring one
arm is weak evidence (a two-sided sign test cannot be smaller than 0.25 for
3/3). Use the current result to debug the experimental apparatus and estimate
variance, not to claim a general Superpowers effect.
