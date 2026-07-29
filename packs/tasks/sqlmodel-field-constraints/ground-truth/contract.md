# Ground Truth Contract

## Runtime conflicts

- Supplying `sa_column` rejects every explicitly supplied SQLModel column option that would otherwise be ignored: `sa_column_args`, `sa_column_kwargs`, `primary_key`, `nullable`, `foreign_key`, `unique`, and `index`.
- Explicit falsey values such as `primary_key=False`, `unique=False`, `foreign_key=None`, and `index=False` still count as supplied and must fail with a parameter-specific `RuntimeError`.
- Supplying `sa_relationship` remains incompatible with `sa_relationship_args` and `sa_relationship_kwargs`.

## Typing surface

- `Field` exposes overloads that separate a low-level `sa_column` call from SQLModel-managed column arguments.
- `Relationship` exposes corresponding overloads for a low-level `sa_relationship` versus relationship args and kwargs.
- Runtime implementations remain available after the overload declarations.

## Compatibility

- Omitting the affected options preserves existing defaults: generated columns are not primary keys or unique unless requested, nullable inference still works, and ordinary foreign keys and indexes remain supported.
- A valid standalone `sa_column` is accepted unchanged.
- Existing valid `sa_column_args`, `sa_column_kwargs`, `sa_relationship_args`, and `sa_relationship_kwargs` calls remain supported when no low-level object is supplied.
