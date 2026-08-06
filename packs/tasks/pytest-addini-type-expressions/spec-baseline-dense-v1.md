# Existing `Parser.addini` behavior contract

This document freezes the configuration-registration and retrieval behavior that already exists at the task baseline. It is limited to the seams touched by the requested change and does not define the semantics or implementation of any new type-expression forms.

## Registration and defaults

- REQ-PYTEST-BASE-001: `Parser.addini` accepts the legacy tags `string`, `paths`, `pathlist`, `args`, `linelist`, `bool`, `int`, and `float`; omitting the tag is equivalent to `string`.
- REQ-PYTEST-BASE-002: When no explicit default is supplied, list-like tags default to a fresh empty list value, `bool` to `False`, `int` to `0`, `float` to `0.0`, and `string` to an empty string. An explicitly supplied default, including `None`, is preserved.
- REQ-PYTEST-BASE-003: Registration stores the help text, normalized legacy tag, and default under the canonical name. An alias cannot collide with an existing canonical option or an already registered alias.

## Lookup, aliases, and precedence

- REQ-PYTEST-BASE-004: `getini(name)` resolves aliases to their canonical option and caches the retrieved value under that canonical name. An unregistered name raises `ValueError` identifying the unknown configuration value.
- REQ-PYTEST-BASE-005: Retrieval considers the canonical key and its aliases. A command-line override outranks file configuration; at the same origin, the canonical key outranks an alias.
- REQ-PYTEST-BASE-006: `-o/--override-ini` is always a string-backed source, including when the selected configuration file uses native TOML. It therefore follows INI-style coercion and list splitting.

## Source-mode conversion

- REQ-PYTEST-BASE-007: String-backed INI sources coerce according to the registered legacy tag: shell splitting for `paths` and `args`, non-empty trimmed lines for `linelist`, standard boolean parsing, and numeric parsing for `int` and `float`. Relative paths resolve from the config file, or from the invocation directory when no config file exists.
- REQ-PYTEST-BASE-008: `tool.pytest.ini_options` is string-backed compatibility configuration even though it is stored in TOML. It follows the same coercion path as INI rather than native TOML validation.
- REQ-PYTEST-BASE-009: Native `[tool.pytest]` values retain TOML runtime types and are validated rather than broadly string-coerced. Booleans are not accepted as integers or floats; a float option accepts a TOML integer or float; list-like options require lists of strings; paths are then resolved relative to the config file.
- REQ-PYTEST-BASE-010: Retrieval failures identify the option, expected legacy type, received value or runtime type, and—where relevant—the config path or invalid list-item index.

## Help and public compatibility

- REQ-PYTEST-BASE-011: `pytest --help` lists each registered canonical option in registration order as `name (type):`, followed by its wrapped help text. A long type label moves help to the next indented line; empty help remains valid; `None` help raises `TypeError`.
- REQ-PYTEST-BASE-012: Existing plugin calls using legacy string tags, aliases, explicit defaults, all supported configuration-file modes, and repeated cached retrieval must retain their behavior.

## Baseline evidence index

Registration and default behavior live in `src/_pytest/config/argparsing.py`. Alias selection, cache behavior, INI conversion, and native TOML validation live in `src/_pytest/config/__init__.py`. Help formatting lives in `src/_pytest/helpconfig.py`. Existing coverage is concentrated in `testing/test_config.py` and `testing/test_helpconfig.py`. These anchors bound compatibility work; they do not prescribe the implementation of the requested extension.
