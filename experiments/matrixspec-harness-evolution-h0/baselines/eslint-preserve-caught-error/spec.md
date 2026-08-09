# MatrixSpec baseline: `eslint-preserve-caught-error`

## Direct answer

This is the pre-change baseline for task `eslint-preserve-caught-error`.

- Source of truth: the read-only checkout at `/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source`.
- Pinned commit: `c30d80801ca561bdf65c6c3eba4ee57dced278cf`.
- Current rule: `preserve-caught-error` checks only a fixed set of globally resolved built-in error constructors. It does not recognize configurable custom class names, and there is no `errorClassNames` option in the current schema or public type.
- Current built-in behavior is enabled by default through both recommended configurations. This baseline records that behavior; it does not implement the frozen task, define a candidate patch, or imply human approval.

The implementation and metadata described here are evidenced by the [rule module](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:29), the [rule tests](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/tests/lib/rules/preserve-caught-error.js:19), the [rule documentation](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/rules/preserve-caught-error.md:27), and the [published rule type](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/types/rules.d.ts:4965).

## Current public contract

### Activation and metadata

The rule is a suggestion rule, is marked recommended, and exposes suggestions rather than an ordinary autofix. It is registered under the `preserve-caught-error` ID through the lazy rule index and is enabled with severity `error` in both `eslint:recommended` and `eslint:all` ([metadata and registration](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:147), [index entry](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/index.js:296), [recommended config](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/packages/js/src/configs/eslint-recommended.js:70), [all config](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/packages/js/src/configs/eslint-all.js:193)).

The current configuration is one optional object:

```json
{
  "requireCatchParameter": false
}
```

`requireCatchParameter` is a boolean and defaults to `false`. The schema has `additionalProperties: false`, so `errorClassNames` and every other unknown property are currently rejected by configuration validation ([schema and default](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:152)). The public TypeScript declaration mirrors only this property ([type](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/types/rules.d.ts:4973)).

### What is inspected

For each `ThrowStatement`, the rule first finds the nearest containing `CatchClause`. Traversal stops without a match if a function expression/declaration, arrow function, or class static block is crossed; a throw created inside such a nested definition is treated as unrelated to the outer catch ([parent-catch boundary](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:104)).

Within a catch, the thrown expression is eligible only when it is a `NewExpression` or `CallExpression` whose callee is a bare `Identifier`. The identifier must be one of these eight names:

`Error`, `EvalError`, `RangeError`, `ReferenceError`, `SyntaxError`, `TypeError`, `URIError`, or `AggregateError`.

The identifier must also be a global reference. This prevents a local declaration or import that shadows a built-in constructor from being treated as the global error type ([constructor gate](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:210)). A direct `CustomError` construction is therefore outside the current rule contract, even if it is an error class intended to support `cause`.

### Catch parameter handling

For an eligible throw:

1. A non-identifier catch parameter, such as `catch ({ message })` or `catch ({ ...error })`, reports `partiallyLostError` and stops further analysis for that throw.
2. An omitted catch parameter reports `missingCatchErrorParam` only when `requireCatchParameter: true`. With the default `false`, the throw is ignored.
3. An identifier catch parameter supplies the exact name that the `cause` value must use. The rule does not perform alias/data-flow equivalence: a different identifier or an expression is considered incorrect.

These branches occur before cause analysis ([catch parameter branches](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:292)).

### Cause analysis

For ordinary built-in errors, argument position 1 is treated as the options object. For `AggregateError`, argument position 2 is treated as the options object. A spread at or before that position, a spread inside the object, or any non-object options expression produces an internal unknown state and no report ([cause extraction](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:47)).

When the options object is statically inspectable, properties whose static name is `cause` are collected. The last such property is authoritative; multiple definitions are remembered because they make a replacement suggestion unsafe.

- No statically present `cause` reports `missingCause`.
- A `cause` whose value is not the catch parameter identifier reports `incorrectCause`.
- A `cause` whose value is exactly the catch parameter identifier passes the cause check, subject to the shadowing check below.
- Static property spellings, including quoted and statically computed names, are recognized. Dynamically computed property names are not resolved as `cause`.

### Scope and shadowing

When the cause expression is the catch identifier, the rule walks scopes outward from the throw. If the first binding with that name is not the catch clause's binding, it reports `caughtErrorShadowed`. This catches a closer `const error = ...` or equivalent redeclaration even when the source text says `cause: error` ([shadow check](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:533)).

### Diagnostics and suggestions

| Message ID | Current condition | Suggestion behavior |
| --- | --- | --- |
| `missingCause` | Eligible built-in throw has an inspectable options position with no static `cause`. | Offers `includeCause`; inserts or extends options when the argument shape is statically fixable. |
| `incorrectCause` | Static `cause` value is not the catch parameter identifier. | Offers `includeCause` unless multiple `cause` definitions exist; replacement handles values, shorthand, methods, and accessors. |
| `missingCatchErrorParam` | Eligible throw is in `catch { ... }` with `requireCatchParameter: true`. | No suggestion. |
| `partiallyLostError` | Eligible throw is in a catch with a non-identifier parameter. | No suggestion. |
| `caughtErrorShadowed` | Matching identifier is shadowed by a closer binding. | No suggestion. |

The rule has `hasSuggestions: true` but no `meta.fixable` category. Suggestions preserve existing options and comments. They handle ordinary built-in signatures with no message, with a message, or with an object options argument, and handle `AggregateError`'s `errors, message, options` positions ([suggestion implementation](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:334)).

## Behavioral matrix

| Input situation | Current result | Baseline status |
| --- | --- | --- |
| Throw is outside a catch, or inside a nested function/static block under a catch | No rule action | Confirmed by parent search and valid tests |
| `new Error(...)` / `Error(...)` with an unshadowed global built-in name | Analyze catch parameter and `cause` | Confirmed |
| Local/imported binding shadows a built-in name | No rule action | Confirmed by global-reference guard and valid test |
| `new CustomError(...)` or another non-listed class name | No rule action | Current gap targeted by the frozen task |
| Catch parameter is destructured | `partiallyLostError` | Confirmed |
| Catch parameter omitted, default option | No rule action | Confirmed |
| Catch parameter omitted, `requireCatchParameter: true` | `missingCatchErrorParam` | Confirmed |
| Static options object has no `cause` | `missingCause` plus a possible `includeCause` suggestion | Confirmed |
| Options are dynamic or affected by a relevant spread | No rule action | Conservative unknown branch |
| Static `cause` is the catch identifier and unshadowed | No report | Confirmed |
| Static `cause` is an alias, member expression, or other value | `incorrectCause` plus a possible replacement suggestion | Confirmed; alias tracking is intentionally absent |
| Multiple static `cause` properties, last one matches | No report | Confirmed |
| Multiple static `cause` properties, last one is wrong | `incorrectCause`, without a suggestion | Confirmed |
| Matching textual identifier is shadowed | `caughtErrorShadowed` | Confirmed |
| `AggregateError` | Uses third argument for cause; suggestions account for its three-argument signature | Confirmed |

## Existing tests and examples

The rule's `RuleTester` suite contains valid cases for correct causes, no throw, nested-function isolation, dynamic options, spread arguments, shadowed built-in names, omitted catch parameters, and last-cause precedence ([valid cases](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/tests/lib/rules/preserve-caught-error.js:20)). Its invalid cases cover missing and incorrect causes, nesting, calls without `new`, ordinary and `AggregateError` insertion shapes, multiple throws, `requireCatchParameter`, destructuring, shadowing, computed/static property forms, accessors, comments, and parenthesized arguments ([invalid cases](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/tests/lib/rules/preserve-caught-error.js:131)).

The documentation currently describes the built-in-only behavior and documents only `requireCatchParameter` ([rule details](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/rules/preserve-caught-error.md:27), [options section](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/rules/preserve-caught-error.md:118)). Generated rule metadata records the rule as recommended, suggestion-bearing, and currently defaulted only with `requireCatchParameter` ([generated metadata](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/_data/rules_meta.json:4221)).

## Baseline invariants for a later delta

The later change must be evaluated against these current-state facts:

- The eight built-in names remain recognized with the current global-reference guard.
- `requireCatchParameter` remains optional and defaults to `false`.
- Existing message IDs, report locations, conservative unknown handling, and suggestion shapes are part of the current observable behavior.
- The rule remains recommended and remains available under the same rule ID.
- Custom class names are not silently inferred from imports, inheritance, type information, or runtime values in this baseline.

## Boundaries and verification

Confirmed from the pinned local source: commit identity, clean source checkout at inspection time, rule implementation, schema/defaults, tests, docs, public types, lazy registration, recommended configurations, generated metadata, and repository validation entry points. The requested `errorClassNames` behavior, its future validation semantics, future tests, future types, and future documentation are intentionally not present in this baseline.

The repository's own validation chain is defined by `Makefile.js`: `checkRuleFiles` checks rule/docs/index/config/test parity, the Mocha target runs the unit suite, and `checkRuleExamples` validates documentation examples ([validation targets](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/Makefile.js:632)). Public rule types are maintained in `lib/types/rules.d.ts` and checked/generated by `tools/update-rule-type-headers.js` ([type-header tool](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/tools/update-rule-type-headers.js:270)). This baseline does not claim candidate implementation or candidate test success.
