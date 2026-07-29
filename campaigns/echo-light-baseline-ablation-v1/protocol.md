# Echo MatrixSpec Light baseline ablation

## Question

For the same historical Echo documentation correction, does providing a generated
project-level full spec/design baseline before change development improve the
candidate trajectory or delivery enough to justify its cost under the MatrixSpec
`light` workflow?

## Frozen task and oracle

- Source repository: local `labstack/echo` checkout.
- Source parent: `c08ea0fc769e83a9b938ee1bd05c26b69f23ed87`.
- Hidden oracle: `dac56bceda4c9e799afc3cee2d4f137c8102db58`.
- Product scope: `binder.go` documentation comments only.
- Model: `gpt-5.6-terra`, reasoning effort `high`.
- Workflow profile: MatrixSpec `light`.

## Arms

- `full-baseline`: existing frozen formal run
  `../echo-light-superpowers-v1/runs/matrixspec-light-r1l`.
- `no-baseline`: no `matspec generate/apply` before proposal, specification,
  tasks, implementation, or review. Missing full docs must be recorded as a risk.
  After review, final full docs may be created only to satisfy the common archive
  contract; they are not available to implementation decisions.

## Controls

- Candidate repository begins with one synthetic commit, zero remotes, and no
  source Git history.
- MatrixSpec is installed project-locally.
- Candidate web search is disabled; shell network is blocked with invalid proxy
  variables and `GOPROXY=off`.
- The same requirement wording, local source tree, oracle, profile, model, and
  verification commands are used.
- Operator token usage is excluded from candidate cost.

## Metrics

- Exact oracle match and `go test ./...`.
- Input, cached input, non-cached input, output, and input-plus-output tokens.
- Tool calls, candidate active time, and wall-clock E2E time.
- Artifact quality, review evidence, clarification behavior, and finalization.

This is an exploratory one-run-per-arm comparison, not a replicated causal result.
