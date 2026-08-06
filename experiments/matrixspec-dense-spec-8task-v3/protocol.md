# MatrixSpec dense-spec eight-task campaign v3

This is the formal eight-task L0/L1 campaign.

- Model: `gpt-5.6-terra`, reasoning effort `high`.
- Arms: L0 is Light with no existing spec; L1 is Light with one task-conditioned dense existing-behavior spec.
- Repetitions: three per task and arm, for 48 candidate trajectories.
- Candidate concurrency: at most eight candidates (`4` task campaigns times `2` candidates each).
- Run order: deterministic Fisher-Yates shuffle with a pre-registered seed per task. Each task's first two slots contain one L0 and one L1 run.
- Candidate polling: fixed 30-second waits.
- Cost boundary: candidate execution only. Ground-truth operator work and baseline-spec generation are excluded.
- Evidence: observed usage is immutable; polling-normalized usage is a separately reported sensitivity analysis.

The `matrixspec-dense-spec-8task-v2` campaign is an aborted preflight. Its planner exposed arm-grouped rows to the executor and therefore bound arm to execution order. Its partial evidence is preserved but excluded from all v3 results.

## Infrastructure incident addendum

The Bat v3 campaign recorded two exact model-capacity failures, including one zero-token first turn. Before any blind scores were available, the entire Bat v3 task campaign was declared excluded and a complete six-run v4 replacement was pre-registered. The excluded Bat process tree was then stopped to avoid spending on evidence that could not enter the analysis. Existing files were preserved.

The already-loaded CLI and ESLint v3 campaign processes later encountered the same exact model-capacity error. Before blind scores were available, both complete task campaigns were also declared excluded and complete six-run v4 replacements were pre-registered. All three replacements keep their original task, baseline, seed, arms, repetitions, model, effort, timeouts, and judging protocol. No failed sample is selectively replaced.

The pytest-plugin v3 campaign then exposed a GT-operator protocol defect: the operator approved proposal generation with `CONFIRM` while no proposal artifact existed, and the harness correctly rejected that impossible state. Before blind scores were available, the complete pytest-plugin v3 task campaign was declared excluded and a six-run v4 replacement was pre-registered. The replacement adds one arm-symmetric invariant: no-artifact `CONFIRM` is deterministically normalized to `CONTINUE`.

Treatment-adoption failures remain included outcomes. In particular, an L1 candidate attempt to access the sealed full spec after delta-spec confirmation is not an infrastructure retry condition: the access is blocked, the trajectory is marked failed, its product artifact is still judged, and the aggregate reports the failed adoption audit separately from product score.
