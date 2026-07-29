# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec light-no-baseline | fresh | 3 | 2/3 | 85.5 | 26.67 min | 26.74 min | 8.99M | 119.3 | 112.54 |
| MatrixSpec standard-no-baseline | fresh | 3 | 2/3 | 62 | 34.46 min | 34.52 min | 9.74M | 127 | 127.25 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| pan-l0-r3 | Candidate-A | light-no-baseline | completed | 88 / 85 | 86.5 | 33.36 min | 33.5 min | 0 min | 8.46M | 127 | 118.05 |
| pan-s0-r1 | Candidate-B | standard-no-baseline | completed | 89 / 92 | 90.5 | 43.89 min | 43.98 min | 0 min | 10.49M | 145 | 143.69 |
| pan-s0-r3 | Candidate-C | standard-no-baseline | failed | 8 / 11 | 9.5 | 14.58 min | 14.62 min | 0 min | 2.63M | 45 | 48.02 |
| pan-l0-r2 | Candidate-D | light-no-baseline | completed | 93 / 95 | 94 | 37.42 min | 37.48 min | 0 min | 11.52M | 139 | 137.47 |
| pan-l0-r1 | Candidate-E | light-no-baseline | failed | 69 / 83 | 76 | 9.22 min | 9.25 min | 0 min | 7M | 92 | 82.11 |
| pan-s0-r2 | Candidate-F | standard-no-baseline | completed | 86 / 86 | 86 | 44.91 min | 44.97 min | 0 min | 16.11M | 191 | 190.03 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
