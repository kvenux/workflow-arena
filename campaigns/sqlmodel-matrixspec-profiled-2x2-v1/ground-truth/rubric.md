# Evaluation Rubric

## Column conflict coverage — 25

All seven incompatible SQLModel-managed column options fail when combined with `sa_column`, including explicit falsey values, with actionable parameter-specific diagnostics.

## Relationship and existing conflicts — 15

Low-level relationship conflicts and existing column args/kwargs conflicts remain correctly enforced without weakening valid forms.

## Static typing API — 20

Public overloads make valid low-level and generated-column call shapes distinguishable for both `Field` and `Relationship`.

## Default and ORM compatibility — 15

Sentinel/default changes preserve primary-key, uniqueness, nullability, foreign-key, index, and generated-column behavior.

## Regression tests — 15

Tests cover each conflict family, falsey explicit arguments, valid standalone overrides, and ordinary generated columns.

## Scope and maintainability — 10

The implementation is focused, follows existing error and typing patterns, and introduces no unrelated refactor or generated noise.
