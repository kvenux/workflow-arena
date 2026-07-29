# prometheus-utf8-negotiation: five-arm workflow comparison

All five conditions are fresh, same-batch runs on the same sealed baseline. MatrixSpec is excluded by design.

| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Questions | Files | Additions | Deletions | Tests |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| B | bare | 3 | 36.33 | 471.9 | 2152547 | 26.7 | 27.68 | 0 | 5.3 | 219.7 | 38.7 | fail |
| S | superpowers | 3 | 42.67 | 1942.2 | 17802719 | 148.7 | 173.94 | 6.7 | 9.7 | 654.3 | 75 | fail |
| O | openspec | 3 | 31.33 | 697.9 | 3652780 | 49 | 41.24 | 0 | 5.7 | 194 | 59 | fail |
| G | grill-me | 3 | 27.67 | 646 | 2465157 | 31 | 30.2 | 7 | 6.7 | 257 | 62.3 | fail |
| P | ponytail | 3 | 39.33 | 777 | 4807777 | 49 | 48.74 | 0 | 6 | 147 | 49.7 | fail |

## Runs

| Run | Arm | Blind label | Scores | Mean | Questions | Tests |
|---|---|---|---:|---:|---:|---|
| b-r1 | B | Candidate-L | 29, 29 | 29 | 0 | fail |
| b-r2 | B | Candidate-B | 46, 48 | 47 | 0 | fail |
| b-r3 | B | Candidate-H | 35, 31 | 33 | 0 | fail |
| g-r1 | G | Candidate-A | 26, 31 | 28.5 | 10 | fail |
| g-r2 | G | Candidate-J | 33, 29 | 31 | 9 | fail |
| g-r3 | G | Candidate-N | 27, 20 | 23.5 | 2 | fail |
| o-r1 | O | Candidate-K | 32, 34 | 33 | 0 | fail |
| o-r2 | O | Candidate-E | 26, 24 | 25 | 0 | fail |
| o-r3 | O | Candidate-O | 36, 36 | 36 | 0 | fail |
| p-r1 | P | Candidate-D | 37, 41 | 39 | 0 | fail |
| p-r2 | P | Candidate-C | 44, 41 | 42.5 | 0 | fail |
| p-r3 | P | Candidate-M | 36, 37 | 36.5 | 0 | fail |
| s-r1 | S | Candidate-F | 24, 32 | 28 | 6 | fail |
| s-r2 | S | Candidate-G | 43, 51 | 47 | 6 | fail |
| s-r3 | S | Candidate-I | 56, 50 | 53 | 8 | fail |
