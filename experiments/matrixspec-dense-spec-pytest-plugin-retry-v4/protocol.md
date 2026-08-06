# pytest plugin entry-points dense-spec infrastructure replacement v4

This is a complete six-run replacement for the excluded pytest plugin v3 task campaign.

- The task, pinned commit, capability, model, reasoning effort, arms, repetitions, run-order seed, timeouts, and judge settings are unchanged.
- The replacement was registered before blind scores were available.
- The trigger was a GT-operator protocol defect: it returned `CONFIRM` before the proposal artifact existed.
- Every v3 pytest-plugin trajectory is excluded; this campaign does not selectively replace the failed sample.
- The replacement deterministically normalizes a premature no-artifact `CONFIRM` to `CONTINUE`, symmetrically for both arms.
