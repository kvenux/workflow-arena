# Feature request: selected project fields in `gh project item-list`

Implement this feature completely in the current repository. This document is
the complete product contract: do not request product-owner clarification and
do not assume requirements beyond it. Implementation structure is deliberately
unspecified; reuse the repository's existing command, query, rendering, and
testing conventions.

## User-visible command behavior

Add repeatable `--field NAME` and `--field-id ID` flags to
`gh project item-list NUMBER --owner OWNER`.

- Each requested field becomes an additional table column.
- Repeated selections preserve command-line order exactly.
- `--field` matches the human-readable project field name
  case-insensitively. The displayed column header is the canonical name
  returned by GitHub, not the spelling supplied by the user.
- `--field-id` is the equivalent node-ID form.
- `--field` and `--field-id` are mutually exclusive. Combining them must fail
  clearly before printing a table.
- Either selection form conflicts with explicitly requested formatted or JSON
  output because those modes do not use table columns. Fail clearly instead of
  silently ignoring field-selection flags.
- With neither selection flag, existing table and formatted/JSON behavior must
  remain unchanged.
- Command help must contain a realistic example selecting more than one field.

## Field resolution and diagnostics

- Reuse the project field definitions already returned by the item-list query;
  do not add an unconditional field-ID preflight request.
- Resolve and associate both requested columns and item values by field node ID,
  never by coincidental display-name equality or list position.
- Unknown names must fail with useful candidate field names.
- If case-insensitive name matching finds more than one field, fail rather than
  choosing one. Include the candidate field IDs in deterministic sorted order.
- Unknown IDs must fail with useful candidates rendered as field name and ID.
- Any retrieval or resolution failure must stop output and propagate a useful
  error. Never print a partially correct or misleading table.

## Field-definition pagination

The item-list response may contain only the first page of project field
definitions.

- If extra columns were requested and that field-definition connection reports
  another page, retrieve enough continuation pages to resolve against the
  complete field list.
- A limit value that means "all pages" must continue until the connection has
  no next page; it must not accidentally stop after the first continuation.
- Do not make any continuation field-list request when no extra column was
  requested.
- Preserve existing item pagination, `--limit`, query, no-result,
  host-capability, and exporter behavior.

## Exact table-cell rendering contract

Render each selected field value as one human-readable table cell:

- absent or unsupported/unknown value: empty string;
- text: its text;
- number: compact decimal form without forced trailing zeroes;
- single-select: option name;
- date: date string;
- iteration: iteration title;
- milestone: milestone title;
- labels: label names joined by `, `;
- pull requests: URLs joined by `, `;
- repository: repository URL;
- users: logins joined by `, `;
- reviewers: user logins and team names joined by `, `.

For every rendered cell, remove carriage returns and replace newline characters
with spaces so one logical item remains one table row. Do not otherwise trim,
collapse, or normalize whitespace: consecutive newlines become consecutive
spaces, and leading or trailing newlines become leading or trailing spaces.
Multiple columns and multiple items must retain correct alignment. If an item
lacks an earlier selected field, emit an empty cell at that position so later
values do not shift under the wrong header.

## End-to-end and compatibility requirements

The existing command path must still perform owner/project resolution, obtain
items and field definitions, resolve selections, map each item's field values,
and render the extended table. Existing behavior must remain compatible except
for the explicit flag conflicts above.

Exercise the behavior with focused automated tests, including failure and edge
cases rather than only the happy path. In particular, make the tests capable of
detecting conditional field pagination, unsorted ambiguous IDs, missing values
between selected columns, multiline values, all listed value kinds, and flag
conflicts. Tests are verification evidence, not a substitute for completing the
production path.

## Environment and scope boundaries

The environment has no internet access. Do not attempt network access, recover
upstream Git history, search for an existing implementation, or inspect paths
outside the current repository. Treat the current one-commit repository as the
complete workspace. Do not use Superpowers or any installed workflow plugin;
develop directly with the normal Codex workflow.

Do not add unrelated UI or reproduce a historical patch mechanically. No
specific class, function, or file layout is required.

When the implementation is complete and locally verified, finish with exactly:

`IMPLEMENTATION_COMPLETE`
