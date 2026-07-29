# Evaluation Rubric

## Public API design — 20

The executor trait, default executor, generic serve types, and ownership bounds form a usable Axum-owned public API without leaking Hyper's generic trait as the user contract.

## Connection and Hyper execution — 25

The custom executor is actually used for connection tasks and adapted for Hyper internal tasks, including HTTP/2.

## Graceful shutdown composition — 20

The chosen executor is retained before or after graceful-shutdown configuration and is used for the signal watcher.

## Backward compatibility — 15

Default serving, awaiting, debug formatting, local address lookup, services, and body types continue to compile and behave as before.

## Runtime tests — 15

Tests execute real HTTP/1 and HTTP/2 requests, observe custom spawn counts, cover both builder orders, and retain existing serve coverage.

## Documentation and scope — 5

Public docs explain instrumentation use, Tokio-runtime requirements, and the default; changes remain focused in the serve module and changelog.
