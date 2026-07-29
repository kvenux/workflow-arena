# OpenSpec arm v1

Three `gpt-5.6-terra` / `high` runs of the pinned official OpenSpec Codex core
workflow on the frozen GitHub CLI `project item-list` task. Each run uses
`openspec-propose` to create proposal, delta spec, design, and tasks, then uses
`openspec-apply-change` to implement them in the same candidate session.

The campaign reuses the task, one-commit baseline, hidden Ground Truth,
focused tests, rubric, and two-judge blind protocol from the earlier arms.
