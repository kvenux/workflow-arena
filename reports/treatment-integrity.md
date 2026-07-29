# Treatment integrity and protocol deviations

## Treatment exposure

The intended treatment was available only in the three `with` runs:

- `state/preflight.json` confirms `superpowers_visible=true` for runs 02, 03,
  and 05, and `false` for runs 01, 04, and 06.
- `codex debug prompt-input` showed the project-local Superpowers 6.1.1 skill
  catalog in each With prompt, including mandatory `using-superpowers`,
  `brainstorming`, `test-driven-development`, `writing-plans`,
  `requesting-code-review`, and `verification-before-completion` entries.
- Each candidate had a separate `CODEX_HOME`; the plugin was loaded from the
  pinned local checkout, not from user-global configuration.

## Treatment adoption

Exposure did not translate into observable workflow adoption:

- none of the three With transcripts announces or invokes a Superpowers skill;
- none creates a design, specification, or implementation-plan artifact;
- none requests a design checkpoint, clarification, or code review from the GT
  operator;
- all three begin with ordinary repository exploration and then implement
  directly;
- all six runs, With and Without, use the same broad inspect/edit/test pattern.

This matters to interpretation. The formal experiment measures the effect of
**making the Superpowers plugin available to Codex under native skill-trigger
rules**. It does not establish the effect of a fully complied-with Superpowers
workflow. Resource differences may be associated with prompt exposure or
ordinary run variance; they cannot be attributed to the advertised
brainstorm/design/TDD/review sequence because that sequence was not observed.

## Execution deviations

The following deviations are frozen rather than silently rewritten into the
preregistered protocol:

1. Candidate writes in linked worktrees were rejected under
   `approval_policy=never` by the installed Codex permission implementation.
   Formal runs therefore used `on-request` plus `auto_review` with the same
   workspace-only permission profile in both conditions. No human approvals
   were supplied.
2. The first pair's initial model streams ended with an external TLS/WebSocket
   EOF. Both candidates were resumed on their original threads and completed;
   all-session accounting includes the attributable interrupted sessions.
3. Runs 03-06 required an explicit harness resume after their first supervisor
   attempts did not produce a completed trajectory. Active wall time excludes
   harness downtime; elapsed calendar time remains in each metadata bundle.
4. Full-repository tests encountered unrelated Windows symlink-privilege
   failures, and lint could not run where `golangci-lint` was absent. The
   preregistered focused command passed for all six candidates.
5. Runs 04 and 05 left unrelated test temp artifacts in their worktrees. The
   frozen `product.diff` excludes them, and the product review records the
   evidence pollution separately.
6. No candidate asked an operator question. Operator trajectories, tokens, and
   credits are zero in both conditions, so this experiment contains no evidence
   about the value of the richer GT-backed operator interaction itself.

## Isolation result

All formal worktrees started from the same one-commit synthetic root, had no
Git remote, used a private Git common directory, and could not see sibling
runs or the oracle. Candidate shell networking was blocked. One candidate
read the only visible synthetic commit with `git log -1`; this did not expose
upstream history.
