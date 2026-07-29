# Workflow Arena

Workflow Arena is a reproducible Windows/PowerShell benchmark harness for controlled comparisons of coding-agent workflows. It evaluates a bare baseline alongside Superpowers, OpenSpec, Grill Me, Ponytail, and MatrixSpec on pinned Go, JavaScript, Python, and Rust tasks. Manifests define the inputs and experimental arms; lifecycle scripts prepare isolated candidates, run agents, freeze evidence, audit workflow adoption, judge blindly, and summarize score, time, tokens, and dollar cost.

## Reproducibility Status

All non-MatrixSpec inputs now have a reproducible acquisition path:

- eight upstream task commits and four capability commits are publicly available on GitHub;
- task baselines are isolated depth-one checkouts of pinned public upstream commits;
- Ground Truth references are sealed as one-commit bundles and verified by Git tree hash;
- Python environments are rebuilt from pack-local version locks;
- ESLint dependencies are installed with the recorded Node.js and npm versions;
- legacy campaign paths are reconstructed from `reproduction-layout.json`.

A clone becomes runnable after its generated bundle set is uploaded to a GitHub Release and restored with `scripts/bootstrap-inputs.ps1`. MatrixSpec remains the only source-availability exception: commits `a93d0b8` and `8a6f159` must be published before those arms are externally reproducible.

Reproduction is protocol-level, not byte-for-byte model output. Hosted model sampling and service changes can produce different patches or scores even when inputs, model configuration, repetitions, tests, and rubric match.

## Repository Layout

- `engine/`: manifest validation, run planning, capability installation, and lifecycle dispatch.
- `packs/tasks/`: portable task prompts, Ground Truth text, hooks, runtime locks, and verification rules.
- `packs/capabilities/`: pinned workflow-pack manifests and offline installers.
- `experiments/`: arms, repetitions, models, and campaign paths.
- `campaigns/`: publishable protocol capsules and compact reports; generated fixtures, runs, state, judge packages, and oracle checkouts are ignored.
- `reports/`: aggregate score, time, token, and dollar-cost outputs.
- `scripts/`: bootstrap, release export, publish preflight, and historical reporting utilities.

See [`engine/README.md`](engine/README.md) for the lifecycle and [`protocol.md`](protocol.md) for the original preregistered CLI experiment.

## Requirements

Use Windows with PowerShell 7. Install Git, an authenticated Codex CLI, Node.js with Corepack, and `uv`. Install Go and Rust when running their task packs.

Real runs copy `$env:USERPROFILE\.codex\auth.json` into ignored per-actor homes. Acquisition may use the network. Candidate worktrees have one visible commit, no Git remotes, and no intended network access during execution.

## Bootstrap a Clone

First acquire all public task and capability checkouts at their manifest pins. MatrixSpec is skipped by default:

```powershell
.\scripts\bootstrap-inputs.ps1 -Scope Public
```

Download `bundles.json` and every accompanying bundle/archive from the matching GitHub Release into one directory. Then perform the complete setup:

```powershell
.\scripts\bootstrap-inputs.ps1 `
    -Scope All `
    -BundleDirectory .\reproduction-bundles
```

The command verifies SHA-256 values, creates isolated baselines from public commits, restores sealed references, recreates legacy junctions, builds OpenSpec, installs task dependencies, and prefetches Cargo and Go dependencies. Do not use `-IncludeMatrixSpec` until its declared commits are available from the manifest repository.

## Validate Without Spending Tokens

```powershell
pwsh -NoProfile -File .\engine\selftest.ps1

$exp = '.\experiments\cli-fields-superpowers\experiment.json'
.\engine\invoke-experiment.ps1 -Experiment $exp -Action Validate
.\engine\invoke-experiment.ps1 -Experiment $exp -Action All -DryRun
```

`Validate` now checks clean pinned sources, baseline isolation, Ground Truth tree identity, runtime presence, assets, installers, and drivers. `-DryRun` expands Prepare → Run → Freeze → Audit → Judge → Summarize without invoking a model or spending tokens.

## Run an Experiment

```powershell
.\engine\invoke-experiment.ps1 -Experiment $exp -Action All
```

Review arm count, repetitions, model, timeouts, and expected API cost first. A campaign invokes candidate, operator, reviewer, and judge actors and can consume substantial time and quota.

## Create Release Assets

Run this only from the complete trusted experiment workspace:

```powershell
.\scripts\export-reproduction-bundles.ps1 `
    -OutputDirectory .\.scratch\reproduction-bundles `
    -IncludeGroundTruth

.\scripts\publish-preflight.ps1
```

Upload only the generated `bundles.json` and Ground Truth `*.bundle` files as GitHub Release assets. Baseline source repositories and dependency directories are not bundled: bootstrap fetches recorded public commits and installs dependencies locally. Keep Ground Truth bundles private while a benchmark is active; publish them when releasing a retired benchmark for full independent judging reproduction.

## Publishing Safely

The root `.gitignore` excludes external checkouts, credentials, raw sessions, worktrees, frozen fixtures, runtime state, judge packages, invalid baselines, and release binaries. Commit the harness, manifests, task packs, campaign protocol scripts/prompts, documentation, and reviewed reports. Never force-add `auth.json`, `*.private.json`, `.judge-homes`, `codex-homes`, `state/`, `runs/`, `candidates/`, or `tools/`.

Run `scripts/publish-preflight.ps1` immediately before the first commit and again before pushing. It checks required ignore boundaries, tracked-secret names when Git is initialized, and machine-specific absolute paths.
