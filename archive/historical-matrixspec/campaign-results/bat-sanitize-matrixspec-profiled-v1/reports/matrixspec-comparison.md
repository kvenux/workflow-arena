# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec standard-full-baseline | fresh | 3 | 3/3 | 75.33 | 56.53 min | 56.67 min | 17.02M | 198 | 220.39 |
| MatrixSpec light-full-baseline | fresh | 3 | 2/3 | 91.17 | 50.16 min | 50.25 min | 16.98M | 195.3 | 209.03 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| bt-s1-r2 | Candidate-A | standard-full-baseline | completed | 77 / 73 | 75 | 55.53 min | 55.67 min | 0 min | 15.86M | 200 | 211.85 |
| bt-l1-r1 | Candidate-B | light-full-baseline | completed | 98 / 97 | 97.5 | 49.92 min | 50.02 min | 0 min | 16.42M | 179 | 202.15 |
| bt-s1-r1 | Candidate-C | standard-full-baseline | completed | 70 / 71 | 70.5 | 61.31 min | 61.48 min | 0 min | 16.56M | 217 | 230.73 |
| bt-l1-r3 | Candidate-D | light-full-baseline | failed | 93 / 100 | 96.5 | 60 min | 60.08 min | 0 min | 24.29M | 269 | 279.5 |
| bt-s1-r3 | Candidate-E | standard-full-baseline | completed | 76 / 85 | 80.5 | 52.76 min | 52.85 min | 0 min | 18.64M | 177 | 218.59 |
| bt-l1-r2 | Candidate-F | light-full-baseline | completed | 78 / 81 | 79.5 | 40.57 min | 40.65 min | 0 min | 10.23M | 138 | 145.44 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
