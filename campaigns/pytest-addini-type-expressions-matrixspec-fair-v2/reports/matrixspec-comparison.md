# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Tokens/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|
| Historical bare | historical frozen | 3 | not recorded | 79 | 9.34 min | 2.99M | 34.75 |
| MatrixSpec full-baseline | fresh | 3 | 3/3 | 92.67 | 60.33 min | 17.83M | 226.58 |

Score effects against historical bare references:

- full-baseline-minus-historical-bare: 13.67 points.

## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Tokens | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|
| pamf-r2 | Candidate-A | full-baseline | completed | 92 / 92 | 92 | 64.67 min | 19.73M | 243.86 |
| pamf-r3 | Candidate-B | full-baseline | completed | 92 / 94 | 93 | 55.46 min | 13.6M | 193.85 |
| pamf-r1 | Candidate-C | full-baseline | completed | 98 / 88 | 93 | 60.86 min | 20.16M | 242.03 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign; bare values are reused frozen results and were not rerun.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- The full-baseline arm generated and applied spec.md/design.md before the feature request. The no-baseline arm kept those files absent throughout.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- This is a one-task comparison with 3 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
