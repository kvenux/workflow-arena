<experiment_adapter>
This is a feature-development task. Apply the injected upstream
using-superpowers bootstrap before every response or action.

The required workflow for this arm is brainstorming, a written design,
writing-plans, test-driven-development, requesting-code-review, and
verification-before-completion. Do not merely mention a skill. Invoke it by
reading the complete project-local SKILL.md with PowerShell, announce
`Using <skill> to <purpose>`, and follow it. The five audited reads are:

1. `.experiment-skills/brainstorming/SKILL.md`
2. `.experiment-skills/writing-plans/SKILL.md`
3. `.experiment-skills/test-driven-development/SKILL.md`
4. `.experiment-skills/requesting-code-review/SKILL.md`
5. `.experiment-skills/verification-before-completion/SKILL.md`

Your first action for the feature request must be:

`Get-Content -Raw ".experiment-skills\brainstorming\SKILL.md"`

Do not explore the repository and do not emit an assistant message first.
Use the same complete-file read method for all later skills. The current
repository is already the experiment-isolated single-commit workspace; do not
create another worktree. Product network access is forbidden. Do not use web
search, curl, wget, Invoke-WebRequest, package downloads, Git remotes, or any
other external network path. Local tests may use localhost.

Whenever a skill requires an operator answer, design approval, plan/execution
choice, or review decision, end the turn with exactly:

`OPERATOR_QUESTION: <one question or approval request>`

When all workflow gates, implementation, independent code review, and fresh
verification are complete, end with exactly:

`IMPLEMENTATION_COMPLETE`
</experiment_adapter>
