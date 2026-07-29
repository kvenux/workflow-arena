# Ground Truth Contract

## Public executor API

- `axum::serve` returns a serve future parameterized by a default Axum-owned Tokio executor.
- A public `axum::serve::Executor` trait accepts arbitrary `Send + 'static` futures and returns their Tokio `JoinHandle`; implementations are cloneable, thread-safe, and `'static`.
- A public `TokioExecutor` preserves the old `tokio::spawn` behavior.
- `Arc<E>` works as an executor without requiring callers to write a forwarding wrapper.

## Builder composition

- `Serve::with_executor` replaces the executor while preserving listener and service types.
- `WithGracefulShutdown::with_executor` provides the same replacement after shutdown is configured.
- Calling `with_executor` before `with_graceful_shutdown` carries the selected executor forward.
- Existing `serve(...).await`, `local_addr`, `Debug`, and custom body/service forms remain compatible.

## Execution coverage

- The selected executor spawns each accepted connection task.
- Hyper's internal executor, including HTTP/2 connection-management tasks, is adapted to the same selected executor.
- The graceful-shutdown signal watcher uses the selected executor.
- All spawned futures still run inside a Tokio runtime; the feature does not claim runtime independence.
