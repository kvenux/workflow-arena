# Pack-based experiment engine

This layer keeps historical campaigns immutable and separates future work into:

- `packs/tasks/<task>/task.json`: repository, frozen inputs, Ground Truth, tests, product diff scope, and isolation policy.
- `packs/capabilities/<capability>/capability.json`: pinned source, project-local installer, treatments, activation, and adoption evidence.
- `experiments/<experiment>/experiment.json`: model, arms, factors, replicates, and lifecycle driver.

`platform.ps1` owns macOS path, symlink, virtualenv, and command-wrapper behavior. `agent-harness.ps1` owns the active Codex actor and focused-test helpers; copies retained under completed campaigns are frozen evidence, not framework runtime dependencies.

## Commands

```bash
pwsh -NoProfile -File ./engine/invoke-experiment.ps1 -Experiment ./experiments/cli-fields-superpowers/experiment.json -Action Validate
pwsh -NoProfile -File ./engine/invoke-experiment.ps1 -Experiment ./experiments/cli-fields-superpowers/experiment.json -Action Plan
pwsh -NoProfile -File ./engine/invoke-experiment.ps1 -Experiment ./experiments/cli-fields-superpowers/experiment.json -Action All -DryRun
pwsh -NoProfile -File ./engine/invoke-experiment.ps1 -Experiment ./experiments/cli-fields-superpowers/experiment.json -Action All
```

`All` runs `Prepare -> Run -> Freeze -> Audit -> Judge -> Summarize`. The driver is the only task/workflow-specific executable boundary and receives `-Action`, `-ExperimentPath`, and `-PlanPath`.

Drivers install the arm's declared treatment through the generic dispatcher:

```bash
pwsh -NoProfile -File ./engine/install-capability.ps1 -Experiment ./experiments/cli-fields-superpowers/experiment.json -Arm superpowers-full -Worktree /path/to/worktree
```

Bare arms are skipped; treated arms resolve the pinned pack installer and
treatment without capability-specific logic in the driver.

Acquisition is intentionally outside candidate execution: use `gh` to populate the task and capability source checkouts, pin their commits, then let `Prepare` create single-commit, no-remote run bases. Candidate execution must remain network-disabled.

For a new experiment, add one task manifest, one capability manifest plus installer, and one small lifecycle driver. Reuse this engine; do not copy historical campaign scripts unless the new workflow genuinely needs a custom multi-turn protocol.
