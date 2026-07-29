# Hidden product contract

1. `--sanitize` accepts `auto`, `always`, and `never`; its default is `never`.
   A non-`never` sanitize mode implies the corresponding `--strip-ansi` mode,
   while existing explicit strip-only behavior remains compatible.
2. Sanitization strips CSI and OSC sequences, single-character ESC sequences,
   and DCS/SOS/PM/APC string bodies. Both 7-bit ESC forms and the 8-bit C1
   introducers/terminator are handled, including truncated string bodies.
3. Remaining unsafe C0 controls, DEL, SO/SI, and non-introducer C1 controls are
   replaced with exactly one `U+FFFD` per unsafe character. Bare CR is replaced.
4. CRLF, tab, LF, FF, printable ASCII, and ordinary Unicode pass unchanged.
   UTF-8 characters sharing lead bytes with filtered code points are not
   corrupted.
5. Unicode U+200B..U+200D, U+202A..U+202E, U+2066..U+2069, and U+FEFF are
   replaced with `U+FFFD` to prevent zero-width and bidirectional spoofing.
6. `always` sanitizes every applicable input. `auto` keeps the existing
   plain-text carve-out. Explicit nonprintable rendering takes precedence, and
   loop-through/cat mode retains its established behavior.
7. The mode is wired through CLI parsing, runtime configuration, the
   preprocessing/printing pipeline, and the public `PrettyPrinter` builder.
8. Long help, README, Bash/Fish/Zsh/PowerShell completions, changelog, focused
   unit tests, and CLI integration tests describe and protect the behavior.
