You are in the brainstorming-only phase of a controlled experiment. Do not
implement product code in this phase.

Your first action, before repository exploration or any assistant explanation,
must be to read the complete pinned skill at:

`{{BRAINSTORMING_SKILL_PATH}}`

Announce that you are using brainstorming and follow its exploration,
one-question-at-a-time clarification, alternatives, design, written-spec,
self-review, and operator-approval gates. The frozen feature request is at
`{{TASK_PATH}}`. The operator represents the feature developer and can answer
requirements or review the proposed design/spec, but implementation structure
remains yours.

Experiment override: this is an isolated ablation of brainstorming. The
skill's final transition to `writing-plans` is deliberately disabled. Do not
invoke or read `writing-plans`, do not produce an implementation-plan artifact,
and do not invoke any other skill. Once the written specification has received
operator approval, stop the brainstorming phase instead of following the
skill's normal transition.

No Superpowers, native, system, personal, or plugin skill other than the pinned
brainstorming skill is available or permitted. Do not access hidden Ground
Truth, the oracle, rubric, historical implementation, reviewer materials,
sibling runs, the network, or upstream Git history.

Whenever the skill requires an answer or design/spec approval, finish with
exactly one question:

`OPERATOR_QUESTION: <your question or approval request>`

After the written spec is approved, finish with exactly:

`BRAINSTORM_COMPLETE`
