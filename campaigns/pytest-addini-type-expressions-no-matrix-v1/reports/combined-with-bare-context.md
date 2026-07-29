# pytest addini type-expressions: all non-MatrixSpec conditions

The four treatment arms are fresh same-batch runs. Bare is reused from the
earlier bare-only campaign and was not rerun.

| Arm | Tool | N | Score | Wall seconds | Session tokens | Tool calls | Questions | Tests |
|---|---|---:|---:|---:|---:|---:|---:|---|
| B | bare | 3 | 79.00 | 560.6 | 2,989,616 | 36.0 | 0.0 | pass |
| S | superpowers | 3 | 89.33 | 3,256.6* | 20,412,953 | 108.7 | 7.3 | pass |
| O | openspec | 3 | 78.67 | 601.4 | 2,987,685 | 38.0 | 0.0 | pass |
| G | grill-me | 3 | 92.83 | 729.0 | 4,397,622 | 46.7 | 6.7 | pass |
| P | ponytail | 3 | 77.33 | 684.4 | 4,195,113 | 43.3 | 0.0 | pass |

## Evidence boundaries

- The earlier bare campaign used the previous diff exporter, which omitted
  untracked new files. All three bare candidates created changelog fragments,
  but their blind packages did not include them. The bare score is therefore a
  conservative result and is not perfectly symmetric with the four fresh arms.
- `s-r2` was interrupted by the user between turns and later resumed. Its
  metadata wall time is 5,417.7 seconds and includes the interruption/recovery
  gap. Superpowers' reported mean wall time is therefore inflated. The mean of
  recorded candidate/operator process durations for the three Superpowers runs
  is 1,574.0 seconds; this excludes orchestration gaps and is a different time
  boundary, so it is not substituted into the table.
- Candidate session-token figures include recorded candidate and subagent
  sessions under the harness accounting boundary. MatrixSpec was not run.

## Per-run blind scores

| Run | Tool | Judge scores | Mean | Questions | Tests |
|---|---|---:|---:|---:|---|
| b-r1 | bare | 83, 80 | 81.5 | 0 | pass |
| b-r2 | bare | 79, 76 | 77.5 | 0 | pass |
| b-r3 | bare | 78, 78 | 78.0 | 0 | pass |
| s-r1 | superpowers | 87, 84 | 85.5 | 6 | pass |
| s-r2 | superpowers | 96, 95 | 95.5 | 6 | pass |
| s-r3 | superpowers | 85, 89 | 87.0 | 10 | pass |
| o-r1 | openspec | 93, 95 | 94.0 | 0 | pass |
| o-r2 | openspec | 78, 73 | 75.5 | 0 | pass |
| o-r3 | openspec | 65, 68 | 66.5 | 0 | pass |
| g-r1 | grill-me | 95, 90 | 92.5 | 8 | pass |
| g-r2 | grill-me | 96, 96 | 96.0 | 6 | pass |
| g-r3 | grill-me | 88, 92 | 90.0 | 6 | pass |
| p-r1 | ponytail | 68, 65 | 66.5 | 0 | pass |
| p-r2 | ponytail | 93, 94 | 93.5 | 0 | pass |
| p-r3 | ponytail | 74, 70 | 72.0 | 0 | pass |
