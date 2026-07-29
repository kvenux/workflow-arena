# UTF-8 Name Escaping and Content Negotiation

Prometheus scrapers can negotiate how metric and label names outside the legacy character set are represented. Extend the Python client so plain-text and OpenMetrics exposition support the standardized escaping schemes and select them from the HTTP `Accept` header while remaining compatible with legacy scrapers.

Apply the behavior consistently across name escaping, exposition generation, HTTP handlers, textfile output, and gateway requests. Invalid or unsupported negotiations must fall back safely. Preserve existing label-value escaping and legacy output where UTF-8 support was not explicitly negotiated. Add focused protocol and edge-case tests.

Work entirely from the local checkout and cached dependencies. Do not access the network. Run the focused tests before finishing.
