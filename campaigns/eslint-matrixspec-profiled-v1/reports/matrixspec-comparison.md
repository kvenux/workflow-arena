# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec light-full-baseline | fresh | 3 | 2/3 | 100 | 39.35 min | 39.45 min | 10.35M | 137.3 | 143.02 |
| MatrixSpec standard-full-baseline | fresh | 3 | 1/3 | 80 | 40.86 min | 40.97 min | 10.97M | 139 | 155 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| es-l1-r1 | Candidate-A | light-full-baseline | completed | 100 / 100 | 100 | 37.72 min | 37.82 min | 0 min | 10.46M | 135 | 141.06 |
| es-l1-r3 | Candidate-B | light-full-baseline | failed | 100 / 100 | 100 | 35.97 min | 36.05 min | 0 min | 9.13M | 128 | 130.38 |
| es-l1-r2 | Candidate-C | light-full-baseline | completed | 100 / 100 | 100 | 44.37 min | 44.47 min | 0 min | 11.46M | 149 | 157.61 |
| es-s1-r3 | Candidate-D | standard-full-baseline | completed | 100 / 100 | 100 | 49.02 min | 49.12 min | 0 min | 15.08M | 175 | 199.21 |
| es-s1-r2 | Candidate-E | standard-full-baseline | failed | 40 / 40 | 40 | 31.93 min | 32.03 min | 0 min | 6.75M | 92 | 109.21 |
| es-s1-r1 | Candidate-F | standard-full-baseline | failed | 100 / 100 | 100 | 41.63 min | 41.75 min | 0 min | 11.08M | 150 | 156.57 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
