# Echo MatrixSpec profile × baseline 2×2

## Question

For the same historical Echo documentation correction, how do MatrixSpec
workflow profile (`light` versus `standard`) and implementation-time project
baseline (`full` versus `none`) affect correctness, process evidence, tokens,
tool calls, and elapsed time?

## Frozen task

- Source repository: local `labstack/echo` checkout.
- Source parent: `c08ea0fc769e83a9b938ee1bd05c26b69f23ed87`.
- Hidden oracle: `dac56bceda4c9e799afc3cee2d4f137c8102db58`.
- Product scope: comments in `binder.go` only.
- Model: `gpt-5.6-terra`; reasoning effort: `high`.
- Operator questions and operator tokens: excluded; no operator interaction is planned.

## Matrix

| Profile | Full baseline | No baseline |
|---|---|---|
| Light | frozen prior formal run `../echo-light-superpowers-v1/runs/matrixspec-light-r1l` | frozen prior formal run `../echo-light-baseline-ablation-v1/runs/matrixspec-light-no-baseline-r3` |
| Standard | new formal run `runs/matrixspec-standard-with-baseline-r3` | new formal run `runs/matrixspec-standard-no-baseline-r4` |

`No baseline` means `matspec/specs/spec.md` and `design.md` are absent from
proposal through implementation and review. They may be created only after
review to satisfy the common done/archive contract. `Standard` adds the
validation stage; it does not add delta-design, which belongs to the full
profile.

Because missing baseline is the intended treatment, validation may record it as
an accepted limitation but cannot return `revise` solely because those files are
absent. A blocking verdict requires a concrete unresolved source, requirement,
or change-artifact contradiction.

## Controls

- Each candidate repository has one synthetic commit, zero remotes, and no
  source Git history.
- MatrixSpec is installed project-locally from the same local checkout.
- Candidate web search is disabled. Proxy variables point to an invalid local
  endpoint and `GOPROXY=off`; command history is audited after execution.
- Concurrent Standard execution is attempted in separate experiment roots,
  psmux namespaces, and isolated `CODEX_HOME` directories. Invalid attempts are
  retained. The eventual formal full-baseline r3 and no-baseline r4 partially
  overlapped but did not have a simultaneous randomized start.
- Both Standard arms use `danger-full-access`, matching the successful frozen
  Light runs. Network isolation is therefore soft, not OS-level hard blocking.

## Success and metrics

- Exact product diff match against the hidden oracle.
- Fresh `go test -count=1 ./...` and `git diff --check`.
- Workflow/archive completion and stage evidence.
- Input, cached input, non-cached input, output, and total tokens.
- Tool calls, candidate active time, and end-to-end wall time.
- USD cost is reported only if the runtime supplies it; otherwise no price is invented.

This is an exploratory one-run-per-cell matrix. It is not a replicated causal estimate.
