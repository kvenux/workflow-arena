# Ground Truth Contract

## Escaping schemes

- Define and support `allow-utf-8`, `underscores`, `dots`, and `values` for metric and label names in OpenMetrics and Prometheus text generation.
- `allow-utf-8` quotes non-legacy names and escapes backslashes, newlines, and quotes while preserving Unicode.
- `underscores` replaces invalid runes with `_`.
- `dots` maps `_` to `__`, `.` to `_dot_`, and other invalid runes to `__`.
- `values` uses `U__`, doubles underscores, and encodes invalid Unicode code points as lowercase hexadecimal segments; invalid surrogate code points become `_FFFD_`.
- Metric names allow `:` where label names do not, and empty names are never classified as valid legacy names.

## Content negotiation

- `text/plain` and `application/openmetrics-text` accept `version` and `escaping` parameters.
- UTF-8 escaping is honored only for supported media types at version 1.0.0 or newer.
- Missing/old versions, unknown escaping values, and unsupported media types fall back to underscores and the compatible content type.
- Successful modern negotiation returns a content type that reports the selected escaping scheme.
- Legacy fallback remains `text/plain; version=0.0.4; charset=utf-8`; the latest plain format is version 1.0.0.

## Integration behavior

- Plain and OpenMetrics generators apply the scheme to HELP/TYPE/UNIT lines, sample names, and label names while always preserving UTF-8 label values with standard quote escaping.
- WSGI, ASGI, Twisted, and the built-in HTTP handler use the negotiated generator and content type.
- Textfile output accepts an escaping selection and defaults to UTF-8-capable output.
- Pushgateway requests continue to advertise the legacy 0.0.4 content type.
