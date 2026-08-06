# Existing `axum::serve` behavior contract

This document freezes the behavior that already exists at the task baseline. It is intentionally scoped to the serving lifecycle touched by the requested change. It does not prescribe the new customization API or its implementation.

## Construction and compatibility

- REQ-AXUM-BASE-001: With Tokio and at least one HTTP protocol feature enabled, `serve(listener, make_service)` returns an awaitable server value while retaining the caller's listener, make-service, service, and response-body types.
- REQ-AXUM-BASE-002: The non-graceful server continues accepting connections indefinitely. Its await result is uninhabited; the ordinary loop does not report per-connection failures as a server-level error.
- REQ-AXUM-BASE-003: Before and after graceful-shutdown configuration, callers can inspect the listener's local address. Both server values remain debuggable and convertible into futures without narrowing the established listener, service, future, or body bounds.
- REQ-AXUM-BASE-004: Applying graceful shutdown transfers the same listener and make-service state into the graceful server and adds only the supplied shutdown future. Existing request-header timeout and HTTP/2 CONNECT configuration remains effective.

## Per-connection lifecycle

- REQ-AXUM-BASE-005: Each accepted transport is paired with its remote address, waits for make-service readiness, and obtains a service before connection serving begins. An impossible make-service error is treated as unreachable under the public bounds.
- REQ-AXUM-BASE-006: Each successfully prepared connection is served in its own Tokio task. The serving stack adapts Tokio I/O to Hyper, converts the Tower service, and uses Hyper's automatic HTTP/1-or-HTTP/2 connection builder.
- REQ-AXUM-BASE-007: Hyper protocol work uses its Tokio task executor. HTTP/1 header timing and HTTP/2 extended CONNECT settings are applied at the connection builder. Connection errors are traced except for the normal incomplete-message disconnect case.

## Graceful shutdown

- REQ-AXUM-BASE-008: Graceful mode observes the supplied signal in a separate Tokio task. Once the signal completes, new accepts stop and every active connection is notified to begin graceful shutdown.
- REQ-AXUM-BASE-009: Graceful completion drops the listener and waits until all active connection tasks release their lifecycle receivers. It does not return while tracked connections are still running.
- REQ-AXUM-BASE-010: Non-graceful mode uses the same connection path but never closes its shutdown signal during normal operation.

## Baseline evidence index

The contract is grounded in `axum/src/serve/mod.rs`: `serve`, the two public server future types, their `local_addr`/`Debug`/`IntoFuture` behavior, both run loops, and the connection handler. Existing serve tests cover local-address access, graceful shutdown, header timeout, generic services and body types, and runtime behavior. These anchors identify what must remain unchanged; they are not a file-level design for the requested feature.
