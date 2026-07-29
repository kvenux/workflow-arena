# pytest plugin entry-point workflow matrix

All seven conditions are fresh, same-batch runs on the same sealed pytest baseline.

Token boundary: session-token and credit metrics cover the recorded Codex candidate sessions. MatrixSpec full-baseline runs also invoked nested `matspec generate` / `opencode` processes whose model usage was not emitted into those Codex JSONL logs, so M1 token and credit figures are lower bounds. Wall time includes recorded retry and recovery intervals.

| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Files | Additions | Deletions | Tests |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| B | bare | 3 | 95 | 351.3 | 1384830 | 24 | 18.48 | 5 | 60 | 21.7 | pass |
| S | superpowers | 3 | 91.33 | 5474.7 | 9461347 | 76 | 102.29 | 8.3 | 405.3 | 25.3 | fail |
| O | openspec | 3 | 90 | 372 | 1581612 | 29 | 20.92 | 4 | 57.3 | 14.3 | pass |
| G | grill-me | 3 | 93.83 | 363.2 | 1431373 | 26.3 | 18.87 | 5.7 | 65 | 17.7 | pass |
| P | ponytail | 3 | 90.5 | 386.9 | 1638750 | 23.3 | 22.23 | 5 | 45.3 | 21.7 | fail |
| M0 | matrixspec | 3 | 90.5 | 2466.6 | 12011969 | 79 | 135 | 4.3 | 63.3 | 16.7 | pass |
| M1 | matrixspec | 3 | 95.5 | 4909.5 | 11973086 | 75.3 | 124 | 4.3 | 75.7 | 20.7 | pass |

## Runs

| Run | Arm | Blind label | Scores | Mean | Tests |
|---|---|---|---:|---:|---|
| b-r1 | B | Candidate-G | 97, 83 | 90 | pass |
| b-r2 | B | Candidate-T | 97, 97 | 97 | pass |
| b-r3 | B | Candidate-I | 98, 98 | 98 | pass |
| g-r1 | G | Candidate-O | 97, 97 | 97 | pass |
| g-r2 | G | Candidate-J | 98, 97 | 97.5 | pass |
| g-r3 | G | Candidate-B | 90, 84 | 87 | pass |
| m0-r1 | M0 | Candidate-N | 96, 89 | 92.5 | pass |
| m0-r2 | M0 | Candidate-L | 92, 95 | 93.5 | pass |
| m0-r3 | M0 | Candidate-D | 81, 90 | 85.5 | pass |
| m1-r1 | M1 | Candidate-M | 88, 98 | 93 | pass |
| m1-r2 | M1 | Candidate-A | 96, 97 | 96.5 | pass |
| m1-r3 | M1 | Candidate-F | 97, 97 | 97 | pass |
| o-r1 | O | Candidate-K | 95, 86 | 90.5 | pass |
| o-r2 | O | Candidate-E | 93, 91 | 92 | pass |
| o-r3 | O | Candidate-C | 87, 88 | 87.5 | pass |
| p-r1 | P | Candidate-S | 98, 98 | 98 | pass |
| p-r2 | P | Candidate-P | 84, 78 | 81 | pass |
| p-r3 | P | Candidate-U | 92, 93 | 92.5 | fail |
| s-r1 | S | Candidate-Q | 85, 83 | 84 | pass |
| s-r2 | S | Candidate-R | 100, 90 | 95 | pass |
| s-r3 | S | Candidate-H | 95, 95 | 95 | fail |
