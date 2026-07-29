# OpenSpec evaluation summary

- Mean blind-judge score: **81.2/100** (three runs, two blind judges per run).
- Source: `Fission-AI/OpenSpec` v1.6.0, pinned commit `19d41714c8b790488732687443713e406ef5aeef`.
- Treatment used the official Codex core path: `openspec-propose` then `openspec-apply-change`.

| Run | Blind label | Judge scores | Mean | Wall time | Operator decisions | Candidate session tokens | Credits | Diff |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| os-r3 | Candidate-M | 81, 83 | 82 | 29.1 min | 0 | 8298320 | 74.627162 | +278/-3 |
| os-r1 | Candidate-N | 81, 83 | 82 | 35 min | 0 | 10261967 | 90.899862 | +228/-10 |
| os-r2 | Candidate-O | 80, 79 | 79.5 | 33.7 min | 0 | 6877862 | 65.406538 | +283/-3 |
