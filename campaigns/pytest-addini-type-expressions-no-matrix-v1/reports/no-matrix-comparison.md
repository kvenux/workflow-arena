# pytest addini type-expressions: non-MatrixSpec treatments

All four treatment conditions are fresh, same-batch runs on the same sealed pytest baseline. Bare is intentionally not repeated; its earlier campaign remains separate.

| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Questions | Files | Additions | Deletions | Tests |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| S | superpowers | 3 | 89.33 | 3256.6 | 20412953 | 108.7 | 198.4 | 7.3 | 8 | 723.7 | 24 | pass |
| O | openspec | 3 | 78.67 | 601.4 | 2987685 | 38 | 37.49 | 0 | 5 | 354.3 | 20 | pass |
| G | grill-me | 3 | 92.83 | 729 | 4397622 | 46.7 | 47.35 | 6.7 | 5.3 | 393.7 | 24.7 | pass |
| P | ponytail | 3 | 77.33 | 684.4 | 4195113 | 43.3 | 46.59 | 0 | 7.3 | 333.3 | 26.3 | pass |

## Runs

| Run | Arm | Blind label | Scores | Mean | Questions | Tests |
|---|---|---|---:|---:|---:|---|
| g-r1 | G | Candidate-E | 95, 90 | 92.5 | 8 | pass |
| g-r2 | G | Candidate-K | 96, 96 | 96 | 6 | pass |
| g-r3 | G | Candidate-A | 88, 92 | 90 | 6 | pass |
| o-r1 | O | Candidate-G | 93, 95 | 94 | 0 | pass |
| o-r2 | O | Candidate-L | 78, 73 | 75.5 | 0 | pass |
| o-r3 | O | Candidate-H | 65, 68 | 66.5 | 0 | pass |
| p-r1 | P | Candidate-F | 68, 65 | 66.5 | 0 | pass |
| p-r2 | P | Candidate-C | 93, 94 | 93.5 | 0 | pass |
| p-r3 | P | Candidate-B | 74, 70 | 72 | 0 | pass |
| s-r1 | S | Candidate-D | 87, 84 | 85.5 | 6 | pass |
| s-r2 | S | Candidate-J | 96, 95 | 95.5 | 6 | pass |
| s-r3 | S | Candidate-I | 85, 89 | 87 | 10 | pass |
