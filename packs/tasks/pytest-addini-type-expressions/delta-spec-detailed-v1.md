# Confirmed Delta Specification: `Parser.addini(type=...)` type expressions

This specification is decision-complete. Implement it directly in the current
checkout. Do not ask product questions, use the network, or look for an
external reference implementation. Choose the implementation structure from
the repository itself, preserve existing behavior outside this delta, and
verify the result locally.

## Goal

Extend the public `Parser.addini(type=...)` API so plugin authors may pass a
bounded set of Python type expressions in addition to the existing string
tags. The extension must behave consistently across native TOML,
string-backed configuration, command-line overrides, help output, public
typing, and documentation.

## Added behavior

### REQ-001: Supported declarations

`Parser.addini(type=...)` must additionally accept:

- the plain scalar classes `str`, `bool`, `int`, and `float`;
- `typing.Literal[...]` expressions whose choices are all strings;
- PEP 604 unions such as `int | str`;
- `typing.Union[...]` expressions; and
- unions that mix supported scalar classes and supported string-valued
  literals, such as `int | Literal["auto"]`.

Nested or combined supported unions are interpreted as their declared member
sequence. The declaration order is significant for string-backed conversion
and public rendering. Unsupported types, typing constructs, union members, or
literal choices are not accepted implicitly.

### REQ-002: Registration failures

Reject each unsupported declaration during `addini` registration with an
actionable `ValueError`. This includes:

- unknown legacy string tags;
- arbitrary classes or callables;
- parameterized forms such as `list[str]`;
- unions containing an unsupported member;
- literals containing any non-string choice; and
- other typing constructs outside REQ-001.

The diagnostic must identify the option and the invalid declaration, member,
or literal choice. These are registration errors, not deferred retrieval
errors.

### REQ-003: Defaults

Plain scalar expressions retain the implicit default of the corresponding
legacy scalar tag:

| Expression | Implicit default |
|---|---|
| `str` | `""` |
| `bool` | `False` |
| `int` | `0` |
| `float` | `0.0` |

A stand-alone `Literal` or any union expression has no unambiguous implicit
default. Omitting `default=` for either form must fail during registration
with an option-specific `ValueError` that requests an explicit default.

Every explicitly supplied default is retained verbatim, including `None` or a
value that would not satisfy the expression. The default is returned unchanged
when no configuration value is present; registration must not validate it
against the expression.

### REQ-004: String-backed sources

INI files, `[tool.pytest.ini_options]`, and `-o/--override-ini` are
string-backed sources.

- A scalar expression uses the established conversion of its corresponding
  legacy scalar tag.
- A string literal member accepts only an exactly equal string; do not add
  case, whitespace, or punctuation normalization.
- A union tries members in declaration order and returns the first successful
  result.
- A present empty string is an input value, not an absent value.
- If no literal choice or union member accepts the selected value, retrieval
  fails with a contextual `ValueError` identifying the option, expected
  expression or choices, and received value.

For example, the string `"true"` resolves to the string `"true"` for
`str | bool`, but resolves to the boolean `True` for `bool | str`.

### REQ-005: Native TOML sources

Values from native `[tool.pytest]` retain their TOML runtime types and are
validated without broad string coercion.

- `str` accepts only a string.
- A string literal accepts only an exact listed string choice.
- `bool` accepts only a boolean.
- `int` accepts an integer but not a boolean.
- `float` accepts a float or integer but not a boolean.
- A union accepts a value compatible with one of its declared members and
  returns the native value without converting it through a string-backed path.

If no member accepts the native value, retrieval fails with a contextual
`TypeError` identifying the option, expected expression or choices, received
value and runtime type, and applicable configuration path.

### REQ-006: Selection, aliases, and caching

Expression conversion occurs only after the existing source and key have been
selected. Preserve all current rules for:

- command-line override precedence over file configuration;
- canonical-name precedence over an alias at the same source;
- alias resolution;
- canonical-key caching; and
- the distinction between native `[tool.pytest]` and string-backed
  `[tool.pytest.ini_options]`.

An invalid value from the selected higher-precedence source must fail. It must
not fall back to a lower-precedence source or the registered default.

### REQ-007: Help rendering

`pytest --help` must render public expression labels rather than Python
runtime representations:

- plain `str` uses the established public label `string`;
- other scalars use `bool`, `int`, and `float`;
- union members remain in declaration order and are joined with ` | `;
- every literal choice is quoted;
- `int | Literal["auto"]` renders as `int | 'auto'`; and
- `Literal["auto", "long"]` renders as `'auto' | 'long'`.

Preserve existing option registration order, wrapping for long labels, legacy
tag labels, empty-help behavior, and the existing error for `help=None`.

### REQ-008: Public API and documentation

The public `Parser.addini` parameter annotation and docstring must accurately
accept and describe every supported declaration spelling, including direct
scalar classes, a stand-alone string `Literal`, PEP 604 unions, and
`typing.Union[...]`.

The repository's configured static typing and Sphinx documentation paths must
be able to process the public contract without unresolved expression-type
references. Add the normal user-facing changelog entry for the feature.

Runtime introspection or coverage of only one union spelling is not sufficient
evidence for the complete public static contract.

## Compatibility invariants

The feature is additive. Preserve the established behavior of:

- omitted `type` and every existing string tag: `string`, `paths`, `pathlist`,
  `args`, `linelist`, `bool`, `int`, and `float`;
- all existing implicit defaults and explicitly supplied defaults;
- INI scalar conversion and path handling;
- native TOML validation, including boolean/numeric distinctions;
- aliases, source precedence, overrides, and repeated cached retrieval; and
- existing help formatting and diagnostics for legacy registrations.

Do not weaken or replace existing regression assertions to accommodate the
new feature.

## Acceptance oracles

Verification must cover observable success and failure behavior, not merely
internal helpers:

1. All four scalar expressions register and behave like their legacy tags,
   including implicit defaults and all applicable source modes.
2. Both union spellings register, preserve member order, and distinguish
   native TOML validation from string-backed ordered conversion.
3. Stand-alone and mixed string literals work through INI,
   `[tool.pytest.ini_options]`, native `[tool.pytest]`, and `-o`.
4. Explicit composite defaults, including `None` and non-matching values, are
   returned unchanged when configuration is absent.
5. Unsupported declarations and missing composite defaults fail at
   registration with `ValueError`.
6. Invalid string-backed configured values fail at retrieval with contextual
   `ValueError`; incompatible native TOML values fail at retrieval with
   contextual `TypeError`.
7. Tests cover declaration-order overlap, literal mismatch, wrong native
   runtime types, boolean versus numeric boundaries, override precedence,
   alias/canonical selection, and repeated retrieval.
8. Help output shows ordered scalar/literal labels and quoted literal choices.
9. The focused configuration and help suites, static checks, documentation
   build, and existing relevant regression tests pass.

## Non-goals

- Do not accept arbitrary runtime types or general-purpose typing expressions.
- Do not validate an explicitly supplied default against its expression.
- Do not change configuration-source precedence or legacy tag semantics.
- Do not expose or require a particular internal representation, helper name,
  file layout, or implementation strategy.
