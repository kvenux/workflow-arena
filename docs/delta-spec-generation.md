# From an original request to a confirmed delta spec

## Objective

Convert a short, intentionally incomplete feature request into one frozen,
implementation-agnostic behavior contract that a bare coding agent can execute.

The specification stage resolves product uncertainty. It does not design the
patch. The implementation stage receives only the confirmed delta spec and the
sealed repository baseline.

## Inputs

Required inputs are:

1. the frozen original request;
2. the exact baseline commit;
3. a GT operator with authoritative product knowledge;
4. a behavioral ground truth or reference project available only to that
   operator; and
5. the frozen evaluation boundary.

Repository history and network access remain unavailable to both the
specification agent and implementation candidate. The specification agent
cannot inspect Ground Truth or a reference implementation directly. Only
behavior-only answers from the GT operator may cross that boundary.

## Stage 1: Extract the original request

Rewrite the request as a short list of explicit claims without filling gaps.
Classify each claim as:

- added input or trigger;
- observable output;
- integration seam;
- compatibility promise;
- failure-safety promise; or
- verification request.

This is the control description. Preserve it unchanged for the Bare arm.

## Stage 2: Map semantic seams in the baseline

Inspect the current repository read-only. Identify where the behavior crosses
boundaries such as:

- public API to internal representation;
- parser to validation;
- synchronous to asynchronous work;
- request negotiation to response generation;
- persistence to cache;
- core behavior to adapters;
- default path to compatibility path; and
- runtime behavior to static typing or documentation.

Record the seams, not proposed files or helpers. The purpose is to discover
which product decisions must remain consistent across the repository.

## Stage 3: Build an ambiguity ledger

For every claim and seam, ask whether two competent implementers could choose
different observable behavior. If yes, record a product question.

Prioritize these ambiguity classes:

1. ordering and precedence;
2. absent, empty, invalid, and duplicate input;
3. defaults and fallback;
4. failure phase and error type;
5. state retained after failure;
6. source- or mode-specific semantics;
7. compatibility with existing callers;
8. repeated execution, caching, or idempotency;
9. public typing and serialization; and
10. end-to-end propagation across adapters.

A useful question distinguishes two plausible implementations. “Should this
work correctly?” is not useful. “Does an invalid higher-precedence value fail,
or fall through to a lower-precedence value?” is useful.

## Stage 4: Resolve questions with the GT operator

Ask behavior-only questions. The operator may consult the GT/reference project
but must not return:

- files, symbols, line numbers, commits, or patches;
- copied test cases or reference code;
- rubric weights;
- hidden asset locations; or
- workflow instructions for the implementation agent.

Use this response shape:

```text
Question: <two or more plausible observable outcomes>
Answer: <the required outcome>
Reason/invariant: <why this remains compatible or safe>
Acceptance example: <small input/output example if it disambiguates behavior>
```

Continue until every high-impact ambiguity has an authoritative answer. Low
impact implementation choices remain deliberately open.

## Stage 5: Synthesize one candidate-facing artifact

The final delta spec should normally contain:

1. goal and scope;
2. supported inputs and triggers;
3. deterministic behavior rules;
4. source, mode, ordering, and precedence rules;
5. defaults and failure semantics;
6. end-to-end propagation requirements;
7. compatibility invariants;
8. acceptance oracles; and
9. non-goals.

Use numbered requirements. Include examples only at decision boundaries where
plausible implementations diverge. Prefer tables for source/mode matrices and
fallback decisions.

Do not append proposal, design, task-plan, or review documents to the candidate
context. Those are either redundant with the delta spec or belong to the bare
agent's private execution trajectory.

## Stage 6: Run three gates

### Completeness gate

Every GT behavior must map to at least one numbered requirement or acceptance
oracle. Every relevant integration seam must have an explicit propagation or
compatibility rule.

### Leakage gate

Reject the artifact if it contains reference-only paths, internal symbols,
patch structure, historical implementation details, hidden test names, or
rubric scores. Public API names and externally observable protocol strings are
allowed when they are part of the requirement.

### Information-density gate

Remove repository narration and repeated motivation. Keep information that
changes an implementation decision, defines a compatibility invariant, or
enables observable verification.

## Stage 7: Confirm and freeze

The GT operator reviews the artifact as a product contract, not as a code
design. After confirmation:

- freeze its exact contents without adding a user-facing hash workflow;
- freeze the exact baseline commit and task manifest;
- record the question/answer development log outside candidate visibility;
- prevent implementation-time operator interaction; and
- hand only the delta spec to the candidate.

Experiment infrastructure may record ordinary file hashes automatically for
evidence provenance, but neither the requirement developer nor candidate needs
to manage a content-hash step.

## Measurement boundary

Maintain two cost ledgers:

| Ledger | Includes |
|---|---|
| Specification cost | specification-agent time, GT operator interaction, repository inspection, delta-spec drafting |
| Implementation cost | bare candidate time, tokens, tool calls, Guardian/subagent usage, local verification |

The primary Bare versus Delta-spec Bare implementation comparison excludes the
specification ledger, because it measures the effect of the frozen input
artifact. The full economic report must show both ledgers so that end-to-end
workflow cost remains visible.

## Minimum evidence bundle

```text
task-pack/
  task.md                         # original request
  delta-spec-detailed-v1.md       # candidate-facing artifact
  task.json                       # original Bare task
  task-delta-spec-detailed-v1.json
reports/
  <task>-delta-spec-development-v1.md
campaigns/
  <task>-bare-vN/
  <task>-delta-spec-bare-vN/
```

The formal experiment uses the original request and confirmed delta spec as the
only treatment difference.
