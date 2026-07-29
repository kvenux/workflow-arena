# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec standard-no-baseline | fresh | 3 | 3/3 | 96.17 | 41.03 min | 41.15 min | 11.7M | 150.3 | 150.1 |
| MatrixSpec light-no-baseline | fresh | 3 | 3/3 | 100 | 35.63 min | 35.72 min | 10.1M | 127 | 129.24 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| esn-s0-r2 | Candidate-A | standard-no-baseline | completed | 100 / 100 | 100 | 39.99 min | 40.12 min | 0 min | 11.34M | 149 | 144.76 |
| esn-l0-r3 | Candidate-B | light-no-baseline | completed | 100 / 100 | 100 | 30.55 min | 30.6 min | 0 min | 7.16M | 114 | 100.94 |
| esn-l0-r2 | Candidate-C | light-no-baseline | completed | 100 / 100 | 100 | 28.67 min | 28.8 min | 0 min | 8M | 109 | 107.69 |
| esn-s0-r1 | Candidate-D | standard-no-baseline | completed | 100 / 100 | 100 | 44.51 min | 44.65 min | 0 min | 13.43M | 162 | 167.75 |
| esn-l0-r1 | Candidate-E | light-no-baseline | completed | 100 / 100 | 100 | 47.68 min | 47.77 min | 0 min | 15.14M | 158 | 179.09 |
| esn-s0-r3 | Candidate-F | standard-no-baseline | completed | 89 / 88 | 88.5 | 38.58 min | 38.67 min | 0 min | 10.32M | 140 | 137.8 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
