# Hidden behavior contract

## Configuration

`errorClassNames` is optional and defaults to `[]`. Each array entry is either
a string or `{ name, argumentPosition }`. `name` is a string and
`argumentPosition` is an integer >= 1, counted from one. A string is equivalent
to argument position 2. Extra object properties are rejected. Repeated names do
not crash; later entries override earlier entries.

## Matching and classification

Configured names match identifier calls and non-computed member calls by the
terminal property name, for `new X(...)` and `X(...)`. Unconfigured custom
names are ignored. Native Error names count as built-ins only when they resolve
to the real global binding. Imported or local names such as `Error`,
`SyntaxError`, and `AggregateError` are custom and require configuration.
Member access such as `context.Error` is custom even when its property is named
`Error`. A real global `AggregateError` uses options argument 3; a custom or
shadowed one uses the configured position.

## Cause analysis

At the selected options argument, the rule keeps its established behavior for
missing cause, wrong cause, duplicate/multiple cause definitions, spreads and
unanalyzable values. It reports the same existing message categories and does
not weaken built-in behavior.

## Safe suggestions

When an object options argument exists, a safe suggestion inserts or replaces
the cause using the caught binding. When the slot is absent, a suggestion may
append the options object only if all earlier positional arguments exist. For
position 1, zero arguments may be fixed by inserting the options object.
Missing intermediate positional arguments are never synthesized. Dynamic or
non-object options do not receive an unsafe fix. Parenthesized final arguments
remain intact and the new options object is inserted after the full argument.
Native Error and global AggregateError suggestion behavior remains unchanged.

## Repository integration

The public rule schema, default options, TypeScript rule option declaration,
documentation and schema-validation fixtures are consistent with the runtime.
Focused rule and config-rule tests pass. No unrelated behavior changes.

