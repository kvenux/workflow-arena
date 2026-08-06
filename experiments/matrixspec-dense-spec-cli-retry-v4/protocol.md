# CLI fields dense-spec infrastructure replacement v4

This is a complete six-run replacement for the excluded CLI fields v3 task campaign.

- The task, pinned commit, capability, model, reasoning effort, arms, repetitions, run-order seed, timeouts, and judge settings are unchanged.
- The replacement was registered before blind scores were available.
- The trigger was an exact `Selected model is at capacity` failure in v3.
- Every v3 CLI trajectory is excluded; this campaign does not selectively replace the failed sample.
- Candidate turns use the deterministic exact-capacity retry mechanism added after the original v3 process loaded the harness.
