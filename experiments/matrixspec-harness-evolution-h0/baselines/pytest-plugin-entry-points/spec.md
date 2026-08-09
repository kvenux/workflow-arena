# MatrixSpec baseline: pytest-plugin-entry-points

## Baseline identity

- Task: `pytest-plugin-entry-points`
- Pinned checkout: `../../source`
- Pinned commit: `f1211ba21d1df2f55cf2ba1523b9d7b6c6a9ef56`
- Snapshot: current system before the requested change
- Status: baseline bootstrap only. No source, test, documentation, or changelog
  files in the pinned checkout were changed or executed as a candidate.

The source checkout is clean at the pinned commit. `CHANGELOG.rst` is only a
pointer; new user-facing news fragments belong in the `changelog/` directory,
whose guidance defines `feature`, `improvement`, and related fragment types
([changelog/README.rst](../../source/changelog/README.rst:1)).

## Direct answer

At this commit, pytest has three distinct plugin-name paths:

1. `-p NAME` accepts an importable module name or a `pytest11` entry-point
   name, and the entry-point path keeps distribution metadata.
2. `PYTEST_PLUGINS` accepts comma-separated importable module names only.
3. A `pytest_plugins` global accepts a string or sequence of importable module
   names only; it is processed recursively as modules are registered.

Therefore an installed plugin whose entry-point name is not itself an
importable module is loadable with `-p`, but not by explicit `PYTEST_PLUGINS`
or `pytest_plugins` when entry-point autoloading is disabled. The requested
change is bounded to closing that gap while retaining direct-module behavior
and the entry-point distribution metadata used by reporting.

## Observable behavior matrix

| Surface | Accepted specification at baseline | Resolution path | Timing | Distribution metadata |
| --- | --- | --- | --- | --- |
| `-p NAME` | Module name, builtin alias, or `pytest11` entry-point name | `consider_pluginarg()` unblocks the name and calls `import_plugin(NAME, consider_entry_points=True)` | Early, during pre-parse | Retained when the entry-point loader succeeds |
| `PYTEST_PLUGINS` | Comma-separated strings | `consider_env()` → `_import_plugin_specs()` → `import_plugin(NAME)` | After `-p` handling and optional all-entry-point autoload | Not attached for a direct module import |
| `pytest_plugins` in a plugin or test module | String or sequence of strings | `consider_module()` → `_import_plugin_specs()` → `import_plugin(NAME)` | On module registration/import; recursively for loaded plugin modules | Not attached for a direct module import |
| Installed plugin autoload | All entries in group `pytest11` | `load_setuptools_entrypoints("pytest11")` | After command-line `-p`, before `PYTEST_PLUGINS` | Retained by the plugin-manager entry-point loader |
| Programmatic `pytest.main(..., plugins=[...])` string | String passed as an explicit plugin argument | `_prepareconfig()` routes strings through `consider_pluginarg()` | Before command-line parse | Same entry-point-aware path as `-p` |

The source of truth for the first three rows is
[`PytestPluginManager`](../../source/src/_pytest/config/__init__.py:460), especially
[`consider_pluginarg()`](../../source/src/_pytest/config/__init__.py:837),
[`consider_env()`](../../source/src/_pytest/config/__init__.py:872),
[`consider_module()`](../../source/src/_pytest/config/__init__.py:876), and
[`import_plugin()`](../../source/src/_pytest/config/__init__.py:887).

## Input normalization and compatibility

`_get_plugin_specs_as_list()` treats `None` and an empty string as no specs,
splits strings on commas, copies sequences, ignores a module object, and raises
`UsageError` for other types
([config/__init__.py](../../source/src/_pytest/config/__init__.py:930)). The
normalization contract is covered by
[`test_get_plugin_specs_as_list()`](../../source/testing/test_config.py:1893).

Direct module specifications remain compatible with these behaviors:

- Builtin aliases are rewritten to `_pytest.<name>` before import.
- Dotted module names are imported as given.
- A successfully imported module is registered under the requested name.
- Repeated loads are suppressed when the name is blocked or already registered.
- `pytest_plugins` is ignored when its value is a module object, avoiding the
  `pytest_plugins.py` child-module ambiguity.

The manager also recursively processes `pytest_plugins` when a module is
registered ([config/__init__.py](../../source/src/_pytest/config/__init__.py:560));
test-module imports explicitly call `consider_module()` after importing the
test module ([python.py](../../source/src/_pytest/python.py:571)).

## Startup and blocking semantics

`get_config()` creates a fresh `PytestPluginManager`, applies any early
`-p no:NAME` exclusions, and loads builtin plugins
([config/__init__.py](../../source/src/_pytest/config/__init__.py:351)). During
`Config.parse()`, pytest then:

1. marks assertion-rewrite candidates and configures `pythonpath`;
2. scans all command-line `-p` options;
3. autoloads all `pytest11` entries unless disabled by the flag or environment;
4. processes `PYTEST_PLUGINS`;
5. reparses options contributed by those plugins and validates required plugins;
6. loads initial conftest files.

The authoritative order is in
[`Config.parse()`](../../source/src/_pytest/config/__init__.py:1512), with the
entry-point autoload and environment calls at
[config/__init__.py](../../source/src/_pytest/config/__init__.py:1576).

`-p no:NAME` blocks `NAME` and, for an unprefixed name, `pytest_NAME`. A later
positive `-p NAME` unblocks both aliases before attempting the load. Environment
and `pytest_plugins` specifications do not perform that unblocking step, and
their call into `import_plugin()` is therefore also subject to existing blocked
or already-registered state ([config/__init__.py](../../source/src/_pytest/config/__init__.py:839)).

## Reporting and metadata contract

The pluggy entry-point loader is the metadata-owning path. Pytest requests
`pytest11` entry points for `-p` and for all-plugin autoload; the inherited
plugin-manager APIs expose the resulting `(plugin, distribution)` pairs through
`list_plugin_distinfo()`.

Those pairs are consumed by:

- the terminal header, which emits `plugins: distribution-version` and removes
  a leading `pytest-` for display
  ([terminal.py](../../source/src/_pytest/terminal.py:898));
- verbose version/debug reporting, including `--traceconfig`, which lists
  registered third-party distributions and then active plugin names and module
  locations ([helpconfig.py](../../source/src/_pytest/helpconfig.py:263));
- `required_plugins` validation, which matches required distributions against
  the metadata list ([config/__init__.py](../../source/src/_pytest/config/__init__.py:1466)).

The direct import branch calls `register(mod, modname)` itself and has no
distribution object to add to that metadata list
([config/__init__.py](../../source/src/_pytest/config/__init__.py:911)). This is
why an entry-point name resolved through the direct-import branch would not be
reporting-equivalent to the same name resolved through `-p`.

## Current acceptance boundary for the later delta

The frozen task describes the behavior that is intentionally absent from this
baseline:

- `PYTEST_PLUGINS=ENTRY_POINT_NAME` must resolve an installed `pytest11` entry
  point even when normal entry-point autoload is disabled.
- A `pytest_plugins` global naming `ENTRY_POINT_NAME` must do the same, in both
  its string and sequence forms, including recursive plugin loading.
- Existing importable module names, comma splitting, ordering, blocking, error
  handling, and deduplication must remain compatible.
- Entry-point-resolved plugins must remain visible through distribution-aware
  terminal-header and `--traceconfig` reporting.
- The later change must add focused configuration/plugin-manager tests, update
  user-facing plugin-loading documentation, and add a normal `changelog/`
  news fragment. Those are delta deliverables, not present in this snapshot.

## Baseline evidence map

| Concern | Current evidence |
| --- | --- |
| `-p` entry-point support and name-specific loader call | [config/__init__.py](../../source/src/_pytest/config/__init__.py:837), [usage.rst](../../source/doc/en/how-to/usage.rst:158) |
| Environment variable is documented and implemented as module import | [plugins.rst](../../source/doc/en/how-to/plugins.rst:186), [reference.rst](../../source/doc/en/reference/reference.rst:1229), [config/__init__.py](../../source/src/_pytest/config/__init__.py:872) |
| `pytest_plugins` string/sequence and recursive processing | [writing_plugins.rst](../../source/doc/en/how-to/writing_plugins.rst:237), [config/__init__.py](../../source/src/_pytest/config/__init__.py:876) |
| Existing manager tests for module/env behavior | [test_pluginmanager.py](../../source/testing/test_pluginmanager.py:286), [test_pluginmanager.py](../../source/testing/test_pluginmanager.py:320) |
| Existing entry-point tests exercise autoload and `-p` ordering | [acceptance_test.py](../../source/testing/acceptance_test.py:112), [test_config.py](../../source/testing/test_config.py:1520) |
| Changelog fragment convention | [changelog/README.rst](../../source/changelog/README.rst:13) |
