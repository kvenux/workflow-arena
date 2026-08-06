# Existing bat input-rendering safety contract

This document freezes behavior present at the task baseline around ANSI stripping, terminal-safe metadata, and rendering-mode precedence. It does not define a new content-sanitization mode or algorithm.

## ANSI stripping and preprocessing

- REQ-BAT-BASE-001: `StripAnsiMode` has Never, Always, and Auto variants and defaults to Never. The CLI accepts the corresponding `--strip-ansi` values, and the public `PrettyPrinter::strip_ansi` builder passes the selected mode into rendering.
- REQ-BAT-BASE-002: ANSI stripping uses the virtual-screen escape-sequence iterator and copies only text spans. Multiple control sequences can be removed without altering intervening ordinary Unicode text.
- REQ-BAT-BASE-003: Always strips escape sequences during interactive rendering. Auto strips them for detected non-plain-text syntax but preserves them for plain text. `--show-all`/nonprintable display disables stripping so the user's explicit visibility request wins.
- REQ-BAT-BASE-004: Escape removal occurs before syntax highlighting and before later line layout. Existing tab expansion, overstrike handling, wrapping, highlighting, and line selection keep their established order.

## Existing terminal-safety behavior

- REQ-BAT-BASE-005: File/path metadata written by bat is passed through the existing terminal-safe metadata helper. Ordinary Unicode and tab survive; C0, DEL, and C1 controls are rendered inert for diagnostics, headers, syntax errors, and terminal titles.
- REQ-BAT-BASE-006: The nonprintable display path has distinct caret and Unicode notation behavior. It preserves its existing treatment of spaces, tabs, line feeds, other ASCII controls, DEL, invalid UTF-8 bytes, and printable Unicode.
- REQ-BAT-BASE-007: Raw content ANSI stripping and filename/metadata escaping are separate responsibilities. Changing content processing must not weaken the already protected metadata paths.

## Rendering modes and API compatibility

- REQ-BAT-BASE-008: Loop-through/cat mode is selected from interactivity, color, decoration, wrapping, line-range, highlighting, diff, binary, tab, and related options. Fast-path output must remain behaviorally consistent with interactive output for features that require preprocessing.
- REQ-BAT-BASE-009: PrettyPrinter defaults, fluent builder methods, caller-supplied writer behavior, and public re-exports remain compatible. A default caller that does not request additional processing retains baseline output.
- REQ-BAT-BASE-010: CRLF, line feed, form feed, tab, ordinary Unicode, invalid byte handling, and binary detection each have established downstream meaning; preprocessing must not accidentally normalize them into a different rendering mode.
- REQ-BAT-BASE-011: CLI option definitions, config construction, long help, README documentation, generated shell completions, integration coverage, and changelog entries are maintained as one public surface.
- REQ-BAT-BASE-012: Existing `--strip-ansi` users retain Never/Always/Auto semantics, including Auto's plain-text carve-out and `--show-all` precedence.

## Baseline evidence index

Modes and helpers live in `src/preprocessor.rs`; precedence and per-line processing live in `src/printer.rs`; configuration and the public builder live in `src/config.rs` and `src/pretty_printer.rs`. CLI wiring is in `src/bin/bat`, and virtual-screen parsing is in `src/vscreen.rs`. These anchors freeze existing behavior without specifying the requested extension.
