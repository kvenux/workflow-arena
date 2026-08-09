# Current-state design baseline: `pytest-addini-type-expressions`

## Direct answer

The current design is a two-phase configuration system with a deliberately
late, type-dependent interpretation step:

```text
plugin/conftest pytest_addoption
        │
        ▼
Parser._inidict[name] = (help, legacy string tag, default)

config file / -o
        │
        ▼
ConfigValue(value, origin, mode) in Config._inicfg
        │
        ▼
Config.getini(name) → alias/precedence/cache → _getini_ini or _getini_toml
        │
        ▼
typed value, generated default, or conversion/validation error

the same Parser._inidict metadata
        │
        ▼
pytest --help → "name (type): help"
```

The registration record currently stores a legacy string tag, not a parsed
type expression. Raw source loading preserves enough information to choose
between text-oriented INI semantics and native TOML semantics, but it does
not interpret the registered `type`. Interpretation belongs to `Config` at
`getini()` time.

This is the architecture at commit
`ef052d0bc481af97afb3fbd2aae24d8abce08604`; it is a design map for the later
delta and contains no candidate implementation.

## Components and ownership

### Public registration surface: `Parser`

`Parser` is implemented in
[`src/_pytest/config/argparsing.py`](../../source/src/_pytest/config/argparsing.py:31)
and exported from `pytest`. Its constructor initializes:

- `_inidict: dict[str, tuple[str, str, Any]]`, the option metadata store;
- `_ini_aliases: dict[str, str]`, the alias-to-canonical map; and
- the command-line parser and option groups.

`Parser.addini()` writes one tuple to `_inidict`, normalizes `None` to
`"string"`, supplies a generated default when the sentinel `NOTSET` is used,
and then registers aliases ([`argparsing.py`](../../source/src/_pytest/config/argparsing.py:187)).
The type annotation and runtime assertion are coupled to the legacy string-tag
model. There is no separate schema object or normalized representation for a
registered type.

`get_ini_default_for_type()` is a small tag-to-default function. It is called
only when registration receives `NOTSET`; explicit defaults are not passed
through it ([`argparsing.py`](../../source/src/_pytest/config/argparsing.py:270)).

### Raw configuration loading: `findpaths`

[`src/_pytest/config/findpaths.py`](../../source/src/_pytest/config/findpaths.py:46)
is responsible for locating and parsing supported files. It does not need to
know which option names are registered. It returns a `ConfigDict` of
`ConfigValue` objects:

```python
ConfigValue(
    value=raw_value,
    origin="file" | "override",
    mode="ini" | "toml",
)
```

The separation is important:

- `mode="toml"` means native TOML scalars/lists remain available for strict
  runtime validation;
- `mode="ini"` means text-oriented semantics are retained for old INI files
  and the compatibility `ini_options` table; and
- `origin` lets `Config` give a command-line override precedence over a file,
  independently of file format.

`[tool.pytest.ini_options]` stringifies scalar TOML values but keeps lists as
  lists ([`findpaths.py`](../../source/src/_pytest/config/findpaths.py:128)).
`parse_override_ini()` always constructs a string-valued `ConfigValue` in INI
mode ([`findpaths.py`](../../source/src/_pytest/config/findpaths.py:261)).

### Configuration lifecycle: `Config`

`Config` creates a `Parser`, initializes the INI cache and raw configuration,
and invokes the historic `pytest_addoption` hook during construction
([`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1104)).
During `Config.parse()` it first parses enough command-line state to find the
root/config file and apply initial overrides, then registers core options and
uses `getini("addopts")`; it loads additional plugins, parses again for their
options, and finally performs normal command-line parsing
([`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1546)).

The option declaration may therefore happen before or after raw configuration
loading. Raw values remain in `_inicfg` until an option declaration and a
subsequent `getini()` call supply the interpretation metadata.

### Retrieval and interpretation: `Config.getini`

`getini()` is the public retrieval entry point. It resolves aliases and caches
the result under the canonical name. `_getini()` then:

1. looks up `(description, type, default)` in `_inidict`;
2. gathers raw values under the canonical name and aliases;
3. selects override origin before file origin, then canonical spelling before
   aliases; and
4. dispatches by `ConfigValue.mode`.

This logic is in
[`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1710) and
[`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1756).

The two dispatchers have different responsibilities:

| Dispatcher | Input assumption | Current responsibility |
| --- | --- | --- |
| `_getini_ini` | `str` or list-shaped INI compatibility value | Split paths/args/lines and parse bool/int/float text; return string values directly. |
| `_getini_toml` | Native TOML object | Validate exact scalar/list shapes, with the explicit `bool`-is-not-`int` rule and native error context. |

The current implementation branches directly on `type == "..."` in both
dispatchers. Unknown type values fall into `_getini_unknown_type()`, whose
normal error is a `ValueError` naming the option, type, and value
([`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1748)).

### Help rendering

The help plugin configures pytest and writes command-line help, then iterates
the same `_inidict` in registration order. It builds `f"{name} ({type}):"`
and wraps the registered description
([`src/_pytest/helpconfig.py`](../../source/src/_pytest/helpconfig.py:180)).
Help therefore consumes the stored registration representation directly; it
does not ask `Config` to parse or explain a type.

### Documentation and static typing

The API reference uses `autoclass:: pytest.Parser()` with `:members:`, so the
`addini` docstring is the primary API description
([`doc/en/reference/reference.rst`](../../source/doc/en/reference/reference.rst:1040)).
The configuration guide documents source formats, including the difference
between native `[tool.pytest]` and compatibility
`[tool.pytest.ini_options]`
([`doc/en/reference/customize.rst`](../../source/doc/en/reference/customize.rst:18)).

`pytest` exposes `Parser` from its public package namespace, and the package
declares `py.typed` package data ([`src/pytest/__init__.py`](../../source/src/pytest/__init__.py:23);
[`pyproject.toml`](../../source/pyproject.toml:94)). The current static API
contract is the `Literal` of string tags in `Parser.addini`; the focused
typing-check file does not currently exercise it
([`argparsing.py`](../../source/src/_pytest/config/argparsing.py:187);
[`testing/typing_checks.py`](../../source/testing/typing_checks.py:1)).

## State and invariants

The current system relies on these invariants:

1. Every known option has one metadata tuple in `_inidict`; aliases point to
   that option but do not create another tuple.
2. Every raw value in `_inicfg` carries one loader mode. A `-o` value is always
   mode `ini`, even if it replaces a native TOML file value.
3. `Config.getini()` caches successful results under the canonical name. The
   cache is cleared when addopts contributes additional overrides
   ([`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1601)).
4. A missing raw value returns the stored default unchanged. Generated
   defaults are created once, at registration.
5. Native TOML validation rejects wrong scalar/list shapes instead of applying
   the text conversions used by INI mode.
6. Unknown configuration keys are a separate concern from unknown registered
   types: the former are diagnosed during config-option validation, while the
   latter reach `_getini_unknown_type()` if retrieval dispatches to them.
7. Help output and retrieval both depend on the same `_inidict` record, so any
   richer future registration representation would have at least two current
   consumers.

## Current behavior by event sequence

### Registration

1. A plugin or conftest implements `pytest_addoption`.
2. It calls `parser.addini(name, help, type, default, aliases)`.
3. The finite string-tag assertion runs.
4. `None` becomes `"string"`; `NOTSET` becomes a tag-specific default.
5. The tuple is stored and aliases are validated/recorded.

Built-in plugins use this same surface for bools, lists, paths, strings, and
defaults; core registration also adds `addopts`, `minversion`, `pythonpath`,
and `required_plugins` during parsing
([`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1581)).

### File or override discovery

1. `determine_setup()` locates one supported configuration source according to
   pytest's precedence rules.
2. `load_config_dict_from_file()` creates raw `ConfigValue` records.
3. `parse_override_ini()` creates override records from `name=value` strings.
4. The override map updates the raw config map, so the same key's override is
   selected by origin during retrieval.

### Retrieval

1. The caller invokes `config.getini(name)`.
2. Alias resolution and cache lookup happen first.
3. Missing registration raises `ValueError`; missing raw value returns the
   registered default.
4. A selected raw value is converted/validated according to its mode and
   legacy tag.
5. A successful result is cached for later calls.

### Help

1. `--help` causes configuration and option registration to complete.
2. `showhelp()` iterates `_inidict`.
3. The stored tag is inserted into the display label without semantic
   formatting.
4. The registered description is wrapped to terminal width.

## Existing fault boundaries

The current errors occur at distinct layers:

| Layer | Example current failure | Error shape |
| --- | --- | --- |
| Registration | unsupported `type` object | `AssertionError` from the tag-membership assertion. |
| Registration/help | `help=None` | `TypeError` while rendering help. |
| Lookup | undeclared option | `ValueError("unknown configuration value: ...")`. |
| INI conversion | invalid bool/int/float text | `ValueError` from `_strtobool`, `int`, or `float`; some non-string compatibility values get a `TypeError`. |
| Native TOML validation | wrong scalar/list type | `TypeError` containing source path, option, expected type, actual type, and value. |
| Unknown raw keys | loaded key has no registration | warning or `UsageError` at late config validation, controlled by strict config. |

The error boundaries explain why a later type-expression change is not only a
signature edit: registration, both conversion dispatchers, default creation,
help formatting, and focused tests all observe the current string-tag
representation.

## Task-conditioned change map (future work only)

The frozen task identifies the following current-state seams for a later
delta. This section records where the current design would be observed; it
does not choose an implementation or assert post-change semantics.

| Requested delta concern | Current seam that observes it | Baseline constraint to preserve |
| --- | --- | --- |
| Public scalar/`Literal`/union typing | `Parser.addini` annotation and public `Parser` export | All current string tag annotations and runtime behavior remain valid. |
| Expression admissibility | Registration assertion and `_inidict` storage | Existing tag registration remains accepted. |
| Default rules | `get_ini_default_for_type()` and missing-value branch in `_getini()` | Existing generated defaults and explicit `None` behavior are documented current behavior. |
| Native TOML values | `_getini_toml()` | Native mode currently validates rather than text-coerces. |
| INI and `ini_options` values | `_getini_ini()` plus loader stringification | Existing string-tag parsing and list behavior remain backward compatible. |
| `-o` overrides | `parse_override_ini()` and origin precedence | Overrides remain text/INI-mode inputs and win over file values. |
| Useful invalid-value diagnostics | `_getini_ini()` / `_getini_toml()` error branches | Existing path/name/type context should not regress. |
| Help rendering | `showhelp()`'s raw f-string type label | Existing help labels for string tags stay readable. |
| Documentation and typing checks | `addini` docstring, API reference, `testing/typing_checks.py` | Public API docs and shipped typing metadata remain synchronized. |
| Normal changelog entry | `changelog/` towncrier fragment convention | A feature fragment is the repository's normal user-facing release path. |

The task specifically calls for success and failure coverage across source
modes, defaults, unsupported expressions, invalid values, and help. The
baseline does not imply the exact legal expression grammar, union conversion
order, coercion policy, default synthesis for a union, or error wording; those
must be established by the later delta rather than reverse-engineered into
this current-state document.

## Verification boundary

This baseline was prepared by static inspection of the requested local source
checkout. It does not run candidate tests, modify the source checkout, create
test fixtures, or claim that the frozen task is implemented. For a later
authorized candidate, the relevant existing verification entry points are
`testing/test_config.py`, `testing/test_helpconfig.py`, the repository's mypy
configuration, and the API/configuration documentation build. The only files
created by this bootstrap are this `design.md` and the companion `spec.md` in
the staging directory.
