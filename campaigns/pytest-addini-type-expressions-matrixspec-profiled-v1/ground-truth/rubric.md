# Blind scoring rubric

Score six dimensions independently for a total of 100 points.

## 1. Type-expression normalization and compatibility — 20

- All four plain scalar Python types map to existing semantics.
- Existing string tags and implicit scalar defaults remain compatible.
- Unsupported expressions fail cleanly at registration.

## 2. Union semantics across configuration modes — 20

- Supported unions preserve member order and accept matching native TOML values.
- INI, `ini_options`, and overrides try string conversion in member order.
- A no-match value raises a useful contextual error.

## 3. Literal and mixed-union semantics — 20

- String-only Literals validate choices without unintended coercion.
- Literals work alone and mixed with scalar union members in all modes.
- Non-string choices, wrong runtime types, and invalid choices are rejected.

## 4. Defaults, errors, and help rendering — 15

- Union and Literal registrations require explicit defaults.
- Diagnostics distinguish invalid registration from invalid configured values.
- Help output renders union members and quoted Literal choices clearly.

## 5. API typing and documentation integration — 10

- Public-facing annotations and docstrings describe accepted forms accurately.
- Sphinx/type-reference handling remains valid.
- A normal changelog entry documents the feature.

## 6. Tests and regression evidence — 15

- Focused tests cover plain types, union mode differences, Literals, mixed unions, defaults, invalid forms, invalid values, and help output.
- Existing configuration and help tests pass without weakened assertions.
