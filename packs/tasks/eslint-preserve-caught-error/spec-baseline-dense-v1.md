# Existing `preserve-caught-error` behavior contract

This document freezes the rule behavior present at the task baseline. It is scoped to error-constructor recognition, cause analysis, and configuration compatibility. It does not define support for additional configured constructors.

## Detection boundary

- REQ-ESLINT-BASE-001: The rule inspects a throw only when it is lexically inside a catch clause and is not separated from that catch by a nested function, arrow function, method body, or static block.
- REQ-ESLINT-BASE-002: At baseline, a checked throw must call or construct an unshadowed global built-in error identifier. The recognized set is Error, EvalError, RangeError, ReferenceError, SyntaxError, TypeError, URIError, and AggregateError.
- REQ-ESLINT-BASE-003: A local import or binding that shadows a built-in error name is not treated as the global error constructor.
- REQ-ESLINT-BASE-004: A catch parameter destructured instead of bound to one identifier is reported as partially losing the original error. A missing catch parameter is reported only when `requireCatchParameter` is enabled.

## Cause analysis and suggestions

- REQ-ESLINT-BASE-005: Ordinary error constructors use their second argument as the options object; AggregateError uses its third. A static object expression is inspected for the last `cause` property.
- REQ-ESLINT-BASE-006: Dynamic options, relevant spread arguments, or spread properties make the cause unknown. The rule avoids an unsafe report or edit when it cannot determine the effective options object.
- REQ-ESLINT-BASE-007: A missing cause reports `missingCause` and may suggest inserting the caught identifier while preserving constructor syntax and AggregateError's distinct argument positions.
- REQ-ESLINT-BASE-008: A statically incorrect cause reports `incorrectCause`. Multiple cause definitions suppress a potentially confusing suggestion; shorthand, method, accessor, and ordinary property forms are repaired according to their syntax.
- REQ-ESLINT-BASE-009: Even when the cause identifier text matches the catch parameter, a nearer lexical redeclaration is reported as `caughtErrorShadowed`.

## Public configuration compatibility

- REQ-ESLINT-BASE-010: The rule is a recommended suggestion rule with suggestions enabled. Its existing option object defaults `requireCatchParameter` to false and rejects unknown properties.
- REQ-ESLINT-BASE-011: Rule schema, generated public rule types, documentation examples, and configuration tooling must stay synchronized with supported options.
- REQ-ESLINT-BASE-012: Existing diagnostics, message IDs, built-in constructor handling, and safe-fix behavior remain compatible for configurations that do not use any extension.

## Baseline evidence index

Detection, cause extraction, schema, and suggestions live in `lib/rules/preserve-caught-error.js`. Public option typing lives in `lib/types/rules.d.ts`; rule documentation and tests define user-visible compatibility. `tools/config-rule.js` and its tests exercise schema-derived configuration behavior. These anchors constrain the change without prescribing its implementation.
