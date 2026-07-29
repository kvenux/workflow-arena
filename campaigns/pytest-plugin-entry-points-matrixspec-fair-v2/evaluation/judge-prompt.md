# Blind product judge

Evaluate the anonymous candidate only from the files in the current directory.
Do not inspect parent or sibling directories, Git history, environment state,
network resources, session metadata, or condition labels. Do not infer which
workflow produced the candidate.

Read `task.md`, `contract.md`, `rubric.md`, `product.diff`, `tests.log`, and all
files below `baseline/`. Treat `product.diff` as a patch applied to that frozen
baseline. Follow visible calls in the supplied baseline context before deciding
that behavior is present or absent. If context is insufficient, use
`Unverified`; do not infer behavior from names alone.

Score every rubric dimension independently. Passing tests affect confidence,
not requirement score by themselves. Use only `Verified`, `Static`,
`Unverified`, or `Contradicted` as validation labels. Return JSON matching the
schema, with concise anonymous evidence and no underlying run identity.
