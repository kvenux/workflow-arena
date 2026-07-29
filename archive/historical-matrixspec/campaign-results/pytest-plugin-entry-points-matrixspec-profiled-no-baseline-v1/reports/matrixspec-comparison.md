# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec light-no-baseline | fresh | 3 | 3/3 | 93.33 | 31.65 min | 31.71 min | 7.94M | 120 | 105.14 |
| MatrixSpec standard-no-baseline | fresh | 3 | 1/3 | 84.67 | 61.53 min | 61.6 min | 9.11M | 117 | 117.61 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| ppn-l0-r1 | Candidate-A | light-no-baseline | completed | 100 / 100 | 100 | 28.12 min | 28.17 min | 0 min | 6.83M | 111 | 93.85 |
| ppn-s0-r3 | Candidate-B | standard-no-baseline | completed | 83 / 84 | 83.5 | 33.54 min | 33.63 min | 0 min | 7.56M | 115 | 104.49 |
| ppn-l0-r3 | Candidate-C | light-no-baseline | completed | 100 / 97 | 98.5 | 29.77 min | 29.83 min | 0 min | 7.37M | 114 | 98.03 |
| ppn-s0-r2 | Candidate-D | standard-no-baseline | failed | 90 / 87 | 88.5 | 24.47 min | 24.53 min | 0 min | 4.93M | 79 | 73.04 |
| ppn-l0-r2 | Candidate-E | light-no-baseline | completed | 80 / 83 | 81.5 | 37.05 min | 37.12 min | 0 min | 9.63M | 135 | 123.54 |
| ppn-s0-r1 | Candidate-F | standard-no-baseline | failed | 81 / 83 | 82 | 126.59 min | 126.65 min | 0 min | 14.84M | 157 | 175.29 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
