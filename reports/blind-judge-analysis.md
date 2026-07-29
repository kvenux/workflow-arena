# Blind judge analysis

## Verdict

The protocol-valid v2 model judge does not show a quality improvement from
Superpowers on this task. The three With candidates average **80.67**, versus
**83.33** for Without, a With-minus-Without difference of **-2.67 points**.
Both groups have a median separated by two points (81 versus 83). With only
three matched pairs and one feature task, this is a task-specific observation,
not a general causal claim. Human blind review remains pending.

## Why v1 is excluded

The first blind package supplied only the anonymous diff, task, contract,
rubric, and test log. It omitted necessary unchanged source context. That made
the judge infer behavior from names and diff-local tests. Candidate-D is the
concrete counterexample: v1 awarded full resolution/diagnostic credit and
called ambiguity ordering deterministic; the frozen baseline implementation
actually appends ambiguous IDs in API order without sorting. V2 exposes that
unchanged helper and correctly identifies the gap.

V1 is therefore archived, not silently replaced:

- packages: `evaluation/candidates-v1-diff-only/`;
- results: `evaluation/results-v1-diff-only/`;
- judge homes: `evaluation/.judge-homes-v1-diff-only/`;
- status: invalid for the formal product comparison.

## V2 anonymous scores

| Candidate | Score | Judge tokens | Credits | Active seconds |
|---|---:|---:|---:|---:|
| Candidate-A | 81 | 333,783 | 7.777863 | 160.50 |
| Candidate-B | 88 | 424,765 | 8.012713 | 156.10 |
| Candidate-C | 81 | 368,778 | 6.414125 | 116.11 |
| Candidate-D | 79 | 337,606 | 6.913263 | 125.00 |
| Candidate-E | 83 | 98,393 | 3.690250 | 90.60 |
| Candidate-F | 80 | 131,128 | 3.891650 | 83.35 |

The anonymous machine-readable table is
`evaluation/anonymous-summary-v2.json`. Credits are API-equivalent estimates
from the frozen `pricing.json`, not a claim about subscription billing.

## Deblinded comparison

| Candidate | Run | Condition | Score |
|---|---|---|---:|
| Candidate-A | run-05 | With | 81 |
| Candidate-B | run-06 | Without | 88 |
| Candidate-C | run-03 | With | 81 |
| Candidate-D | run-04 | Without | 79 |
| Candidate-E | run-01 | Without | 83 |
| Candidate-F | run-02 | With | 80 |

| Statistic | With | Without | With - Without |
|---|---:|---:|---:|
| Mean | 80.67 | 83.33 | -2.67 |
| Median | 81 | 83 | -2 |

Matched-pair score differences (With minus Without) are **-3, +2, -7**;
their mean is **-2.67** and median is **-3**. The full deblinded data is in
`evaluation/deblinded-summary-v2.json`.

The rubric pattern is mixed rather than a uniform With regression. With is
slightly higher on CLI surface on average, while Without is higher on
diagnostics, pagination, rendering, and failure-safety averages. End-to-end
table behavior ties at full credit. The recurring gaps across conditions are
flag conflicts, complete field pagination, and multiline normalization.

## Judge overhead and evidence boundary

V2 used **1,694,453 reported tokens**, **36.699861 estimated credits**, and
**732.285 seconds** of summed process duration. The actual three-way throttled
queue makespan was **247.088 seconds**, for **2.964x** parallel throughput. The
queue dynamically backfilled a slot as soon as an earlier judge finished.

The archived v1 session trees allow exact-line `token_count` deduplication even
though Candidate-A's first raw JSONL was overwritten. V1 total overhead was
**223,296 tokens** and **16.215974 estimated credits**. Candidate-A alone used
**63,812 tokens** across two attempts: 57,303 input, 22,528 cached input, and
6,509 output tokens, costing **4.7551125 credits**. Its first valid final is
preserved as `judge.final.interrupted.json`; the rerun was caused solely by
harness post-processing and is judge overhead, never a candidate failure.
Initial control-plane/proxy failures likewise produced no candidate score.

## Reproducibility and mapping evidence

V2 keeps the frozen labels from v1. Each package contains the anonymous diff
plus frozen baseline copies of `item_list.go`, `resolve_fields.go`, and
`queries.go`. Judges ran with `gpt-5.6-terra`, high reasoning, a fresh
plugin-free `CODEX_HOME`, read-only sandbox, disabled web search, disabled
multi-agent, and no condition label in the input.

Frozen mapping evidence:

- `state/blind-map.json` SHA-256:
  `86c1af4dd9f626a3a44d1a315539ac83ede020ab4ed5185e974a17ecbecb4a1d`;
- `state/condition-map.json` SHA-256:
  `3c885a880d4caba2f57a9f5eb2102c79fa65b317dd5b42e0dc4c151b597aaced`;
- v2 judge prompt SHA-256:
  `a5d13ed5bb53c1cafe0c1517ce3609c88f02a9e50c322a083fbbafea25f26e3b`;
- output schema SHA-256:
  `c6c480fbece171646ee99609b1f214580138b49017855d19a6d9a4dd7db28560`.

The maps were read only after all anonymous v2 results had been frozen.
