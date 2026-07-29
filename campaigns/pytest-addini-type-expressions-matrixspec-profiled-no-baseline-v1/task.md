# Type expressions for `Parser.addini(type=...)`

Extend pytest's `Parser.addini` API so its `type` argument accepts type
expressions in addition to the existing string tags.

Support the plain Python scalar types `str`, `bool`, `int`, and `float`, unions
of supported scalar types, string-valued `Literal` expressions, and unions
that mix supported scalar types with string-valued `Literal` expressions.
Keep every existing string tag backward compatible.

The feature must behave coherently for native TOML values, string-based INI
values, `tool.pytest.ini_options`, and `-o` overrides. Define and enforce
unambiguous default-value rules, reject unsupported expressions and invalid
values with useful errors, and render the new expressions clearly in
`pytest --help`.

Implement the public typing and documentation integration, focused coverage
for success and failure cases, and the normal changelog entry. Verify the
configuration and help tests locally.
