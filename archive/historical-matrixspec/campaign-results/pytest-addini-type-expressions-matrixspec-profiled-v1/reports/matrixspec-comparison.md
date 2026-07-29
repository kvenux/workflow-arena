# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec light-full-baseline | fresh | 3 | 3/3 | 90.83 | 45.56 min | 45.64 min | 16.17M | 172.3 | 192.55 |
| MatrixSpec standard-full-baseline | fresh | 3 | 1/3 | 34.5 | 39.79 min | 39.87 min | 12.36M | 136 | 160.96 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| pa-l1-r2 | Candidate-A | light-full-baseline | completed | 94 / 93 | 93.5 | 49.95 min | 50.02 min | 0 min | 20.23M | 165 | 219.1 |
| pa-l1-r3 | Candidate-B | light-full-baseline | completed | 93 / 92 | 92.5 | 39.11 min | 39.18 min | 0 min | 14.37M | 190 | 180.61 |
| pa-s1-r2 | Candidate-C | standard-full-baseline | completed | 89 / 83 | 86 | 63.87 min | 63.95 min | 0 min | 26.31M | 230 | 294.42 |
| pa-l1-r1 | Candidate-D | light-full-baseline | completed | 86 / 87 | 86.5 | 47.63 min | 47.72 min | 0 min | 13.91M | 162 | 177.95 |
| pa-s1-r1 | Candidate-E | standard-full-baseline | failed | 10 / 7 | 8.5 | 34.32 min | 34.42 min | 0 min | 6.61M | 114 | 115.43 |
| pa-s1-r3 | Candidate-F | standard-full-baseline | failed | 9 / 9 | 9 | 21.17 min | 21.23 min | 0 min | 4.16M | 64 | 73.04 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
