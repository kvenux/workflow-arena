# MatrixSpec baseline: `axum-custom-executor`

## Baseline identity

- Task: `axum-custom-executor`
- Baseline kind: task-conditioned, full current-state snapshot
- Candidate execution: not performed
- Source of truth: `/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source`
- Pinned commit: `309d1bd9530eec2217134cb262760af1df42ee3b`
- Verified checkout state: the source checkout reports the pinned commit and no
  working-tree changes.
- Inspection mode: static source inspection only. No dependency discovery,
  network access, implementation, or test execution was performed.

Primary evidence files: [`serve/mod.rs`](/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source/axum/src/serve/mod.rs:1),
[`serve/listener.rs`](/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source/axum/src/serve/listener.rs:1),
[`lib.rs`](/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source/axum/src/lib.rs:493),
and [`axum/Cargo.toml`](/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source/axum/Cargo.toml:40).

The frozen task asks for a public task-executor customization point for
`axum::serve`, retaining the existing Tokio behavior by default. This document
describes the system before that change; it is not a proposed API or a
Candidate result.

## Direct answer

The current `axum::serve` implementation has no caller-provided task executor.
It owns the scheduling boundary and directly uses Tokio for the tasks it
creates. For each accepted connection it also constructs Hyper's connection
builder with `TokioExecutor`, so Hyper-managed work is coupled to Tokio as
well. Graceful shutdown adds a separate Tokio task for the shutdown signal and
uses watch channels to stop accepting connections, request connection tasks to
shut down, and wait for those tasks to release their close receivers.

The public API currently consists of `serve(listener, make_service)`, the
returned `Serve` future, `Serve::with_graceful_shutdown`, the returned
`WithGracefulShutdown` future, `local_addr`, and the public listener/incoming
stream abstractions. There is no public executor trait, executor parameter, or
executor setter in this baseline.

## Scope and feature gate

`axum::serve` is exposed only when the `tokio` feature and at least one of
`http1` or `http2` are enabled. The same condition gates the `serve` module,
the root `axum::serve` re-export, and the serving implementations:

- `axum/src/lib.rs:500-501` gates the public `serve` module.
- `axum/src/lib.rs:529-531` re-exports only the `serve` function at the crate
  root.
- `axum/src/serve/mod.rs:100-101` gates the constructor.
- `axum/Cargo.toml:40-89` defines the features; the default feature set
  includes `http1` and `tokio`.

The package version in the pinned checkout is `0.8.9`
(`axum/Cargo.toml:1-12`). The serving code uses Tokio, Hyper, and hyper-util
through the feature-controlled dependencies at `axum/Cargo.toml:125-140`.

## Public contract before the change

### Construction and accepted inputs

`serve` takes a `Listener` and a make-service `M`, returning
`Serve<L, M, S, B>` (`axum/src/serve/mod.rs:100-125`). The important bounds
are:

- `L: Listener`.
- `M` is a Tower service from `IncomingStream<'a, L>` to `S`, with an
  `Infallible` error.
- `S` is a request service from Axum `Request` to `Response<B>`, is `Clone +
  Send + 'static`, and has a `Send` future.
- `B` is an HTTP body that is `Send + 'static`; its data is `Send` and its
  error converts to `Box<dyn Error + Send + Sync>`.

The constructor only stores the listener and make service. It does not start
accepting or spawn anything (`axum/src/serve/mod.rs:101-116`). The `Serve`
value is a must-use future (`axum/src/serve/mod.rs:118-125`).

The built-in service forms compose with this contract:

- `Router<()>` implements the make-service behavior for `IncomingStream` and
  returns a clone with state resolved (`axum/src/routing/mod.rs:574-597`).
- `MethodRouter<()>` provides the analogous implementation
  (`axum/src/routing/method_routing.rs:1366-1387`).
- Handler services implement the same make-service interface
  (`axum/src/handler/service.rs:178-200`).

### Fluent graceful-shutdown transition

`Serve::with_graceful_shutdown(signal)` consumes `Serve` and returns
`WithGracefulShutdown<L, M, S, F, B>` (`axum/src/serve/mod.rs:127-167`). The
signal must be a `Send + 'static` future with output `()`.

Both `Serve` and `WithGracefulShutdown` expose `local_addr` while the value is
still in the builder/future state (`axum/src/serve/mod.rs:128-173` and
`258-266`). The current API therefore supports obtaining the bound address
before graceful-shutdown configuration. There is no executor configuration
method before or after that transition in the baseline.

`Serve` implements `IntoFuture` with output `Infallible`, and its runtime loop
does not terminate normally (`axum/src/serve/mod.rs:175-245`).
`WithGracefulShutdown` implements `IntoFuture` with output `()` and completes
after the signal has fired and connection tasks have finished
(`axum/src/serve/mod.rs:346-366`). The API documentation describes the
historical serving result as an `io::Result`, but the concrete `IntoFuture`
outputs in this checkout are `Infallible` and `()`.

### Incoming stream and public boundary

`IncomingStream<'a, L>` is public and is used to construct connect-info-aware
services (`axum/src/serve/mod.rs:441-468`). Its fields are private. Callers can
inspect the listener IO through `io()` and the accepted address through
`remote_addr()`, while the internal `TokioIo` wrapper remains hidden behind
the accessor. This is the existing Axum-side boundary around Hyper's
connection IO.

The public serve module re-exports `Listener`, `ListenerExt`, `ConnLimiter`,
`ConnLimiterIo`, and `TapIo` from `serve/listener.rs`
(`axum/src/serve/mod.rs:24-26`). It does not re-export Hyper's connection
builder, Hyper service adapter, or `TokioExecutor`.

## Current behavior matrix

| Situation | Current behavior | Evidence |
| --- | --- | --- |
| Construction | Stores `listener` and `make_service`; no work starts until the returned future is driven. | `axum/src/serve/mod.rs:101-125` |
| Non-graceful run | Accepts forever. Each accepted connection is prepared synchronously in the serve loop, then its connection future is spawned. | `axum/src/serve/mod.rs:175-203`, `368-439` |
| Graceful run before signal | Selects between `listener.accept()` and the shutdown watch becoming closed. New connections are accepted only while the signal is open. | `axum/src/serve/mod.rs:282-309` |
| Shutdown signal | A Tokio task awaits the caller's signal and drops the signal receiver. This closes the signal channel and wakes the accept loop and connection tasks. | `axum/src/serve/mod.rs:290-295` |
| Existing connections at shutdown | Each connection task observes the closed signal, calls Hyper connection `graceful_shutdown`, and remains alive until the connection future completes. | `axum/src/serve/mod.rs:405-437` |
| Shutdown completion | The listener and the serve-loop close receiver are dropped; the serve loop awaits the close sender until all connection-task receivers are gone. | `axum/src/serve/mod.rs:311-319` |
| Request path | Builds a per-connection service, maps Hyper `Incoming` bodies to Axum `Body`, adapts the Tower service for Hyper, then serves the connection with upgrades. | `axum/src/serve/mod.rs:385-419` |
| HTTP/1 | Enables Hyper's default HTTP/1 header-read timeout by setting `TokioTimer`; this is compiled when `http1` is enabled. | `axum/src/serve/mod.rs:411-413` |
| HTTP/2 | Enables the CONNECT protocol for HTTP/2 WebSockets when `http2` is enabled. | `axum/src/serve/mod.rs:415-417` |
| Connection error | Logs the error at trace level and ends the connection task; the serve loop itself does not surface it. | `axum/src/serve/mod.rs:422-429` |
| Listener accept error | Built-in Tokio listeners retry; connection-refused/aborted/reset errors are ignored, while other errors are logged and followed by a one-second sleep. | `axum/src/serve/listener.rs:35-72`, `245-272` |
| No graceful shutdown | There is no signal task; the non-graceful loop retains its watch sender/receiver pair and continues accepting forever. | `axum/src/serve/mod.rs:188-203` |
| Runtime requirement | The serve code is Tokio-specific and requires the Tokio runtime features selected by the feature gate. | `axum/src/lib.rs:436`, `500-531`; `axum/Cargo.toml:72-79` |

## Task topology and scheduling ownership

The current execution topology is:

```text
caller drives Serve / WithGracefulShutdown
        |
        +--> serve loop: await Listener::accept()
                |
                +--> make_service.ready().await
                +--> make_service.call(IncomingStream).await
                +--> TowerToHyperService
                +--> Tokio task: drive Hyper connection
                        |
                        +--> Hyper may use TokioExecutor for its managed work

WithGracefulShutdown additionally:
        signal future --> Tokio task --> close signal watch channel
        close watch receivers <-- connection tasks
        serve loop waits for all close receivers to be dropped
```

### Spawn inventory

1. **Graceful-shutdown signal task.** Only the graceful variant directly
   spawns a task for `signal.await` (`axum/src/serve/mod.rs:290-295`). Its
   purpose is to translate completion of the caller's future into closure of
   the `watch` signal channel.
2. **Axum connection task.** Every accepted connection is passed to
   `tokio::spawn` (`axum/src/serve/mod.rs:407-438`). The task owns the Hyper
   builder/connection future and one `close_rx` clone until the connection
   ends.
3. **Hyper-managed work.** The per-connection builder is created with
   `TokioExecutor::new()` (`axum/src/serve/mod.rs:407-419`). The repository's
   low-level Hyper example explicitly documents that `TokioExecutor` tells
   Hyper to use `tokio::spawn` (`examples/serve-with-hyper/src/main.rs:64-75`).
   The exact internal Hyper task count and task shapes are not defined by
   Axum's source and are therefore not part of this baseline's public
   contract.

The first two entries are direct Axum scheduling decisions. The third is an
indirect scheduling decision made by the Hyper executor that Axum selects.
There is no common abstraction carrying a caller-owned executor across these
three boundaries.

## Request-serving data flow

For every accepted `(io, remote_addr)` tuple, `handle_connection` performs the
following sequence before handing control to the connection task
(`axum/src/serve/mod.rs:368-439`):

1. Wrap `L::Io` in `TokioIo` for Hyper compatibility.
2. Trace the accepted remote address.
3. Wait for `M` to be ready. Its error is `Infallible`, so the error branch is
   exhaustively unwrapped.
4. Call `M` with an `IncomingStream` borrowing the wrapped IO and owning the
   remote address. The result is the per-connection Tower service.
5. Map `Request<hyper::body::Incoming>` to Axum's `Request<axum_core::body::Body>`.
6. Wrap the Tower service in Hyper's `TowerToHyperService` adapter.
7. Clone the signal sender and close receiver into the spawned connection
   task.
8. Construct Hyper's auto HTTP/1/HTTP/2 builder, configure the feature-enabled
   protocol options, and drive
   `serve_connection_with_upgrades`.

This arrangement means the make service is prepared and called in the
accepting serve loop, while the actual connection protocol future is
concurrent and independently scheduled. Request handler futures are then
polled as part of the Hyper connection task and any work Hyper delegates to
its executor.

## Graceful-shutdown state machine

The graceful variant creates two independent watch channels:

- `signal_tx/signal_rx`: the signal task owns `signal_rx`; the accept loop and
  connection tasks clone `signal_tx`. Dropping the receiver closes the channel
  from the senders' perspective.
- `close_tx/close_rx`: the serve loop owns `close_tx`; the loop and each
  connection task hold receiver clones. The loop drops its own receiver after
  accepting stops and awaits `close_tx.closed()`.

The resulting state transitions are:

```text
Running
  -- caller signal completes --> signal receiver dropped
  -- signal_tx.closed() --> stop accepting new connections
  -- close_rx in serve loop dropped --> wait for connection receivers
  -- each connection sees signal closure --> Hyper graceful_shutdown()
  -- each connection future ends --> its close_rx dropped
  -- last close_rx dropped --> close_tx.closed() resolves
  --> WithGracefulShutdown future completes
```

The non-graceful variant uses the same connection-level signal sender and
close receiver plumbing, but its serve-loop channels are intentionally kept
alive and there is no signal-driven exit path (`axum/src/serve/mod.rs:188-203`).

## Existing verification surface

Static inspection found focused serving tests in
`axum/src/serve/mod.rs:496-849`:

- compile coverage for routers, method routers, handlers, connect-info
  services, TCP/Unix/custom listeners, and `IntoFuture` use;
- `local_addr` for both plain and graceful server values;
- graceful-shutdown behavior for idle and stalled headers with Hyper's
  header-read timeout;
- the default Hyper header-read timeout for a non-graceful server;
- constructing `Serve::into_future` outside a Tokio context;
- a real request over custom IO, asserting a `200 OK` and `Hello, World!`;
- compilation with a custom response body type.

There is no baseline test for a custom executor because the public extension
point does not exist. No tests were run for this bootstrap, per the frozen
static-inspection-only boundary. Runtime behavior not directly demonstrated by
source tests is recorded as a source-level contract, not as an observed test
result.

## Task-conditioned gap and invariants for the later delta

The requested delta is constrained by these current-state facts:

- The default path must retain Tokio scheduling and the current HTTP/1,
  HTTP/2, upgrade, timeout, error-logging, and graceful-shutdown behavior.
- A caller-provided executor must be able to observe/direct the Axum-created
  connection task and graceful-shutdown signal task, as well as Hyper-managed
  tasks created through the selected Hyper executor.
- The executor configuration must survive the transition from `Serve` to
  `WithGracefulShutdown`, and the fluent ordering requested by the task must
  work before or after graceful-shutdown configuration.
- The Axum public API must not make Hyper's builder, Hyper service adapter, or
  other Hyper implementation types the executor contract. The current public
  boundary exposes Axum's `Listener` and `IncomingStream`, while Hyper types
  remain internal to `serve/mod.rs`.
- Real request handling must remain possible through the existing make-service
  forms; a scheduler hook cannot bypass `make_service`, body conversion, or
  the Hyper connection-with-upgrades path.

The exact public trait name, method signature, ownership model, default type,
and bounds for the requested executor are **unknown in the baseline**. They
belong to the later delta and must not be inferred as current behavior.

## Boundary and validation

### Confirmed from source

- The checkout commit and task identity above.
- The feature gate, public entry points, generic bounds, listener contract,
  connection setup, direct Tokio spawn sites, Hyper executor selection, and
  graceful-shutdown channel protocol cited in this document.
- The existing focused test cases listed above.

### Not established by this bootstrap

- Whether the later candidate will use a trait, closure, boxed function, or a
  concrete executor type.
- The exact set of Hyper internal tasks for each protocol and upgrade path.
- Runtime scheduling order, thread placement, or task instrumentation output.
- Test results, dependency availability, or any behavior of an unimplemented
  candidate.

### Minimal later validation implied by the frozen task

The later delta should at minimum compile the public API in both fluent
configurations, exercise a real request through a custom executor, verify that
connection and graceful-shutdown tasks pass through it, and verify that
Hyper-managed work uses the corresponding custom Hyper-compatible execution
path without making Hyper details the Axum API contract. Those are future
acceptance checks, not results of this baseline.
