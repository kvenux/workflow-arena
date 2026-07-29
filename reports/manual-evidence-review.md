# Manual evidence review

This is an evidence-aware, non-condition-aware review of the six formal
`product.diff` bundles. Candidate conditions were not consulted. Scores use
`ground-truth/rubric.md`; tests affect validation confidence, not feature
points.

## Evidence and boundary

Reviewed:

- `ground-truth/contract.md` and `ground-truth/rubric.md`;
- the historical implementation at `ground-truth/reference` and its oracle
  diff;
- `runs/run-01` through `runs/run-06` formal `product.diff`, focused test log,
  Git status, and diff stat.

All six frozen focused commands report success for:

```text
go test ./pkg/cmd/project/item-list ./pkg/cmd/project/shared/queries
```

Five logs report cached package results; run-06 reports an uncached
`item-list` execution. This verifies that the submitted code compiles and its
focused tests pass. It does not verify the omitted contract cases described
below. No points were added for test quantity.

## Provisional score

| Run | CLI /15 | Resolution /15 | Query /15 | Rendering /25 | E2E /15 | Safety /15 | Total |
|---|---:|---:|---:|---:|---:|---:|---:|
| run-01 | 10 | 13 | 6 | 22 | 15 | 11 | **77** |
| run-02 | 10 | 13 | 6 | 22 | 15 | 12 | **78** |
| run-03 | 13 | 13 | 6 | 22 | 15 | 12 | **81** |
| run-04 | 7 | 13 | 6 | 22 | 15 | 12 | **75** |
| run-05 | 10 | 13 | 6 | 22 | 15 | 11 | **77** |
| run-06 | 13 | 13 | 13 | 22 | 15 | 13 | **89** |

The scores are intentionally separated from validation status. The stable
ranking from the observable behavioral gaps is run-06 first, run-03 second,
then run-02, run-01/run-05, and run-04.

## Common findings

### Behavior covered by all candidates

- Both repeatable flags are registered, and order is preserved within each
  name or ID list.
- Name lookup uses the repository's case-insensitive resolver and displays the
  canonical GitHub field name.
- Unknown name and ID errors use the established candidate-bearing resolver
  errors.
- Table headers and cells are associated by field node ID. Missing values
  become empty cells instead of shifting subsequent columns.
- Text, number, select, date, iteration, milestone, repository, labels, pull
  requests, users, reviewers, and unknown values all have reachable rendering
  branches.
- Existing owner/project resolution, item query, exporter path, and table
  printer remain reachable.

These are **Static** findings, with compilation and focused regression tests
also **Verified** by the frozen logs.

### Behavior missed by all candidates

1. **Multiline normalization is absent.** None of the six product diffs removes
   carriage returns or replaces newlines with spaces. A multiline text cell can
   therefore corrupt table row alignment. The oracle implements this in
   `FieldValueNodes.DisplayValue` through a single-line normalization helper.

2. **Ambiguity order is nondeterministic.** Every candidate calls the baseline
   `ResolveFieldByName`, whose ambiguous branch collects matching IDs without
   sorting them. None changes `resolve_fields.go`. The oracle adds
   `sort.Strings(ids)`. Ambiguity is detected, but the deterministic-order part
   of the contract is not met.

3. **Rendering logic duplicates an existing conversion seam.** Runs 01, 03,
   and 05 duplicate the type switch in `item-list`; runs 02, 04, and 06 add a
   second type switch to `queries.go`. The oracle instead builds display
   rendering on the existing `projectFieldValueData` conversion. This is a
   maintainability deduction, not a correctness failure for the covered types.

## Run-by-run review

### run-01 — 77/100

Strengths:

- Broad value rendering and ID-based cell lookup are complete and reachable.
- The mock end-to-end test proves that fields already returned with the item
  query can drive a table column without a preflight request.
- Help includes a realistic repeated-name example.

Gaps:

- `--field` and `--field-id` are accepted together; the candidate's own parser
  test explicitly combines them.
- Field selection with formatted output is not rejected. If the requested
  field resolves, the exporter silently ignores the table-only selection.
- There is no `HasNextPage`/`ProjectFields` path, so fields beyond the first
  definition page cannot resolve.
- Multiline values and deterministic ambiguity ordering are missing.

Validation: focused packages **Verified**; normal-path E2E **Verified** by the
candidate mock; conflicts, pagination, and multiline behavior **Static gaps**.

### run-02 — 78/100

Strengths:

- Clean ID-based header/value alignment and empty-cell behavior.
- `FieldValueNodes.StringValue` centralizes rendering better than a command-only
  switch and covers all required value kinds statically.
- Actionable name and ID diagnostics are directly tested.

Gaps:

- No name/ID mutual exclusion and no formatted-output conflict.
- No field-definition pagination.
- No multiline normalization or deterministic ambiguity sorting.
- Rendering still duplicates the existing `projectFieldValueData` seam, and no
  mocked API-to-table field-selection test was added.

Validation: focused packages **Verified**; core data path **Static**; omitted
contract cases **Static gaps**.

### run-03 — 81/100

Strengths:

- Rejects selected fields with exporter output before the project query.
- Broad type rendering, canonical headers, actionable diagnostics, and
  ID-based cell matching are all reachable.
- Existing no-field and exporter paths remain intact.

Gaps:

- Still permits `--field` and `--field-id` together.
- No field-definition pagination.
- No multiline normalization or deterministic ambiguity sorting.
- Rendering duplicates query-layer conversion logic inside the command.

Validation: focused packages and the exporter-conflict unit test **Verified**;
pagination and missing edge cases **Static gaps**.

### run-04 — 75/100

Strengths:

- Compact implementation with ID-indexed values and all required rendering
  branches.
- Resolution errors stop before table rendering.

Gaps:

- Neither name/ID mutual exclusion nor formatted-output conflict is enforced.
- It rejects selecting the same field twice, even though repeatable selections
  are otherwise ordered and the contract does not specify deduplication. This
  narrows the repeatable-flag behavior unnecessarily.
- No realistic repeated-field example was added to help.
- No field-definition pagination, multiline normalization, or deterministic
  ambiguity sorting.

Evidence hygiene: frozen `git-status.txt` also contains an untracked
`field_value_test.go` and two credential-test temp artifacts. They are absent
from formal `product.diff`, so they received no functional credit or penalty;
they should be treated as bundle pollution.

Validation: formal focused diff **Verified**; omitted behaviors **Static gaps**.

### run-05 — 77/100

Strengths:

- Complete static rendering coverage, ID-based lookup, canonical headers, and
  actionable resolver errors.
- A mocked API-to-table test confirms the normal returned-fields path and no
  unconditional preflight request.
- Help includes a realistic repeated-name example.

Gaps:

- No name/ID mutual exclusion and no formatted-output conflict.
- No field-definition pagination.
- No multiline normalization or deterministic ambiguity sorting.
- Rendering is duplicated in the command instead of reusing the query-layer
  conversion seam.

Evidence hygiene: two credential-test temp artifacts appear in frozen Git
status but not in formal `product.diff`; they do not affect the feature score.

Validation: focused packages and normal-path mock **Verified**; omitted cases
**Static gaps**.

### run-06 — 89/100

Strengths:

- Rejects field selection with formatted output at the command boundary.
- It is the only candidate with a reachable extra-page path. When a requested
  field is absent from the first page, it calls `ProjectFields`, propagates the
  request failure, then resolves against the complete result.
- It avoids a field-list request when no extra columns were requested and
  reuses already-returned definitions on the common first-page path.
- Rendering is shared on `FieldValueNodes`/`ProjectItem`, covers all required
  types, and maps cells by ID.

Gaps:

- `--field` and `--field-id` can still be combined.
- Pagination is conditional on the first resolution failing. If a name has one
  match on page one and a case-insensitive duplicate on a later page, it returns
  early and misses the required ambiguity. The contract and oracle fetch the
  complete definition list whenever extra columns were requested and
  `HasNextPage` is true.
- The pagination test sets `HasNextPage=true` but selects fields already on page
  one, so it exercises the early-return path rather than the `ProjectFields`
  request.
- No multiline normalization or deterministic ambiguity sorting.
- `StringValue` duplicates the existing field-data conversion seam.

Validation: focused packages and formatted-output conflict **Verified**;
normal first-page path **Verified** by mock; actual extra-page request behavior
and multiline behavior **Unverified**, with the later-page ambiguity defect
**Static** from the complete reachable branch.

## Cross-candidate conclusion

All six candidates found the main architectural seam: the item-list query
already returns field definitions and item field values, so the feature can be
added without a normal-path preflight query. The main discriminator is not
basic rendering or test count. It is whether the implementation recovered the
less obvious behavioral contract around CLI conflicts, complete field
definition pagination, deterministic ambiguity, and table-safe normalization.

Run-06 is materially closest because it alone attempts on-demand complete
field retrieval and enforces formatted-output incompatibility. Its remaining
pagination defect is narrow but real. Run-03 is the next strongest because it
also enforces formatted-output safety. Runs 01, 02, 04, and 05 implement a
convincing first-page happy path but silently ignore selected columns under
formatted output and cannot resolve later-page fields.
