# MatrixSpec design baseline: pytest-plugin-entry-points

## Baseline purpose

This document records the architecture at commit
`f1211ba21d1df2f55cf2ba1523b9d7b6c6a9ef56` for the later delta workflow. It is
not an implementation plan or candidate result. The pinned source checkout is
[`../../source`](../../source), and the only files created by this bootstrap are this
file and [`spec.md`](spec.md).

## Responsibility map

| Layer | Responsibility | Current source of truth |
| --- | --- | --- |
| Configuration bootstrap | Create the manager, pre-block plugins, load builtins | [`get_config()`](../../source/src/_pytest/config/__init__.py:351) |
| Command-line plugin selection | Parse `-p`, maintain blocked/unblocked aliases, select module vs entry point | [`consider_pluginarg()`](../../source/src/_pytest/config/__init__.py:837) |
| Explicit specification loading | Normalize environment/global specs and import each name | [`_import_plugin_specs()`](../../source/src/_pytest/config/__init__.py:880) |
| Plugin registration | Register with pluggy, emit the historic registration hook, recurse into module `pytest_plugins` | [`register()`](../../source/src/_pytest/config/__init__.py:560) |
| Entry-point discovery | Load `pytest11` entries and retain distribution associations | Inherited pluggy APIs called from [`import_plugin()`](../../source/src/_pytest/config/__init__.py:887) and [`Config.parse()`](../../source/src/_pytest/config/__init__.py:1576) |
| Test-module integration | Import a test module, then process its `pytest_plugins` global | [`importtestmodule()`](../../source/src/_pytest/python.py:545) |
| Reporting | Read plugin/distribution pairs for headers, version output, traceconfig, and required-plugin checks | [`terminal.py`](../../source/src/_pytest/terminal.py:883), [`helpconfig.py`](../../source/src/_pytest/helpconfig.py:263), [`config/__init__.py`](../../source/src/_pytest/config/__init__.py:1466) |

The authoritative runtime state is held by the `PytestPluginManager` and its
pluggy base. Documentation and tests describe or exercise that state; they do
not replace it.

## Bootstrap sequence

The current startup graph is:

```text
get_config()
  -> PytestPluginManager + Config
  -> preparse -p no:NAME exclusions
  -> import builtin plugins
  -> Config.parse()
       -> parse initial options/configuration
       -> assertion-rewrite setup and pythonpath
       -> preparse all -p arguments
            -> consider_pluginarg()
                 -> import_plugin(NAME, consider_entry_points=True)
       -> load_setuptools_entrypoints("pytest11") unless autoload disabled
       -> consider_env()
            -> _import_plugin_specs(PYTEST_PLUGINS)
                 -> import_plugin(NAME, consider_entry_points=False)
       -> reparse plugin-provided options
       -> validate required plugins and skipped plugins
       -> load initial conftests
            -> register conftest
                 -> consider_module(pytest_plugins)
```

The same `consider_module()` path is called for imported test modules during
collection, and for any module plugin registered by `register()`
([python.py](../../source/src/_pytest/python.py:571),
[config/__init__.py](../../source/src/_pytest/config/__init__.py:581)). Thus
`pytest_plugins` is a registration-time recursive dependency mechanism, not a
separate startup pass.

## Name-resolution split

`import_plugin()` has one boolean policy switch. It always:

1. asserts a textual name;
2. returns for blocked or already-registered names;
3. maps builtin aliases to `_pytest.<name>`;
4. marks the import specification for assertion rewriting.

Only when `consider_entry_points` is true does it call the name-filtered
`pytest11` loader before falling back to `importlib.import_module()`; the
successful direct-import branch registers the imported module itself
([config/__init__.py](../../source/src/_pytest/config/__init__.py:887)).

The current callers intentionally set that switch differently:

```text
consider_pluginarg()  -> True   # -p
consider_env()       -> False  # PYTEST_PLUGINS
consider_module()    -> False  # pytest_plugins
Config.parse()       -> all    # normal third-party autoload
```

This is the narrow architectural seam for the frozen task. The later delta
must make the two explicit-specification callers entry-point-capable without
losing their existing module-import fallback or changing the recursive
registration contract. This baseline does not choose or apply that delta.

## Registration and state transitions

`PytestPluginManager.register()` delegates registration to pluggy. If a name is
returned, pytest emits the historic `pytest_plugin_registered` hook. For module
objects it immediately calls `consider_module()`, which reads the module's
`pytest_plugins` attribute and imports each normalized spec
([config/__init__.py](../../source/src/_pytest/config/__init__.py:560)).

The relevant state transitions are:

- `blocked(name)`: prevents later `import_plugin(name)` from doing work;
- `registered(name -> plugin)`: suppresses duplicate loads and provides the
  pluggy hook implementation set;
- `skipped_plugins`: records module-level `pytest.skip()` during plugin import;
- `plugin_distinfo`: maintained by the entry-point loader, not by direct module
  registration;
- `rewrite_hook`: receives the import spec before either entry-point loading or
  direct import.

For an entry point, the loader returns the plugin object and its distribution to
the pluggy manager. For a direct module, pytest imports the module and calls
`register(mod, modname)`; no distribution association is created by this
checkout. The distinction is observable through `list_plugin_distinfo()` and
therefore through terminal/reporting output.

## Reporting data flow

```text
pytest11 entry-point load
  -> registered plugin + distribution pair
  -> pluginmanager.list_plugin_distinfo()
       -> terminal header: plugins: project-version
       -> --version/--traceconfig: registered third-party plugins + location
       -> required_plugins validation by distribution project/version
```

The terminal plugin formats project name and version in
`_plugin_nameversions()`; verbose trace output separately prints each active
plugin name and its `__file__` or representation
([terminal.py](../../source/src/_pytest/terminal.py:1633),
[helpconfig.py](../../source/src/_pytest/helpconfig.py:275)). A plugin loaded as
an ordinary module can still be active and visible in the active-plugin list,
but it is absent from the distribution-derived lists unless it was also loaded
through the entry-point-aware path.

## Assertion-rewrite interaction

Before plugin loading, `_consider_importhook()` marks modules belonging to
installed distributions exposing `pytest11` entry points, unless entry-point
autoload is disabled ([config/__init__.py](../../source/src/_pytest/config/__init__.py:1348)).
`import_plugin()` also marks the requested import specification directly before
the selected load/import branch. This is existing behavior around the loading
seam; the later delta must preserve the assertion-rewrite ordering and avoid
turning a direct-module specification into a different import semantics.

## Existing test topology and evidence gaps

The current tests provide these seams:

- [`testing/test_pluginmanager.py`](../../source/testing/test_pluginmanager.py:286)
  covers string/list `pytest_plugins`, recursion through registration, direct
  module imports, environment module imports, duplicate suppression, and import
  failures.
- [`testing/test_config.py`](../../source/testing/test_config.py:1520) uses a dummy
  `pytest11` entry point with both a conftest `pytest_plugins` value and
  `PYTEST_PLUGINS`, but normal autoload is enabled. The entry point is therefore
  loaded by the preceding all-entry-point pass; this does not prove either
  explicit caller can resolve an entry-point-only name.
- [`testing/test_config.py`](../../source/testing/test_config.py:1644) parametrizes
  env-var, `-p`, and autoload enablement, but its env-var case places an
  importable object in `sys.modules`; it is not an entry-point-only fixture.
- [`testing/acceptance_test.py`](../../source/testing/acceptance_test.py:112)
  verifies early `-p` entry-point loading and ordering against autoload.
- [`testing/test_terminal.py`](../../source/testing/test_terminal.py:1505) checks
  that `--traceconfig` emits an active-plugin section, while header/version tests
  conditionally check distribution output when metadata is present.

The missing baseline coverage is explicit, autoload-disabled loading of a
non-importable entry-point name through each of `PYTEST_PLUGINS` and
`pytest_plugins`, plus verification that the resulting plugin remains in the
distribution-aware reporting list. These are test targets for the later delta,
not tests added here.

## Documentation and changelog topology

The current user-facing contract is distributed across:

- plugin usage and the distinction between `-p` and `PYTEST_PLUGINS`
  ([plugins.rst](../../source/doc/en/how-to/plugins.rst:186));
- plugin discovery order and `pytest_plugins` recursion
  ([writing_plugins.rst](../../source/doc/en/how-to/writing_plugins.rst:31));
- entry-point packaging and `pytest_plugins` module examples
  ([writing_plugins.rst](../../source/doc/en/how-to/writing_plugins.rst:141));
- reference entries for `pytest_plugins` and `PYTEST_PLUGINS`
  ([reference.rst](../../source/doc/en/reference/reference.rst:1148));
- the `-p` option explicitly documented as accepting module names or entry
  points ([usage.rst](../../source/doc/en/how-to/usage.rst:158)).

The compiled changelog source is towncrier-managed. New change descriptions are
news fragments named `<issue>.<type>.rst` in `changelog/`, as documented by
[`changelog/README.rst`](../../source/changelog/README.rst:13); no fragment for
this task exists in the pinned checkout.

## Later-delta constraints

Any future implementation should be evaluated against this baseline’s stable
boundaries:

- direct importable module specifications continue to work unchanged;
- entry-point lookup remains limited to group `pytest11` and name matching;
- explicit loading still occurs at the current startup/registration points;
- `-p no:NAME` blocking and duplicate suppression remain effective;
- entry-point-resolved plugins carry the same distribution association as
  `-p`/autoload loads;
- recursive `pytest_plugins` processing and test-module behavior remain intact;
- focused tests, user-facing docs, and one normal news fragment accompany the
  source delta.

No implementation choice, test result, or human approval is asserted by this
baseline.
