# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec standard-no-baseline | fresh | 3 | 3/3 | 100 | 42.43 min | 42.52 min | 10.88M | 155 | 144.47 |
| MatrixSpec light-no-baseline | fresh | 3 | 3/3 | 99.83 | 38.71 min | 38.77 min | 10.02M | 136.3 | 130.44 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| cfn-s0-r2 | Candidate-A | standard-no-baseline | completed | 100 / 100 | 100 | 43.76 min | 43.87 min | 0 min | 10.59M | 166 | 151.42 |
| cfn-l0-r1 | Candidate-B | light-no-baseline | completed | 100 / 100 | 100 | 45.87 min | 45.92 min | 0 min | 13M | 159 | 158.66 |
| cfn-s0-r1 | Candidate-C | standard-no-baseline | completed | 100 / 100 | 100 | 51.66 min | 51.75 min | 0 min | 14.17M | 174 | 172.33 |
| cfn-l0-r3 | Candidate-D | light-no-baseline | completed | 100 / 99 | 99.5 | 31.47 min | 31.55 min | 0 min | 7.27M | 113 | 100.24 |
| cfn-s0-r3 | Candidate-E | standard-no-baseline | completed | 100 / 100 | 100 | 31.87 min | 31.93 min | 0 min | 7.9M | 125 | 109.65 |
| cfn-l0-r2 | Candidate-F | light-no-baseline | completed | 100 / 100 | 100 | 38.78 min | 38.83 min | 0 min | 9.8M | 137 | 132.41 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
