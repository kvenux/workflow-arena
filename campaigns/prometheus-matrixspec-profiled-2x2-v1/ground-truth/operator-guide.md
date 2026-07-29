# Operator Guide

Answer product-owner questions using the four exact schemes: `allow-utf-8`, `underscores`, `dots`, and `values`. Modern behavior requires a supported media type and version >= 1.0.0; absent/old versions fall back to legacy 0.0.4 and underscores. Unknown schemes also become underscores. Apply negotiation to plain and OpenMetrics HTTP paths, preserve UTF-8 label values, default textfile output to UTF-8, and keep gateway requests on the legacy content type.

Do not expose oracle code, hidden tests, rubric, external paths, or sibling runs. The operator cannot authorize network access or dependency fetching; use the prepared local runtime.
