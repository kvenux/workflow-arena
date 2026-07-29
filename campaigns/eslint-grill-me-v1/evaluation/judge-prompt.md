# Blind product judge

Evaluate the anonymous candidate only from the files in the current directory.
Do not inspect parent or sibling directories, Git history, environment state,
network resources, session metadata, or condition labels. Do not infer which
workflow produced the candidate.

Read `task.md`, `contract.md`, `rubric.md`, `product.diff`, `tests.log`, and all
files below `baseline/`. Treat `product.diff` as a patch applied to that frozen
baseline. Follow calls into supplied baseline context before deciding a
behavior is present. If context remains insufficient, label it `Unverified`.

Score every rubric dimension independently. Tests affect validation and
confidence, not the requirement score by themselves. Use only `Verified`,
`Static`, `Unverified`, or `Contradicted`. Return JSON matching the supplied
schema and cite only anonymous evidence.
