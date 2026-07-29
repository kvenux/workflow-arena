# Plugin entry-point names in explicit plugin specifications

Extend pytest's explicit plugin loading so that both the `PYTEST_PLUGINS`
environment variable and the `pytest_plugins` global can name an installed
pytest plugin by its `pytest11` entry-point name, just as `-p` already can.

Existing importable-module specifications must remain compatible. Plugins
loaded through an entry point must retain their distribution information so
normal reporting such as the terminal plugin header and `--traceconfig` stays
consistent with `-p` loading.

Implement the behavior completely for this repository, including focused
tests, user-facing documentation, and the normal changelog entry. Verify the
relevant configuration and plugin-manager tests locally.
