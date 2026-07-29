# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec standard-full-baseline | fresh | 3 | 3/3 | 83.33 | 39.32 min | 39.41 min | 7.69M | 122.7 | 122.94 |
| MatrixSpec standard-no-baseline | fresh | 3 | 3/3 | 95.17 | 40.57 min | 41.62 min | 10.44M | 175.7 | 143.09 |
| MatrixSpec light-no-baseline | fresh | 3 | 3/3 | 91.5 | 32.54 min | 32.63 min | 6.46M | 116.7 | 92.11 |
| MatrixSpec light-full-baseline | fresh | 3 | 3/3 | 94.5 | 36.47 min | 36.55 min | 7.4M | 116 | 115.51 |

Score effects against historical bare references:

- light-baseline-effect: 3 points.
- standard-baseline-effect: -11.84 points.
- standard-minus-light-no-baseline: 3.67 points.
- standard-minus-light-full-baseline: -11.17 points.

## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| ax-s1-r1 | Candidate-A | standard-full-baseline | completed | 77 / 75 | 76 | 44.65 min | 44.75 min | 0 min | 9.18M | 148 | 141.11 |
| ax-s0-r1 | Candidate-B | standard-no-baseline | completed | 87 / 84 | 85.5 | 41.84 min | 41.95 min | 123.82 min | 8.41M | 154 | 129.98 |
| ax-l0-r2 | Candidate-C | light-no-baseline | completed | 86 / 89 | 87.5 | 35.74 min | 35.83 min | 0 min | 7.37M | 118 | 99.93 |
| ax-l0-r3 | Candidate-D | light-no-baseline | completed | 88 / 89 | 88.5 | 28.18 min | 28.27 min | 0 min | 5.7M | 109 | 84.67 |
| ax-s0-r3 | Candidate-E | standard-no-baseline | completed | 100 / 100 | 100 | 42.47 min | 42.55 min | 7.53 min | 16.07M | 242 | 196.47 |
| ax-s0-r2 | Candidate-F | standard-no-baseline | completed | 100 / 100 | 100 | 37.39 min | 40.37 min | 0 min | 6.85M | 131 | 102.82 |
| ax-s1-r2 | Candidate-G | standard-full-baseline | completed | 90 / 88 | 89 | 38.13 min | 38.2 min | 0 min | 7.47M | 122 | 119.39 |
| ax-l1-r2 | Candidate-H | light-full-baseline | completed | 100 / 100 | 100 | 32.05 min | 32.12 min | 0 min | 6.22M | 106 | 100.41 |
| ax-s1-r3 | Candidate-I | standard-full-baseline | completed | 82 / 88 | 85 | 35.19 min | 35.27 min | 0 min | 6.41M | 98 | 108.31 |
| ax-l0-r1 | Candidate-J | light-no-baseline | completed | 98 / 99 | 98.5 | 33.7 min | 33.8 min | 0 min | 6.3M | 123 | 91.73 |
| ax-l1-r1 | Candidate-K | light-full-baseline | completed | 87 / 80 | 83.5 | 43.07 min | 43.17 min | 0 min | 9.07M | 137 | 129.79 |
| ax-l1-r3 | Candidate-L | light-full-baseline | completed | 100 / 100 | 100 | 34.29 min | 34.35 min | 0 min | 6.91M | 105 | 116.34 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 12 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
