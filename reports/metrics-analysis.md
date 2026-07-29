# Process metrics analysis

All six runs completed. Candidate/operator JSONL parse errors are zero, and
candidate session-tree attribution confidence is `high` for every run.
`reasoning_output_tokens` is reported separately and is not added again to
tokens or estimated credits.

## Per-run evidence

| Pair | Run | Condition | Active wall (s) | All-session tokens | Parent tools | All-session tools | Estimated credits | Diff files | Diff lines | Operator credits |
|---:|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | run-01 | without | 804.715 | 2,401,676 | 27 | 36 | 31.702662 | 2 | 480 | 0 |
| 1 | run-02 | with | 854.153 | 2,156,831 | 22 | 31 | 32.649375 | 4 | 338 | 0 |
| 2 | run-03 | with | 741.663 | 3,641,820 | 25 | 56 | 37.915000 | 2 | 417 | 0 |
| 2 | run-04 | without | 673.244 | 4,510,842 | 34 | 61 | 44.732738 | 3 | 281 | 0 |
| 3 | run-05 | with | 676.149 | 2,837,988 | 23 | 42 | 30.599175 | 2 | 376 | 0 |
| 3 | run-06 | without | 796.444 | 6,343,883 | 42 | 80 | 62.002488 | 4 | 522 | 0 |

`Diff lines` is the physical line count of `product.diff`, including headers
and context. Mean product additions/deletions are 267.333/4.667 for With and
312.333/3.333 for Without.

## Condition aggregates

Differences are `With - Without`; ratios are `With / Without`.

| Metric | With mean | Without mean | Mean difference | Mean ratio | With median | Without median | Median difference | Median ratio |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Active wall seconds | 757.322 | 758.134 | -0.813 | 0.9989 | 741.663 | 796.444 | -54.781 | 0.9312 |
| All-session tokens | 2,878,879.667 | 4,418,800.333 | -1,539,920.667 | 0.6515 | 2,837,988 | 4,510,842 | -1,672,854 | 0.6291 |
| Parent-reported tool calls | 23.333 | 34.333 | -11 | 0.6796 | 23 | 34 | -11 | 0.6765 |
| All-session tool calls | 43 | 59 | -16 | 0.7288 | 42 | 61 | -19 | 0.6885 |
| Estimated credits | 33.721 | 46.146 | -12.425 | 0.7308 | 32.649375 | 44.732738 | -12.083363 | 0.7299 |
| Product files changed | 2.667 | 3 | -0.333 | 0.8889 | 2 | 3 | -1 | 0.6667 |
| Diff physical lines | 377 | 427.667 | -50.667 | 0.8815 | 376 | 480 | -104 | 0.7833 |
| Product additions | 267.333 | 312.333 | -45 | 0.8559 | 276 | 371 | -95 | 0.7439 |
| Product deletions | 4.667 | 3.333 | +1.333 | 1.4000 | 3 | 3 | 0 | 1.0000 |
| Operator credits | 0 | 0 | 0 | n/a | 0 | 0 | 0 | n/a |

## Matched-pair differences

Each row is `With - Without` within its preregistered pair.

| Pair | With / Without | Active wall (s) | All-session tokens | Parent tools | All-session tools | Credits | Diff files | Diff lines |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | run-02 / run-01 | +49.438 | -244,845 | -5 | -5 | +0.946713 | +2 | -142 |
| 2 | run-03 / run-04 | +68.419 | -869,022 | -9 | -5 | -6.817738 | -1 | +136 |
| 3 | run-05 / run-06 | -120.295 | -3,505,895 | -19 | -38 | -31.403313 | -2 | -146 |
| Mean | | -0.813 | -1,539,920.667 | -11 | -16 | -12.424779 | -0.333 | -50.667 |
| Median | | +49.438 | -869,022 | -9 | -5 | -6.817738 | -1 | -142 |

## Tool and time accounting

- `Parent tools` comes from `metadata.json` and counts completed parent
  `command_execution` items.
- `All-session tools` scans only
  `state/codex-homes/<run>/candidate/sessions/**/*.jsonl`, including candidate
  root and subagent sessions. It counts `custom_tool_call`, `function_call`,
  and `mcp_tool_call` response items, deduplicated by `call_id` (falling back to
  item ID). Operator homes are never scanned.
- All-session token events are restricted to the run metadata time window and
  exact duplicate forked events are removed. Tokens are input plus output;
  reasoning is already a subset of output.
- Active wall time uses `metadata.json.wallClockSeconds`, not elapsed calendar
  time between the probe start and a later resumed completion.
- Operator costs are zero because none of the six candidates issued an
  operator question; all six operator streams have zero turns and tokens.
