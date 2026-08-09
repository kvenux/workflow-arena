# MatrixSpec baseline: cli-item-list-fields

## 直接答案

At commit ae66a1c02e08366858f3070664f493afbe0cdf18, gh project item-list lists project items with five fixed table columns: type, title, number, repository, and project item ID. It has no field-selection flags and cannot add project fields to the table.

The underlying item query already requests the project's first 100 field configurations and each item's field values. The normal table renderer ignores both. The JSON path does use the field values and emits them under camel-cased field names. A shared case-insensitive name resolver and exact ID resolver already exist, but this command does not call them.

This document records the pre-change behavior only. It is the baseline for the requested field-column delta, not a specification of an implementation that is not present in the pinned checkout.

## Baseline identity and scope

- Task: cli-item-list-fields.
- Source of truth: the read-only checkout at commit ae66a1c02e08366858f3070664f493afbe0cdf18.
- Primary command implementation: [item_list.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list.go:19).
- Primary command tests: [item_list_test.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:17).
- Shared project query and model implementation: [queries.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:117).
- This baseline covers the command CLI contract, owner and project resolution, GraphQL request shape, pagination, table and JSON output, error behavior, and the existing shared field-resolution seam.

## User-visible command contract

The command is registered as gh project item-list [<number>] by [project.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/project.go:59). Current inputs are:

| Input | Current behavior |
| --- | --- |
| Optional positional <number> | Parsed as a signed 32-bit integer. A non-number returns invalid number: <value>. At most one positional argument is accepted. If omitted, interactive project selection may supply the number. |
| --owner <login> | Selects a user or organization by login. @me selects the current viewer. If omitted, interactive mode can select an owner; non-interactive mode returns owner is required when not running interactively. |
| --query <Projects filter> | Passes the string to the GraphQL items(query: ...) connection after host feature detection. Unsupported hosts return the exact unsupported-host error. |
| --limit, -L <n> | Maximum item count, default 30. The query layer caps one page at 100 and paginates items until the limit. Zero is normalized to the default by ProjectItems; negative values are not command-validated. |
| --format json | Switches from table output to the JSON exporter. --jq/-q and --template/-t are available only with JSON format. |
| Any field-selection flag | Not present in the baseline. A field name or field ID cannot affect table columns. |

The constructor stores these values in listOpts, then builds a listConfig containing IO streams, the shared project client, options, and an optional feature detector. The injected runF callback used by tests receives parsed configuration before network execution. See [NewCmdList](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list.go:34).

## Execution state machine

For normal execution, the observable sequence is:

    Cobra parse
      -> create shared project client
      -> parse positional number
      -> if --query: check host feature support
      -> resolve owner
      -> if number is absent: resolve project interactively
      -> fetch and paginate project items
      -> JSON export or fixed-column table render

The feature check happens before owner resolution inside runList when --query is set. Owner and project resolution are performed by the shared client. The item-list call itself is [runList](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list.go:110).

Owner resolution calls OwnerIDAndType for an explicit login. It queries the viewer for @me or an empty login, and queries both user and organization forms for a named owner. If the project number is absent, NewProject prompts for a project when interactive; in non-interactive mode it returns project number is required when not running interactively.

The no-results condition is checked only after the item query: an empty item set returns a NoResultsError with the message Project <number> for owner <login> has no items.

## Current table behavior

The table path calls printResults with project.Items.Nodes and constructs a table with the fixed header list Type, Title, Number, Repository, ID: [printResults](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list.go:148).

| Column | Source and empty behavior |
| --- | --- |
| Type | GraphQL content typename, normally Issue, PullRequest, or DraftIssue. |
| Title | Content title. Unknown content types produce an empty string. |
| Number | Issue or pull request number. Draft issues and other content render blank because zero is converted to an empty string. |
| Repository | Issue or pull request nameWithOwner. Draft issues render blank. |
| ID | The ProjectV2Item node ID, rendered without truncation. |

TTY output includes an uppercase, padded header and column alignment. Non-TTY output omits the header and uses tab-separated rows. Existing tests cover both forms for user, organization, and viewer owners; see the TTY assertion at [item_list_test.go:102](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:102) and the non-TTY assertion at [item_list_test.go:212](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:212).

No field name, field ID, field type, or field value is read by this renderer. The current table therefore cannot distinguish an unset field from a field that was not requested for display.

## Current JSON behavior

When an exporter is configured, runList returns before printResults and writes project.DetailedItems(): [runList](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list.go:136). The top-level shape is:

    {
      "items": [serialized items],
      "totalCount": 0
    }

The serializer includes the project item ID and a content object. It builds a field-ID-to-camel-case-name map from project.Fields.Nodes, then places each decoded item field value under that name. The implementation is at [serializeProjectWithItems](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:1776).

Current decoded value forms are:

| GraphQL field-value typename | JSON value currently produced |
| --- | --- |
| ProjectV2ItemFieldDateValue | Date string |
| ProjectV2ItemFieldIterationValue | Object with title, startDate, duration, iterationId |
| ProjectV2ItemFieldNumberValue | Number, represented as float64 in the Go model |
| ProjectV2ItemFieldSingleSelectValue | Selected option name |
| ProjectV2ItemFieldTextValue | Text string |
| ProjectV2ItemFieldMilestoneValue | Object with title, description, dueOn |
| ProjectV2ItemFieldLabelValue | Array of label names |
| ProjectV2ItemFieldPullRequestValue | Array of pull request URLs |
| ProjectV2ItemFieldRepositoryValue | Repository URL |
| ProjectV2ItemFieldUserValue | Array of user logins |
| ProjectV2ItemFieldReviewerValue | Array of team names or user logins |
| Unknown typename | nil |

These conversions are implemented by [projectFieldValueData](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:1717). The JSON path is an existing contract and is separate from the fixed table path. The baseline has no selection input that could change either path.

## GraphQL and pagination contract

queries.Client.ProjectItems accepts an owner, project number, item limit, and optional server-side query. It creates variables for:

- firstItems: the lower of the requested limit and LimitMax, which is 100, or LimitDefault, which is 30, when the supplied limit is zero;
- afterItems: initially null and then the item-page cursor;
- firstFields: always LimitMax, which is 100;
- afterFields: initially null;
- number, login where required by owner type, and query only when a filter is supplied.

The shared query model has one base project shape whose fields connection is fields(first: $firstFields, after: $afterFields). The item connection is either items(first: $firstItems, after: $afterItems) or the same connection with query: $query. The query names are UserProjectWithItems, OrgProjectWithItems, and ViewerProjectWithItems for user, organization, and viewer owners respectively.

The Go type differs for the query argument even when the operation name is the same. The query layer paginates the item connection with paginateAttributes. It does not paginate the fields connection during ProjectItems; only the first 100 field nodes are retained there. The separate ProjectFields method used by field-list does paginate fields.

The relevant model and request code are in [ProjectItems](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:654), [ProjectItem](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:351), and [projectQueryBase](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries.go:183).

ProjectItem.FieldValues requests fieldValues(first: 100) on every item returned by the item query. Each field-value union branch carries a Field object, which supplies field ID and name for value decoding. The query therefore has the raw data needed for existing JSON field serialization and for a future table projection, subject to the explicit 100-node limits and API permissions.

## Error and compatibility invariants

The baseline preserves these behaviors for existing invocations:

1. The five base table columns and their order are fixed.
2. TTY and non-TTY formatting differ as described above.
3. JSON output is selected by --format json; --jq and --template require that format, as implemented by [AddFormatFlags](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmdutil/json_flags.go:146).
4. Owner lookup, interactive project selection, host feature detection, API GraphQL errors, and the no-results error remain on their existing paths.
5. Existing field values in JSON are keyed by human-readable field name, not by an opaque node ID.
6. No field-selection input is accepted in this baseline, so there are no current name-not-found, ambiguous-name, or field-ID-not-found command errors.

The shared resolver code is relevant context but not current item-list behavior. ResolveFieldByName uses case-insensitive matching and reports sorted available names or matching IDs on failure. ResolveFieldByID matches IDs exactly and reports sorted name (id) candidates. Neither is wired into item-list at this commit. See [resolve_fields.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/resolve_fields.go:1).

## Verification evidence in the pinned checkout

The source tree contains focused tests for:

- command parsing and default options in [TestNewCmdList](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:17);
- user, organization, and viewer table output in [item_list_test.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:102);
- JSON shape and item serialization in [TestRunList_JSON](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:523);
- query-enabled and unsupported-host behavior in [TestRunList_WithQuery](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/item-list/item_list_test.go:632);
- item pagination, field request variables, and field-value decoding in [queries_test.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/queries_test.go:68);
- resolver semantics in [resolve_fields_test.go](/private/tmp/matrixspec-p4-cli-exclusive.mJWrMT/source/pkg/cmd/project/shared/queries/resolve_fields_test.go:31).

This bootstrap records test definitions and source evidence. It does not claim that the requested feature has been implemented or that a post-change test run has passed.

## 边界与验证

Confirmed baseline facts are limited to the pinned source and its tests. API responses, permissions, host capabilities, field counts above 100, and runtime TTY width can change outside the checkout. The minimum later-delta validation must preserve the existing tests above and add coverage for the new selection surface without treating current JSON behavior or fixed base columns as optional.
