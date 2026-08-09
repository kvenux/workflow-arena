# MatrixSpec design baseline: `bat-sanitize`

## 直接答案

The pinned checkout is a layered Rust application/library. Content enters as bytes, is read into newline-delimited buffers, and then takes one of two printer paths selected by `Config::loop_through`:

```text
CLI/config/env arguments
        |
        v
  clap ArgMatches  ->  App::config  ->  Config
        |                               |
        |                               v
        +------------------------> Controller
                                        |
                         +--------------+--------------+
                         |                             |
                 loop_through = true          loop_through = false
                         |                             |
                         v                             v
                   SimplePrinter              InteractivePrinter
                         |                             |
               raw/show-all output        decode -> strip/overstrike ->
                                           highlight -> render/wrap
```

The main design fact for the later delta is that `--strip-ansi` is currently a renderer-side decision, while the requested task is a security property of untrusted content. The two concerns must be reconciled without collapsing the existing plain-text carve-out, `--show-all` behavior, or cat-mode behavior.

This document records ownership, data flow, contracts, and change seams. It does not choose or implement the future sanitizer.

## Baseline identity and source boundaries

The source checkout is `/private/tmp/matrixspec-p4-bat-exclusive.W7E5L0/source` at `971f9679dafac7fb9246c2f8a43118873a446b3a`. Source files are authoritative for implementation behavior; `doc/long-help.txt`, completion templates, and README text are tracked presentation surfaces; generated completion output is derived by the build script. The frozen task in `request.md` is the requested future delta, not evidence that any requested behavior already exists.

## Component ownership

### 1. Argument declaration and help generation

`src/bin/bat/clap_app.rs` owns the Clap command graph and the help text generated from it. `build_app` registers the positional `FILE` argument, content/display flags, paging, styles, and the current `--strip-ansi` option ([`clap_app.rs`](../../source/src/bin/bat/clap_app.rs:28); [`clap_app.rs`](../../source/src/bin/bat/clap_app.rs:470)). The option parser uses fixed string value sets rather than a shared Rust enum at the Clap boundary.

`App::new` asks `build_app` for help text and feeds the rendered result back through `Controller` for the normal output styling ([`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:136)). This makes the Clap declaration and the checked-in help snapshots coupled: a future CLI option affects runtime help, `doc/long-help.txt`, and help snapshot tests.

### 2. Argument sources and precedence

`App::matches` has special branches for cache, `--no-config`, version, diagnostics, and help. The normal path collects either `BAT_OPTS` or system/user config arguments, appends the selected environment-variable arguments, places the executable name first, then appends actual CLI arguments ([`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:204); [`app.rs`](../../source/src/bin/bat/app.rs:232)). Clap’s override behavior resolves repeated options after this ordering.

The generic config reader trims blank lines, ignores comment lines, and parses each line with `shell_words` ([`src/bin/bat/config.rs`](../../source/src/bin/bat/config.rs:137)). It can therefore carry any valid Clap option, including the current strip option, even though there is no dedicated `BAT_STRIP_ANSI` mapping. The generated config is documentation/example text only; it does not create a separate schema ([`config.rs`](../../source/src/bin/bat/config.rs:62)).

### 3. Effective `Config`

`App::config` converts match values into the library’s `Config` structure. The relevant fields are `show_nonprintable`, `loop_through`, `tab_width`, `colored_output`, `paging_mode`, `style_components`, `strip_ansi`, and the syntax-selection fields ([`src/config.rs`](../../source/src/config.rs:37); [`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:374)). `Config::strip_ansi` is the only current state field for input ANSI removal ([`src/config.rs`](../../source/src/config.rs:111)).

`loop_through` is not simply a “plain style” flag. It is derived from terminal interactivity and explicit requests for color, decorations, forced colorization, or CLI line numbers ([`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:440)). This distinction is why a future content transform cannot assume that every `--plain` invocation uses the same printer path.

### 4. Input and preprocessing boundary

`Input::open` resolves stdin, ordinary files, or custom readers and constructs `InputReader`; it also uses the existing terminal-string sanitizer for filesystem error messages ([`src/input.rs`](../../source/src/input.rs:190)). With the optional `lessopen` feature, an external preprocessor can replace the file/stdin stream before `InputReader` sees it ([`src/lessopen.rs`](../../source/src/lessopen.rs:124)). That feature is an input-source transformation, not a terminal safety transform.

`InputReader` reads and buffers the first line for content inspection and syntax detection, then supplies original line buffers to the controller ([`src/input.rs`](../../source/src/input.rs:252)). Newline splitting is LF-based, so CRLF and bare CR are observable in the line buffer. The controller performs range buffering and calls the selected `Printer` without first normalizing content ([`src/controller.rs`](../../source/src/controller.rs:252)).

`src/preprocessor.rs` currently contains independent helpers:

| Helper | Responsibility | Current output contract |
|---|---|---|
| `expand_tabs` | Expand tabs while preserving parsed ANSI chunks | Spaces plus copied escape chunks |
| `replace_nonprintable` | Render `--show-all` notation | Markers/caret forms, with LF retained after its marker |
| `strip_ansi` | Remove parsed ANSI/VT chunks | Text chunks only |
| `sanitize_for_terminal` | Protect strings printed as metadata | Caret or literal escaped Unicode spelling |
| `strip_overstrike` | Remove man/help backspace overstrikes | Visible text after backspace processing |

The helper boundaries are visible in [`src/preprocessor.rs`](../../source/src/preprocessor.rs:8) through [`preprocessor.rs`](../../source/src/preprocessor.rs:181). None is currently a complete implementation of the frozen task’s content sanitizer.

### 5. ANSI parsing and rendering

`EscapeSequenceOffsetsIterator` works on UTF-8 `str` character indices and identifies sequence starts only when the next character is 7-bit `ESC` ([`src/vscreen.rs`](../../source/src/vscreen.rs:349); [`vscreen.rs`](../../source/src/vscreen.rs:542)). It has typed offset variants for CSI, OSC, and NF sequences plus an `Unknown` fallback ([`src/vscreen.rs`](../../source/src/vscreen.rs:286)). `EscapeSequenceIterator` maps these offsets to chunks whose raw text can be passed through or removed ([`src/vscreen.rs`](../../source/src/vscreen.rs:574)).

This parser is shared by tab expansion and the interactive renderer. It is not a byte-oriented security scanner and does not identify 8-bit C1 introducers as escape starts. The current `strip_ansi` helper simply copies `Text` ranges from it ([`src/preprocessor.rs`](../../source/src/preprocessor.rs:139)).

### 6. Printer selection and behavior

The controller creates `SimplePrinter` in loop-through mode and `InteractivePrinter` otherwise ([`src/controller.rs`](../../source/src/controller.rs:192)). Both implement the internal `Printer` trait, which receives already-separated line buffers and is also responsible for headers, footers, and snip markers ([`src/printer.rs`](../../source/src/printer.rs:43)).

`SimplePrinter` is intentionally small and cat-like. It performs squeeze-blank accounting, then either writes the line buffer unchanged or formats it with `replace_nonprintable`; it has no access to `InteractivePrinter::strip_ansi` ([`src/printer.rs`](../../source/src/printer.rs:103); [`printer.rs`](../../source/src/printer.rs:135)). Its I/O writer branch can preserve arbitrary bytes, whereas the formatting-writer branch requires UTF-8.

`InteractivePrinter::new` creates decorations, decides whether a syntax highlighter is needed, identifies plain text and overstrike syntaxes, and computes one boolean `strip_ansi` from the mode and `show_nonprintable` ([`src/printer.rs`](../../source/src/printer.rs:200); [`printer.rs`](../../source/src/printer.rs:313)). `print_line` then decodes content, optionally removes overstrikes and ANSI before highlighting, and renders highlighted regions ([`src/printer.rs`](../../source/src/printer.rs:635)).

The renderer has separate no-wrap and wrap loops, but both iterate `EscapeSequenceIterator` regions and pass non-text chunks through while updating `AnsiStyle` ([`src/printer.rs`](../../source/src/printer.rs:743); [`printer.rs`](../../source/src/printer.rs:797)). A future content transform must account for both loops or operate before they diverge.

### 7. Public library API

The public façade is `PrettyPrinter`, which owns inputs, `Config`, highlighting assets, style selections, and terminal width ([`src/pretty_printer.rs`](../../source/src/pretty_printer.rs:38)). Its `strip_ansi` builder stores the current mode; its `print_with_writer` materializes style/line-range state and delegates to `Controller` ([`src/pretty_printer.rs`](../../source/src/pretty_printer.rs:186); [`pretty_printer.rs`](../../source/src/pretty_printer.rs:288)).

The crate root re-exports `PrettyPrinter`, `StripAnsiMode`, and `sanitize_for_terminal`, while the internal preprocessor and printer modules remain private or crate-visible ([`src/lib.rs`](../../source/src/lib.rs:46)). This creates two different compatibility surfaces:

- public fluent configuration through `PrettyPrinter`;
- lower-level public `Config`/`Controller` use for advanced callers, with `Config` fields directly visible.

The frozen task explicitly names the public `PrettyPrinter` API, so a later design must update the fluent surface and preserve the existing `strip_ansi` method semantics.

### 8. Metadata and terminal side channels

Headers, binary warnings, file-open errors, and terminal titles can contain user-controlled names. The current code sanitizes those strings with `sanitize_for_terminal` ([`src/printer.rs`](../../source/src/printer.rs:483); [`src/bin/bat/main.rs`](../../source/src/bin/bat/main.rs:265)). This is a separate side-channel boundary from file content sent to a pager or stdout and should remain conceptually distinct in a delta.

### 9. Documentation and completion generation

The checked-in README is the user-facing narrative. It currently describes `--show-all`, cat-like piping, configuration files, and `--strip-ansi=auto` troubleshooting, but has no `--sanitize` section ([`README.md`](../../source/README.md:36); [`README.md`](../../source/README.md:748); [`README.md`](../../source/README.md:837)).

The help snapshots and man-page template are separate tracked artifacts. The four completion templates are rendered by `build/application.rs` into `OUT_DIR` and embedded with compile-time environment variables ([`src/bin/bat/completions.rs`](../../source/src/bin/bat/completions.rs:1); [`build/application.rs`](../../source/build/application.rs:40)). Therefore an option change has a source-of-truth sequence: Clap declaration, checked-in help/manual text, completion templates, then generated build output.

## Current state transitions and invariants

### Mode selection

```text
stdout interactive or explicit styling request
        | yes                         | no
        v                             v
InteractivePrinter              SimplePrinter
```

The “explicit styling request” exceptions are color always, decorations always, forced colorization, and a CLI line-number flag ([`src/bin/bat/app.rs`](../../source/src/bin/bat/app.rs:440)). A configuration-file style alone does not appear in that expression, so current cat behavior depends on the effective output context and these explicit flags.

### Strip decision inside interactive mode

```text
show_nonprintable? --yes--> do not strip ANSI
        |
        no
        |
  StripAnsiMode::Always --> strip
  StripAnsiMode::Auto + Plain Text --> keep input ANSI
  StripAnsiMode::Auto + other syntax --> strip
  StripAnsiMode::Never --> keep input ANSI
```

This is an existing behavioral contract, not a proposed sanitizer design. It is covered by the integration tests at [`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:3704).

### Output-side ANSI versus input-side ANSI

Input ANSI is optionally removed before syntax highlighting. ANSI emitted by `bat` for syntax colors, decorations, and active style state is generated later and remains output behavior. When input ANSI is retained, it is parsed and passed through by the interactive renderer; existing tests assert this for SGR and hyperlinks ([`tests/integration_tests.rs`](../../source/tests/integration_tests.rs:2966)). A future sanitize mode must not accidentally strip `bat`’s own renderer output or confuse it with input chunks.

## Later delta seams and verification obligations

The frozen task names the following seams. This baseline records their current owners without claiming a selected implementation:

| Requested area | Current seam | Baseline verification target for a later Candidate |
|---|---|---|
| CLI | `clap_app.rs` option declarations and `App::config` mapping | Accepted values/default/help and interactions with existing strip option |
| Configuration | Generic config parser plus `Config` fields; selected env mapping | Config-file propagation, precedence, and any explicitly introduced environment setting |
| Preprocessing | `preprocessor.rs`, `vscreen.rs`, line-buffer boundary | 7-bit/8-bit escape coverage, terminal controls, replacement policy, Unicode preservation, CR/LF rules |
| Interactive printing | `InteractivePrinter::new` and both `print_line` loops | Sanitization before highlighting/wrapping and no leakage through chunk passthrough |
| Cat mode | `SimplePrinter` and `loop_through` selection | Explicit compatibility tests for requested sanitize behavior versus existing raw cat behavior |
| `--show-all` | `replace_nonprintable` branch and constructor override | Existing notation and strip override remain stable unless frozen task says otherwise |
| Public API | `PrettyPrinter` fluent methods and root re-exports | Library callers can opt into the same effective behavior as the CLI |
| Documentation | README, long help, manual, changelog | User-facing semantics agree with implementation and snapshots |
| Shell completion | Bash/Fish/Zsh/PowerShell templates | Option and all values are offered in every supported shell |
| Tests | preprocessor/vscreen unit tests, integration tests, help snapshots | Focused security matrix plus regression coverage, with existing assertions retained |

A key architectural risk is placing a transform only in `InteractivePrinter`: that would preserve current `--strip-ansi` scope but leave content safety dependent on terminal interactivity. A second risk is reusing `sanitize_for_terminal` as-is: its caret/literal-escape output is intentionally different from the frozen `U+FFFD` content contract. These are constraints for the later delta, not changes made here.

## 边界与验证

Confirmed: the component ownership, call graph, line-buffer boundary, printer split, strip decision table, ANSI parser entry point, metadata sanitizer call sites, documentation generation path, and current test locations are all present in the pinned checkout. No network lookup or source modification was used.

Not confirmed by execution: runtime behavior on a live pager or terminal, platform-specific terminal interpretation, performance of any future scanner, and the final sanitizer algorithm. No Rust tests were run because this request is baseline bootstrap rather than Candidate execution and permits exactly two output files in the staging directory.

