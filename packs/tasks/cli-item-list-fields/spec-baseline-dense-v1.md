# Existing `gh project item-list` behavior contract

This document freezes behavior present at the task baseline. It is scoped to project-item retrieval, field-value data, and output compatibility. It does not define any new selection flags or resolution algorithm.

## Command and output compatibility

- REQ-CLI-BASE-001: `item-list` accepts at most one project number plus the existing owner, query, limit, and format/export options. When no number is supplied, the command resolves a project before retrieving its items.
- REQ-CLI-BASE-002: The query option performs host feature detection before retrieval and fails when the target host does not support project-item queries. Invocations without a query do not require that feature check.
- REQ-CLI-BASE-003: Human-readable output has the stable columns Type, Title, Number, Repository, and ID. Draft items render an empty Number; IDs are not truncated.
- REQ-CLI-BASE-004: An empty item set returns the established no-results error naming the project number and owner rather than rendering an empty table.
- REQ-CLI-BASE-005: Structured export uses the project's detailed-item representation and retains its existing `items` and `totalCount` shape. Adding terminal presentation must not silently change the structured output contract.

## Retrieved project-item data

- REQ-CLI-BASE-006: A project item preserves its content union—draft issue, issue, or pull request—plus its item ID and the field-value nodes returned with that item.
- REQ-CLI-BASE-007: Each fetched field-value node carries its GraphQL runtime type and embeds the corresponding project-field identity. The baseline query therefore already associates a value with a human-readable field name and opaque field ID.
- REQ-CLI-BASE-008: Existing typed field values cover date, iteration, labels, number, single-select, text, milestone, pull-request, repository, and reviewer data. Their user-facing payloads include values such as date text, iteration title, label names, numeric value, selected name, text, milestone title, URLs, and reviewer logins.
- REQ-CLI-BASE-009: Field values are optional per item. Missing values do not become fabricated values, and multiple-valued fields retain all values in their established order.
- REQ-CLI-BASE-010: Item retrieval obeys the requested item limit and query while preserving the existing per-item field-value fetch. Retrieval and output errors propagate instead of producing a partially authoritative table.

## Baseline evidence index

Command construction and the fixed terminal table live in `pkg/cmd/project/item-list/item_list.go`. `ProjectItem`, `FieldValueNodes`, `DetailedItems`, GraphQL fragments, and detailed export live in `pkg/cmd/project/shared/queries/queries.go`; query assembly and pagination live beside them. Existing tests cover command arguments, terminal output, query gating, detailed export, and serialization of the typed field values. These anchors describe compatibility constraints only.
