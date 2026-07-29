# axum-custom-executor: five-arm workflow comparison

All five conditions are fresh, same-batch runs on the same sealed baseline. MatrixSpec is excluded by design.

| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Questions | Files | Additions | Deletions | Tests |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| B | bare | 3 | 72.83 | 549 | 1581362 | 28.7 | 21.16 | 0 | 1 | 322.7 | 29 | fail |
| S | superpowers | 3 | 80.5 | 1793.3 | 15990668 | 119.3 | 154.29 | 4.7 | 3.3 | 807.7 | 14 | fail |
| O | openspec | 3 | 71.17 | 525.5 | 1847338 | 31 | 24.09 | 0 | 1 | 230 | 21.7 | fail |
| G | grill-me | 3 | 81 | 667.8 | 2366936 | 37.3 | 27.65 | 5.7 | 1 | 254.7 | 15 | fail |
| P | ponytail | 3 | 67.17 | 570.7 | 2273078 | 37.3 | 26.41 | 0 | 1 | 203.7 | 18.3 | fail |

## Runs

| Run | Arm | Blind label | Scores | Mean | Questions | Tests |
|---|---|---|---:|---:|---:|---|
| b-r1 | B | Candidate-A | 77, 72 | 74.5 | 0 | fail |
| b-r2 | B | Candidate-H | 79, 74 | 76.5 | 0 | fail |
| b-r3 | B | Candidate-C | 84, 51 | 67.5 | 0 | fail |
| g-r1 | G | Candidate-L | 66, 78 | 72 | 6 | fail |
| g-r2 | G | Candidate-B | 78, 85 | 81.5 | 2 | fail |
| g-r3 | G | Candidate-D | 90, 89 | 89.5 | 9 | fail |
| o-r1 | O | Candidate-N | 77, 68 | 72.5 | 0 | fail |
| o-r2 | O | Candidate-J | 74, 64 | 69 | 0 | fail |
| o-r3 | O | Candidate-M | 77, 67 | 72 | 0 | fail |
| p-r1 | P | Candidate-F | 69, 71 | 70 | 0 | fail |
| p-r2 | P | Candidate-O | 62, 58 | 60 | 0 | fail |
| p-r3 | P | Candidate-I | 73, 70 | 71.5 | 0 | fail |
| s-r1 | S | Candidate-K | 58, 69 | 63.5 | 5 | fail |
| s-r2 | S | Candidate-E | 91, 95 | 93 | 4 | pass |
| s-r3 | S | Candidate-G | 84, 86 | 85 | 5 | fail |
