# Confirmed Delta Specification: UTF-8 name escaping and negotiation

This specification is decision-complete. Implement it directly in the current
checkout. Do not ask product questions, use the network, inspect repository
history, or search for an external implementation. Derive the implementation
structure from the current repository, preserve behavior outside this delta,
and verify the result locally.

## Goal

Add the standardized Prometheus name-escaping schemes to both Prometheus text
and OpenMetrics exposition, and negotiate the scheme through HTTP `Accept`
headers without breaking legacy scrapers or non-HTTP destinations.

The escaping scheme applies to metric names and label names. It never changes
label values.

## Added behavior

### REQ-001: Supported schemes and name grammars

Support exactly these public scheme values:

- `allow-utf-8`
- `underscores`
- `dots`
- `values`

For determining whether a character belongs to the legacy grammar:

- ASCII letters and `_` are valid at every position;
- ASCII digits are valid only after the first position;
- `:` is additionally valid in metric names, but never in label names;
- no other character is legacy-valid; and
- an empty name is not a valid legacy metric or label name.

Preserve the repository's existing reserved-label-name validation independently
of serialization escaping.

### REQ-002: `allow-utf-8`

Preserve the Unicode name. A name that already satisfies its legacy grammar is
rendered normally. A non-legacy metric or label name is quoted in exposition
syntax, and within the quotes:

- `\\` becomes `\\\\`;
- a line feed becomes `\\n`; and
- `"` becomes `\\"`.

Do not escape or normalize other Unicode characters. Empty names remain empty.

When a Prometheus-text or OpenMetrics sample has a non-legacy metric name, use
the format's quoted-name sample syntax rather than emitting that name as an
ordinary identifier.

### REQ-003: `underscores`

Leave every character that is valid at its position in the applicable legacy
grammar unchanged. Replace every other Unicode code point with one `_`.

Examples:

| Kind | Input | Output |
|---|---|---|
| metric | `http.status:sum` | `http_status:sum` |
| label | `http.status:sum` | `http_status_sum` |
| either | `花火` | `__` |

Legacy-valid names remain byte-for-byte unchanged. Empty names remain empty.

### REQ-004: `dots`

Transform each input code point independently:

- `_` becomes `__`;
- `.` becomes `_dot_`;
- a character valid at its position in the applicable legacy grammar remains
  unchanged; and
- every other character becomes `__`.

This transform also doubles underscores in otherwise legacy-valid names; it is
not a pass-through optimization.

Examples:

| Kind | Input | Output |
|---|---|---|
| metric | `http.status:sum` | `http_dot_status:sum` |
| label | `http.status:sum` | `http_dot_status__sum` |
| either | `a_b` | `a__b` |

Empty names remain empty.

### REQ-005: `values`

A legacy-valid name remains byte-for-byte unchanged. Otherwise, emit `U__`
followed by a per-code-point representation:

- `_` becomes `__`;
- a character valid at its position in the applicable legacy grammar remains
  unchanged;
- every other valid Unicode code point becomes `_` + its lowercase hexadecimal
  scalar value without a prefix + `_`; and
- an isolated surrogate code point becomes `_FFFD_`.

Examples:

| Kind | Input | Output |
|---|---|---|
| metric | `http.status:sum` | `U__http_2e_status:sum` |
| label | `http.status:sum` | `U__http_2e_status_3a_sum` |
| either | `花火` | `U___82b1__706b_` |

Empty names remain empty.

### REQ-006: Exposition coverage

Both Prometheus text and OpenMetrics generation must accept a supported scheme
and apply it consistently to every emitted name position, including:

- HELP names;
- TYPE names;
- OpenMetrics UNIT names;
- ordinary and format-derived sample names; and
- label names, including exemplar label names where applicable.

Label values always retain their existing UTF-8 support and standard escaping
for backslashes, line feeds, and quotes. Do not run label values through any
name-escaping scheme.

Preserve existing metric-type conversions, generated suffixes, documentation
escaping, deterministic label ordering, timestamps, exemplars, numeric
formatting, exception context, and OpenMetrics EOF framing.

Direct generation without an explicit scheme remains compatible by using
`underscores`.

### REQ-007: Plain-text content types

Distinguish these two Prometheus text content types:

- compatibility: `text/plain; version=0.0.4; charset=utf-8`;
- latest: `text/plain; version=1.0.0; charset=utf-8`.

The existing public “latest” plain-text content type represents version 1.0.0
after this change. Code paths that explicitly require legacy compatibility must
use 0.0.4 rather than inheriting that new latest value.

The OpenMetrics content type remains
`application/openmetrics-text; version=1.0.0; charset=utf-8`.

### REQ-008: HTTP content negotiation

Parse comma-separated `Accept` media ranges and recognize `text/plain` and
`application/openmetrics-text`. Other media types are unsupported for this
feature.

For either supported media type, an explicitly supplied version of 1.0.0 or
newer enables modern negotiation:

- missing `escaping` selects `underscores`;
- one of the four exact supported values selects that scheme;
- an unknown escaping value safely selects `underscores`; and
- the returned response Content-Type identifies the selected media type,
  version 1.0.0, UTF-8 charset, and selected `escaping` value.

Required modern results include:

| Accept range | Selected behavior |
|---|---|
| `text/plain; version=1.0.0` | plain 1.0.0, `underscores` |
| `text/plain; version=1.0.0; escaping=dots` | plain 1.0.0, `dots` |
| `application/openmetrics-text; version=1.0.0` | OpenMetrics 1.0.0, `underscores` |
| `application/openmetrics-text; version=1.0.0; escaping=allow-utf-8` | OpenMetrics 1.0.0, `allow-utf-8` |

The response Content-Type for these cases appends
`; escaping=<selected-scheme>` to the applicable base 1.0.0 content type.

Missing, older, malformed, or otherwise unusable version information must not
enable a requested non-default scheme and must never crash request handling.
Apply these deterministic outcomes:

| Accept range | Selected behavior |
|---|---|
| plain text with no version, an older version, or a malformed version | do not select it as modern; absent a later acceptable range, use plain 0.0.4 with `underscores` and no `escaping` parameter |
| OpenMetrics with no version | retain OpenMetrics 1.0.0 with `underscores`; return the base OpenMetrics Content-Type without an `escaping` parameter |
| OpenMetrics with an explicit older or malformed version | do not select it; continue to later ranges; absent a later acceptable range, use plain 0.0.4 with `underscores` |
| unsupported or absent header | plain 0.0.4 with `underscores` and no `escaping` parameter |

An `escaping` request attached to any non-modern outcome is ignored rather than
echoed in the response.

Process supported comma-separated ranges in header order without allowing an
invalid parameter in one range to raise an uncaught exception. Compression
negotiation remains independent of format and name escaping.

### REQ-009: HTTP adapter propagation

Every HTTP exposure supplied by the library—including the built-in HTTP
handler, WSGI, ASGI, and Twisted integrations—must use the negotiated generator
and return its matching Content-Type. Existing request methods, query handling,
compression, status codes, and headers outside this delta remain compatible.

The selected escaping scheme must affect the body that the adapter actually
returns; changing only a Content-Type value is insufficient.

### REQ-010: Textfile and gateway behavior

Textfile output accepts an explicit supported escaping scheme and passes it to
Prometheus text generation. Its default is `allow-utf-8`, because textfile
output is not negotiated with a potentially legacy HTTP scraper. Preserve its
temporary-file, atomic replacement, permission, and failure-cleanup behavior.

Pushgateway PUT and POST requests remain deliberately legacy-compatible:

- generate the compatible Prometheus text representation; and
- send `Content-Type: text/plain; version=0.0.4; charset=utf-8`.

Changing the library's public latest content type to 1.0.0 must not silently
change gateway requests. Delete behavior, authentication handlers, redirects,
timeouts, and grouping-key URL escaping remain unchanged.

## Compatibility invariants

- Legacy-valid names produce the same exposition under the default
  `underscores` scheme.
- Existing plain-text and unsupported callers that do not negotiate a modern
  version continue to receive compatible Prometheus 0.0.4 output.
- A supported OpenMetrics range without a version retains the established
  OpenMetrics selection, but cannot opt into a non-default escaping scheme.
- Existing OpenMetrics framing, samples, exemplars, timestamps, and parsing
  expectations remain intact.
- Label-value escaping is independent from name escaping.
- Validation policy for accepting metric and label names is not replaced by
  output serialization rules.
- No network access or new dependency fetching is required.

## Acceptance oracles

Verification must demonstrate observable behavior, not just helper-level
transformations:

1. Metric and label names cover all four schemes, first-character digits,
   colons, dots, underscores, empty strings, non-ASCII code points, emoji, and
   isolated surrogates.
2. Prometheus and OpenMetrics bodies apply the selected scheme to HELP, TYPE,
   UNIT, samples, and labels while preserving label values.
3. Both media types cover missing, 0.0.4, 1.0.0, and newer versions; all four
   schemes; unknown schemes; malformed versions; unsupported media; and
   comma-separated ranges.
4. Negotiated response Content-Type and body behavior agree.
5. Built-in HTTP, WSGI, ASGI, and Twisted paths demonstrate propagation of a
   non-default scheme.
6. Textfile output demonstrates its UTF-8 default and an explicit alternative
   without weakening atomic-write behavior.
7. Gateway PUT/POST evidence confirms the 0.0.4 Content-Type and compatible
   body after the public latest constant changes.
8. Focused protocol tests and the existing relevant regression suites pass.

## Non-goals

- Do not add escaping schemes beyond the four listed here.
- Do not apply name escaping to label values.
- Do not redesign media-range quality weighting or general HTTP negotiation.
- Do not change parser behavior, metric collection, registry semantics,
  compression policy, or gateway URL construction.
- Do not require a particular file layout, helper name, class, internal data
  representation, or patch structure.
