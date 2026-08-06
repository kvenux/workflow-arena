# Existing Prometheus Python exposition contract

This document freezes behavior present at the task baseline around names, text encoders, HTTP negotiation, and non-HTTP destinations. It does not define new escaping schemes or their selection rules.

## Names and serialization

- REQ-PROM-BASE-001: Legacy metric names match the established ASCII metric-name grammar; legacy label names match the ASCII label grammar and cannot use the reserved double-underscore prefix.
- REQ-PROM-BASE-002: The global legacy-validation setting can be enabled or disabled. Disabled validation accepts UTF-8 metric and label names subject to non-empty and reserved-name checks; legacy-validity predicates remain available to serializers.
- REQ-PROM-BASE-003: Label values use their existing backslash, newline, and quote escaping independently of how metric or label names are represented.
- REQ-PROM-BASE-004: Prometheus text generation preserves metric-type conversions, timestamps, documentation escaping, deterministic label ordering, and the existing handling of samples whose names are outside the legacy grammar.
- REQ-PROM-BASE-005: OpenMetrics generation preserves HELP, TYPE, optional UNIT, exemplars, timestamps, EOF framing, and its existing name/label representation behavior.

## HTTP negotiation and adapters

- REQ-PROM-BASE-006: `choose_encoder` inspects comma-separated Accept media ranges. At baseline, a supported OpenMetrics media type selects the OpenMetrics encoder; missing, malformed, or unsupported values safely fall back to Prometheus text.
- REQ-PROM-BASE-007: The selected encoder and its exact content type travel together. Compression negotiation is orthogonal and depends on Accept-Encoding rather than the metric-format choice.
- REQ-PROM-BASE-008: The standard HTTP handler, WSGI app, and ASGI app pass request Accept and Accept-Encoding values through the shared bake-output path, then return its status, headers, and body.
- REQ-PROM-BASE-009: GET and OPTIONS behavior, query parsing, compression disabling, and unsupported-method handling remain consistent across supported adapters.

## Other destinations and compatibility

- REQ-PROM-BASE-010: Textfile output writes a Prometheus-text snapshot through a temporary file and atomically replaces the destination, cleaning the temporary path on failure.
- REQ-PROM-BASE-011: Pushgateway PUT/POST requests serialize a Prometheus-text snapshot and send the matching content type. Delete behavior and grouping-key URL escaping remain unchanged.
- REQ-PROM-BASE-012: Existing callers that do not explicitly negotiate a different representation retain legacy-compatible output, including content type, name representation, label-value escaping, and destination behavior.

## Baseline evidence index

Validation lives in `prometheus_client/validation.py`; Prometheus serialization, encoder selection, HTTP/WSGI plumbing, `write_to_textfile`, and gateway requests live in `prometheus_client/exposition.py`; OpenMetrics serialization is in `prometheus_client/openmetrics/exposition.py`; ASGI forwarding is in `prometheus_client/asgi.py`. Existing exposition and adapter tests anchor these behaviors without prescribing the requested protocol extension.
