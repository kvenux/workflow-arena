# MatrixSpec baseline: Prometheus UTF-8 name escaping and negotiation

## 直接答案

This is a current-state baseline for task `prometheus-utf8-negotiation`, pinned to
checkout `d24220a6c477eef2dfeb12a312e0da66539095e1` at
`/private/tmp/matrixspec-p4-prometheus-exclusive.o749s1/source`. It records the
behavior before the frozen UTF-8 negotiation change. No task implementation or
approval is represented here.

The checkout already accepts UTF-8 metric names when legacy validation is
disabled (the default), and it already quotes names that do not match the
legacy Prometheus name regex. It does not yet implement task-conditioned
standardized name escaping schemes. HTTP negotiation is currently only a
binary choice between legacy Prometheus text and OpenMetrics text: an exact
`application/openmetrics-text` token in `Accept` selects OpenMetrics, while all
other cases select legacy text. Textfile output and Pushgateway requests do
not have an `Accept` input and always use legacy text.

The current behavior is therefore partially UTF-8-aware but not negotiation
aware. The existing label-value escaping behavior is shared by both exposition
serializers and is an invariant for the later delta.

## Baseline identity and scope

- Task ID: `prometheus-utf8-negotiation`
- Source authority: the pinned local checkout only.
- Commit: `d24220a6c477eef2dfeb12a312e0da66539095e1`
- Package version in the checkout: `prometheus_client` `0.22.1`, from
  [`pyproject.toml:5`](../../source/pyproject.toml:5).
- Baseline mode: current state before the requested change; Candidate execution
  is out of scope.
- In-scope current surfaces: name validation, plain-text and OpenMetrics
  encoders, `Accept` selection, WSGI/ASGI/stdlib HTTP serving, Twisted's WSGI
  bridge, textfile output, and Pushgateway requests.
- Out of scope for this baseline: changing source code, selecting a future
  escaping scheme, external documentation updates, network calls, or claiming
  human approval.

The frozen task asks for standardized escaping schemes for metric and label
names, media-type negotiation for plain text and OpenMetrics, safe fallback
for invalid or unsupported negotiation, consistent behavior across the listed
output paths, preservation of label-value escaping and unnegotiated legacy
output, and focused protocol/edge-case tests. Those are future delta
acceptance conditions, not claims about the pinned checkout.

## Current domain model

`CollectorRegistry.collect()` yields metric families. Each family is a
`Metric` with a canonical family name, documentation, type, optional unit, and
`Sample` objects containing a sample name, label map, value, timestamp, and
optional exemplar. The registry can also produce a restricted view for HTTP's
`name[]` query parameter; this happens before encoding in `_bake_output`.
See [`registry.py:21`](../../source/prometheus_client/registry.py:21),
[`registry.py:86`](../../source/prometheus_client/registry.py:86), and
[`registry.py:99`](../../source/prometheus_client/registry.py:99).

Metric construction validates the family name before it enters the registry.
Counters normalize a supplied `_total` suffix into the internal OpenMetrics
counter representation and add `_total`/`_created` sample names while
collecting. Units may be appended to the family name. These transformations
are upstream of exposition and are visible to both encoders; see
[`metrics_core.py:21`](../../source/prometheus_client/metrics_core.py:21) and
[`metrics_core.py:102`](../../source/prometheus_client/metrics_core.py:102).

The exposition layer receives already-collected Python strings and values. It
does not retain a negotiated format in the registry or metric objects. Format
choice is an output-request concern, except for APIs such as textfile and
Pushgateway that call the legacy encoder directly.

## Name validation and current UTF-8 state

The validation module defines two legacy syntaxes:

| Item | Current legacy rule | Current UTF-8-enabled rule |
| --- | --- | --- |
| Metric name | `[a-zA-Z_:][a-zA-Z0-9_:]*` | Any non-empty string that can be UTF-8 encoded |
| Label name | `[a-zA-Z_][a-zA-Z0-9_]*`, excluding `__...` | UTF-8 encodable, excluding `__...` |
| Name storage | Python `str` retained in `Metric`/`Sample` | Same storage; no encoded-name field |

The process-global setting is initialized from
`PROMETHEUS_LEGACY_NAME_VALIDATION` at import time and defaults to `False`.
`enable_legacy_validation()` and `disable_legacy_validation()` mutate that
process-global setting. The relevant implementation is in
[`validation.py:4`](../../source/prometheus_client/validation.py:4),
[`validation.py:9`](../../source/prometheus_client/validation.py:9), and
[`validation.py:35`](../../source/prometheus_client/validation.py:35).

`_is_valid_legacy_metric_name()` and `_is_valid_legacy_labelname()` are also
used during serialization. Consequently, a name can be accepted and stored
when legacy validation is disabled but still be treated as non-legacy by both
encoders. The serialization decision is based on the legacy regex, not on a
per-request negotiation context.

## Current escaping and exposition contracts

### Shared escaping primitives

The OpenMetrics exposition module owns the current name helpers:

- `escape_metric_name(s)` returns `s` unchanged for a legacy metric name;
  otherwise it returns a quoted string containing `_escape(s)`.
- `escape_label_name(s)` follows the same rule using the legacy label-name
  predicate.
- `_escape(s)` replaces backslash with `\\`, newline with `\n`, and double quote
  with `\"`.

These helpers are at [`openmetrics/exposition.py:97`](../../source/prometheus_client/openmetrics/exposition.py:97)
and [`openmetrics/exposition.py:115`](../../source/prometheus_client/openmetrics/exposition.py:115).
The helpers do not select among multiple escaping schemes; quoted output is
the only current representation for non-legacy names.

Label values are not name-negotiated. Plain text uses
`openmetrics._escape(value)` for ordinary label values, and OpenMetrics uses
the same `_escape(value)` in its label rendering. This preserves backslashes,
newlines, and quotes as escaped sequences while leaving ordinary UTF-8 value
characters encoded as UTF-8 bytes. Plain-text usage is visible at
[`exposition.py:251`](../../source/prometheus_client/exposition.py:251), and
OpenMetrics usage at [`openmetrics/exposition.py:42`](../../source/prometheus_client/openmetrics/exposition.py:42).

Help text is escaped independently of name escaping. The plain encoder uses
the same backslash/newline replacements inline; the OpenMetrics encoder calls
`_escape()` for documentation. Exemplar values in OpenMetrics are escaped
with the same three replacements, while exemplar label names currently use
their raw string form. This is existing behavior, not a proposed change.

### Legacy Prometheus text encoder

`prometheus_client.exposition.generate_latest(registry)` returns UTF-8 encoded
bytes and emits the `text/plain; version=0.0.4; charset=utf-8` content type
when served through the HTTP selection path. It:

1. Converts internal counter/info/stateset/gaugehistogram types to the legacy
   text view.
2. Escapes HELP documentation and metric names.
3. Emits legacy sample names directly when they match the legacy metric regex.
4. Emits a non-legacy sample name inside a brace label set, using the quoted
   `escape_metric_name()` result as the metric-name entry.
5. Emits label names through `escape_label_name()` and label values through
   `_escape()`.
6. Converts timestamps to integer milliseconds.

The implementation is at [`exposition.py:248`](../../source/prometheus_client/exposition.py:248).
There is no `scheme`, `encoding`, or request parameter on this public function.
For example, with a UTF-8/non-legacy family name and label name, the current
plain result has the shape:

```text
# HELP "温度.metric" 说明\nline
# TYPE "温度.metric" gauge
{"温度.metric","区域.label"="北京\n\"\\"} 1.0
```

### OpenMetrics text encoder

`prometheus_client.openmetrics.exposition.generate_latest(registry)` also
returns UTF-8 encoded bytes, but emits OpenMetrics metadata and an ending
`# EOF`. It uses the same current name helpers and value escaping, adds
`# UNIT` when present, preserves OpenMetrics sample/exemplar rules, and renders
the non-legacy sample name as a quoted name entry in the label set. Its media
type is `application/openmetrics-text; version=1.0.0; charset=utf-8`.
See [`openmetrics/exposition.py:23`](../../source/prometheus_client/openmetrics/exposition.py:23)
and [`openmetrics/exposition.py:93`](../../source/prometheus_client/openmetrics/exposition.py:93).

The current OpenMetrics result for the same example differs in format details
such as a space after the quoted metric-name entry and the final EOF marker:

```text
# HELP "温度.metric" 说明\nline
# TYPE "温度.metric" gauge
{"温度.metric", "区域.label"="北京\n\"\\"} 1.0
# EOF
```

### Content negotiation as implemented today

`choose_encoder(accept_header)` is a simple token scan. It substitutes an
empty string for a falsey header, splits on commas, strips everything after the
first semicolon, and selects OpenMetrics only when the remaining token is
exactly `application/openmetrics-text`. Otherwise it returns the legacy
encoder and `CONTENT_TYPE_LATEST`. See
[`exposition.py:317`](../../source/prometheus_client/exposition.py:317).

Important current consequences:

- `None`, an empty header, `text/plain`, `*/*`, and an unsupported media type
  fall back to legacy text.
- `application/openmetrics-text; version=1.0.0` selects OpenMetrics, but the
  version parameter is not validated.
- `application/openmetrics-text;q=0` also selects OpenMetrics; quality values
  are ignored.
- Matching is case-sensitive and there is no wildcard or precedence model.
- A matching OpenMetrics token anywhere in a comma-separated header wins,
  regardless of order or other entries.
- There is no invalid-header exception path; malformed input normally falls
  through to legacy text unless the simple split still exposes the exact token.

The current gzip scan is separate: it case-folds the token `gzip` but also
ignores quality values. `_bake_output` first selects the encoder, optionally
restricts the registry using `name[]`, then serializes and optionally gzip
compresses the bytes, returning status, headers, and body. See
[`exposition.py:99`](../../source/prometheus_client/exposition.py:99) and
[`exposition.py:326`](../../source/prometheus_client/exposition.py:326).

## Current output surfaces

| Surface | Entry point | Current format input | Current result |
| --- | --- | --- | --- |
| Direct plain output | `exposition.generate_latest` | None | Legacy text serializer, UTF-8 bytes |
| Direct OpenMetrics output | `openmetrics.exposition.generate_latest` | None | OpenMetrics serializer, UTF-8 bytes |
| WSGI app | `make_wsgi_app` | `HTTP_ACCEPT`, `HTTP_ACCEPT_ENCODING` | Shared `_bake_output` decision |
| Standard-library handler | `MetricsHandler.do_GET` | `Accept`, `Accept-Encoding` | Shared `_bake_output` decision |
| ASGI app | `make_asgi_app` | decoded `accept` and `accept-encoding` headers | Shared `_bake_output` decision |
| Twisted | `MetricsResource` | WSGI request environment | Delegates to `make_wsgi_app` |
| Textfile | `write_to_textfile` | None | Always direct legacy `generate_latest` |
| Pushgateway PUT/POST | `push_to_gateway`, `pushadd_to_gateway` | None | Always legacy bytes and legacy content type |
| Pushgateway DELETE | `delete_from_gateway` | None | Empty body, but sends the legacy content type header |

The WSGI app also handles `OPTIONS`, rejects non-GET methods, and serves an
empty `/favicon.ico` response without invoking `_bake_output`; the normal GET
path is the negotiated path at [`exposition.py:114`](../../source/prometheus_client/exposition.py:114).
`MetricsHandler` reads its request headers and passes them to the same helper
at [`exposition.py:334`](../../source/prometheus_client/exposition.py:334).
The ASGI adapter joins repeated headers after case-insensitive byte-name
matching and encodes the selected response headers back to bytes; see
[`asgi.py:8`](../../source/prometheus_client/asgi.py:8).
Twisted constructs a `WSGIResource` around `exposition.make_wsgi_app`, so it
does not have a separate negotiation implementation; see
[`twisted/_exposition.py:1`](../../source/prometheus_client/twisted/_exposition.py:1).

### Textfile behavior

`write_to_textfile(path, registry)` writes `generate_latest(registry)` to a
process/thread-specific temporary file and atomically renames it into place,
removing the temporary file on failure. It has no request headers or format
argument and therefore cannot select OpenMetrics or a name scheme. See
[`exposition.py:372`](../../source/prometheus_client/exposition.py:372).

### Pushgateway behavior

`push_to_gateway` uses PUT, `pushadd_to_gateway` uses POST, and
`delete_from_gateway` uses DELETE. `_use_gateway` builds the URL from the job
and sorted grouping key, base64-encoding empty or slash-containing path
values. For non-DELETE operations it always obtains the body from the legacy
`generate_latest`, and every operation passes
`('Content-Type', CONTENT_TYPE_LATEST)` to the handler. The handler then makes
the HTTP request; it does not receive an `Accept` header from this API. See
[`exposition.py:508`](../../source/prometheus_client/exposition.py:508),
[`exposition.py:617`](../../source/prometheus_client/exposition.py:617), and
[`exposition.py:652`](../../source/prometheus_client/exposition.py:652).

## Current failure and edge behavior

- With legacy validation enabled, non-legacy metric or label names fail during
  construction with `ValueError`; with the default disabled setting, UTF-8
  names can be stored subject to the current encoding/reserved-name checks.
- Serializer errors are not converted into a negotiated fallback. The
  encoder annotates an exception with the metric family and re-raises it.
- The HTTP path does not catch serializer errors and does not generate a
  format-specific error response.
- The plain serializer has no OpenMetrics EOF marker and does not emit
  OpenMetrics exemplars as a separate protocol feature; the OpenMetrics
  serializer validates exemplar placement and can raise `ValueError`.
- No per-request state is attached to a metric or registry. Concurrent HTTP
  requests can select different encoders because the selection is local to
  `_bake_output`; the global legacy-validation switch is separate process
  state.
- The current serializers write Python strings and encode the complete output
  as UTF-8 at the end. There is no explicit handling for invalid HTTP charset
  declarations or for a negotiated name escape that cannot be represented.

## Existing evidence and focused baseline tests

The existing tests establish the following current contracts:

- Plain exposition covers counter suffix handling, non-legacy names, Unicode
  help/label values, backslash/newline/quote escaping, timestamps, and encoder
  selection in [`tests/test_exposition.py:45`](../../source/tests/test_exposition.py:45),
  [`tests/test_exposition.py:155`](../../source/tests/test_exposition.py:155),
  [`tests/test_exposition.py:161`](../../source/tests/test_exposition.py:161), and
  [`tests/test_exposition.py:487`](../../source/tests/test_exposition.py:487).
- OpenMetrics covers UTF-8 values, escaped values, exemplars, timestamps, and
  EOF framing in [`tests/openmetrics/test_exposition.py:222`](../../source/tests/openmetrics/test_exposition.py:222).
- WSGI covers default legacy output and gzip handling in
  [`tests/test_wsgi.py:46`](../../source/tests/test_wsgi.py:46).
- ASGI has explicit OpenMetrics/plain content-type checks in
  [`tests/test_asgi.py:175`](../../source/tests/test_asgi.py:175), but the
  optional ASGI dependency is unavailable in this environment.
- Twisted is an optional integration test in
  [`tests/test_twisted.py:23`](../../source/tests/test_twisted.py:23).
- There are no baseline tests for standardized name schemes, quality-factor
  rejection, invalid media-type parameters, negotiated textfile output, or
  negotiated Pushgateway requests.

The no-cache focused run from the pinned checkout was:

```text
PYTHONDONTWRITEBYTECODE=1 python3 -m pytest -p no:cacheprovider \
  tests/test_exposition.py -k 'not TestPushGateway' \
  tests/test_wsgi.py tests/test_asgi.py \
  tests/openmetrics/test_exposition.py tests/test_twisted.py
69 passed, 9 skipped, 18 deselected
```

The full same-file selection also attempted the Pushgateway tests and
produced 69 passed, 9 skipped, and 18 failures. Every failure occurred while
the test fixture tried to bind a localhost ephemeral socket and raised
`PermissionError: [Errno 1] Operation not permitted` in the sandbox; no
assertion failure was observed. The ASGI and Twisted tests were skipped due to
missing optional dependencies. No source files were changed by the test run.

## 边界与验证

Confirmed facts are limited to the pinned local source, its checked-in tests,
the local test runner, and the direct serializer/selector probes recorded
above. The future standardized scheme names, exact `Accept` grammar, and
desired precedence rules are not inferred here; they remain requirements to
resolve from the frozen task and its later delta workflow.

For the later delta, the minimum verification boundary is to preserve the
unnegotiated legacy outputs and label-value escaping, exercise every HTTP
adapter through the shared selection path, explicitly test invalid/unsupported
negotiation fallback, and separately verify textfile and gateway request
headers/bodies. Socket-based gateway and optional-framework tests need an
environment that permits local listeners and has their cached optional
dependencies installed. This baseline itself contains only this specification
and the companion current-architecture design.
