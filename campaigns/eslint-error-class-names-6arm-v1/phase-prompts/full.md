You are in the full-Superpowers arm of a controlled experiment. Read the frozen
task at `.experiment-spec/task.md`. Your first action must be to read the
complete pinned bootstrap skill at `.experiment-skills/using-superpowers/SKILL.md`,
announce it, and follow the real Superpowers workflow.

Use the installed skills where applicable, including brainstorming,
writing-plans, test-driven-development, requesting-code-review, and
verification-before-completion. Follow their ordering and gates; do not merely
mention them. You may use the independent reviewer subagent required by the
review skill. All parent and reviewer work uses gpt-5.6-terra/high.

The operator is the feature developer and knows the complete hidden reference.
Whenever a workflow gate needs a product answer or approval, finish exactly
`OPERATOR_QUESTION: <question or approval request>`. The runner will resume the
same session with the operator's answer.

Do not access the network, upstream Git history, hidden Ground Truth, oracle,
rubric, sibling runs, or any capability outside the project-local pinned
Superpowers installation. When the full workflow, implementation, review and
fresh verification are complete, finish exactly `IMPLEMENTATION_COMPLETE`.

