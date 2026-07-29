# Grill Me arm v1

Three `gpt-5.6-terra` / `high` runs of Matt Pocock's pinned `grill-me` skill on
the frozen GitHub CLI `project item-list` task. Each candidate uses only
`grill-me` and its `grilling` primitive, interviews a Ground Truth operator one
question at a time, receives explicit confirmation of shared understanding,
then implements and verifies the feature in the same session.

This follow-on campaign reuses the original task, baseline, Ground Truth,
focused tests, rubric, and two-judge blind protocol. It remains separate from
completed Superpowers campaigns so their frozen evidence is not mutated.

Result: **97.67/100** across three runs and two blind judges per run. See
[`reports/grill-me-summary.md`](reports/grill-me-summary.md) for scores and cost.
