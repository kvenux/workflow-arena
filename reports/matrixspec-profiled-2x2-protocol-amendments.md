# MatrixSpec profiled 2x2 campaign amendments

This file records execution-layer corrections made during the Prometheus,
Axum, and SQLModel 2x2 campaigns. It does not change the task, hidden Ground
Truth, arm assignment, model, reasoning effort, repetitions, product rubric,
or blind mapping.

## Frozen treatment

- MatrixSpec snapshot: `tools/matrixspec-profiled`, commit
  `8a6f159d5766bdd59eaff7d8ccd12a35b4f1136d`, one commit, no remote.
- Model: `gpt-5.6-terra`, reasoning effort `high`.
- Four treatments: Light/Standard crossed with no/full baseline.
- Three predeclared repetitions per treatment and task.
- Candidate network and web access disabled; candidate repositories expose no
  remote or upstream history.
- Ground Truth operator usage is preserved separately and excluded from arm
  token, tool, time, and credit totals.

## Execution incidents and corrections

1. An outer scheduler invocation used a two-hour timeout and terminated while
   trajectories were still active. Completed state was not discarded. Runs
   resumed with the same run ID, worktree, MatrixSpec state, and session trees.
   Gross elapsed time retains this gap; adjusted wall time excludes recorded
   inter-process gaps longer than five minutes and reports them separately.
2. The first Standard validation dispatcher treated MatrixSpec's
   `STAGE_VERDICT_BLOCKED` response as fatal. It was corrected to use the
   workflow's native `back --to <repairTarget>` path, repair the affected
   document chain, and rerun validation. No product patch was supplied by the
   harness.
3. Candidate clarification detection initially required too narrow a marker.
   It was expanded to recognize unmarked review/confirmation/reply requests.
   The GT operator still supplied the answer; the parser did not infer or
   choose an answer.
4. A no-baseline validation-repair prompt omitted the registered isolation
   override. The repair prompt was corrected to state that full documents must
   remain absent through review. No-baseline runs still generated full
   documents only at the mandatory post-review finalization gate.
5. The first Freeze invocation executed quoted PowerShell verification commands
   through `cmd /s /c`, corrupting the script-path argument. Those results had
   exit code `-196608` and did not execute hidden tests. The runner was changed
   to `pwsh -NoProfile -NonInteractive -Command`; a direct SQLModel check then
   produced `8 passed`. All three campaigns were frozen again with the corrected
   runner before final audit and summary.
6. Judge calls that used the invalid verification package, or ran before final
   resumed trajectories, were moved into campaign-local `evaluation/stale-*`
   directories. Blind maps were retained. Judges were rerun against final
   candidate packages. One schema-valid but arithmetically inconsistent judge
   output was preserved under `invalid-attempt-01` and rerun rather than edited.

## Preserved terminal outcomes

- Prometheus `pm-s1-r1` exhausted the registered 36 candidate-turn limit after
  validation routed the workflow back through proposal and delta-spec repair.
- Prometheus `pm-s1-r3` remained Changes Required after four registered review
  attempts. Its final review found the product defects repaired but still lacked
  acceptable focused-test execution evidence inside the candidate session.
- These runs remain terminal workflow failures. Their final product diffs,
  hidden-test results, resource consumption, and blind scores remain in the
  12-run analysis; no replacement runs were selected.

## Evidence locations

- `campaigns/prometheus-matrixspec-profiled-2x2-v1/`
- `campaigns/axum-matrixspec-profiled-2x2-v1/`
- `campaigns/sqlmodel-matrixspec-profiled-2x2-v1/`
- Invalid historical judge packages are retained below each campaign's
  `evaluation/stale-*` directory.
