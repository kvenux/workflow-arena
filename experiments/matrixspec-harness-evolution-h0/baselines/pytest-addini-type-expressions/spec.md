# MatrixSpec baseline: `pytest-addini-type-expressions`

## Direct answer

At the pinned checkout (`ef052d0bc481af97afb3fbd2aae24d8abce08604`),
`pytest.Parser.addini(type=...)` accepts `None` or one of eight string tags:
`string`, `paths`, `pathlist`, `args`, `linelist`, `bool`, `int`, and `float`.
It does not accept Python scalar classes, `Literal[...]`, or unions. The
public `pytest.Parser` name is already exported, but its `addini` annotation
describes only those string tags.

Configuration values are registered as `(help, type, default)` metadata and
are converted when `Config.getini()` is called. The conversion path is chosen
by the source mode: native TOML values are validated without string
coercion, while ordinary INI values, `[tool.pytest.ini_options]`, and `-o`
overrides use the string-based INI path. The help renderer prints the stored
type text verbatim, so the current output can describe only the existing
string tags.

This document is a baseline of that current system, not an implementation of
the frozen task. No candidate behavior, approval, or post-change result is
assumed.

## Baseline identity and scope

- Task ID: `pytest-addini-type-expressions`
- Pinned source: [`source/`](../../source/)
- Pinned commit: `ef052d0bc481af97afb3fbd2aae24d8abce08604`
- Baseline scope: the configuration registration, loading, conversion,
  defaulting, help, public typing, documentation, and test surfaces relevant
  to `Parser.addini(type=...)`.
- Excluded: implementation, candidate execution, network access, and changes
  to the pinned source checkout.

Evidence links below point to the pinned checkout and include source line
numbers as of the pinned commit.

## Current public contract

`Parser` is publicly imported as `pytest.Parser` and included in
`pytest.__all__` ([`src/pytest/__init__.py`](../../source/src/pytest/__init__.py:23),
[`src/pytest/__init__.py`](../../source/src/pytest/__init__.py:100)). Its
`addini` signature is:

```python
addini(
    name: str,
    help: str,
    type: Literal[
        "string", "paths", "pathlist", "args", "linelist", "bool", "int", "float"
    ] | None = None,
    default: Any = NOTSET,
    *,
    aliases: Sequence[str] = (),
) -> None
```

The signature and its docstring are in
[`src/_pytest/config/argparsing.py`](../../source/src/_pytest/config/argparsing.py:187).
`None` is normalized to the legacy `"string"` tag. Registration asserts that
the value is in the finite tag set; an unsupported runtime value therefore
fails at registration with an `AssertionError`, rather than a typed or
user-oriented configuration error ([`argparsing.py`](../../source/src/_pytest/config/argparsing.py:242)).

The currently supported tags mean:

| Tag | Current result or interpretation |
| --- | --- |
| `string` (also the result of `type=None`) | A string value in INI mode; a native TOML string is required. |
| `bool` | INI text is parsed with pytest's truth spellings; native TOML requires `bool`. |
| `int` | INI text is passed to `int()`; native TOML requires an `int` but excludes `bool`. |
| `float` | INI text is passed to `float()`; native TOML accepts `float` or non-boolean `int` and returns the value without converting an integer to `float`. |
| `args` | Shell-split INI text or a list of strings; native TOML requires a list of strings. |
| `linelist` | Non-empty trimmed INI lines or a list of strings; native TOML requires a list of strings. |
| `paths` | Shell-split/list strings resolved relative to the config file (or invocation directory without one) into `pathlib.Path` values. |
| `pathlist` | A legacy accepted tag documented as a list of `py.path` values; the `legacypath` plugin supplies its INI conversion by monkeypatching `_getini_unknown_type`, while the native-TOML dispatcher has no `pathlist` branch ([`legacypath.py`](../../source/src/_pytest/legacypath.py:387)). |

The tag descriptions, path rules, and version notes are part of the
`addini` docstring ([`argparsing.py`](../../source/src/_pytest/config/argparsing.py:199)).
The `default` is stored as supplied. There is no registration-time validation
that an explicit default matches its tag. If `default` is omitted, the helper
uses `[]` for list tags, `False` for `bool`, `0` for `int`, `0.0` for `float`,
and `""` otherwise ([`argparsing.py`](../../source/src/_pytest/config/argparsing.py:270)).
An explicit `None` remains a valid default and is returned when no configured
value exists ([`Config.getini` documentation](../../source/src/_pytest/config/__init__.py:1710);
existing coverage in [`test_config.py`](../../source/testing/test_config.py:1131)).

Aliases are registration metadata, not separate types. The canonical name and
aliases share one `(help, type, default)` record; an alias is resolved before
the cache lookup, and registration rejects collisions
([`argparsing.py`](../../source/src/_pytest/config/argparsing.py:258);
[`Config.getini`](../../source/src/_pytest/config/__init__.py:1740)).

## Configuration-source matrix

The loader wraps each raw value in `ConfigValue(value, origin, mode)`. The
`mode` is the authority for selecting conversion, while `origin` participates
in precedence. The definitions and loader are in
[`src/_pytest/config/findpaths.py`](../../source/src/_pytest/config/findpaths.py:22).

| Input surface | Loader result before `getini()` | Current conversion path |
| --- | --- | --- |
| `pytest.ini` / `.pytest.ini` `[pytest]` | `origin="file"`, `mode="ini"`; values are strings from `iniconfig` | `_getini_ini`; text is interpreted according to the registered string tag. |
| `tox.ini` `[pytest]` | `origin="file"`, `mode="ini"` | Same INI path. |
| `setup.cfg` `[tool:pytest]` | `origin="file"`, `mode="ini"` | Same INI path. A plain `[pytest]` section is rejected for `setup.cfg`. |
| `pyproject.toml` `[tool.pytest.ini_options]` | `origin="file"`, `mode="ini"`; scalar TOML values are stringified, lists are retained | Same INI path. This is the backwards-compatible string-based format. |
| `pyproject.toml` `[tool.pytest]` | `origin="file"`, `mode="toml"`; native TOML values are retained | `_getini_toml`; types are checked rather than parsed from text. |
| `pytest.toml` / `.pytest.toml` `[pytest]` | `origin="file"`, `mode="toml"`; native TOML values are retained | `_getini_toml`. |
| `-o name=value` / `--override-ini name=value` | `origin="override"`, `mode="ini"`; `value` is always a string | `_getini_ini`, even when a file supplied native TOML values. |
| No configured value | No `ConfigValue` candidate | Stored default is returned unchanged. |

The source-mode rules are implemented in
[`load_config_dict_from_file`](../../source/src/_pytest/config/findpaths.py:58)
and `parse_override_ini` ([`findpaths.py`](../../source/src/_pytest/config/findpaths.py:261)).
`pyproject.toml` cannot use both native `[tool.pytest]` options and
`[tool.pytest.ini_options]` at the same time; the loader raises `UsageError`
([`findpaths.py`](../../source/src/_pytest/config/findpaths.py:128)).

## Current retrieval and precedence behavior

`Config.getini(name)` resolves an alias to its canonical name, caches by that
canonical name, and delegates to `_getini()` on a cache miss
([`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1710)).
`_getini()` collects a canonical-file value and any alias-file values, then
selects in this order:

1. an override wins over a file value; and
2. the canonical spelling wins over an alias when origins are equal.

The selected `ConfigValue` then chooses `_getini_ini()` or `_getini_toml()`
([`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1756)).
Overrides are merged during setup and any overrides introduced by `addopts`
clear the INI cache ([`Config.parse`](../../source/src/_pytest/config/__init__.py:1564)).

The current conversion behavior is intentionally asymmetric:

- INI mode treats `bool` as a truth-word parser accepting `y`, `yes`, `t`,
  `true`, `on`, `1`, and the corresponding false spellings; invalid text
  raises `ValueError` ([`_strtobool`](../../source/src/_pytest/config/__init__.py:2137)).
- INI `int` and `float` require a string and call the corresponding Python
  constructor. A non-string list from the INI-mode TOML compatibility path
  produces a `TypeError` before conversion ([`_getini_ini`](../../source/src/_pytest/config/__init__.py:1793)).
- Native TOML `bool`, `int`, `float`, and `string` validate the native object.
  `int` excludes `bool`; `float` accepts both non-boolean integers and floats;
  list tags validate both the outer list and each item
  ([`_getini_toml`](../../source/src/_pytest/config/__init__.py:1854)).
- Native TOML validation errors include the config-file path, option name,
  expected type, actual type, and value. Existing tests exercise rejected
  scalar and list values ([`test_config.py`](../../source/testing/test_config.py:2968)).
- Unknown registered names raise `ValueError` from `getini()`. Unknown keys
  found in the loaded configuration are collected separately and warned or
  failed during late configuration validation according to strict settings
  ([`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1496)).

## Current default-value matrix

| Registration | No file/override value | Current note |
| --- | --- | --- |
| `type=None` or `type="string"`, no default | `""` | `None` is normalized to `"string"`. |
| `type="bool"`, no default | `False` | Native and INI configured values still follow their separate validation paths. |
| `type="int"`, no default | `0` | The helper supports this even though the focused helper test's parameter list does not include `int`. |
| `type="float"`, no default | `0.0` | Same helper behavior. |
| `type` in `args`, `linelist`, `paths`, `pathlist` | `[]` | The default is an empty list. |
| Any tag with `default=None` | `None` | Explicit `None` bypasses generated defaults. |
| Any tag with another explicit default | That object | It is returned unchanged when no source value exists; current registration does not type-check it. |

This is the current rule set, including its lack of a type-expression or
union-specific default policy. The historical rationale for the current
scalar/list defaults and explicit `None` behavior is recorded in the
changelog ([`doc/en/changelog.rst`](../../source/doc/en/changelog.rst:2235)).

## Help, documentation, and typing surfaces

`pytest --help` calls `showhelp()` after configuration. For every registered
INI option it prints `name (type):`, using the exact stored `type` object in an
f-string, followed by the help text. A `help=None` value reaches this renderer
and raises `TypeError`; this is an existing tested behavior
([`helpconfig.py`](../../source/src/_pytest/helpconfig.py:180);
[`test_helpconfig.py`](../../source/testing/test_helpconfig.py:52)).
There is no formatter for structured type expressions: the current renderer
has only the generic `str(type)` representation
([`helpconfig.py`](../../source/src/_pytest/helpconfig.py:196)).

The public API reference exposes `pytest.Parser` with all members and obtains
the `addini` documentation from its docstring
([`reference.rst`](../../source/doc/en/reference/reference.rst:1040)). The
configuration guide documents the file formats and distinguishes native
`[tool.pytest]` from string-based `[tool.pytest.ini_options]`
([`customize.rst`](../../source/doc/en/reference/customize.rst:18)). It does
not describe Python type expressions for `addini`.

The package ships `py.typed` data, and the repository checks `src`, `testing`,
and `scripts` with mypy at Python 3.10; pyright is configured in basic mode
([`pyproject.toml`](../../source/pyproject.toml:94);
[`pyproject.toml`](../../source/pyproject.toml:586)). The focused typing file
currently checks unrelated public API typing and contains no `Parser.addini`
type-expression cases ([`testing/typing_checks.py`](../../source/testing/typing_checks.py:1)).
The current `addini` annotation's `Literal` was recently extended with the
string tags `"int"` and `"float"`, but that was a typing-only correction, not
runtime support for Python type expressions
([`doc/en/changelog.rst`](../../source/doc/en/changelog.rst:814)).

## Existing focused coverage

The current tests establish these baseline behaviors:

- `None`, omitted `type`, and `"string"` all retrieve INI text as a string
  ([`test_config.py`](../../source/testing/test_config.py:863)).
- `args`, `linelist`, and `paths` are covered for ordinary INI files and
  `[tool.pytest.ini_options]` ([`test_config.py`](../../source/testing/test_config.py:888),
  [`test_config.py`](../../source/testing/test_config.py:928),
  [`test_config.py`](../../source/testing/test_config.py:964)).
- INI text conversion for bool/int/float, default fallback, and invalid
  `tool.pytest.ini_options` values are covered
  ([`test_config.py`](../../source/testing/test_config.py:993),
  [`test_config.py`](../../source/testing/test_config.py:1015),
  [`test_config.py`](../../source/testing/test_config.py:1052)).
- Native TOML success cases, native-vs-INI mode conflict, `-o` list parsing,
  and strict native TOML type failures are covered
  ([`test_config.py`](../../source/testing/test_config.py:2893)).
- Help output currently checks the `bool` tag label and the failure for a
  `None` help string ([`test_helpconfig.py`](../../source/testing/test_helpconfig.py:52)).
- Alias resolution, alias/file/override precedence, and typed legacy tags are
  covered in the configuration API tests
  ([`test_config.py`](../../source/testing/test_config.py:1177),
  [`test_config.py`](../../source/testing/test_config.py:1282)).

There is no baseline coverage for Python scalar classes, `typing.Literal`
values, unions, mixed unions, expression validation, expression-specific
defaults, or help rendering for an expression. Those are future-delta
surfaces, not current behavior.

## Frozen-task delta boundary

The later candidate workflow is conditioned by the frozen request to add:

- plain `str`, `bool`, `int`, and `float` expressions;
- unions of supported scalar types;
- string-valued `Literal` expressions and mixed scalar/`Literal` unions;
- backward-compatible handling of every current string tag;
- coherent behavior across native TOML, string-based INI,
  `[tool.pytest.ini_options]`, and `-o`;
- explicit, unambiguous default rules and useful errors for unsupported
  expressions and invalid values;
- public typing and documentation updates, focused success/failure coverage,
  help rendering, and a normal changelog fragment.

None of those requested additions is represented as an existing capability in
this baseline. In particular, this baseline must not be read as choosing the
future representation, coercion rules, union precedence, default policy, or
error wording.

## Boundary and verification

Confirmed from the pinned local source:

- the source checkout is at the requested commit and was inspected locally;
- the current API, source modes, precedence, defaults, help rendering, public
  docs, typing configuration, and relevant tests are described above;
- no source implementation or candidate test execution is part of this
  baseline.

Not established by this baseline:

- any future type-expression semantics;
- behavior after a candidate patch;
- human approval or release acceptance;
- runtime behavior from a different pytest commit or environment.

The minimal later verification path, after an explicitly authorized delta,
would be the focused configuration/help tests, the typing checks, and the
documentation/changelog checks. This baseline itself is intentionally
documentation-only.
