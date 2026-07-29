# Rule change: configurable custom errors in `preserve-caught-error`

Add an `errorClassNames` option to `preserve-caught-error`.

Behavioral requirements:

- The option defaults to an empty array and accepts either a class-name string
  or an object containing a string `name` and a one-based positive integer
  `argumentPosition`. A string means the conventional second argument.
- Duplicate effective names are allowed and the last entry determines the
  argument position.
- Match configured identifier callees and non-computed member-expression
  callees by their final property name, for both constructor and direct calls.
- Continue recognizing only genuine global built-in Error constructors as
  built-ins. A locally declared or imported built-in-looking name is custom and
  is checked only if configured. A configured member property named `Error` is
  custom. Genuine global `AggregateError` keeps its third-argument options
  convention; a shadowed/imported configured `AggregateError` uses its custom
  argument position.
- At the configured options argument, preserve all existing rule semantics for
  missing, incorrect, unknown and multiple `cause` definitions.
- Suggestions may add `{ cause: caughtError }` when the options slot is the
  first argument or when every earlier positional argument is present. Do not
  invent missing positional arguments. Existing object options may be updated;
  dynamic/non-object options must not receive an unsafe fix. Parenthesized last
  arguments must remain syntactically correct.
- Existing behavior and suggestions for native Error subclasses, including
  genuine global AggregateError, must not regress.
- Update the rule's public configuration schema, TypeScript declaration and
  user documentation consistently. The repository's rule-schema tooling must
  continue to validate the new union-shaped array option.

Implement tests and run focused local checks. Do not use network access or Git
history.

