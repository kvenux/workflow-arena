# MatrixSpec profiled 8-task 2x2 full report

Generated: 2026-07-27 18:44 +08:00

Each cell is `n=3`; scores are means of two blind judges per frozen product diff. Failed or timed-out workflow traces are retained and judged without replacement.

## Score matrix

| Task | L0 | L1 | S0 | S1 |
|---|---:|---:|---:|---:|
| cli/cli | 99.83 | 98.67 | 100.00 | 99.50 |
| ESLint | 100.00 | 100.00 | 96.17 | 80.00 |
| pytest plugin | 93.33 | 92.83 | 84.67 | 90.17 |
| pytest addini | 85.50 | 90.83 | 62.00 | 34.50 |
| bat sanitize | 86.83 | 91.17 | 96.33 | 75.33 |
| SQLModel | 85.33 | 85.00 | 85.00 | 85.00 |
| Axum | 91.50 | 94.50 | 95.17 | 83.33 |
| Prom UTF-8 | 79.83 | 77.33 | 77.83 | 50.17 |
| **8-task macro mean** | **90.27** | **91.29** | **87.15** | **74.75** |

## Aggregate reliability and cost

| Arm | n | Workflow completed | Focused tests passed | Score | Active min/run | Tokens/run |
|---|---:|---:|---:|---:|---:|---:|
| L0 Lite / 无全量基线 | 24 | 23/24 | 13/24 | 90.27 | 33.41 | 8.57M |
| L1 Lite / 全量基线 | 24 | 21/24 | 14/24 | 91.29 | 40.97 | 11.70M |
| S0 Standard / 无全量基线 | 24 | 21/24 | 16/24 | 87.15 | 43.65 | 10.65M |
| S1 Standard / 全量基线 | 24 | 18/24 | 12/24 | 74.75 | 44.30 | 11.49M |

## Factor effects on blind score

- Lite baseline effect (L1-L0): +1.02
- Standard baseline effect (S1-S0): -12.40
- Without baseline, Standard-Lite (S0-L0): -3.12
- With full baseline, Standard-Lite (S1-L1): -16.54

## Campaign provenance

- cli/cli: cli-fields-matrixspec-profiled-no-baseline-v1, cli-fields-matrixspec-profiled-v1
- ESLint: eslint-matrixspec-profiled-no-baseline-v1, eslint-matrixspec-profiled-v1
- pytest plugin: pytest-plugin-entry-points-matrixspec-profiled-no-baseline-v1, pytest-plugin-entry-points-matrixspec-profiled-v1
- pytest addini: pytest-addini-type-expressions-matrixspec-profiled-no-baseline-v1, pytest-addini-type-expressions-matrixspec-profiled-v1
- bat sanitize: bat-sanitize-matrixspec-profiled-no-baseline-v1, bat-sanitize-matrixspec-profiled-v1
- SQLModel: sqlmodel-matrixspec-profiled-2x2-v1
- Axum: axum-matrixspec-profiled-2x2-v1
- Prom UTF-8: prometheus-matrixspec-profiled-2x2-v1
