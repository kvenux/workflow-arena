# Strengthen SQLAlchemy Override Validation

SQLModel allows callers to provide low-level SQLAlchemy `Column` and relationship objects through `Field` and `Relationship`. Strengthen these APIs so contradictory SQLModel options are rejected instead of being silently ignored.

The change must provide clear runtime failures, guide static type checkers toward valid call shapes, and preserve existing behavior for ordinary fields, generated columns, and valid low-level overrides. Keep the implementation focused in the existing public API and add regression tests for invalid and compatible combinations.

Work entirely from the local checkout and cached dependencies. Do not access the network. Run the focused tests before finishing.
