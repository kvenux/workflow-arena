# Repository Guidelines

## Project Structure & Module Organization

This repository is a PowerShell experiment harness for comparing Codex workflows. `engine/` contains the reusable manifest validator, run planner, capability installer, and lifecycle dispatcher. Define reusable inputs under `packs/tasks/` and `packs/capabilities/`; define experiment arms and repetitions under `experiments/`. Root `scripts/` support the historical campaign, evidence collection, blind judging, and metrics generation.

Treat `campaigns/`, `runs/`, `reports/`, `evaluation/`, and `state/` as experiment evidence or generated state. Do not edit completed campaign evidence to implement a framework change. `candidates/` and `tools/` are pinned external checkouts, while `.scratch/` is disposable local output.

## Build, Test, and Development Commands

Run commands from this directory on macOS:

```bash
pwsh -NoProfile -File ./engine/platform-selftest.ps1
pwsh -NoProfile -File ./opencode/engine/tmux-selftest.ps1
pwsh -NoProfile -File ./engine/invoke-experiment.ps1 -Experiment ./experiments/cli-fields-superpowers/experiment.json -Action Validate
pwsh -NoProfile -File ./engine/invoke-experiment.ps1 -Experiment ./experiments/cli-fields-superpowers/experiment.json -Action All -DryRun
pwsh -NoProfile -File ./engine/selftest.ps1
pwsh -NoProfile -File ./scripts/orchestrate.ps1 -SelfTest
pwsh -NoProfile -File ./scripts/run-blind-judge.ps1 -SelfTest
pwsh -NoProfile -File ./scripts/summarize-selftest.ps1
```

Validate checks manifests and pinned inputs. Dry-run compiles the lifecycle plan without executing candidates. The self-tests exercise macOS path/link handling, tmux isolation, engine dispatch, orchestration, judging, and metric parsing. Run a real `-Action All` only when you intend to create experiment state and spend model tokens.

## Coding Style & Naming Conventions

Use four-space indentation in `.ps1` files, `Set-StrictMode -Version Latest`, and `$ErrorActionPreference = 'Stop'` for executable scripts. Prefer approved PowerShell verbs and PascalCase for functions (`Get-ExperimentContext`); use camelCase for local variables and kebab-case for experiment or pack directory names. Resolve paths from `$PSScriptRoot`, use `-LiteralPath`, and write JSON with sufficient `ConvertTo-Json -Depth` and UTF-8 without BOM.

## Testing Guidelines

Add the smallest deterministic self-test for new branching or parsing logic. Name standalone checks `*-selftest.ps1` or expose a `-SelfTest` switch. Tests must use temporary or `.scratch/` paths and must not mutate frozen evidence. Run `engine/selftest.ps1` plus the directly affected script self-test before submitting.

## Commit & Pull Request Guidelines

No usable root Git history is present in this snapshot, so no repository-specific commit pattern can be inferred. Use short, imperative, scoped subjects, for example `engine: validate treatment adoption rules`. Pull requests should state the experiment invariant changed, list exact validation commands, and identify generated or frozen paths affected. Include result diffs for manifest or metric changes; screenshots are unnecessary unless an HTML report changed visually.

## Network & Input Reuse

Do not download the same repository separately for a baseline, run, repetition, or agent lane. Public Git access is allowed only in an explicit acquisition path for pinned source, reference, or capability checkouts. Create every sealed baseline from the corresponding local pinned source with `scripts/baseline-sync.ps1`; create run bases and worktrees from that local baseline. A missing, dirty, or mismatched local input must fail with a clear error and must never trigger a silent fallback to GitHub or another public remote.

Keep dependency acquisition explicit as well. Reuse existing pinned runtimes and language caches, honor offline or skip-dependency switches, and do not add unconditional `npm`, `uv`, Cargo, Go, or similar downloads to run preparation. Any change to acquisition or preparation logic must include a deterministic check proving that baseline and per-run Git preparation remain local-only. Use `scripts/bootstrap-inputs.ps1 -Scope LocalBaselines` for local baseline synchronization and `scripts/baseline-sync-selftest.ps1` to verify this boundary.

## Security & Experimental Integrity

Never commit Codex credentials, private condition maps, or temporary homes. Preserve pinned commits, candidate network isolation, single-commit baselines, hidden ground truth, and blinded mappings unless the protocol change explicitly requires otherwise.
