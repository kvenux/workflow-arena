# MatrixSpec current architecture baseline

## 直接答案

The pinned client has a centralized collection model and a mostly centralized
exposition path, but not a centralized name-escaping policy. The legacy plain
encoder imports the OpenMetrics name/value helpers, while the OpenMetrics
encoder owns those helpers and adds its own framing and sample rules. HTTP
format choice is centralized in `exposition._bake_output` and
`choose_encoder`; WSGI, the stdlib handler, ASGI, and Twisted converge there.
Textfile output and Pushgateway bypass that request-time path and call the
legacy encoder directly.

This is the architecture before the requested change. It exposes the key
future-delta seams without prescribing an implementation: name representation
is chosen inside serializer calls, HTTP media selection is a string scan, and
non-HTTP outputs have no negotiation context. No new architecture has been
applied in this document.

## System boundary and ownership

| Component | Responsibility in the pinned checkout | Evidence |
| --- | --- | --- |
| `validation.py` | Process-global legacy name validation and legacy-shape predicates | [`validation.py:9`](../../source/prometheus_client/validation.py:9), [`validation.py:52`](../../source/prometheus_client/validation.py:52) |
| `metrics_core.py` / `metrics.py` | Validate and construct metric families/samples; normalize type suffixes and units | [`metrics_core.py:21`](../../source/prometheus_client/metrics_core.py:21), [`metrics.py:25`](../../source/prometheus_client/metrics.py:25) |
| `registry.py` | Register collectors, detect names, collect families, create restricted registries | [`registry.py:37`](../../source/prometheus_client/registry.py:37), [`registry.py:86`](../../source/prometheus_client/registry.py:86) |
| `openmetrics/exposition.py` | OpenMetrics serializer, current quoted-name helpers, shared value escaping primitives | [`openmetrics/exposition.py:23`](../../source/prometheus_client/openmetrics/exposition.py:23), [`openmetrics/exposition.py:97`](../../source/prometheus_client/openmetrics/exposition.py:97) |
| `exposition.py` | Legacy serializer, HTTP negotiation, WSGI/stdlib serving, textfile, Pushgateway | [`exposition.py:99`](../../source/prometheus_client/exposition.py:99), [`exposition.py:248`](../../source/prometheus_client/exposition.py:248), [`exposition.py:617`](../../source/prometheus_client/exposition.py:617) |
| `asgi.py` | Adapt ASGI scope headers and response messages to `_bake_output` | [`asgi.py:8`](../../source/prometheus_client/asgi.py:8) |
| `twisted/_exposition.py` | Wrap the WSGI app as a Twisted `WSGIResource` | [`twisted/_exposition.py:1`](../../source/prometheus_client/twisted/_exposition.py:1) |
| tests | Assert current serialization, HTTP adapter, optional integration, textfile, and gateway contracts | [`tests/test_exposition.py:45`](../../source/tests/test_exposition.py:45), [`tests/test_wsgi.py:46`](../../source/tests/test_wsgi.py:46) |

The source of truth for collected metric data is the registry/collector graph.
Encoded exposition bytes, content types, and request headers are derived at
the output boundary; they must not be treated as registry state.

## Collection-to-output data flow

```text
Metric constructors / custom collectors
              |
              v
      CollectorRegistry.collect()
              |
              +--------------------------+
              |                          |
              v                          v
     _bake_output(...)              direct legacy path
              |                    (textfile/gateway)
              v                          |
       choose_encoder                  v
       /             \          exposition.generate_latest
      /               \                |
     v                 v               v
plain generate_latest  OpenMetrics     UTF-8 bytes
                       generate_latest
      \               /
       v             v
       headers + optional gzip
              |
              v
       WSGI / stdlib / ASGI
       (Twisted wraps WSGI)
```

The registry yields Python objects, not pre-escaped names. Each serializer
decides whether a metric/sample/label name matches a legacy regex at render
time. This means output formatting is a pure downstream transformation of
the collected snapshot, apart from collector execution and the optional
restricted registry.

## Detailed responsibility chains

### Name lifecycle

1. A public metric wrapper builds a full family name from namespace,
   subsystem, base name, and unit. Counter names ending in `_total` are
   normalized before internal representation.
2. `Metric.__init__` calls `_validate_metric_name`; label-bearing wrappers
   call `_validate_labelnames`. Whether non-legacy UTF-8 names are accepted is
   controlled by the process-global validation switch.
3. `CollectorRegistry` stores collector-to-series name mappings and later
   yields `Metric` families and `Sample` records.
4. The selected serializer checks the legacy predicates again. Legacy names
   are emitted directly; non-legacy names are quoted and escaped by the
   current OpenMetrics helper functions.

The architectural consequence is that acceptance and representation are
separate decisions. The validation switch governs whether a name can enter
the model; it does not carry an escaping scheme into a request. The relevant
construction path is visible at [`metrics_core.py:21`](../../source/prometheus_client/metrics_core.py:21)
and the current representation path at
[`openmetrics/exposition.py:97`](../../source/prometheus_client/openmetrics/exposition.py:97).

### Plain and OpenMetrics serializers

The two encoders iterate the same collector protocol but have distinct framing
responsibilities:

```text
registry.collect()
   |
   +--> exposition.generate_latest
   |       - legacy type munging
   |       - HELP/TYPE and samples
   |       - millisecond timestamps
   |       - no EOF
   |
   +--> openmetrics.exposition.generate_latest
           - HELP/TYPE/UNIT
           - OpenMetrics suffix/exemplar rules
           - native OpenMetrics timestamp rendering
           - # EOF
```

The plain encoder calls `openmetrics.escape_metric_name`,
`openmetrics.escape_label_name`, and `openmetrics._escape` rather than
defining independent name/value helpers. This gives both formats common
current escaping for ordinary names and label values, but also couples plain
output to OpenMetrics module internals. See
[`exposition.py:251`](../../source/prometheus_client/exposition.py:251) and
[`openmetrics/exposition.py:42`](../../source/prometheus_client/openmetrics/exposition.py:42).

The OpenMetrics encoder itself owns name helper definitions and uses quoted
names for anything outside the legacy character set. It has special handling
for a non-legacy sample name: the name becomes the first item in a brace label
set, with ordinary labels following it. The plain encoder follows the same
shape but without the OpenMetrics spacing and EOF framing.

### HTTP request path

All normal HTTP adapters converge on this sequence:

```text
request headers + query string
              |
              v
   adapter extracts Accept / Accept-Encoding
              |
              v
 _bake_output(registry, accept, encoding, params, disable_compression)
              |
              +--> choose_encoder(accept)
              +--> restricted_registry(name[]) if requested
              +--> selected encoder(registry)
              +--> gzip.compress(output) if selected
              v
       status, headers, bytes
```

WSGI reads `HTTP_ACCEPT` and `HTTP_ACCEPT_ENCODING`, then handles method and
favicon special cases before calling `_bake_output` for normal GET requests.
The stdlib `MetricsHandler` reads `Accept` and `Accept-Encoding` directly and
always serves its GET path through `_bake_output`. ASGI decodes matching
header names/values from the byte header list, joins repeated values with
commas, and converts response header strings back to bytes. Twisted simply
wraps the WSGI app, so any Twisted behavior is inherited from the WSGI chain.
Evidence: [`exposition.py:114`](../../source/prometheus_client/exposition.py:114),
[`exposition.py:334`](../../source/prometheus_client/exposition.py:334),
[`asgi.py:14`](../../source/prometheus_client/asgi.py:14), and
[`twisted/_exposition.py:6`](../../source/prometheus_client/twisted/_exposition.py:6).

`choose_encoder` is intentionally not a general HTTP `Accept` parser in the
current architecture. It performs comma/semicolon string splitting and
returns a callable plus content type. There is no intermediate negotiation
object, no quality score, no supported-scheme enum, and no error result. This
is the direct seam for any later protocol negotiation work, but the baseline
does not choose how that seam should be redesigned.

### Textfile path

The textfile path is deliberately request-free:

```text
write_to_textfile(path, registry)
       |
       +--> exposition.generate_latest(registry)
       +--> write temporary .pid.thread file
       +--> atomic rename to requested path
```

Its atomic publication behavior is independent of encoding. Because the
public API accepts only a path and registry, it has no media type, `Accept`
header, or format context. See [`exposition.py:372`](../../source/prometheus_client/exposition.py:372).

### Pushgateway path

Pushgateway operations use a different request builder but share the legacy
serialization path:

```text
push_to_gateway / pushadd_to_gateway / delete_from_gateway
                            |
                            v
                 _use_gateway(method, ...)
                            |
                URL + grouping-key escaping
                            |
            non-DELETE: generate_latest(registry)
                            |
       handler(url, method, timeout, headers, data)()
```

The grouping-key encoder is URL/path behavior, not metric-name exposition
escaping: empty or slash-containing values use URL-safe base64 markers, and
other values use `quote_plus`. The request body for PUT/POST is legacy
`generate_latest` output, and the header is the legacy plain content type.
DELETE has no body but retains the same content type header. Custom auth,
TLS, and redirect handlers wrap the same request contract and do not supply an
`Accept` negotiation input. See [`exposition.py:393`](../../source/prometheus_client/exposition.py:393)
and [`exposition.py:634`](../../source/prometheus_client/exposition.py:634).

## Current state and coupling map

| Concern | Current owner | Consumers | Coupling/limitation |
| --- | --- | --- | --- |
| Accepting non-legacy names | `validation.py` | metric constructors, parsers | Process-global; not request scoped |
| Detecting legacy output names | `validation.py` predicates | both serializers, parsers | Same regex decides all current output forms |
| Name quoting/escaping | OpenMetrics exposition helpers | OpenMetrics and plain serializer | Plain serializer reaches into OpenMetrics internals |
| Label-value escaping | `_escape` | both serializers; OpenMetrics exemplars | Not parameterized by negotiated name format |
| Format selection | `choose_encoder` | WSGI, stdlib, ASGI, Twisted through WSGI | Exact token scan; ignores q/version semantics |
| Compression selection | `gzip_accepted` | `_bake_output` | Separate simplistic token scan; ignores q values |
| Atomic file publication | `write_to_textfile` | Node exporter users | Always plain; no negotiation context |
| Gateway body/header | `_use_gateway` | Push/PushAdd/Delete APIs | Always plain; custom handler receives fixed contract |
| Protocol-specific framing | each encoder | direct callers and `_bake_output` | No common format context object |

The most important current architectural invariant is that a selected encoder
changes protocol framing and metadata, while the registry remains unchanged.
The most important current gap relative to the frozen task is that name
representation is hard-coded inside the encoder helpers and cannot be
selected independently for the same protocol.

## Current error and fallback boundaries

There are three different fallback/error boundaries:

1. **Construction:** invalid names can raise `ValueError` before registration.
   The caller can change the process-global legacy-validation mode, but this is
   not a request-level fallback.
2. **Negotiation:** unsupported or absent `Accept` tokens silently choose
   legacy text. A token with `q=0` is not rejected because q-values are not
   interpreted. No negotiation exception is raised by `choose_encoder`.
3. **Serialization:** errors from collectors or serializers are annotated with
   the metric family and re-raised. `_bake_output` does not catch them and
   cannot safely switch to another encoder after partial serialization.

This separation matters for later delta work: safe fallback for an invalid
negotiation is distinct from fallback for invalid metric data, and neither is
currently expressed as a shared result type.

## Test architecture and observed baseline

The checked-in tests are organized by output/adapter surface:

- `tests/test_exposition.py` covers both direct plain exposition and the
  Pushgateway request contract, plus `choose_encoder`.
- `tests/openmetrics/test_exposition.py` covers OpenMetrics framing,
  exemplars, timestamps, UTF-8 values, and escaping.
- `tests/test_wsgi.py` exercises the WSGI app and gzip response behavior.
- `tests/test_asgi.py` exercises the ASGI response protocol and content type
  selection when its optional dependency is available.
- `tests/test_twisted.py` exercises the WSGI-backed Twisted resource when
  Twisted is available.

The baseline runner used `PYTHONDONTWRITEBYTECODE=1` and
`-p no:cacheprovider` to avoid test caches. The non-listening focused run
passed 69 tests and skipped 9 optional tests. The Pushgateway fixture could
not bind local ephemeral sockets in this restricted environment, so its 18
tests were deselected for the passing run; the full attempt failed those
fixtures with sandbox `PermissionError`, not product assertions. This is an
environment boundary, not a code-quality conclusion.

## Delta seams and preserved invariants

The following are identified seams for a later implementation workflow, not a
design approval or an implementation plan:

- The name helper API and both serializer call sites are the current point at
  which a per-output name representation would need to enter.
- `choose_encoder` is the only current HTTP media-type decision point; all
  converging HTTP adapters should retain a single consistent decision path.
- `write_to_textfile` and `_use_gateway` are independent call sites that do
  not see `Accept` and therefore must be considered separately in any future
  task delta.
- Existing `_escape` behavior for label values, help text, and ordinary
  exemplar values is a compatibility surface.
- No `Metric`, `Sample`, or `CollectorRegistry` object currently carries
  negotiated output state; the baseline relies on request-local serializer
  selection and should not imply persistent mutation.
- Legacy output for absent, unsupported, or otherwise unselected negotiation
  is an explicit compatibility boundary in the frozen task.

## 边界与验证

This design describes only code and tests found in the pinned local checkout;
it does not use network documentation or future commits. It does not specify
the standardized scheme identifiers, exact media-type grammar, fallback
precedence, or new public signatures. Those details belong to the later delta
workflow and must be validated against the frozen task's focused protocol and
edge-case tests.

The current architecture is verified by source inspection, direct local
serializer/selector probes, and the focused test results recorded in
[`spec.md`](spec.md). The remaining verification boundary is environmental:
local socket binding is denied and optional ASGI/Twisted dependencies are not
installed in this runner. No source file, test file, cache, or generated
artifact was intentionally changed; this baseline consists exactly of
`spec.md` and `design.md` in the task directory.
