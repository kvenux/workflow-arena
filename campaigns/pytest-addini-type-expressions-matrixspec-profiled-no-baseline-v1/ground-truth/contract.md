# Hidden product contract

1. Existing tags and defaults remain compatible. Plain `str`, `bool`, `int`,
   and `float` normalize to their established scalar tags.
2. PEP 604 and `typing.Union` expressions made only from supported members are
   accepted. Members preserve declaration order. Native TOML values select a
   compatible member; string-backed sources try member coercions in order.
3. A `Literal` is accepted only when all choices are strings. It returns the
   original string only when it is one of those choices.
4. A string `Literal` may appear inside a union, such as
   `int | Literal["auto"]`, in all supported configuration modes.
5. Union and Literal registrations require an explicit default because there
   is no unambiguous implicit default. Existing scalar implicit defaults stay
   unchanged.
6. Unsupported tags, types, union members, and non-string Literal choices fail
   at registration with actionable `ValueError` diagnostics.
7. Values that match no union member, have the wrong Literal runtime type, or
   are outside its choices fail during retrieval with contextual diagnostics.
8. Help output represents unions in member order and Literal choices with
   quotes. The API annotation/docstring, Sphinx configuration, focused tests,
   and changelog are updated without weakening existing tests.
