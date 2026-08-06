# Ground Truth Contract for specification-quality round 2

This clarifies two behavioral edges from the original contract using the pinned
reference behavior. It remains a behavior oracle and does not expose an
implementation.

## Escaping schemes

- Define and support `allow-utf-8`, `underscores`, `dots`, and `values` for
  metric and label names in OpenMetrics and Prometheus text generation.
- `allow-utf-8` quotes non-legacy names and escapes backslashes, newlines, and
  quotes while preserving Unicode.
- `underscores` replaces invalid runes with `_`.
- `dots` maps `_` to `__`, `.` to `_dot_`, and other invalid runes to `__`.
- `values` uses `U__`, doubles underscores, and encodes invalid Unicode code
  points as lowercase hexadecimal segments; invalid surrogate code points
  become `_FFFD_`.
- Metric names allow `:` where label names do not. Empty names are never
  classified as valid legacy names, but serialization treats an empty input as
  a separate boundary case and returns it unchanged under all four schemes.

## Content negotiation

- `text/plain` and `application/openmetrics-text` accept `version` and
  `escaping` parameters.
- UTF-8 escaping is honored only for supported media types at version 1.0.0 or
  newer.
- A supported modern media range with a missing or unknown escaping value uses
  `underscores` and reports it in the modern response Content-Type.
- Plain text with a missing, older, or malformed version is not a modern
  selection; if no later acceptable range succeeds, it falls back to
  `text/plain; version=0.0.4; charset=utf-8` with `underscores` and no escaping
  parameter.
- OpenMetrics with no version retains OpenMetrics 1.0.0 output with
  `underscores`, returns the base OpenMetrics Content-Type, and does not echo
  the requested escaping parameter.
- OpenMetrics with an explicit older or malformed version is not selected; the
  search continues, then falls back to plain 0.0.4 if no later range succeeds.
- Unsupported media types fall back to plain 0.0.4 with `underscores`.
- Successful modern negotiation returns a content type that reports the
  selected escaping scheme. The latest plain format is version 1.0.0.

## Integration behavior

- Plain and OpenMetrics generators apply the scheme to HELP/TYPE/UNIT lines,
  sample names, and label names while always preserving UTF-8 label values with
  standard quote escaping.
- WSGI, ASGI, Twisted, and the built-in HTTP handler use the negotiated
  generator and content type.
- Textfile output accepts an escaping selection and defaults to UTF-8-capable
  output.
- Pushgateway requests continue to advertise the legacy 0.0.4 content type.
