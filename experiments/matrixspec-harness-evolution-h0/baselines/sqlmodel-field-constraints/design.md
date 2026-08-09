## 直接答案

The current design is concentrated in `sqlmodel/main.py`. `Field()` and
`Relationship()` are thin public factories around metadata objects. The
SQLModel metaclass later routes those metadata objects into either generated
SQLAlchemy constructs or caller-supplied low-level constructs. The important
design fact for this task is that override precedence is implemented as an
early branch, while most wrapper-option validation is implemented earlier in
the metadata constructors and is incomplete.

This is an architectural baseline only. It describes the system at commit
`e4e1385eedc700ad8c4e079841a85c32a29f1cff`; it does not choose or implement
the requested delta.

## Component map

| Component | Responsibility | Relevant current state |
| --- | --- | --- |
| `sqlmodel/__init__.py` | Public exports and SQLAlchemy re-exports | Exports `Field`, `Relationship`, `SQLModel`, and `Column` |
| `Field` / `FieldInfo` | Collect Pydantic and SQLModel field metadata | `FieldInfo` strips SQLModel-specific kwargs before delegating remaining metadata to Pydantic; only `sa_column_args`/`sa_column_kwargs` conflict with `sa_column` |
| `Relationship` / `RelationshipInfo` | Collect relationship metadata | Separates a supplied `RelationshipProperty` from generated relationship inputs; only relationship args/kwargs conflict with the supplied property |
| `SQLModelMetaclass.__new__` | Pydantic class construction plus table-column installation | Separates relationship descriptors, builds Pydantic fields, and calls `get_column_from_field` for table fields |
| `SQLModelMetaclass.__init__` | SQLAlchemy relationship installation for table models | Installs a supplied relationship directly; otherwise infers the target and calls SQLAlchemy `relationship()` |
| `get_column_from_field` | Convert a Pydantic `ModelField` into a SQLAlchemy `Column` | Returns a supplied `Column` before any generated type/options/default processing |
| Pydantic `ModelField` and SQLAlchemy metaclasses | Validation and ORM instrumentation | Remain the downstream owners once SQLModel dispatch has selected a path |

Source anchors: [public exports](../../source/sqlmodel/__init__.py#L130),
[metadata objects and factories](../../source/sqlmodel/main.py#L69),
[metaclass](../../source/sqlmodel/main.py#L227), and
[column conversion](../../source/sqlmodel/main.py#L438).

## Field responsibility chain

The current field path is:

```text
class attribute assignment
  -> Field(...)
  -> FieldInfo(...)
       -> reject only sa_column_args / sa_column_kwargs with sa_column
       -> Pydantic FieldInfo._validate()
  -> Pydantic ModelField
  -> SQLModelMetaclass.__new__ for table=True
  -> get_column_from_field(ModelField)
       -> supplied Column: return it
       -> otherwise: infer SQLAlchemy type and construct Column
  -> setattr(table_model, field_name, Column)
```

`Field()` passes its complete public option set into `FieldInfo` and returns
the info object as `Any` ([factory forwarding](../../source/sqlmodel/main.py#L169)).
`FieldInfo` stores the SQLModel-specific values as ordinary attributes
([stored metadata](../../source/sqlmodel/main.py#L90)). There is no later
normalization layer that compares those attributes with a supplied `Column`.

On the generated branch, `get_column_from_field` owns the SQLModel-to-SQLAlchemy
mapping. It resolves supported scalar types, derives nullability from the
Pydantic field and primary-key flag, adds a foreign key when requested, builds
the standard `Column` kwargs, then adds a model default and the generated
column args/kwargs ([generated assembly](../../source/sqlmodel/main.py#L442)).
The supplied-column branch is deliberately before all of that assembly:

```text
sa_column is a Column
  -> return sa_column
  -> skip type inference, derived nullability, ForeignKey creation,
     primary_key/index/unique mapping, generated defaults, args, and kwargs
```

This explains both valid override compatibility and the silent-ignore class of
contradictions. The supplied `Column` remains the source of SQLAlchemy schema
truth; Pydantic still owns model-field validation/default metadata through the
normal `ModelField` path.

## Relationship responsibility chain

Relationship descriptors are removed from the dictionary sent to Pydantic and
stored in `__sqlmodel_relationships__`; their annotations are restored on the
new class separately ([descriptor split](../../source/sqlmodel/main.py#L254)).
For a new table model, relationship setup then follows this branch:

```text
class relationship assignment
  -> Relationship(...)
  -> RelationshipInfo(...)
       -> reject only sa_relationship_args / sa_relationship_kwargs
          when sa_relationship is present
  -> SQLModelMetaclass.__init__
       -> supplied sa_relationship: setattr(property), continue
       -> otherwise:
            infer target from annotation
            add truthy back_populates
            inspect link_model and set secondary
            append args and merge kwargs
            call sqlalchemy.orm.relationship()
            setattr(generated property)
  -> DeclarativeMeta.__init__
```

The direct-install branch is the precedence boundary
([direct relationship installation](../../source/sqlmodel/main.py#L347)).
Because it continues immediately, wrapper `back_populates` and `link_model`
never reach SQLAlchemy on that path. A `RelationshipProperty` supplied by the
caller must already contain any relationship configuration it needs. This is
the compatible pattern exercised by the existing test
([low-level relationship test](../../source/tests/test_main.py#L97)).

## Validation and type-system seams

There are two distinct current validation layers:

1. `FieldInfo`/`RelationshipInfo` perform eager Python checks for the two
   low-level argument/keyword pairs that cannot be merged with an existing
   object. These checks raise `RuntimeError` during helper evaluation.
2. The metaclass performs no cross-option consistency check. It simply selects
   the supplied-object branch or generated branch.

The public typing layer does not mirror that split. `Field` and `Relationship`
are ordinary functions with all options available together and `Any` return
types; the dataclass-transform marker describes field descriptors but does not
express “if this override is supplied, those options are unavailable.” The
runtime implementation also uses `Any` internally for several metadata values,
and the low-level SQLAlchemy annotations have `type: ignore` comments. The
later type-contract work therefore has a narrow seam at the existing public
factories, not a separate plugin or stub package.

## State and ownership invariants

- Pydantic owns model validation and field metadata.
- SQLModel owns translating ordinary field metadata into SQLAlchemy schema
  constructs.
- A caller-supplied `Column` owns SQLAlchemy column configuration once
  recognized by `get_column_from_field`.
- A caller-supplied `RelationshipProperty` owns relationship configuration once
  recognized by `SQLModelMetaclass.__init__`.
- `sa_column_args`/`sa_column_kwargs` are extension inputs for the generated
  `Column` path, not merge inputs for an existing `Column`.
- `sa_relationship_args`/`sa_relationship_kwargs` are extension inputs for the
  generated relationship path, not merge inputs for an existing property.
- `back_populates` and `link_model` are generated relationship inputs in the
  current implementation; on the direct-property path they have no effect.
- The public metadata factories execute before model-class creation, so an
  eager `RuntimeError` prevents a malformed class from reaching either
  metaclass.

## Change boundary for the later delta

The implementation boundary is already localized: the public factory/info
layer in `sqlmodel/main.py`, with regression coverage in the existing tests.
The generated-column and generated-relationship builders are downstream
behavioral dependencies and should be treated as preservation paths. The
compatible low-level relationship test is an existing preservation anchor;
ordinary nullable and Pydantic field tests are additional anchors
([nullable tests](../../source/tests/test_nullable.py#L8),
[Pydantic field tests](../../source/tests/test_pydantic/test_field.py#L10)).

No current test covers low-level `Column` behavior, contradictory wrapper
options, or static type-checker diagnostics. Those are the missing seams the
task conditions the later delta to add. This baseline does not prescribe
whether that is achieved with overloads, constrained signatures, shared
metadata types, or another focused public-API technique.

## Verification record

The repository's declared runtime matrix is Python `3.7`–`3.10`, SQLAlchemy
`>=1.4.36,<2.0.0`, Pydantic `^1.9.0`, and mypy `0.971`
([dependencies](../../source/pyproject.toml#L32)). The local cached runtime is
Python `3.12.3` with SQLAlchemy `2.0.49` and Pydantic `2.12.5`. The focused
pytest command was attempted with bytecode and pytest cache writes disabled,
but collection failed before tests ran because this old source imports
`ThreadLocalMetaData` from `sqlalchemy.schema`, which is absent in the cached
SQLAlchemy 2.0 package. No network access was used and the pinned checkout
remained read-only.

## 边界与验证

The call graphs and ownership claims above are confirmed by the pinned source,
not inferred from a later SQLModel release. Runtime behavior under compatible
declared dependencies remains unexecuted in this environment. SQLAlchemy's
own behavior for a caller-created `Column` or `RelationshipProperty` is outside
this baseline except where the existing SQLModel test demonstrates that the
supplied relationship can be installed and used. No generated artifact,
implementation file, or test file was changed.
