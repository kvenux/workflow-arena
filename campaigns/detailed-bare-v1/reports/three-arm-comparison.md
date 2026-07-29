# Three-arm comparison: terse bare, detailed bare, and Superpowers

## Result

On this frozen `cli/cli` task, putting the complete behavior contract directly
in the initial prompt recovered nearly all of the product-quality gain measured
for the forced Superpowers workflow, at a small fraction of its execution cost.

| Arm | n | Blind score | Active time/run | Candidate tokens/run | Tool calls/run | Candidate credits/run | Operator credits/run | Total credits/run |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Terse bare | 3 | 79.67 | 7.47 min | 1.99M | 29.0 | 25.14 | 0 | 25.14 |
| Detailed bare | 3 | **99.67** | 11.32 min | 3.16M | 41.0 | 35.50 | 0 | 35.50 |
| Forced Superpowers | 3 | **100.00** | 44.38 min | 23.45M | 228.7 | 235.98 | 16.13 | 252.10 |

Tokens and tool calls are all-session candidate totals, including attributed
child/guardian sessions. Credits are the experiment's Terra-equivalent
subscription-credit estimate, not dollars or a model-aware invoice.

Compared with terse bare, detailed bare gained 20.00 points with 1.52x active
time, 1.59x tokens, 1.41x tool calls, and 1.41x credits. Forced Superpowers
gained 20.33 points with 5.94x time, 11.79x tokens, 7.88x tool calls, and 10.03x
total credits including the GT operator.

Compared directly with detailed bare, forced Superpowers gained only 0.33
points while using 3.92x time, 7.42x tokens, 5.58x tool calls, and 7.10x total
credits.

## Detailed-bare runs

| Run | Anonymous candidate | Judge scores | Mean | Time | Candidate tokens | Tools | Credits |
|---|---|---:|---:|---:|---:|---:|---:|
| run-07 | Candidate-I | 98 / 100 | 99.0 | 12.28 min | 3.79M | 45 | 41.29 |
| run-08 | Candidate-G | 100 / 100 | 100.0 | 10.26 min | 2.85M | 40 | 34.44 |
| run-09 | Candidate-H | 100 / 100 | 100.0 | 11.42 min | 2.84M | 38 | 30.78 |

All three were single-turn `gpt-5.6-terra` / `high` parent runs, completed with
zero operator turns and zero installed plugins. All passed the same focused
package tests. Their candidate session mix was 7.352M Terra/high tokens (77.6%)
and 2.128M `codex-auto-review`/low tokens (22.4%); none used a normal workflow
subagent or `gpt-5.6-sol`.

The one 98 judgment argued that nested multi-value connections were capped at
ten nodes. The other judge gave the same candidate 100. The frozen contract
requires rendering those returned values but does not explicitly require
pagination of nested multi-value connections, so this is judge disagreement,
not a clear failure of a registered acceptance item. The formal mean retains
the 98 as required by the protocol.

## What changed in the trajectories

The terse prompt was 1,198 bytes / 167 whitespace-delimited words. The detailed
candidate prompt was 5,220 bytes / 757 words and exposed the complete behavioral
contract without historical paths, symbols, patch structure, or test bodies.

The detailed candidates did not reproduce the Superpowers workflow. They wrote
no design/spec/plan artifacts, made no GT-operator requests, spawned no normal
subagents, and did not run explicit external code-review loops. They directly
traced the existing query path, implemented the complete contract, added focused
edge-case tests, ran package and broad verification, and stopped in one parent
turn. This means the quality result is attributable to information supplied in
the initial task plus ordinary Codex execution, not accidental Superpowers
adoption.

## Model and cost boundary

The parent model was `gpt-5.6-terra` / `high` in every arm. Actual all-session
model composition was not identical:

- Terse bare: about 4.821M Terra/high and 1.144M auto-review tokens in total.
- Detailed bare: 7.352M Terra/high and 2.128M auto-review tokens in total.
- Forced Superpowers: about 52.291M Terra, 7.977M `gpt-5.6-sol`, 9.889M
  auto-review, and 0.184M unattributed tokens in total.

The forced arm therefore measures the bundled workflow, GT interaction,
subagents, reviews, and heterogeneous model use. Its credit number applies the
same configured Terra-equivalent rate to all attributed tokens and should not
be presented as exact mixed-model billing.

## Interpretation

The strongest conclusion is narrow: when a developer already knows the full
Ground Truth and can put it into a precise initial prompt, the expensive forced
workflow added no material product-quality benefit on this task. Most of the
original 20.33-point gap was eliminated by supplying the missing behavioral
contract up front.

This does not show that workflow is useless in ordinary development. The
detailed arm received oracle-quality requirements that real users often do not
have. Superpowers' plausible value is upstream: eliciting, challenging, and
freezing an incomplete contract, and downstream: catching implementation
deviations when the task is harder or less locally testable. This experiment
shows that those mechanisms should be evaluated against the cheaper baseline
of a high-quality specification, not only against a terse issue description.

## Evidence and caveats

- Same one-commit synthetic baseline, no remotes, network-restricted workspace.
- Same parent model/effort, focused tests, product-diff scope, rubric, judge
  prompt, pricing file, and two judge replicates.
- Detailed runs were executed later the same day in a separate campaign, not as
  randomized simultaneous triples with v9.
- Old terse runs had an operator mechanism available but used it zero times;
  detailed runs disabled it entirely.
- `n=3` per arm on one task supports a task-specific result, not a universal
  causal claim.

The new arm's evaluation overhead was six judge sessions (two replicates for
three candidates): 1.297M tokens, 32.41 Terra-equivalent credits, and 4.32
minutes elapsed at three-way concurrency. It is excluded from the arm execution
table, just as v9 reports judge overhead separately from candidate cost.
