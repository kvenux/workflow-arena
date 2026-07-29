# bat sanitize: five-arm workflow comparison

All five conditions are fresh, same-batch runs on the same sealed Rust baseline. MatrixSpec is excluded by design.

| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Questions | Files | Additions | Deletions | Tests |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| B | bare | 3 | 85.67 | 895.7 | 4974264 | 49 | 52.2 | 0 | 15.7 | 376.3 | 45.7 | fail |
| S | superpowers | 3 | 85 | 7155.5 | 50893454 | 434.3 | 478.44 | 6.3 | 27 | 4531.3 | 45 | fail |
| O | openspec | 3 | 91.17 | 993.2 | 6085269 | 57 | 62.41 | 0 | 15 | 395.3 | 51 | pass |
| G | grill-me | 3 | 68.5 | 1095.1 | 7143303 | 54.7 | 71.56 | 6.7 | 15.7 | 476.7 | 55 | fail |
| P | ponytail | 3 | 92.83 | 955.3 | 6039559 | 55 | 61.66 | 0 | 15.7 | 347 | 18.3 | pass |

## Runs

| Run | Arm | Blind label | Scores | Mean | Questions | Tests |
|---|---|---|---:|---:|---:|---|
| b-r1 | B | Candidate-C | 97, 91 | 94 | 0 | pass |
| b-r2 | B | Candidate-L | 89, 85 | 87 | 0 | pass |
| b-r3 | B | Candidate-G | 72, 80 | 76 | 0 | fail |
| g-r1 | G | Candidate-M | 44, 10 | 27 | 7 | fail |
| g-r2 | G | Candidate-H | 99, 100 | 99.5 | 7 | pass |
| g-r3 | G | Candidate-O | 77, 81 | 79 | 6 | fail |
| o-r1 | O | Candidate-D | 87, 82 | 84.5 | 0 | pass |
| o-r2 | O | Candidate-B | 98, 93 | 95.5 | 0 | pass |
| o-r3 | O | Candidate-K | 99, 88 | 93.5 | 0 | pass |
| p-r1 | P | Candidate-E | 86, 95 | 90.5 | 0 | pass |
| p-r2 | P | Candidate-I | 99, 98 | 98.5 | 0 | pass |
| p-r3 | P | Candidate-F | 90, 89 | 89.5 | 0 | pass |
| s-r1 | S | Candidate-A | 88, 85 | 86.5 | 7 | fail |
| s-r2 | S | Candidate-N | 76, 70 | 73 | 6 | fail |
| s-r3 | S | Candidate-J | 100, 91 | 95.5 | 6 | pass |
