# Echo MatrixSpec 2×2 process report

## Formal cells

- Light + full baseline: reused frozen `echo-light-superpowers-v1/matrixspec-light-r1l`.
- Light + no baseline: reused frozen `echo-light-baseline-ablation-v1/matrixspec-light-no-baseline-r3`.
- Standard + full baseline: `matrixspec-standard-with-baseline-r3`.
- Standard + no baseline: `matrixspec-standard-no-baseline-r4`.

All four formal cells use the same Echo parent, hidden historical oracle,
requirement, `gpt-5.6-terra/high`, project-local MatrixSpec capability, and zero
operator interaction.

## Concurrency findings

The first concurrent launch (`r1`) used a hidden nested `Start-Process`. psmux
could not create its pseudoterminal (`os error 1`), so both attempts failed before
any candidate call. They are retained with `INVALID.md` and contribute zero model
tokens.

The second launch (`r2`) exposed a deeper harness defect. Distinct psmux session
names still shared the default psmux server and global paste buffer. Concurrent
`set-buffer/paste-buffer` operations crossed sessions, so both ready markers timed
out before any candidate call. Those attempts also contribute zero model tokens.

The harness was changed to pass `psmux -L $Session` to every session, buffer, and
capture command. A real two-namespace concurrent probe then created two sessions,
pasted distinct markers, and captured both correctly. This makes concurrent runs
use independent psmux server namespaces rather than only different session names.

## Standard no-baseline treatment correction

In `matrixspec-standard-no-baseline-r3`, proposal, delta-spec, and tasks completed,
but validation returned `revise` solely because the intentionally absent full
baseline could not be checked. That is circular treatment rejection, not a
concrete product blocker. The run is retained as invalid treatment-control
evidence and excluded from formal metrics.

Its excluded real usage was:

- 4 model calls;
- 548,495 input token, of which 443,648 cached;
- 14,528 output token;
- 22 tool calls;
- 330.887 seconds of recorded agent duration.

The no-baseline prompt was narrowed: baseline absence remains a recorded accepted
limitation, but cannot by itself produce `revise`; validation may block only on a
concrete unresolved contradiction or ambiguity in source, requirement, or change
artifacts. The formal `r4` validation then returned `allow` and explicitly stated
that it found no concrete blocker.

## Standard full-baseline result reconstruction

The full-baseline `r3` continued after its sibling returned the invalid validation
failure and completed proposal, delta-spec, tasks, validation, implementation,
review, finalization, `done`, archive, and metrics-summary. The surrounding
`Promise.all` cancellation prevented the wrapper from writing its top-level
result file. No candidate evidence was missing.

`result.json` was reconstructed and explicitly marked
`reconstructedFromFrozenEvidence` using:

- all stage JSON and Codex JSONL logs;
- `.matspec-cli/metrics.jsonl` and `logs/metrics-summary.json`;
- baseline-generation token evidence;
- final repository diff and archive;
- independent fresh Go tests and oracle comparison.

The E2E time of 817.604 seconds is reconstructed from the first frozen oracle
evidence timestamp to the final metrics-summary write. It is less exact than a
wrapper-measured wall clock and is labelled accordingly.

## Final verification

Both new Standard cells independently passed:

- exact normalized `binder.go` diff equality with the hidden oracle;
- `go test -count=1 ./...`;
- `git diff --check`;
- one-commit and zero-remote checks;
- validation `allow`, review approval, done, and archive existence;
- command-history audit with no external-network command observed.

All campaign `auth.json` copies were deleted after execution.
