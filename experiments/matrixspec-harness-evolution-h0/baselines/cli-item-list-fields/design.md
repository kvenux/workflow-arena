# MatrixSpec baseline design: cli-item-list-fields

## 直接答案

The current architecture already carries the data path needed for project field display, but the command has two separate projections of the same model:

    ProjectItems GraphQL response
           |
           +--> Project.DetailedItems() --> JSON exporter, includes field values
           |
           +--> printResults() ----------> fixed five-column table, ignores fields

Field resolution is currently a shared query-layer concern, not a command-line concern. resolve_fields.go provides reusable name and ID matching, while item-list only passes the fetched item slice to its fixed renderer. This is the principal architectural seam for a later delta.

This is a current-state architecture record, not a proposed implementation.

## Component topology

The command is wired through the standard project command tree:

    cmd/gh/main.go
      -> internal/ghcmd.Main
      -> pkg/cmd/root
      -> pkg/cmd/project.NewCmdProject
      -> itemlist.NewCmdList
      -> itemlist.runList
      -> shared/client.New
      -> shared/queries.Client

The registration point is [NewCmdProject](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/project.go:28). shared/client.New adapts the factory HTTP client and IO streams into shared queries.Client; it does not own item-list policy. See [client.New](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/client/client.go:10).

The item-list package owns:

- Cobra flags and positional parsing;
- feature-detector setup for --query;
- orchestration of owner, project number, and item retrieval;
- the decision between exporter and table output;
- fixed table column construction.

The shared queries package owns:

- owner and project lookup;
- GraphQL query shapes and variables;
- item and field domain models;
- item and field pagination;
- GraphQL error normalization;
- item field-value decoding for JSON;
- reusable field name and ID resolvers.

The table printer owns presentation mechanics such as TTY headers, padding, width, truncation, and tabular rendering. Item-list supplies column names and cell strings; it does not format project field values today. See [table_printer.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/internal/tableprinter/table_printer.go:46).

## Command state and ownership

listOpts is the mutable command state populated by Cobra:

    limit     int
    owner     string
    number    int32
    query     string
    exporter  cmdutil.Exporter

listConfig combines that state with IOStreams, queries.Client, and an optional feature detector. Tests inject a runF callback at the constructor boundary, which makes flag parsing independently observable without requiring network access.

The actual run path is linear:

1. NewCmdList obtains the shared client and parses the optional number.
2. If the query filter is set, it creates a cached feature detector.
3. runList rejects --query when the host lacks the capability.
4. Client.NewOwner resolves the owner or prompts.
5. Client.NewProject resolves a missing project number or prompts.
6. Client.ProjectItems loads the project and item nodes.
7. runList sends DetailedItems() to the exporter, or sends item nodes to printResults.

The implementation of this sequence is [NewCmdList](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list.go:34) and [runList](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list.go:110).

## Query model and data flow

### Project and owner query

ProjectItems starts with an owner-specific GraphQL struct. User, organization, and viewer variants all embed projectQueryBase, which includes project identity, owner, Fields, and an item connection. The item connection has two Go shapes because older hosts do not expose its query argument:

    projectQueryBase
      +-- fields(first: $firstFields, after: $afterFields)
      +-- items(first: $firstItems, after: $afterItems)
      or
      +-- items(first: $firstItems, after: $afterItems, query: $query)

The query operation name is selected by owner type. The query flag changes the GraphQL struct, not the operation name. The feature detector is therefore an API compatibility guard, while item filtering remains server-side.

### Item model

ProjectItem contains three layers:

    ProjectItem
      +-- Id
      +-- Content
      |     +-- __typename
      |     +-- Issue / PullRequest / DraftIssue
      +-- FieldValues.Nodes
            +-- __typename
            +-- one ProjectV2ItemField*Value union branch
                  +-- Field metadata
                  +-- typed value payload

The model is defined at [ProjectItem](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:351). The field-value union currently models date, iteration, label, number, single-select, text, milestone, pull request, repository, user, and reviewer values. Each branch's Field allows its field node ID to be recovered through [FieldValueNodes.ID](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:446).

### Pagination and limits

There are separate pagination concerns in the same response:

| Connection | Baseline behavior |
| --- | --- |
| Project items | Starts at the requested limit capped at 100, then paginateAttributes appends pages until the limit. |
| Project fields in ProjectItems | Requests at most 100 with firstFields: 100; no field-page loop is run by ProjectItems. |
| Item field values | Requests fieldValues(first: 100) per item; there is no per-item field-value pagination in this model. |
| Standalone ProjectFields | Uses the generic paginator with the requested field limit. This is used by field-list, not by item-list. |

A field-aware consumer of the existing ProjectItems result can avoid a separate field lookup when the needed metadata is in the first page, but cannot assume all project fields are present for projects exceeding the 100-node connection limit.

The shared query code and generic paginator are at [ProjectItems](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:654) and [paginateAttributes](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:888).

## Existing field-resolution seam

The shared query package already exposes these pure operations:

| Operation | Match rule | Failure context |
| --- | --- | --- |
| ResolveFieldByName(fields, name) | strings.EqualFold; one matching field succeeds | Not found includes sorted field names; multiple matches include matching field IDs |
| ResolveFieldByID(fields, id) | Exact, case-sensitive ID match | Failure includes sorted name (id) pairs |

The error types are structured and human-readable: FieldNotFoundError, FieldAmbiguousError, and FieldIDNotFoundError. Their messages are designed to be actionable. The implementation and unit tests are at [resolve_fields.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/resolve_fields.go:18) and [resolve_fields_test.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/resolve_fields_test.go:31).

The important current-state boundary is that these functions are not called from item-list. The command has no field-selection state in listOpts, and the table projection receives only []queries.ProjectItem, not the containing Project or its Fields.Nodes. The JSON serializer does receive the complete Project and uses its field map, which explains the different behavior of the two output paths.

## Projection boundaries

### Table projection

printResults(config, items, login) creates the table from the item slice. It calls Type, Title, Number, Repo, and ID and ends each row. The project field metadata and field-value union are not inspected.

This narrow signature is the primary table-side constraint for later field-column work. It also protects the existing base-column contract: the five base cells are assembled in stable order and the ID is explicitly marked non-truncating.

### JSON projection

The JSON branch retains the Project object until DetailedItems(). It maps field IDs to camelCase(field.Name()), then uses projectFieldValueData to turn the union into scalar, object, or list values. This path already covers more field types than the table path and is the strongest current reference for human-readable value semantics, while its object and list shapes are JSON-specific.

The relevant code is [DetailedItems](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:260), [projectFieldValueData](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:1717), and [serializeProjectWithItems](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:1776).

## Compatibility and failure boundaries

The architecture has several network calls independent of field display:

- owner lookup for a named owner or @me;
- optional project lookup when the number is omitted;
- the combined project-items query;
- additional item pages when the item limit exceeds the first page.

There is no item-list-specific field-ID preflight call in the baseline. Field metadata is part of the combined project-items response. The separate ProjectFields request belongs to the standalone field-list flow and should not be mistaken for an existing item-list dependency.

Error ownership follows the layer that detects the problem:

    Cobra / cmdutil       argument and format errors
    feature detector      unsupported --query host
    shared client         owner/project prompt and lookup errors
    GraphQL client        API and scope errors
    item-list             empty-result NoResultsError
    field resolver        resolver errors, currently unreachable from item-list

Any later change must preserve the owner variants, query feature gate, JSON branch, TTY behavior, base-column order, and existing shared error style.

## Test and verification map

The current tests are organized by the same boundaries as the architecture:

| Boundary | Evidence |
| --- | --- |
| Cobra parsing and defaults | [TestNewCmdList](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:17) |
| User, organization, and viewer table orchestration | [item_list_test.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:102) |
| JSON projection | [TestRunList_JSON](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:523) and shared export tests |
| Query flag capability gate | [TestRunList_WithQuery](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:632) and [TestRunList_QueryUnsupported](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:722) |
| Item request variables and pagination | [queries_test.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries_test.go:68) |
| Field-value decoding | [TestProjectItems_FieldTitle](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries_test.go:611) and shared export tests |
| Name and ID resolution semantics | [resolve_fields_test.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/resolve_fields_test.go:31) |

The tests use mocked GraphQL requests and assert exact variables for firstItems, firstFields, cursors, owner login, project number, and optional query. Existing item-list fixtures commonly omit field nodes, which is valid for current table assertions because the table ignores fields.

## 边界与验证

Confirmed architectural facts come from the pinned source and test definitions. The baseline does not include an implementation, human approval, or a post-change test result. Runtime API schema details, permissions, host version, TTY width, and projects with more than 100 fields remain external or environment-dependent state. Later delta work should validate existing projection paths and the no-extra-preflight property with request-level tests.
