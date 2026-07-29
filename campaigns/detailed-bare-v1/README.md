# Detailed bare arm v1

Three plugin-free `gpt-5.6-terra` / `high` runs from the same frozen CLI
baseline as `forced-bootstrap-v9`. The only intended candidate-facing change
from the original Without arm is that `candidate-prompt.md` exposes a detailed
behavioral contract in the initial prompt. The separate `task.md` remains
byte-identical to v9 for blind judging. Runs are `run-07` through `run-09` and
use no GT operator interaction.

This campaign remains separate so the completed and frozen 3+3 v9 sample is
not mutated. Its results are combined with v9 only in the final three-arm
analysis.

The campaign is complete. Start with
[`reports/three-arm-comparison.md`](reports/three-arm-comparison.md), then inspect
[`evaluation/anonymous-summary.json`](evaluation/anonymous-summary.json),
[`reports/metrics.json`](reports/metrics.json), and the raw [`runs/`](runs/)
evidence.
