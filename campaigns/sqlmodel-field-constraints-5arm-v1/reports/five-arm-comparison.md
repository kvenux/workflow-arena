# sqlmodel-field-constraints: five-arm workflow comparison

All five conditions are fresh, same-batch runs on the same sealed baseline. MatrixSpec is excluded by design.

| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Questions | Files | Additions | Deletions | Tests |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| B | bare | 3 | 85 | 351.7 | 1183396 | 22 | 17.2 | 0 | 2 | 250.7 | 54.7 | pass |
| S | superpowers | 3 | 85.67 | 1103.5 | 8068924 | 80 | 95.37 | 5.3 | 4.3 | 518.3 | 11.3 | pass |
| O | openspec | 3 | 73.5 | 488 | 1801004 | 35 | 24.39 | 0 | 2 | 203 | 5.7 | fail |
| G | grill-me | 3 | 81.67 | 401.9 | 1049174 | 24 | 15.96 | 3.7 | 2 | 176.3 | 10 | pass |
| P | ponytail | 3 | 79.17 | 327.5 | 1022268 | 19.7 | 15.54 | 0 | 2 | 190 | 7 | fail |

## Runs

| Run | Arm | Blind label | Scores | Mean | Questions | Tests |
|---|---|---|---:|---:|---:|---|
| b-r1 | B | Candidate-B | 85, 85 | 85 | 0 | pass |
| b-r2 | B | Candidate-O | 85, 85 | 85 | 0 | pass |
| b-r3 | B | Candidate-I | 85, 85 | 85 | 0 | pass |
| g-r1 | G | Candidate-J | 85, 85 | 85 | 4 | pass |
| g-r2 | G | Candidate-F | 85, 85 | 85 | 4 | pass |
| g-r3 | G | Candidate-G | 75, 75 | 75 | 3 | pass |
| o-r1 | O | Candidate-A | 87, 85 | 86 | 0 | pass |
| o-r2 | O | Candidate-H | 73, 73 | 73 | 0 | fail |
| o-r3 | O | Candidate-M | 62, 61 | 61.5 | 0 | fail |
| p-r1 | P | Candidate-K | 84, 85 | 84.5 | 0 | pass |
| p-r2 | P | Candidate-D | 68, 68 | 68 | 0 | fail |
| p-r3 | P | Candidate-N | 85, 85 | 85 | 0 | pass |
| s-r1 | S | Candidate-L | 88, 85 | 86.5 | 6 | pass |
| s-r2 | S | Candidate-E | 85, 84 | 84.5 | 4 | pass |
| s-r3 | S | Candidate-C | 87, 85 | 86 | 6 | pass |
