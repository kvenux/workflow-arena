# MatrixSpec experiment comparison

## Result

| Arm | Provenance | n | Workflow complete | Blind score | Active time/run | Tokens/run | Credits/run |
|---|---|---:|---:|---:|---:|---:|---:|
| Terse bare | historical frozen | 3 | not recorded | 79.67 | 7.47 min | 1.99M | 25.14 |
| Detailed bare | historical frozen | 3 | not recorded | 99.67 | 11.32 min | 3.16M | 35.5 |
| MatrixSpec full-baseline | fresh | 3 | 3/3 | 99.67 | 60.05 min | 17.23M | 230.77 |

Score effects against historical bare references:

- full-baseline-minus-terse-bare: 20 points.
- full-baseline-minus-detailed-bare: 0 points.

## Per-run evidence

| Run | Anonymous candidate | Treatment | Workflow | Judge scores | Mean | Active time | Tokens | Credits |
|---|---|---|---|---:|---:|---:|---:|---:|
| cmf-r3 | Candidate-A | full-baseline | completed | 100 / 100 | 100 | 59.38 min | 16.41M | 220.16 |
| cmf-r1 | Candidate-B | full-baseline | completed | 99 / 99 | 99 | 63.82 min | 19.51M | 252.89 |
| cmf-r2 | Candidate-C | full-baseline | completed | 100 / 100 | 100 | 56.94 min | 15.77M | 219.25 |

## Evidence boundary

- MatrixSpec results are fresh runs from this campaign; bare values are reused frozen results and were not rerun.
- Every MatrixSpec arm used the experiment's frozen one-commit baseline, task, model, effort, focused tests, product diff scope, rubric, and two-judge protocol.
- The full-baseline arm generated and applied spec.md/design.md before the feature request. The no-baseline arm kept those files absent throughout.
- Blind scores include every predeclared trajectory, including terminal workflow failures; workflow completion is reported separately and no replacement run was selected.
- This is a one-task comparison with 3 fresh run(s), and the bare data were executed earlier, so report task-specific effects rather than a universal causal claim.
