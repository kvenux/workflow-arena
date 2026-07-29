# Sanitize untrusted terminal input

Add a `--sanitize=<when>` option to `bat` for safely displaying untrusted
content. It accepts `auto`, `always`, and `never`, defaults to `never`, and
implies `--strip-ansi` with the same effective mode.

Sanitizing must remove terminal escape sequences, including 7-bit and 8-bit
forms, and replace terminal-active control bytes and Unicode text-spoofing
formatting characters with `U+FFFD`. Preserve ordinary Unicode, tabs, line
feeds, form feeds, and CRLF sequences. A bare carriage return is unsafe and
must be replaced.

Integrate the behavior through the CLI, configuration, preprocessing,
interactive printing, and public `PrettyPrinter` API. Preserve the existing
`--strip-ansi` behavior, the `auto` plain-text carve-out, `--show-all` handling,
and loop-through/cat-mode behavior. Update long help, README documentation,
shell completions, focused unit and integration tests, and the changelog.

Run the relevant Rust tests locally without weakening existing coverage.
