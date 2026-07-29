# ESLint Ponytail full evaluation

Fresh Ponytail-full runs are compared with the completed historical bare A-arm runs from `eslint-error-class-names-6arm-v1`. The three historical bare candidate implementations were not rerun; their frozen diffs were judged now with the same task, contract, rubric, model, schema, and two-judge protocol as Ponytail. Process metrics remain a historical-control comparison, not a same-batch causal estimate.

- Historical bare mean blind score: **54.83/100**
- Ponytail full mean blind score: **51.00/100**
- Score difference: **-3.83**
- All six focused test runs passed.

| Condition | N | Score | Wall seconds | Session tokens | Tool calls | Credits | Files | Additions | Deletions |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Historical bare | 3 | 54.83 | 277.4 | 1,535,223 | 18.3 | 19.37 | 4.7 | 120.3 | 23.0 |
| Ponytail full | 3 | 51.00 | 395.3 | 1,863,323 | 27.3 | 24.27 | 5.3 | 109.7 | 23.0 |

Relative to historical bare, Ponytail used 21.4% more session tokens, 49.2% more tool calls, 42.5% more wall time, and 25.3% more credits. It added 8.8% fewer lines, but touched 12.8% more files because two runs regenerated derived rule metadata.

## Runs

| Condition | Run | Blind scores | Mean | Wall seconds | Tokens | Tools | Files | Additions | Deletions |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Bare | a-r1 | 49, 64 | 56.5 | 190.9 | 2,419,687 | 19 | 6 | 129 | 26 |
| Bare | a-r2 | 54, 52 | 53.0 | 320.7 | 1,203,485 | 18 | 4 | 110 | 22 |
| Bare | a-r3 | 55, 55 | 55.0 | 320.6 | 982,496 | 18 | 4 | 122 | 21 |
| Ponytail | p1-r1 | 54, 53 | 53.5 | 347.4 | 1,369,679 | 22 | 4 | 110 | 23 |
| Ponytail | p1-r2 | 50, 54 | 52.0 | 446.6 | 2,329,258 | 33 | 6 | 111 | 23 |
| Ponytail | p1-r3 | 50, 45 | 47.5 | 392.0 | 1,891,033 | 27 | 6 | 108 | 23 |

## Dimension means

| Dimension | Bare | Ponytail | Maximum |
|---|---:|---:|---:|
| Global built-in versus imported/local/member classification | 14.17 | 12.33 | 20 |
| Custom identifier/member matching and call/new coverage | 10.33 | 10.33 | 20 |
| Argument-position cause analysis, including AggregateError distinction | 9.83 | 8.33 | 20 |
| Safe suggestions and syntax edge cases | 8.17 | 8.00 | 15 |
| Option schema, defaults, duplicate handling, public types | 5.33 | 5.33 | 15 |
| Documentation, regression compatibility and repository validation | 7.00 | 6.67 | 10 |

Both conditions implemented only the simple string-array interpretation of `errorClassNames`. The hidden contract also required structured `{ name, argumentPosition }` entries, later-wins duplicate handling, non-computed member calls, position-aware suggestions, and correct handling of configured or shadowed `AggregateError`. Ponytail did not recover these requirements and was weaker on built-in/local classification and argument-position analysis.
