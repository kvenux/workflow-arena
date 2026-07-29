# Custom Task Executor for `axum::serve`

Applications instrumenting Tokio tasks currently cannot observe all tasks spawned by `axum::serve` without reimplementing the serve loop. Add a public customization point that lets callers provide their own task executor while preserving the current Tokio behavior by default.

The custom executor must cover connection serving, Hyper-managed tasks, and graceful shutdown. It should compose naturally with the existing builder API, remain usable before or after graceful-shutdown configuration, and avoid exposing Hyper implementation details as Axum's public contract. Include focused API documentation and tests for real request handling.

Work entirely from the local checkout and cached Cargo dependencies. Do not access the network. Run the focused tests before finishing.
