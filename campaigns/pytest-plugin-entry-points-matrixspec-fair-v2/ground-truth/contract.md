# Frozen product contract

## Accepted specifications

- `PYTEST_PLUGINS` remains a comma-separated list processed during startup.
- `pytest_plugins` remains either a string or a sequence of strings and remains recursive.
- Every string accepted by these two mechanisms may be either an importable Python module name or the name of an installed `pytest11` entry point.
- Existing module-name behavior and validation of invalid specification values remain compatible.

## Entry-point loading

- Both explicit mechanisms use the same entry-point-aware import path as `-p`.
- Entry-point lookup is restricted to the requested name in the `pytest11` group.
- A matching entry point is loaded and registered under the requested plugin name.
- If no matching entry point is found, normal module import behavior and its existing error semantics remain in effect.
- Existing blocked or already-registered plugin handling must not regress.

## Metadata and startup interactions

- Loading by entry-point name records the owning distribution in the plugin manager.
- Distribution metadata makes the plugin visible with its version in the terminal `plugins:` header and in normal trace/config reporting.
- Explicit entry-point loading still works when automatic plugin loading is disabled.
- Explicit loading does not introduce an additional assertion-rewrite import of a plugin already resolved through its entry point.

## Repository integration

- Tests cover both `PYTEST_PLUGINS` and `pytest_plugins` entry-point names.
- At least one integration-style test proves distribution reporting, not only registration.
- Documentation for all three relevant surfaces (`PYTEST_PLUGINS`, `pytest_plugins`, and the plugin-loading guide) describes module names and entry-point names.
- The change includes the repository's normal changelog entry and preserves existing focused tests.
