# Harness incidents and exclusion log

These incidents are process evidence, not product failures. Formal arm metrics include only the frozen successful trajectories and judgments.

## 1. GT operator context truncation

- Symptom: the first spec runner sent only an extracted last-line question to the GT operator instead of the complete candidate design/spec turn.
- Risk: the operator could answer the question but could not accurately review the proposed design against GT.
- Action: aborted all three affected spec sessions, archived them, changed the operator request to include the full candidate turn, and reran all three specs from clean homes.
- Archive: [`operator-context-bug-20260724-1655`](../aborted-runs/operator-context-bug-20260724-1655/abort.json).
- Excluded recorded overhead: 9 unique sessions, 1.14M tokens, 18 tools, 24.07 credits.

## 2. Pre-review checkpoint argument binding

- Symptom: `Invoke-Git $worktree add -A` bound `-A` as a PowerShell parameter instead of a Git argument.
- Risk: post-review branches could be checkpointed incorrectly.
- Action: changed the call to an explicit argument array and verified every worktree HEAD matched its recorded `pre-review-checkpoint.txt` before review.
- Model/product impact: none; pre-review product snapshots were already frozen and remained unchanged.

## 3. Asynchronous reviewer dispatch

- Symptom: review parents spawned one reviewer and returned `REVIEW_DISPATCHED`; process exit then aborted the still-running reviewer.
- A mistaken automatic retry briefly created two unintended additional reviewer sessions on two trajectories.
- Action: stopped the retries, archived all failed review sessions, restored every candidate home and worktree from its paired pre-review snapshot, enforced a parent-plus-one-reviewer thread limit, and required `POST_REVIEW_COMPLETE` in the same parent turn.
- Archive: [`review-dispatch-async-bug-20260724-1852`](../aborted-runs/review-dispatch-async-bug-20260724-1852/abort.json).
- Excluded recorded overhead: 11 unique sessions, 0.41M tokens, 10 tools, 11.13 credits.
- Formal product impact: none; all six formal reviews started from the frozen pre-review checkpoint.

## 4. Missing candidate-produced review artifacts

- Symptom: all six formal review parents completed the review/fix/check flow but omitted `reviewer-output.md` and `dispositions.md`.
- Action: did not rerun models. The harness selected the unique reviewer session whose `thread_spawn.parent_thread_id` matched the parent, copied that raw session, extracted its final response, and recorded `raw_session_recovery` provenance.
- Limitation: for two same-reviewer re-reviews, the convenience extraction contains the last response; the raw session contains both responses. No disposition file was fabricated.
- Product impact: none.

## 5. Treatment-audit over-indexing

- Symptom: PowerShell wrapped null accounting arrays as one null item, which resolved to the campaign root and indexed hundreds of unrelated JSONL files; merged logs also lacked model fields.
- Action: filtered empty accounting entries and resolved parent/spec checks to their exact frozen raw main sessions.
- Final audit: 33 exact evidence sessions, 0 violations, 3 brainstorming reads, 8 review-skill disk reads, 0 forbidden reads, 0 model deviations.

## 6. Blind-judge startup failures

- First attempt: `judge-output.schema.json` was missing; all 24 jobs failed before model execution.
- Second attempt: the outer shell had a 10-second timeout and killed the first six judges.
- Action: archived results/homes, retained the frozen blind map, added the schema, and relaunched with a long-lived outer process.
- Archive: [`blind-judge-harness-bugs-20260724-191129`](../aborted-runs/blind-judge-harness-bugs-20260724-191129/abort.json).
- Recorded excluded overhead: 6 unique sessions, 83.2 summed active-session seconds, no finalized token-usage records. Actual killed-process usage may be greater than zero.

## 7. Judge metadata post-processing

- Symptom: all 24 valid scores were generated, but blank JSONL lines caused StrictMode to access `null.type`, preventing per-judge metadata writes.
- Action: accepted only already-valid final JSON, made usage parsing null-safe, and used `-Resume` to backfill metadata from existing final/jsonl/raw-session files without any model rerun.
- Formal score impact: none.

## 8. Summary accounting fixes

- Empty operator logs caused `Measure-Object.Sum` StrictMode failures; fixed by defining an empty sum as zero.
- Initial cost aggregation omitted the GT operator portion of brainstorming; fixed by including both spec candidate and spec operator logs.
- State metadata lacked precomputed total/brainstorm fields; the summary reconstructs total active time from process records plus the frozen spec-stage wall time.
- Product hashes, judge scores, raw sessions, and test evidence were not changed by these accounting fixes.

The machine-readable excluded-overhead report is [`aborted-overhead.json`](aborted-overhead.json).
