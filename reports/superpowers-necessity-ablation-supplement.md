# Superpowers necessity ablation supplement

Generated: 2026-07-27

## Question

This supplement tests whether the expensive parts of Superpowers are necessary
on three deliberately different tasks:

- pytest plugin entry points: a low-ambiguity negative control;
- bat sanitize: a security-sensitive parser and integration task;
- Prometheus UTF-8 negotiation: a task where an incomplete oracle/specification
  can produce internally consistent but externally wrong implementations.

The new treatments are:

- **D — brainstorming only:** read only the pinned brainstorming skill, clarify
  the design with the hidden product operator, then implement and verify
  directly without a review subagent;
- **E — brainstorming + targeted review:** perform the same clarification,
  implement directly, then dispatch exactly one independent correctness and
  contract-gap reviewer, address findings, and rerun focused verification.

Existing **B — bare** and **S — Full Superpowers** results were reused instead
of spending tokens to repeat them. B/S have three historical repetitions; D/E
have two fresh repetitions. All runs use the same pinned task baseline, model,
reasoning effort, network isolation, hidden operator materials, focused test
harness, and two blind judges. D/E are independent trajectories rather than
paired pre/post-review snapshots, so small score differences must not be read as
clean per-product review causality.

Token values below use `candidate_all_session_tokens`, the same session-tree
boundary used by the existing matrix reports. Operator cost is reflected in
credits but is not added to the session-token column.

## Results

| Task | Arm | N | Blind score | Minutes | Session tokens | Focused tests |
|---|---|---:|---:|---:|---:|---|
| pytest simple | B bare | 3 | 95.00 | 5.86 | 1.385M | 3/3 pass |
| pytest simple | D brainstorm | 2 | 92.25 | 9.62 | 1.759M | 1/2 pass |
| pytest simple | E brainstorm + review | 2 | **100.00** | 13.98 | 3.716M | 2/2 pass |
| pytest simple | S Full Superpowers | 3 | 91.33 | 91.25 | 9.461M | 2/3 pass |
| bat sanitize | B bare | 3 | 85.67 | 14.93 | 4.974M | 2/3 pass |
| bat sanitize | D brainstorm | 2 | **96.25** | 17.30 | 4.962M | 2/2 pass |
| bat sanitize | E brainstorm + review | 2 | 90.75 | 22.10 | 8.066M | 1/2 pass |
| bat sanitize | S Full Superpowers | 3 | 85.00 | 119.26 | 50.893M | 1/3 pass |
| Prometheus | B bare | 3 | 36.33 | 7.87 | 2.153M | 0/3 pass |
| Prometheus | D brainstorm | 2 | **44.50** | 10.76 | 1.797M | 0/2 pass |
| Prometheus | E brainstorm + review | 2 | 41.75 | 16.86 | 6.291M | 0/2 pass |
| Prometheus | S Full Superpowers | 3 | 42.67 | 32.37 | 17.803M | 0/3 pass |

## Marginal effects inside the fresh D/E comparison

| Task | Review score delta (E-D) | Extra minutes | Extra session tokens | Test effect |
|---|---:|---:|---:|---|
| pytest simple | +7.75 | +4.37 | +1.957M (+111%) | 1/2 -> 2/2 pass |
| bat sanitize | -5.50 | +4.80 | +3.104M (+63%) | 2/2 -> 1/2 pass |
| Prometheus | -2.75 | +6.10 | +4.494M (+250%) | 0/2 -> 0/2 pass |

Across the three tasks, targeted review costs more every time and improves the
mean score only on pytest. Because D/E are independent trajectories and N=2,
the pytest gain is evidence that review can reduce variance, not proof that the
entire 7.75-point difference was caused by review.

## Concrete trajectory findings

### pytest simple

One D run scored 100, while the other introduced an assertion-rewrite import
regression and scored 84.5. Both E runs scored 100. Targeted review therefore
acted as useful insurance on this small sample, but it more than doubled session
tokens relative to D and still remained unnecessary for the already strong bare
mean of 95 unless reducing tail risk is worth that cost.

### bat sanitize

Both D runs passed the hidden focused tests and averaged 96.25. An E reviewer
found a real DEC/ISO-2022 parser gap involving ESC sequences with intermediate
bytes such as `ESC ( 0`; that finding was valuable. However, the same reviewed
run still failed the hidden 8-bit C1 CSI byte-path test after claiming its final
focused verification was green. The E arm therefore paid for review, repeated
the full library/integration suite before and after review, and still produced
worse mean quality and lower test reliability than D.

### Prometheus

All four fresh runs failed the hidden suite. D averaged 44.5; E spent 2.5 times
as many session tokens and scored 41.75. Review did not recover the missing
public constants, direct generator API, escaping semantics, or negotiation
fallback rules. This is the cleanest demonstration that review cannot create an
oracle: it can inspect consistency with the chosen design, but cannot recover a
contract that neither the candidate nor reviewer actually knows.

## Necessity verdict

1. **Brainstorming is conditionally useful.** It was highly valuable on bat and
   modestly valuable on Prometheus, but unnecessary and unstable on the simple
   pytest task. Its value tracks unresolved requirement information, not task
   size or language.
2. **Targeted review is insurance, not a default quality engine.** It stabilized
   pytest, but lost quality on bat and Prometheus while adding 63% to 250% more
   session tokens.
3. **Full Superpowers is not justified by these tasks.** It never beats the best
   lighter treatment. Compared with E, Full is 2.5 times as token-heavy on
   pytest, 6.3 times on bat, and 2.8 times on Prometheus, without a meaningful
   quality advantage.
4. **The necessary kernel remains small:** ambiguity detection, operator
   questions only when blocking, a concrete acceptance contract, focused tests
   at risky seams, and one fresh final verification. Review should be enabled
   for an explicit risk hypothesis, not because the workflow declares every
   task high risk.

The sharp conclusion is unchanged but now has broader empirical support:

> Superpowers' valuable mechanism is information acquisition. Its expensive
> default workflow repeatedly reprocesses that information. When no new oracle
> enters the loop, more planning, tests, review, and verification mostly buy
> confidence—not correctness.

## Evidence

- `campaigns/pytest-plugin-entry-points-superpowers-ablation-v1/`
- `campaigns/bat-sanitize-superpowers-ablation-v1/`
- `campaigns/prometheus-utf8-negotiation-superpowers-ablation-v1/`
- `campaigns/pytest-plugin-entry-points-matrix-v1/reports/matrix-comparison.md`
- `campaigns/bat-sanitize-5arm-v1/reports/five-arm-comparison.md`
- `campaigns/prometheus-utf8-negotiation-5arm-v1/reports/five-arm-comparison.md`

All 12 fresh treatment runs passed the capability-adoption audit. All 24 fresh
blind-judge decisions are present. One invalid bat judge response whose rubric
maximum summed to 96 was preserved as `judge.final.invalid.json` and replaced
by a valid rerun; it is excluded from the reported scores.
