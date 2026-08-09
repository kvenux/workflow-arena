# MatrixSpec design baseline: current architecture

## Direct answer

`preserve-caught-error` is a self-contained, AST-only ESLint rule. Its runtime path is:

```text
rule configuration
  -> meta.schema/defaultOptions
  -> create(context)
  -> ThrowStatement visitor
  -> nearest directly related CatchClause
  -> built-in constructor gate
  -> catch-parameter gate
  -> static cause analysis
  -> report and optional suggestion
```

The rule module is the behavioral source of truth. The RuleTester file, rule documentation, public declaration, and generated rule metadata are repository projections of that source and its public contract. The pinned checkout contains no configurable custom-constructor recognition; the module even retains a TODO describing why a prior custom-error-types design was deferred ([module TODO](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:164)).

This document describes the architecture before task `eslint-preserve-caught-error`; it is not a candidate design or implementation plan.

## Ownership map

| Concern | Current owner | Role in the system |
| --- | --- | --- |
| Detection, schema, defaults, messages, suggestions | [`lib/rules/preserve-caught-error.js`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:147) | Runtime source of truth for the rule |
| Rule availability | [`lib/rules/index.js`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/index.js:296) | Lazy-loads the rule by ID |
| Default enablement | [`packages/js/src/configs/eslint-recommended.js`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/packages/js/src/configs/eslint-recommended.js:70) and [`eslint-all.js`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/packages/js/src/configs/eslint-all.js:193) | Enables the existing rule as `error`; supplies no rule options |
| Behavioral regression coverage | [`tests/lib/rules/preserve-caught-error.js`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/tests/lib/rules/preserve-caught-error.js:19) | Runs the rule through `RuleTester`, including suggestions |
| User documentation and examples | [`docs/src/rules/preserve-caught-error.md`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/rules/preserve-caught-error.md:27) | Describes current behavior and `requireCatchParameter` |
| Public TypeScript configuration type | [`lib/types/rules.d.ts`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/types/rules.d.ts:4973) | Exposes the current typed rule entry |
| Generated docs index data | [`docs/src/_data/rules_meta.json`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/_data/rules_meta.json:4221), `rules.json`, `rule_versions.json` | Derived site/index metadata, not the runtime source |
| Repository-wide parity and example checks | [`Makefile.js`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/Makefile.js:739) and [`tools/check-rule-examples.js`](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/tools/check-rule-examples.js:108) | Verifies required rule files, docs examples, index/config parity, and type headers |

Adding an option is therefore a cross-surface contract change, but it does not require a new rule registration or a new recommended-config entry. The current recommended-config entries are string severities and do not configure constructor recognition.

## Runtime component responsibilities

### Configuration boundary

The module exports `meta.defaultOptions` with `{ requireCatchParameter: false }`. Its schema accepts an object with a boolean `requireCatchParameter` and rejects additional properties. `create(context)` reads the option from `context.options` ([configuration boundary](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:152)). ESLint's configuration validation therefore occurs from rule metadata before the visitor does semantic analysis; the rule itself does not manually validate option values.

### Static constructor gate

`BUILT_IN_ERROR_TYPES` is a module-level `Set` containing the eight supported global names ([built-in set](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:29)). `isThrowingNewError` accepts only a `NewExpression` or `CallExpression`, a bare identifier callee, a name in that set, and a callee for which `sourceCode.isGlobalReference` is true ([gate](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:218)).

This design is intentionally lexical and scope-aware, but not module-aware. It can reject a shadowed `Error`; it cannot resolve whether an arbitrary imported or locally declared class is an error constructor, what its constructor signature is, or whether it supports `cause`.

### Catch relationship

`findParentCatch` climbs the AST parent chain. It returns the first `CatchClause`, unless it crosses a function-like node or `StaticBlock`, in which case it returns `null` ([relationship helper](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:109)). This prevents a function body declared inside a catch from inheriting the outer catch's error context.

### Cause extraction

`getErrorCause` is a small static analyzer with an explicit three-way result:

```text
null             -> no statically present cause
{ value, ... }   -> last static cause property and duplicate flag
UNKNOWN_CAUSE    -> options/spreads are too dynamic to analyze safely
```

It chooses options index `1` for ordinary supported errors and `2` for `AggregateError`, rejects relevant spreads, scans object properties using `astUtils.getStaticPropertyName`, and treats the last static `cause` definition as authoritative ([helper](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:40)). This helper is coupled to the built-in constructor signatures and to the rule's conservative “unknown means no report” policy.

### Visitor and reporting

The `ThrowStatement` visitor composes the helpers in a fixed order ([visitor](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:286)):

1. Find the related catch.
2. Check whether the thrown expression is a supported global built-in.
3. Report destructured catch parameters before attempting cause analysis.
4. Enforce `requireCatchParameter` for an omitted parameter.
5. Extract cause information; skip the unknown state.
6. Report missing or incorrect cause and attach a suggestion when safe.
7. If the textual cause matches the catch identifier, walk scopes to detect shadowing.

The suggestion fixer is inside the visitor's missing/incorrect cause reports. It uses token-aware insertion to preserve comments and parenthesized arguments, and has a separate branch for `AggregateError` ([fixer branches](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:341)). Suggestions are not represented as `meta.fixable` automatic fixes.

## Data and state model

The rule has no persistent state between files or lint runs. Per throw, the relevant state is derived from:

- AST shape and parent links;
- lexical scope information from `sourceCode.getScope`;
- the configured `requireCatchParameter` boolean;
- static constructor name/reference resolution;
- static properties in the constructor options object.

The only sentinel state is the module-local `UNKNOWN_CAUSE` symbol. It deliberately collapses dynamic options cases into “do not report,” avoiding an unsafe diagnosis or fixer ([sentinel](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/lib/rules/preserve-caught-error.js:23)).

The rule does not inspect the error being caught, infer runtime class identity, follow aliases, resolve imports, inspect inheritance, or evaluate arbitrary expressions. Those are architectural boundaries, not merely untested cases.

## Current observable seams relevant to the frozen task

The requested future delta touches these existing seams:

| Seam | Current state | Why it is a delta boundary |
| --- | --- | --- |
| Constructor selection | Fixed `Set` plus global-reference check | This is the only current place where an additional configured name could affect whether a throw enters the rule pipeline |
| Option validation | One schema property, `additionalProperties: false` | Any accepted option must be represented here; currently unknown properties fail validation |
| Default option merge | One `requireCatchParameter` default | Existing default behavior is part of the compatibility boundary |
| Options-position analysis | Built-in/`AggregateError` positional assumptions | Custom classes do not have a known constructor signature in the current architecture |
| Suggestions | Text generated for ordinary Error and `AggregateError` signatures | A custom constructor's arguments cannot be assumed from the current built-in fixer branches |
| Regression tests | RuleTester cases cover built-ins and `requireCatchParameter`, but no custom-name option | New behavior would need tests without erasing current built-in/shadowing cases |
| Public type | `Partial<{ requireCatchParameter: boolean }>` | The published rule entry exposes no custom-name field |
| Documentation | Only built-in checks and `requireCatchParameter` are documented | The user-facing option contract is absent |

This table identifies where a later delta must reconcile behavior; it does not select the future semantics for custom constructor signatures or suggestions.

## Generated and derived surfaces

The rule ID is already present in the index and both built-in configurations, so option support does not change discovery or default enablement. The generated rule metadata currently records the default option, description, recommendation, and suggestion status ([metadata entry](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/_data/rules_meta.json:4221)). Site index data also records the rule description and version (`9.35.0`) ([index entry](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/_data/rules.json:1495), [version entry](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/docs/src/_data/rule_versions.json:314)).

The repository treats source rule metadata, rule docs, and public declarations as maintained surfaces. `tools/update-rule-type-headers.js` regenerates only the TSDoc headers in `lib/types/rules.d.ts`; it does not infer option types from JSON schema ([type-header updater](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/tools/update-rule-type-headers.js:270)). Documentation examples are linted by `tools/check-rule-examples.js`, while `Makefile.js checkRuleFiles` checks docs, rule index, recommended parity, tests, and rule type comments ([parity checks](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/Makefile.js:739)).

## Verification entry points

The pinned repository defines these relevant checks:

- Focused rule regression: invoke the repository's locally installed Mocha binary against `tests/lib/rules/preserve-caught-error.js`.
- Rule/documentation parity: `node Makefile.js checkRuleFiles`.
- Rule examples: `node tools/check-rule-examples.js docs/src/rules/preserve-caught-error.md`.
- Rule type-header freshness: `node tools/update-rule-type-headers.js --check`.
- Full unit target: `node Makefile.js mocha`; the repository's `test` target additionally runs fuzzing and license checks ([test targets](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/Makefile.js:632)).
- Public type suite: `npm run test:types` as declared in the package scripts ([scripts](/private/tmp/matrixspec-p4-eslint-exclusive.EetOeW/source/package.json:72)).

These are validation paths for a later implementation. This baseline has not executed Candidate behavior and makes no claim that the frozen feature is implemented or approved.

## Boundaries and verification

Confirmed facts are limited to the pinned local checkout and its current source, tests, docs, type declaration, generated metadata, and build/test scripts. No network source, external issue, runtime dependency behavior, or post-change result is part of this baseline. The only intended outputs of this bootstrap are `spec.md` and `design.md` in the staging directory.
