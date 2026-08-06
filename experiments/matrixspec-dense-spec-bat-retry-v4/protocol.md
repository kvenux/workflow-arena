# Bat infrastructure replacement campaign v4

This campaign was pre-registered after the v3 Bat run recorded two exact `Selected model is at capacity` failures: one interrupted an in-progress repair turn, and one failed before any model token usage. Those are infrastructure non-exposures, not candidate outcomes.

- Replace the entire six-run Bat task campaign, not only failed or low-scoring runs.
- Keep task, commit, capability, model, effort, arms, repetitions, run-order seed, concurrency, operator policy, judge policy, and cost boundary identical to v3.
- Preserve and exclude every v3 Bat run from the formal eight-task aggregate.
- Permit up to three retries only when stdout/stderr exactly classifies a model-capacity failure. Preserve each failed attempt as a separate evidence artifact and resume the same thread with the same prompt.
- Never retry product test failures, review failures, timeouts, parse errors, or ordinary non-zero commands under this infrastructure policy.
