# Blind scoring rubric

Score six dimensions independently for a total of 100 points.

## 1. CLI, configuration, and API integration — 15

- The three modes parse correctly, default to `never`, and flow through runtime configuration.
- Sanitizing implies stripping at the same effective mode.
- The public `PrettyPrinter` API exposes the behavior without breaking existing callers.

## 2. Terminal escape-sequence handling — 25

- CSI, OSC, single-character ESC, and DCS/SOS/PM/APC bodies are removed.
- Equivalent 7-bit and 8-bit C1 forms and terminators work.
- Truncated sequences are consumed safely rather than leaked as text.

## 3. Unsafe control and Unicode substitution — 20

- Unsafe C0/C1 controls, DEL, SO/SI, and bare CR become `U+FFFD`.
- Bidi, isolate, zero-width, and BOM formatting characters are replaced.
- Replacement is precise and does not leave terminal-active bytes behind.

## 4. Preservation, modes, and regression behavior — 15

- CRLF, tab, LF, FF, printable text, and normal Unicode remain intact.
- `auto`, `always`, show-nonprintable precedence, and cat-mode behavior are coherent.
- Existing `--strip-ansi` behavior remains compatible.

## 5. User-facing integration — 10

- Help and README explain the security boundary and modes accurately.
- Bash, Fish, Zsh, and PowerShell completions expose the option.
- A normal changelog entry records the feature.

## 6. Tests and regression evidence — 15

- Unit tests exercise parsers, substitutions, preservation, and false-positive UTF-8 cases.
- CLI tests cover security payloads, mode plumbing, CRLF, and ordinary Unicode.
- Relevant offline Rust tests pass without weakened assertions.
