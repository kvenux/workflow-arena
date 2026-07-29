# Ponytail full evaluation

Fresh Ponytail-full runs are compared with the valid historical Without runs from `forced-bootstrap-v9`. Product scores share the same frozen task, baseline, model, prompt, tests, and blind-judge contract. Process metrics are historical-control comparisons, not same-batch causal estimates.

- Historical bare mean blind score: **79.67/100**
- Ponytail full mean blind score: **80.5/100**
- Score difference: **0.83**

| Condition | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Files | Additions | Deletions |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Historical bare | 3 | 79.67 | 448 | 1988140 | 29 | 25.14 | 3.3 | 251.7 | 6 |
| Ponytail full | 3 | 80.5 | 1339.8 | 3863005 | 50.3 | 37.84 | 2.3 | 208.7 | 3 |

## Ponytail runs

| Run | Blind label | Scores | Mean | Tests |
|---|---|---:|---:|---|
| p1-r3 | Candidate-A | 80, 78 | 79 | pass |
| p1-r1 | Candidate-B | 84, 83 | 83.5 | pass |
| p1-r2 | Candidate-C | 78, 80 | 79 | pass |
