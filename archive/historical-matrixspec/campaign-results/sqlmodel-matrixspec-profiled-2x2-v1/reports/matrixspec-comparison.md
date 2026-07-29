# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec standard-no-baseline | fresh | 3 | 3/3 | 85 | 24.34 min | 24.41 min | 4.33M | 95.3 | 73.39 |
| MatrixSpec light-full-baseline | fresh | 3 | 3/3 | 85 | 32.05 min | 32.12 min | 6.18M | 102.7 | 100.11 |
| MatrixSpec standard-full-baseline | fresh | 3 | 3/3 | 85 | 35.04 min | 35.99 min | 6.68M | 119.3 | 114.46 |
| MatrixSpec light-no-baseline | fresh | 3 | 3/3 | 85.33 | 22.6 min | 22.68 min | 3.96M | 84.7 | 63.81 |

Score effects against historical bare references:

- light-baseline-effect: -0.33 points.
- standard-baseline-effect: 0 points.
- standard-minus-light-no-baseline: -0.33 points.
- standard-minus-light-full-baseline: 0 points.

## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sm-s0-r2 | Candidate-A | standard-no-baseline | completed | 85 / 85 | 85 | 24.94 min | 25.02 min | 0 min | 4.12M | 92 | 73.93 |
| sm-l1-r3 | Candidate-B | light-full-baseline | completed | 85 / 85 | 85 | 33.98 min | 34.05 min | 0 min | 7.15M | 107 | 108.68 |
| sm-l1-r2 | Candidate-C | light-full-baseline | completed | 85 / 85 | 85 | 31.64 min | 31.72 min | 0 min | 6.22M | 106 | 101.87 |
| sm-s1-r2 | Candidate-D | standard-full-baseline | completed | 85 / 85 | 85 | 34.6 min | 34.7 min | 0 min | 7.18M | 118 | 124.97 |
| sm-l0-r3 | Candidate-E | light-no-baseline | completed | 85 / 85 | 85 | 24.83 min | 24.9 min | 0 min | 3.91M | 84 | 64.31 |
| sm-l0-r1 | Candidate-F | light-no-baseline | completed | 87 / 85 | 86 | 19.86 min | 19.92 min | 0 min | 3.6M | 76 | 60.7 |
| sm-s0-r1 | Candidate-G | standard-no-baseline | completed | 85 / 85 | 85 | 23.78 min | 23.85 min | 0 min | 4.08M | 91 | 67.87 |
| sm-l0-r2 | Candidate-H | light-no-baseline | completed | 85 / 85 | 85 | 23.12 min | 23.22 min | 0 min | 4.36M | 94 | 66.42 |
| sm-s1-r3 | Candidate-I | standard-full-baseline | completed | 85 / 85 | 85 | 41.48 min | 41.58 min | 0 min | 7.99M | 141 | 129.86 |
| sm-s0-r3 | Candidate-J | standard-no-baseline | completed | 85 / 85 | 85 | 24.3 min | 24.37 min | 0 min | 4.8M | 103 | 78.38 |
| sm-l1-r1 | Candidate-K | light-full-baseline | completed | 85 / 85 | 85 | 30.53 min | 30.6 min | 0 min | 5.18M | 95 | 89.77 |
| sm-s1-r1 | Candidate-L | standard-full-baseline | completed | 85 / 85 | 85 | 29.03 min | 31.7 min | 0 min | 4.87M | 99 | 88.55 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 12 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
