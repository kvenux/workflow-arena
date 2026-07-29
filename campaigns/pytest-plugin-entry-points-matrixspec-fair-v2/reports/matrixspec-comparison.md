# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Tokens/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|
| Historical bare | historical frozen | 3 | not recorded | 95 | 5.86 min | 1.38M | 18.48 |
| MatrixSpec full-baseline | fresh | 3 | 3/3 | 95.17 | 68.21 min | 22.09M | 267.72 |

Score effects against historical bare references:

- full-baseline-minus-historical-bare: 0.17 points.

## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Tokens | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|
| ppmf-r3 | Candidate-A | full-baseline | completed | 86 / 95 | 90.5 | 74.36 min | 27.02M | 296.99 |
| ppmf-r2 | Candidate-B | full-baseline | completed | 100 / 100 | 100 | 66.46 min | 19.24M | 245.49 |
| ppmf-r1 | Candidate-C | full-baseline | completed | 96 / 94 | 95 | 63.82 min | 20.02M | 260.68 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign; bare values are reused frozen results and were not rerun.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- The full-baseline arm generated and applied spec.md/design.md before the feature request. The no-baseline arm kept those files absent throughout.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- This is a one-task comparison with 3 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
