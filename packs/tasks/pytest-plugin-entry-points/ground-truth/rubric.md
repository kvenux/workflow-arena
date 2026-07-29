# Blind scoring rubric

Score six dimensions independently for a total of 100 points.

## 1. Both explicit plugin sources support entry points — 25

- `PYTEST_PLUGINS` resolves a matching installed `pytest11` entry-point name.
- `pytest_plugins` resolves the same form, including its existing recursive processing.
- Both paths actually register the loaded plugin.

## 2. Module fallback and compatibility — 15

- Existing importable module names continue to work.
- No-match entry-point lookup falls back to normal import with compatible errors.
- Invalid specifications, blocked plugins, and already-registered plugins do not regress.

## 3. Distribution metadata and reporting — 20

- Entry-point loading retains distribution metadata.
- The terminal plugin header can report the plugin name and version.
- Trace/config reporting remains consistent with `-p` behavior.

## 4. Startup, autoload, and rewrite behavior — 15

- Explicit entry-point loading works with automatic loading disabled.
- It avoids a redundant assertion-rewrite import path.
- Loading order and duplicate-registration behavior remain coherent.

## 5. Documentation and changelog integration — 10

- Environment-variable, global-variable, and plugin-loading documentation are updated.
- The repository's normal version-change/changelog conventions are followed.

## 6. Tests and regression evidence — 15

- Focused tests cover both explicit sources.
- Tests verify distribution/header reporting rather than only registration.
- Existing configuration and plugin-manager tests pass without weakening assertions.
