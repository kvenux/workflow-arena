# Existing pytest plugin-loading behavior contract

This document freezes behavior present at the task baseline around explicit plugin specifications and installed distributions. It does not prescribe how additional specification sources should resolve entry-point names.

## Plugin specifications

- REQ-PYPLUGIN-BASE-001: `PYTEST_PLUGINS` accepts an empty value or a comma-separated string. The `pytest_plugins` global accepts a sequence or string; a module object is ignored to avoid treating an unrelated submodule as a declaration. Other shapes raise a usage error.
- REQ-PYPLUGIN-BASE-002: Both sources are normalized to an ordered list and imported one specification at a time. Existing importable module names remain valid and retain their order.
- REQ-PYPLUGIN-BASE-003: A blocked or already registered plugin is not imported again. Built-in short names are mapped to their `_pytest` module while retaining historic registration names.
- REQ-PYPLUGIN-BASE-004: Modules are marked for assertion rewriting before import. Import failures identify the requested plugin; a plugin that raises pytest's skip exception is recorded as skipped instead of registered.

## Entry points and distribution identity

- REQ-PYPLUGIN-BASE-005: The `-p` command-line path calls plugin import with entry-point consideration enabled. It can therefore resolve a `pytest11` entry-point name before falling back to module import.
- REQ-PYPLUGIN-BASE-006: Normal third-party autoload enumerates the `pytest11` entry-point group unless autoload is disabled. Explicit plugin processing still occurs under the established disable-autoload behavior.
- REQ-PYPLUGIN-BASE-007: Loading through the plugin manager's setuptools-entry-point path registers both the plugin object and its distribution association. Repeated loading does not duplicate an already registered plugin.
- REQ-PYPLUGIN-BASE-008: Distribution association is observable through `list_plugin_distinfo`. Required-plugin checks, verbose version output, the terminal header, and trace/configuration reporting depend on that association.

## Compatibility and failure behavior

- REQ-PYPLUGIN-BASE-009: `-p no:<name>` continues to block the requested name and its `pytest_`-prefixed counterpart, while essential plugins and conftest blocking retain their existing errors.
- REQ-PYPLUGIN-BASE-010: A specification that is not a matching installed entry point must retain the established import-module fallback and error semantics.
- REQ-PYPLUGIN-BASE-011: Explicitly loaded plugins participate in hooks, option registration, assertion rewriting, and duplicate checks exactly once regardless of their valid loading route.
- REQ-PYPLUGIN-BASE-012: Existing environment/global module specifications, command-line `-p` behavior, disabled autoload, terminal plugin headers, and `--traceconfig` output remain compatible.

## Baseline evidence index

Specification normalization, `consider_env`, `consider_module`, `consider_pluginarg`, and `import_plugin` live in `src/_pytest/config/__init__.py`. Distribution-aware display is consumed by `src/_pytest/terminal.py` and `src/_pytest/helpconfig.py`. Coverage is concentrated in `testing/test_config.py` and `testing/test_pluginmanager.py`. These are compatibility anchors, not a design for the requested extension.
