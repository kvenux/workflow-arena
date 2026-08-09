# MatrixSpec baseline: `bat-sanitize`

## 直接答案

This is a current-state baseline for the frozen task “Sanitize untrusted terminal input”. It describes the pinned checkout at commit `971f9679dafac7fb9246c2f8a43118873a446b3a` under `/private/tmp/matrixspec-p4-bat-exclusive.W7E5L0/source`. It is not a Candidate result and contains no implementation of `--sanitize`.

The current system has three related but distinct pieces:

1. `--strip-ansi={auto,always,never}` already exists, defaults to `never`, and is represented by the public `StripAnsiMode` enum. Its behavior is limited to the interactive printer and its automatic mode preserves ANSI in detected/plain text.
2. `sanitize_for_terminal` already exists, but only for metadata-output boundaries such as filenames, error messages, and the terminal title. It escapes controls as caret notation or a literal `\\u{...}` form; it does not sanitize input content and does not replace unsafe characters with `U+FFFD`.
3. Piped/cat-mode output uses `SimplePrinter`, which writes input bytes directly unless `--show-all` is active. Existing tests explicitly lock in that `--strip-ansi` does not affect this path.

The requested task is therefore a cross-cutting delta, not an extension of one already-complete sanitizer. The current source has no `--sanitize` CLI argument, configuration field, public `PrettyPrinter` method, documentation entry, completion entry, changelog entry, or focused test for that option.

### Baseline identity and authority

| Item | Baseline value |
|---|---|
| Task ID | `bat-sanitize` |
| Frozen task | `request.md` in the staging directory |
| Source of truth | The pinned checkout, not generated docs or test snapshots |
| Pinned commit | `971f9679dafac7fb9246c2f8a43118873a446b3a` |
| Checkout status | Clean at inspection time |
| Candidate execution | Not performed |
| Files written by this bootstrap | `spec.md` and `design.md` only |

## Current command-line contract

The application builds its Clap command in [`src/bin/bat/clap_app.rs`](../../source/src/bin/bat/clap_app.rs:21). The existing ANSI option is declared at [`clap_app.rs`](../../source/src/bin/bat/clap_app.rs:470):

| Existing input | Current value |
|---|---|
| `--strip-ansi` values | `auto`, `always`, `never` |
| Default | `never` |
| Long-help meaning | Strip ANSI escape sequences from input; `auto` removes them unless the syntax is plain text |
| Short-help meaning | “Strip colors from the input” |
| `--sanitize` | Not registered; there is no accepted value or default |

`--show-all` is declared as an alias pair (`-A`, `--show-all`, alias `--show-nonprintable`) and conflicts with an explicit language selection in [`clap_app.rs`](../../source/src/bin/bat/clap_app.rs:51). It becomes `Config::show_nonprintable` and, when no language is supplied, selects the `show-nonprintable` syntax in [`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:374).

### Configuration and precedence

The config file is a list of command-line arguments. System and user config files are read and concatenated; `BAT_OPTS`, when present, replaces config-file argument input; selected environment variables are then appended; actual CLI arguments are appended last. This ordering is implemented in [`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:204) and [`app.rs`](../../source/src/bin/bat/app.rs:232).

The selected environment-variable mapping currently covers tabs, width, themes, pager, paging, and style, but not `strip-ansi` or any sanitize setting in [`src/bin/bat/config.rs`](../../source/src/bin/bat/config.rs:153). A `--strip-ansi` line can still be supplied through the generic config-file argument format. The generated example config contains no strip or sanitize setting ([`config.rs`](../../source/src/bin/bat/config.rs:62)).

During configuration construction, the CLI string is mapped to `StripAnsiMode::{Never,Always,Auto}` and stored in `Config::strip_ansi` ([`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:461); [`src/config.rs`](../../source/src/config.rs:111)). `Config` is public and derives `Default`; the default enum variant is `Never` ([`src/preprocessor.rs`](../../source/src/preprocessor.rs:210)).

## Observable content behavior before the change

### Input acquisition and line boundaries

`InputReader` reads the first buffer through `read_until(b'\\n')`, then reads subsequent buffers the same way unless unbuffered mode is selected ([`src/input.rs`](../../source/src/input.rs:265)). The line buffer therefore retains a `\\n` and any preceding `\\r`; a bare `\\r` is not normalized or rejected. UTF-16 input is detected and decoded by a separate path. Content type detection is based on the first line, with ZIP signatures treated as binary ([`input.rs`](../../source/src/input.rs:323)).

`Controller::print_file_ranges` buffers lines, preserves their original bytes until a printer receives them, and applies line-range selection before calling `Printer::print_line` ([`src/controller.rs`](../../source/src/controller.rs:252)). This is the last common content boundary before the two output paths diverge.

### Interactive output path

When `Config::loop_through` is false, [`Controller::print_input`](../../source/src/controller.rs:192) creates `InteractivePrinter`. Its constructor determines whether syntax matching is needed, detects whether the syntax is `Plain Text`, identifies manpage/command-help overstrike handling, and computes whether ANSI should be stripped ([`src/printer.rs`](../../source/src/printer.rs:268)).

The effective current strip decision is:

| Conditions | Current `InteractivePrinter::strip_ansi` |
|---|---|
| `show_nonprintable` is true | `false`, regardless of `StripAnsiMode` |
| `StripAnsiMode::Always` | `true` |
| `StripAnsiMode::Auto` and syntax is plain text | `false` |
| `StripAnsiMode::Auto` and syntax is not plain text | `true` |
| `StripAnsiMode::Never` | `false` |

This precedence is visible in [`src/printer.rs`](../../source/src/printer.rs:313). The plain-text carve-out is also documented in the public builder method ([`src/pretty_printer.rs`](../../source/src/pretty_printer.rs:186)) and in the README troubleshooting section ([`README.md`](../../source/README.md:837)).

For ordinary text, `InteractivePrinter::print_line` currently performs this sequence:

1. If `show_nonprintable` is enabled, call `replace_nonprintable` and skip the normal decode/strip path.
2. Otherwise classify binary/empty input, decode UTF-16 or lossily decode UTF-8, and remove a leading UTF-8 BOM on the first interactive line.
3. Remove overstrike formatting when the selected syntax is manpage or command help.
4. If the computed strip flag is true, call `strip_ansi` before syntax highlighting.
5. Highlight and render the result, passing remaining parsed ANSI chunks through to the output and maintaining ANSI style state.

The first four steps are in [`src/printer.rs`](../../source/src/printer.rs:643); ANSI chunks are passed through in both non-wrapping and wrapping render loops ([`printer.rs`](../../source/src/printer.rs:740)). This means “strip” is preprocessing for highlighting, while output ANSI generated by `bat` remains part of the renderer’s normal behavior.

### Piped/cat-mode output path

`App::config` sets `loop_through` true when stdout is non-interactive unless color, decorations, forced colorization, or a CLI line-number request requires the interactive path ([`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:440)). The controller then selects `SimplePrinter` ([`src/controller.rs`](../../source/src/controller.rs:192)).

`SimplePrinter` has no `strip_ansi` branch. With `show_nonprintable` disabled it writes `line_buffer` directly to an I/O writer, or requires valid UTF-8 for a formatting writer; with `show_nonprintable` enabled it calls `replace_nonprintable` ([`src/printer.rs`](../../source/src/printer.rs:135)). The existing integration test `strip_ansi_does_not_affect_simple_printer` verifies that `--strip-ansi=always` still emits `\\x1B[33m...` in this mode ([`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:3737)).

### Current non-printable rendering

`replace_nonprintable` is a display formatter used by `--show-all`, not a security sanitizer. It converts spaces to `·`, tabs to tab-stop markers, line feeds to a visible marker plus the original LF, C0 controls to caret or Unicode control pictures, DEL to `^?`/`␡`, and invalid UTF-8 bytes to `\\xNN` ([`src/preprocessor.rs`](../../source/src/preprocessor.rs:59)). In particular, a CR is rendered as `^M` or `␍` rather than preserved as an ordinary CR, and the function does not address Unicode text-spoofing format characters.

The normal non-`show-all` path preserves ordinary control bytes as content unless the existing ANSI parser recognizes them as part of a stripped sequence. Existing fixtures and tests demonstrate raw controls in `--binary=as-text`, visible control pictures in `--show-all`, and raw backspace overstrikes in plain text ([`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:2728); [`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:2757); [`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:2787)).

### Existing escape-sequence handling

`strip_ansi` removes every non-`Text` item produced by `EscapeSequenceOffsetsIterator` ([`src/preprocessor.rs`](../../source/src/preprocessor.rs:139)). The iterator stops text only at the 7-bit `ESC` character and recognizes `ESC` followed by CSI (`[`), OSC (`]`), or an NF sequence; otherwise it emits an unknown sequence ([`src/vscreen.rs`](../../source/src/vscreen.rs:388)). It does not treat 8-bit C1 introducers such as U+009B as sequence starts, because iteration dispatches only on `\\x1B` ([`vscreen.rs`](../../source/src/vscreen.rs:542)). Existing parser tests cover 7-bit CSI, OSC, NF, including BEL and ST terminators ([`src/vscreen.rs`](../../source/src/vscreen.rs:669)).

Thus the pinned baseline does not provide the frozen task’s required content sanitizer for 7-bit or 8-bit terminal escapes, terminal-active controls, bare CR, or Unicode spoofing-formatting characters. Those are target requirements, not current guarantees.

### Existing filename/string boundary sanitizer

`sanitize_for_terminal` is a separate public helper used when displaying paths and metadata. It fast-paths strings without C0, DEL, or C1 controls; tabs pass through; C0 and DEL become caret notation; C1 controls become a literal escaped Unicode spelling ([`src/preprocessor.rs`](../../source/src/preprocessor.rs:152)). The current call sites sanitize file-open errors and descriptions ([`src/input.rs`](../../source/src/input.rs:214)), header and binary warnings ([`src/printer.rs`](../../source/src/printer.rs:483)), and the terminal title ([`src/bin/bat/main.rs`](../../source/src/bin/bat/main.rs:265)). The current changelog records this filename/metadata protection separately ([`CHANGELOG.md`](../../source/CHANGELOG.md:24)).

No current call site applies this helper to input line content, and its output contract is not the frozen task’s `U+FFFD` replacement contract.

## Public library surface

`PrettyPrinter` is the documented primary library entry point ([`src/lib.rs`](../../source/src/lib.rs:1)). It stores a `Config`, defaults to colored interactive-style output, and sends consumed inputs through `Controller` from `print_with_writer` ([`src/pretty_printer.rs`](../../source/src/pretty_printer.rs:38); [`pretty_printer.rs`](../../source/src/pretty_printer.rs:281)).

The current public methods relevant to the task are:

| API | Current behavior |
|---|---|
| `PrettyPrinter::show_nonprintable(bool)` | Sets `Config::show_nonprintable` |
| `PrettyPrinter::strip_ansi(StripAnsiMode)` | Sets `Config::strip_ansi`; `Auto` retains the plain-text carve-out |
| `PrettyPrinter::input_*` | Supplies reader/file/stdin bytes without content sanitization |
| `PrettyPrinter::print[_with_writer]` | Runs the controller and printer selected by config |

`StripAnsiMode` and `sanitize_for_terminal` are re-exported from the crate root, but the internal preprocessor module and `InteractivePrinter` are not the public builder API ([`src/lib.rs`](../../source/src/lib.rs:46)). There is no public sanitize mode type or builder method at this commit.

## Existing documentation, generated surfaces, and tests

The current long help snapshot lists `--strip-ansi` but not `--sanitize` ([`doc/long-help.txt`](../../source/doc/long-help.txt:162)); the short help snapshot has neither option ([`doc/short-help.txt`](../../source/doc/short-help.txt:34)). The manual template also has a `--strip-ansi` section but no sanitize section ([`assets/manual/bat.1.in`](../../source/assets/manual/bat.1.in:222)).

Shell completion templates expose `--strip-ansi` with the shared `auto/never/always` value set in Bash ([`assets/completions/bat.bash.in`](../../source/assets/completions/bat.bash.in:131)), Fish ([`assets/completions/bat.fish.in`](../../source/assets/completions/bat.fish.in:223)), Zsh ([`assets/completions/bat.zsh.in`](../../source/assets/completions/bat.zsh.in:56)), and PowerShell ([`assets/completions/_bat.ps1.in`](../../source/assets/completions/_bat.ps1.in:103)). The build script renders these templates into generated files and exposes them to the binary ([`build/application.rs`](../../source/build/application.rs:40)); the generated files are not the source of truth.

Current focused coverage includes:

- unit tests for `strip_ansi`, overstrike removal, and the existing filename/string sanitizer ([`src/preprocessor.rs`](../../source/src/preprocessor.rs:262));
- parser unit tests for 7-bit ANSI/VT offsets and sequence variants ([`src/vscreen.rs`](../../source/src/vscreen.rs:653));
- integration tests for `strip-ansi` always/never/auto behavior, the plain-text carve-out, and `--show-all` override ([`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:3703));
- integration tests for `--show-all` notation, binary-as-text, loop-through output, overstrike behavior, and ANSI passthrough ([`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:2672); [`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:2966));
- help snapshot tests that compare runtime help with `doc/short-help.txt` and `doc/long-help.txt` ([`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:637)).

No tests were executed for this bootstrap. Running a Candidate test suite would generate build artifacts outside the two permitted output files and would conflate baseline capture with Candidate execution.

## Delta boundary recorded for the later workflow

The frozen task will need to add and verify a distinct content-sanitization mode while retaining the current `strip_ansi` contract. The observable compatibility boundary is:

| Area | Current behavior to preserve or explicitly change later |
|---|---|
| CLI | Preserve existing `--strip-ansi` parsing; add a separate option with `auto`, `always`, `never`, default `never` |
| Mode relationship | No current sanitize mode; later behavior must define the requested implication from sanitize to strip-ANSI without changing standalone strip behavior |
| `auto` | Existing strip auto mode leaves plain-text input’s ANSI intact |
| `--show-all` | Existing mode replaces controls with display notation and disables ANSI stripping in `InteractivePrinter` |
| Cat mode | Existing `SimplePrinter` is byte-preserving and ignores `strip_ansi`; later behavior must make its sanitizer interaction explicit without silently changing cat semantics |
| Content safety | Current content may carry terminal controls, 8-bit C1 forms, bare CR, and Unicode format characters; none are currently replaced with `U+FFFD` |
| Public API | `PrettyPrinter` is the supported integration point and currently exposes only `strip_ansi` for this family of behavior |
| Deliverables | CLI/help, config flow, preprocessing, both printer paths as applicable, public API, README, shell completions, focused unit/integration tests, and changelog |

## 边界与验证

Confirmed from the pinned source: the commit identity, the existing option and enum, config precedence, the two printer paths, current ANSI parser entry point, current filename sanitizer call sites, documentation/completion surfaces, and focused tests listed above. These are static source facts; no network or external repository state was used.

Not covered by this baseline: the implementation choices for the future sanitizer, the exact Unicode property table for spoofing characters, the final precedence when sanitize and strip options are both supplied, runtime pager behavior, platform-specific terminal behavior, and Candidate test results. Those belong to the later delta workflow and must be decided against the frozen task and then verified locally.
