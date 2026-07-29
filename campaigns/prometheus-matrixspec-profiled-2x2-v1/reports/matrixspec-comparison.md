# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec light-full-baseline | fresh | 3 | 3/3 | 77.33 | 47.54 min | 48.56 min | 15.3M | 205.3 | 203.91 |
| MatrixSpec standard-full-baseline | fresh | 3 | 1/3 | 50.17 | 48.56 min | 49.15 min | 11.84M | 150.7 | 178.22 |
| MatrixSpec standard-no-baseline | fresh | 3 | 3/3 | 77.83 | 52.29 min | 53.09 min | 12.52M | 182 | 179.55 |
| MatrixSpec light-no-baseline | fresh | 3 | 3/3 | 79.83 | 41.3 min | 41.39 min | 10.3M | 142.7 | 136.49 |

Score effects against historical bare references:

- light-baseline-effect: -2.5 points.
- standard-baseline-effect: -27.66 points.
- standard-minus-light-no-baseline: -2 points.
- standard-minus-light-full-baseline: -27.16 points.

## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| pm-l1-r3 | Candidate-A | light-full-baseline | completed | 80 / 77 | 78.5 | 40.05 min | 42.88 min | 0 min | 8.77M | 136 | 136.37 |
| pm-s1-r3 | Candidate-B | standard-full-baseline | failed | 67 / 69 | 68 | 46.33 min | 46.43 min | 0 min | 13.17M | 144 | 187.18 |
| pm-l1-r1 | Candidate-C | light-full-baseline | completed | 77 / 78 | 77.5 | 60.88 min | 60.98 min | 0 min | 23.44M | 289 | 282.45 |
| pm-s0-r2 | Candidate-D | standard-no-baseline | completed | 84 / 84 | 84 | 55.89 min | 58.02 min | 93.37 min | 11.61M | 199 | 177.06 |
| pm-l0-r2 | Candidate-E | light-no-baseline | completed | 84 / 87 | 85.5 | 41.05 min | 41.15 min | 0 min | 9.85M | 135 | 129.89 |
| pm-l0-r1 | Candidate-F | light-no-baseline | completed | 75 / 68 | 71.5 | 41.25 min | 41.35 min | 0 min | 10.97M | 148 | 141.75 |
| pm-s1-r1 | Candidate-G | standard-full-baseline | failed | 2 / 1 | 1.5 | 54.47 min | 55.97 min | 35.35 min | 11.03M | 158 | 187.33 |
| pm-s1-r2 | Candidate-H | standard-full-baseline | completed | 81 / 81 | 81 | 44.89 min | 45.05 min | 0 min | 11.33M | 150 | 160.14 |
| pm-s0-r3 | Candidate-I | standard-no-baseline | completed | 76 / 72 | 74 | 42.66 min | 42.75 min | 0 min | 12.18M | 148 | 163.15 |
| pm-s0-r1 | Candidate-J | standard-no-baseline | completed | 78 / 73 | 75.5 | 58.33 min | 58.5 min | 0 min | 13.79M | 199 | 198.44 |
| pm-l0-r3 | Candidate-K | light-no-baseline | completed | 82 / 83 | 82.5 | 41.61 min | 41.68 min | 0 min | 10.1M | 145 | 137.83 |
| pm-l1-r2 | Candidate-L | light-full-baseline | completed | 80 / 72 | 76 | 41.7 min | 41.83 min | 8.78 min | 13.68M | 191 | 192.92 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 12 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
