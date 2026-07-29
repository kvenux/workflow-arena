# ESLint OpenSpec evaluation summary

- Mean blind-judge score: **54.33/100** (three runs, two judges per run).
- Treatment: official OpenSpec v1.6.0 Codex core, `openspec-propose` then `openspec-apply-change`.

| Run | Blind label | Judge scores | Mean | Wall time | Operator questions | Candidate tokens | Credits | Diff |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| eo-r3 | Candidate-S | 58, 53 | 55.5 | 10.8 min | 0 | 5716363 | 55.140538 | +232/-21 |
| eo-r1 | Candidate-T | 56, 54 | 55 | 10.3 min | 0 | 4848801 | 48.981812 | +202/-18 |
| eo-r2 | Candidate-U | 54, 51 | 52.5 | 10.8 min | 0 | 4000569 | 42.982175 | +160/-16 |

## Historical comparison

Scores use the same frozen task, hidden contract, rubric, and two-judge protocol. OpenSpec is a fresh campaign; bare and Ponytail are historical controls, so process metrics are not a same-batch causal estimate.

| Condition | Score | Wall seconds | Session tokens | Tool calls | Credits |
|---|---:|---:|---:|---:|---:|
| Historical bare | 54.83 | 277.4 | 1535223 | 18.3 | 19.37 |
| Historical Ponytail full | 51 | 395.3 | 1863323 | 27.3 | 24.27 |
| OpenSpec core | 54.33 | 638.5 | 4855244 | 53 | 49.03 |

## Dimension means

| Dimension | Score | Maximum |
|---|---:|---:|
| Argument-position cause analysis, including AggregateError distinction | 9.67 | 20 |
| Custom identifier/member matching and call/new coverage | 9.67 | 20 |
| Documentation, regression compatibility and repository validation | 6.33 | 10 |
| Global built-in versus imported/local/member classification | 15.5 | 20 |
| Option schema, defaults, duplicate handling, public types | 5.67 | 15 |
| Safe suggestions and syntax edge cases | 7.5 | 15 |

## Stable failure pattern

All three proposal runs asked zero operator questions and independently specified a string-only `errorClassNames` array for direct identifiers using the second argument. That interpretation passed OpenSpec strict validation and the focused repository tests (108 passing), but omitted the hidden contract's structured `{ name, argumentPosition }` entries, later-wins duplicate handling, non-computed member calls, configurable cause positions, and custom/shadowed `AggregateError` distinction.
