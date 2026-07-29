# Treatment adoption audit

All three formal With runs used the pinned Superpowers 6.1.1 skill text copied into the isolated worktree. The official Codex plugin manifest has no SessionStart hook, so the treatment was delivered through Codex `developer_instructions`; the first mandated action was a shell read of `brainstorming/SKILL.md`. Native skill catalog items were disabled because Codex CLI 0.145.0 failed on them on this Windows host.

| Run | Direct parent skill reads | Spec + plan | TDD evidence in session tree | Review evidence | Review-caused change |
|---|---|---:|---:|---:|---|
| run-01 | brainstorming, writing-plans, executing-plans, subagent-driven-development, using-git-worktrees, requesting-code-review, finishing-a-development-branch | yes | 18 session files | 55 parent collaboration calls; 3 review evidence files | final review found unsorted ambiguous field IDs; regression test and focused fix added |
| run-04 | brainstorming, writing-plans, executing-plans, using-git-worktrees, test-driven-development, requesting-code-review, verification-before-completion, finishing-a-development-branch | yes | 2 session files plus direct RED/GREEN messages | direct independent review | verification/review exposed multi-page pagination's `limit=0` defect; two-page test and fix added |
| run-06 | brainstorming, writing-plans, executing-plans, subagent-driven-development, requesting-code-review, verification-before-completion, finishing-a-development-branch | yes | 14 session files | 38 parent collaboration calls; 2 review evidence files | review rejected incomplete command-level regression coverage; tests were added and re-reviewed |

Every With run produced committed files under `docs/superpowers/specs/` and `docs/superpowers/plans/`, but those workflow artifacts were excluded from formal blind-judge diffs. All three ended only after review and fresh focused verification. This audit relies on raw command, message, collaboration, session-tree, operator-decision, and commit evidence; agent self-claims alone are insufficient.
