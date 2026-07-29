# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Wall time/run | Tokens/run | Tool calls/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| MatrixSpec light-full-baseline | fresh | 3 | 3/3 | 98.67 | 39.26 min | 39.35 min | 11.4M | 136.7 | 162.98 |
| MatrixSpec standard-full-baseline | fresh | 3 | 3/3 | 99.5 | 49.18 min | 49.3 min | 12.49M | 158.3 | 186.56 |

Score effects against historical bare references:


## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Wall time | Scheduler gap | Tokens | Tools | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| cf-l1-r1 | Candidate-A | light-full-baseline | completed | 100 / 100 | 100 | 35.43 min | 35.52 min | 0 min | 9.29M | 122 | 144.12 |
| cf-l1-r3 | Candidate-B | light-full-baseline | completed | 98 / 98 | 98 | 40.97 min | 41.05 min | 0 min | 12.06M | 148 | 176.15 |
| cf-s1-r2 | Candidate-C | standard-full-baseline | completed | 100 / 100 | 100 | 47.5 min | 47.6 min | 0 min | 12.63M | 153 | 181.02 |
| cf-s1-r1 | Candidate-D | standard-full-baseline | completed | 99 / 98 | 98.5 | 55.35 min | 55.52 min | 0 min | 13.01M | 178 | 202.31 |
| cf-l1-r2 | Candidate-E | light-full-baseline | completed | 96 / 100 | 98 | 41.37 min | 41.48 min | 0 min | 12.86M | 140 | 168.66 |
| cf-s1-r3 | Candidate-F | standard-full-baseline | completed | 100 / 100 | 100 | 44.7 min | 44.77 min | 0 min | 11.83M | 144 | 176.35 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign. Ground Truth operator time, tokens, and tools are preserved separately but excluded from candidate arm cost.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- Full-baseline arms generated and applied spec.md/design.md before the feature request. No-baseline arms kept them absent through review, then created them only for the mandatory done finalization gate.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- Wall time is recomputed from process timestamps. GT operator active time and gaps over five minutes between recorded subprocesses are excluded from candidate wall time and retained separately.
- This is a one-task comparison with 6 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
