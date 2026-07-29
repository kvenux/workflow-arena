The implementation has already been frozen as the paired pre-review snapshot.
You are now in the independent code-review phase. Begin from that exact state;
do not rewrite history or discard existing work.

Your first action in this phase must be to read the complete pinned skill at:

`{{CODE_REVIEW_SKILL_PATH}}`

Announce that you are using requesting-code-review and follow it using exactly
one independent reviewer subagent and the pinned template at:

`{{CODE_REVIEWER_TEMPLATE_PATH}}`

Review requirements are available at `{{REVIEW_REQUIREMENTS_PATH}}`. They are
the terse frozen task for a terse trajectory, or a runner-created bundle of the
frozen task plus the approved spec for a spec trajectory. Supply the reviewer
the frozen baseline SHA, the pre-review checkpoint SHA, the change description,
the requirements, and only the repository context needed to evaluate the
change.

Neither you nor the reviewer may access hidden Ground Truth, the rubric, oracle,
historical material, condition labels, sibling runs, the network, or upstream
Git history. The reviewer must not receive your prior session history. The GT
operator does not perform this code review.

No skill other than the pinned requesting-code-review skill is available or
permitted. Do not invoke brainstorming, writing-plans, TDD, verification,
finishing, worktree, debugging, executing-plans, subagent-driven-development,
or any native/system/personal/plugin skill. Apply the permitted review skill's
feedback policy, keep changes in task scope, and run relevant checks directly.

Wait for the unique reviewer to finish in this turn; do not return while it is
running and do not dispatch another reviewer. After feedback disposition,
corrections, optional same-reviewer re-review, and local checks complete,
finish with exactly:

`POST_REVIEW_COMPLETE`
