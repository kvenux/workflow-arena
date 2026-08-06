# Existing SQLModel low-level override contract

This document freezes behavior present at the task baseline for `Field`, `Relationship`, and SQLAlchemy object derivation. It does not enumerate or prescribe any additional invalid combinations.

## Field metadata and column construction

- REQ-SQLMODEL-BASE-001: `Field` records Pydantic metadata together with SQLModel's primary-key, nullability, foreign-key, uniqueness, index, direct-column, column-args, and column-kwargs settings in `FieldInfo`.
- REQ-SQLMODEL-BASE-002: Undefined is distinct from an explicitly supplied false, true, `None`, empty sequence, or empty mapping. Validation and generated-column behavior must preserve that sentinel distinction.
- REQ-SQLMODEL-BASE-003: A direct SQLAlchemy `Column` is returned unchanged by column derivation. SQLModel does not rebuild it from the field's inferred Python type or generated-column settings.
- REQ-SQLMODEL-BASE-004: At baseline, supplying a direct column together with `sa_column_args` or `sa_column_kwargs` raises a clear runtime error during field construction rather than silently dropping those arguments.
- REQ-SQLMODEL-BASE-005: Without a direct column, SQLModel derives the SQLAlchemy type, primary key, index, uniqueness, foreign key, nullability, and default. Explicit nullability overrides inferred optionality; primary keys are otherwise non-nullable.
- REQ-SQLMODEL-BASE-006: Generated columns append `sa_column_args` and merge `sa_column_kwargs` after derived values, preserving the established caller override behavior for compatible declarations.

## Relationship overrides

- REQ-SQLMODEL-BASE-007: `Relationship` records back-populates, link-model, direct relationship, relationship args, and relationship kwargs in `RelationshipInfo`.
- REQ-SQLMODEL-BASE-008: A direct SQLAlchemy relationship cannot be combined with relationship args or relationship kwargs. Those contradictory shapes fail during relationship metadata construction.
- REQ-SQLMODEL-BASE-009: Without a direct relationship object, link-model and relationship argument/keyword paths retain their existing metaclass-driven construction behavior.

## Public API compatibility

- REQ-SQLMODEL-BASE-010: Ordinary `Field` calls, inferred columns, explicit defaults and factories, nullable fields, primary keys, indexes, unique fields, and foreign keys remain compatible.
- REQ-SQLMODEL-BASE-011: Runtime rejection and static call-shape guidance describe the same supported combinations; overloads must not claim a shape that is deterministically rejected or hide a valid established shape.
- REQ-SQLMODEL-BASE-012: Failures occur before a contradictory declaration can become a partially configured table or relationship and identify the conflicting public options.

## Baseline evidence index

`FieldInfo`, `RelationshipInfo`, `Field`, `Relationship`, and `get_column_from_field` live in `sqlmodel/main.py`. Existing tests around fields, nullability, defaults, direct columns, and relationships define compatibility. The contract exposes the current sentinel and override semantics but does not supply the requested validation matrix.
