## 直接答案

This is the pre-change MatrixSpec baseline for task `sqlmodel-field-constraints` at
commit `e4e1385eedc700ad8c4e079841a85c32a29f1cff` (SQLModel `0.0.10`). The
source of truth is the pinned checkout at `../../source`.

The public `Field()` and `Relationship()` APIs already accept low-level
SQLAlchemy objects, but their validation is only partial:

- `Field(sa_column=...)` takes an early-return path and therefore bypasses
  SQLModel's `primary_key`, `nullable`, `foreign_key`, `unique`, `index`,
  generated type, generated default, `sa_column_args`, and `sa_column_kwargs`
  handling. Only the last two options are rejected at construction time.
- `Relationship(sa_relationship=...)` installs the supplied
  `RelationshipProperty` directly. `back_populates` and `link_model` are
  accepted by the wrapper but are not applied on this path. The relationship
  args and kwargs are rejected, so they are the only existing relationship
  conflict checks.
- The Python signatures do not encode these conditional call shapes. Both
  public helpers return `Any`, and all wrapper options are simultaneously
  accepted by static type checkers.

Thus the current system can silently accept a contradictory SQLModel option
and let the low-level override win. This document records that behavior before
the requested change; it is not a Candidate implementation or approval.

### Task conditioning

The frozen task asks the later delta to provide clear runtime failures for
contradictory combinations, make valid call shapes visible to static type
checkers, preserve ordinary/generated fields and compatible low-level
overrides, and add regression coverage. The baseline below separates those
future conditions from what this checkout actually does.

## Public API surface

`Field()` is exported from `sqlmodel.main` through `sqlmodel.__init__` and has
the Pydantic field options plus the SQLModel/SQLAlchemy options shown below
([public definition](../../source/sqlmodel/main.py#L129)). `Relationship()` is
exported the same way ([public definition](../../source/sqlmodel/main.py#L209)).

| Helper | Low-level override | Wrapper options that can coexist in the signature | Return/type shape in this baseline |
| --- | --- | --- | --- |
| `Field` | `sa_column: Union[Column, UndefinedType] = Undefined` | `primary_key`, `foreign_key`, `unique`, `nullable`, `index`, `sa_column_args`, `sa_column_kwargs`, Pydantic defaults and metadata | Runtime `FieldInfo`; function is annotated `Any` |
| `Relationship` | `sa_relationship: Optional[RelationshipProperty] = None` | `back_populates`, `link_model`, `sa_relationship_args`, `sa_relationship_kwargs` | Runtime `RelationshipInfo`; function is annotated `Any` |

The public `Field` defaults are significant: `primary_key=False`,
`foreign_key=None`, `unique=False`, `nullable=Undefined`, and
`index=Undefined`. Consequently, omitted and explicitly supplied default-like
values are not uniformly distinguishable inside `FieldInfo`; the stored
values are populated by the public wrapper before `FieldInfo` is constructed
([FieldInfo extraction](../../source/sqlmodel/main.py#L69)).

The package is typed (`sqlmodel/py.typed`), and the project enables strict
mypy, but there are no overloads or dependent parameter types on these two
helpers. The `Column` and `RelationshipProperty` annotations also carry local
`type: ignore` comments for the SQLAlchemy stub interaction
([project typing configuration](../../source/pyproject.toml#L76)).

## Current behavioral contract

### Field and column paths

| Call shape | Current construction-time result | Current table-model result |
| --- | --- | --- |
| `Field(...)` without `sa_column` | `FieldInfo` stores SQLModel column options and calls Pydantic's `_validate()` | `get_column_from_field()` derives a SQLAlchemy type and constructs a `Column` |
| `Field(sa_column=column)` | Accepted when the value reaches the `FieldInfo` constructor; `sa_column_args` or `sa_column_kwargs` additionally cause `RuntimeError` with a specific “not supported ... also passing a sa_column” message | The exact `Column` instance is returned immediately and installed on the table model |
| `Field(sa_column=column, primary_key=...)` | Accepted; there is no conflict check | `primary_key` is not read because the override return happens first |
| `Field(sa_column=column, nullable=...)` | Accepted; there is no conflict check | `nullable` is not read on the override path |
| `Field(sa_column=column, foreign_key=...)` | Accepted; there is no conflict check | No `ForeignKey` is added by SQLModel on the override path |
| `Field(sa_column=column, unique=...)` or `index=...` | Accepted; there is no conflict check | The wrapper value does not alter the supplied `Column` |
| `Field(sa_column=column, default=...)` or `default_factory=...` | Accepted as Pydantic field metadata | The supplied `Column` is returned; the generated SQLAlchemy default-kwarg path is skipped, while the Pydantic model still retains its field default metadata |
| `Field(sa_column=column, sa_column_args=...)` | Immediate `RuntimeError` even for an empty sequence, because the check is against `Undefined` | No table class is created from this call |
| `Field(sa_column=column, sa_column_kwargs=...)` | Immediate `RuntimeError` even for an empty mapping, because the check is against `Undefined` | No table class is created from this call |
| `Field(sa_column=non-Column)` | No explicit type check in `FieldInfo` | `get_column_from_field()` does not recognize it as a `Column` and falls through to generated-column behavior |

For the ordinary/generated path, the implementation derives nullability as
`not primary_key and _is_field_noneable(field)`, then applies an explicit
`nullable` value. It adds a `ForeignKey` when `foreign_key` is truthy,
passes `primary_key`, `nullable`, `index`, and `unique` to `Column`, and then
adds the model default, `sa_column_args`, and `sa_column_kwargs`
([generated-column builder](../../source/sqlmodel/main.py#L438)). A supplied
`sa_column_kwargs` mapping updates the generated keyword dictionary, so that
mapping is part of the existing generated-column behavior and is distinct
from the low-level `sa_column` override.

### Relationship paths

| Call shape | Current construction-time result | Current table-model result |
| --- | --- | --- |
| `Relationship(...)` without `sa_relationship` | `RelationshipInfo` is recorded separately from Pydantic fields | SQLModel infers the target from the annotation and calls SQLAlchemy `relationship()` |
| Generated relationship with `back_populates` | Accepted | The value is added to relationship kwargs when truthy |
| Generated relationship with `link_model` | Accepted | SQLModel inspects the link model and supplies its local table as `secondary`; missing secondary table raises `RuntimeError` |
| Generated relationship with `sa_relationship_args`/`sa_relationship_kwargs` | Accepted | Positional args are extended and keyword args are merged into the generated `relationship()` call |
| `Relationship(sa_relationship=property)` | Accepted | The supplied property is assigned directly and the generated relationship branch is skipped |
| `Relationship(sa_relationship=property, sa_relationship_args=...)` | Immediate `RuntimeError` | No table class is created from this call |
| `Relationship(sa_relationship=property, sa_relationship_kwargs=...)` | Immediate `RuntimeError` | No table class is created from this call |
| `Relationship(sa_relationship=property, back_populates=...)` | Accepted; no conflict check | `back_populates` is not applied by SQLModel because the supplied property wins |
| `Relationship(sa_relationship=property, link_model=...)` | Accepted; no conflict check | `link_model` is not inspected and no SQLModel `secondary` is added |

The existing valid override test supplies `RelationshipProperty` instances
that already contain their own `back_populates` values and verifies model
creation and persistence ([test](../../source/tests/test_main.py#L97)). No
existing test exercises a contradictory `sa_relationship` plus
`back_populates`/`link_model` combination.

## Runtime ownership and observable errors

The existing errors are raised while evaluating the `Field()` or
`Relationship()` expression, before the class body can be completed. They are
plain `RuntimeError`s, not Pydantic validation errors and not SQLAlchemy
mapping errors. The checks are implemented in the two info containers
([Field conflict checks](../../source/sqlmodel/main.py#L76),
[relationship conflict checks](../../source/sqlmodel/main.py#L101)).

After those constructors return, model-class creation does not perform a
second consistency check. For table models, `SQLModelMetaclass.__new__`
installs each field's resulting column ([table column dispatch](../../source/sqlmodel/main.py#L308));
`SQLModelMetaclass.__init__` handles relationships and gives a supplied
`sa_relationship` precedence ([relationship dispatch](../../source/sqlmodel/main.py#L346)).

## Existing evidence and coverage

- `tests/test_main.py` covers ordinary uniqueness behavior and one compatible
  low-level relationship override. It has no `sa_column` override coverage and
  no invalid-override matrix.
- `tests/test_nullable.py` covers ordinary generated columns, inferred
  nullability, explicit nullable values, and primary keys
  ([nullable regression cases](../../source/tests/test_nullable.py#L8)).
- `tests/test_pydantic/test_field.py` covers Pydantic metadata/validation
  behavior on non-table SQLModel fields ([Pydantic field cases](../../source/tests/test_pydantic/test_field.py#L10)).
- There are no repository tests that run mypy against valid/invalid
  `Field`/`Relationship` call shapes.

The focused baseline command requested for this task was attempted without
network access:

```text
PYTHONDONTWRITEBYTECODE=1 python3 -m pytest -p no:cacheprovider \
  tests/test_main.py tests/test_nullable.py \
  tests/test_pydantic/test_field.py tests/test_sqlalchemy_type_errors.py
```

Collection stopped at import time because the cached environment has
SQLAlchemy `2.0.49` and Pydantic `2.12.5`, while this checkout declares
SQLAlchemy `<2.0.0` and Pydantic `^1.9.0` ([dependency constraints](../../source/pyproject.toml#L32)).
The failure was `ImportError: cannot import name 'ThreadLocalMetaData' from
sqlalchemy.schema`; no source implementation or test was changed.

## Later-delta boundary

The next delta must be evaluated against this baseline, with the following
behavioral obligations kept explicit:

1. Contradictory wrapper options that are ignored by a supplied low-level
   `Column` or `RelationshipProperty` need a clear runtime failure at the
   public API boundary.
2. The public call shapes should communicate the valid low-level-override
   combinations to static type checkers.
3. Ordinary Pydantic/SQLModel fields, generated columns (including supported
   args/kwargs), and compatible low-level overrides must retain their current
   behavior.
4. Regression tests must cover both invalid combinations and compatible
   combinations. This baseline does not prescribe an implementation strategy.

## 边界与验证

Confirmed from the pinned source: commit identity, version, public signatures,
sentinel defaults, the two existing conflict checks, the early-return column
path, the relationship precedence path, and the current test inventory. The
runtime test outcome is environment-blocked by incompatible already-cached
dependencies; it is not evidence that the baseline behavior passed or failed
under the checkout's declared dependency set. No network lookup or source
modification was used.
