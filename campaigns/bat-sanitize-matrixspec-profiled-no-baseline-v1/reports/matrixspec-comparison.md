# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec standard-no-baseline | fresh | 3 | 3/3 | 96.33 | 52.58 min | 52.67 min | 16.49M | 174.7 | 197.63 |
| MatrixSpec light-no-baseline | fresh | 3 | 3/3 | 86.83 | 38.21 min | 38.28 min | 10.75M | 137.3 | 131.89 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| btn-s0-r1 | Candidate-A | standard-no-baseline | completed | 92 / 91 | 91.5 | 64.6 min | 64.68 min | 0 min | 20.69M | 204 | 242.88 |
| btn-s0-r3 | Candidate-B | standard-no-baseline | completed | 98 / 100 | 99 | 51.53 min | 51.6 min | 0 min | 17.69M | 179 | 206.54 |
| btn-l0-r3 | Candidate-C | light-no-baseline | completed | 69 / 77 | 73 | 48.54 min | 48.62 min | 0 min | 14.5M | 172 | 161.89 |
| btn-s0-r2 | Candidate-D | standard-no-baseline | completed | 97 / 100 | 98.5 | 41.6 min | 41.72 min | 0 min | 11.08M | 141 | 143.46 |
| btn-l0-r1 | Candidate-E | light-no-baseline | completed | 88 / 88 | 88 | 34.66 min | 34.72 min | 0 min | 9.61M | 125 | 123.1 |
| btn-l0-r2 | Candidate-F | light-no-baseline | completed | 99 / 100 | 99.5 | 31.43 min | 31.5 min | 0 min | 8.15M | 115 | 110.68 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
