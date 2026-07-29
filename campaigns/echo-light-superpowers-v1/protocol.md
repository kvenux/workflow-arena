# Echo Light vs Superpowers exploratory E2E

Frozen before candidate execution on 2026-07-26.

## Question

For the same historical Echo documentation-only change, how do MatrixSpec light
and full Superpowers differ in product correctness, candidate tokens, candidate
tool calls, candidate active duration, interaction turns, and workflow evidence?

## Shared controls

- Source: local `labstack/echo` checkout.
- Hidden oracle commit: `dac56bceda4c9e799afc3cee2d4f137c8102db58`.
- Candidate baseline: the oracle commit's parent exported into a new repository
  with one synthetic commit, no remotes, and no prior Git objects.
- Model: `gpt-5.6-terra`, reasoning effort `high`.
- Candidate web search disabled; shell network blocked with invalid proxy values
  and `GOPROXY=off`; localhost remains available for tests.
- Candidate receives the same observable behavioral requirement and cannot read
  the hidden patch.
- Product oracle: exact `binder.go` diff plus `git diff --check` and `go test ./...`.
- This is an exploratory one-run-per-arm E2E, not a three-replicate causal result.

## Arms

### MatrixSpec light

Project-local current MatrixSpec implementation with the frozen five-stage
profile:

`proposal -> delta-spec -> tasks -> implementation -> review -> finalization`

There is no standalone validation stage. Review remains blocking, and archive
still requires the delta requirement IDs to enter the full spec and the full
spec/design to change after the implementation baseline.

### Superpowers full

Pinned `obra/superpowers` commit
`d884ae04edebef577e82ff7c4e143debd0bbec99`, copied into the isolated project.
The bootstrap requires real reads and use of brainstorming, writing-plans,
test-driven-development, requesting-code-review, and
verification-before-completion. Any operator approvals or clarifications are
recorded separately and their tokens are excluded from candidate cost.

## Time accounting

- Candidate active duration: sum of candidate Codex invocations only.
- End-to-end wall time: candidate invocations plus operator waiting/answers.
- Operator model tokens and duration are experiment infrastructure, not arm cost.
