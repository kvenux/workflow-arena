# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Tokens/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|
| Historical bare | historical frozen | 3 | not recorded | 54.83 | 4.62 min | 1.54M | 19.37 |
| MatrixSpec full-baseline | fresh | 3 | 3/3 | 96 | 69.41 min | 19.91M | 261.27 |

Score effects against historical bare references:

- full-baseline-minus-historical-bare: 41.17 points.

## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Tokens | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|
| emf2-r3 | Candidate-A | full-baseline | completed | 93 / 92 | 92.5 | 63.27 min | 18.74M | 245.2 |
| emf2-r2 | Candidate-B | full-baseline | completed | 98 / 98 | 98 | 90.2 min | 28.61M | 352.51 |
| emf2-r1 | Candidate-C | full-baseline | completed | 100 / 95 | 97.5 | 54.75 min | 12.38M | 186.11 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign; bare values are reused frozen results and were not rerun.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- The full-baseline arm generated and applied spec.md/design.md before the feature request. The no-baseline arm kept those files absent throughout.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- This is a one-task comparison with 3 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
