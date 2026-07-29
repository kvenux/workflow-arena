# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec standard-full-baseline | fresh | 3 | 3/3 | 90.17 | 45.13 min | 45.24 min | 12.84M | 165.3 | 171.33 |
| MatrixSpec light-full-baseline | fresh | 3 | 2/3 | 92.83 | 37.38 min | 37.46 min | 9.8M | 127.7 | 134.36 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| pp-s1-r3 | Candidate-A | standard-full-baseline | completed | 100 / 100 | 100 | 36.52 min | 36.6 min | 0 min | 8.59M | 124 | 131.32 |
| pp-l1-r2 | Candidate-B | light-full-baseline | completed | 100 / 100 | 100 | 34.11 min | 34.18 min | 0 min | 8.09M | 119 | 116.74 |
| pp-s1-r2 | Candidate-C | standard-full-baseline | completed | 97 / 91 | 94 | 53.11 min | 53.23 min | 0 min | 18.91M | 209 | 216.74 |
| pp-l1-r3 | Candidate-D | light-full-baseline | completed | 86 / 95 | 90.5 | 32.56 min | 32.62 min | 0 min | 8.12M | 121 | 115.15 |
| pp-s1-r1 | Candidate-E | standard-full-baseline | completed | 84 / 69 | 76.5 | 45.76 min | 45.9 min | 0 min | 11.04M | 163 | 165.92 |
| pp-l1-r1 | Candidate-F | light-full-baseline | failed | 88 / 88 | 88 | 45.48 min | 45.58 min | 0 min | 13.19M | 143 | 171.18 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
