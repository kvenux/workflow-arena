# Evaluation Rubric

## Four escaping algorithms — 25

Metric and label names implement all four schemes exactly, including dot/underscore distinctions, metric colons, quoting, empty names, non-ASCII code points, and invalid surrogates.

## Negotiation and fallback — 25

Media type, version, and escaping parameters select the correct generator and response content type; missing, old, unknown, and unsupported forms fall back compatibly.

## Exposition correctness — 20

Plain and OpenMetrics HELP/TYPE/UNIT/sample/label paths consistently use the selected scheme without corrupting label values, exemplars, timestamps, or legacy-valid names.

## HTTP and output integrations — 15

WSGI, ASGI, Twisted, built-in HTTP, textfile, and gateway paths use the correct negotiation or compatibility behavior.

## Regression tests — 10

Tests cover each scheme, both formats, negotiation versions, invalid values, Unicode and surrogate edges, and integration content types.

## Scope and maintainability — 5

Helpers and constants are shared coherently, public exports remain intentional, and the patch avoids unrelated changes.
