# Current-state design: `axum::serve`

This is the architecture baseline at commit
`309d1bd9530eec2217134cb262760af1df42ee3b`. It describes the implementation
that exists before the frozen custom-executor task. It intentionally does not
freeze a candidate API or claim approval for one.

Primary evidence files: [`serve/mod.rs`](/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source/axum/src/serve/mod.rs:1),
[`serve/listener.rs`](/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source/axum/src/serve/listener.rs:1),
[`lib.rs`](/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source/axum/src/lib.rs:493),
and [`serve-with-hyper/main.rs`](/private/tmp/matrixspec-p4-axum-hardened-exclusive.Ud5vx9/source/examples/serve-with-hyper/src/main.rs:30).

## Design summary

`axum::serve` is a small Tokio/Hyper adapter around a user-supplied Axum make
service and listener. The public constructor stores the two inputs in a
`Serve` future. When driven, the future owns the accept loop. Each connection
is converted to a Hyper-compatible service, and a Tokio task drives Hyper's
connection future. The graceful variant adds a Tokio task for the shutdown
signal and uses watch-channel lifetimes to coordinate connection shutdown.

The scheduling boundary is distributed rather than centralized:

```text
Listener::accept
    -> make service readiness and call
    -> Axum Request/Body adaptation
    -> TowerToHyperService
    -> Tokio-spawned connection task
    -> Hyper connection future
    -> TokioExecutor-selected Hyper work
```

No executor object is stored in any current serve state, and no abstraction
connects the direct Axum spawns to the executor passed to Hyper.

## Module and ownership map

| Component | Current responsibility | State/ownership | Evidence |
| --- | --- | --- | --- |
| `axum::serve` module | Public serving module under Tokio + HTTP protocol features. | Public module; implementation is `serve/mod.rs`. | `axum/src/lib.rs:493-501` |
| Root `axum::serve` | Convenience re-export of the function only. | Does not re-export `Serve`, `WithGracefulShutdown`, or an executor type at crate root. | `axum/src/lib.rs:529-531` |
| `serve` | Generic constructor and initial public API documentation. | Takes ownership of `L` and `M`, returns `Serve<L,M,S,B>`. | `axum/src/serve/mod.rs:28-116` |
| `Serve` | Non-graceful future and pre-shutdown builder state. | Owns `listener` and `make_service`; carries `S/B` through `PhantomData`. | `axum/src/serve/mod.rs:118-125` |
| `Serve::with_graceful_shutdown` | Consuming transition to graceful mode. | Moves listener/make service into `WithGracefulShutdown`; stores signal `F`. | `axum/src/serve/mod.rs:127-167` |
| `WithGracefulShutdown` | Graceful future and shutdown state machine. | Owns listener, make service, signal, and `PhantomData<fn(B) -> S>`. | `axum/src/serve/mod.rs:247-255` |
| `Listener` | Abstracts accepting an IO/address pair and querying local address. | Listener is `Send + 'static`; IO is async read/write, unpinned, send, static. | `axum/src/serve/listener.rs:18-32` |
| `ListenerExt` | Adds connection limiting and IO tapping. | Returns `ConnLimiter` or `TapIo` wrappers that remain listeners. | `axum/src/serve/listener.rs:74-127` |
| `IncomingStream` | Axum-facing make-service target with IO/address accessors. | Borrows the wrapped IO for the make-service call and owns the address. | `axum/src/serve/mod.rs:441-468` |
| `handle_connection` | Common connection setup for both serve modes. | Receives mutable make service plus cloned watch handles and owned IO/address. | `axum/src/serve/mod.rs:368-439` |
| `private::ServeFuture` | Erases the async `run` future for `IntoFuture`. | Private boxed static future; public future types remain stable wrappers. | `axum/src/serve/mod.rs:470-493` |

The generic `S` and `B` parameters are not stored as values in `Serve` or
`WithGracefulShutdown`; their relationship is retained with a
`PhantomData<fn(B) -> S>`. The actual service and listener values are moved
into `run` when the future is converted into its private boxed future.

## Public API state transitions

The current builder-like sequence is:

```text
serve(listener, make_service)
        |
        +--> Serve<L, M, S, B>
        |       |
        |       +--> local_addr()
        |       |
        |       +--> IntoFuture / .await  [non-graceful, never normally ends]
        |
        +--> with_graceful_shutdown(signal)
                |
                +--> WithGracefulShutdown<L, M, S, F, B>
                        |
                        +--> local_addr()
                        |
                        +--> IntoFuture / .await  [returns after shutdown]
```

The transition consumes the first state and moves all serving inputs. The
current source provides no second configuration state for an executor and no
post-transition configuration method. Thus the only existing fluent setting
is graceful shutdown, and its placement in the type graph is fixed by the
consuming method on `Serve` (`axum/src/serve/mod.rs:127-167`).

## Accept-loop design

### Non-graceful path

`Serve::run` destructures the future, creates a signal sender and an otherwise
unused signal receiver, creates a close sender and receiver, then loops:

1. Await `listener.accept()`.
2. Pass the accepted IO and address to `handle_connection`.
3. Await only the connection setup portion; `handle_connection` returns after
   spawning the actual connection task.
4. Repeat indefinitely.

This keeps the accept loop available for new connections while connection
tasks run concurrently. The source implementation is
`axum/src/serve/mod.rs:175-203`.

### Graceful path

`WithGracefulShutdown::run` first spawns the signal waiter and then creates the
close channel. Its loop selects between accepting a connection and
`signal_tx.closed()`. When the signal receiver is dropped, the select branch
logs and exits the accept loop (`axum/src/serve/mod.rs:282-309`). It then:

1. Drops the serve-loop close receiver.
2. Drops the listener.
3. Logs the number of remaining close receivers.
4. Awaits `close_tx.closed()` until all connection tasks release their
   receiver clones.

The shutdown future therefore completes as a join-like acknowledgement of the
connection-task lifetimes; it does not join Tokio `JoinHandle`s because the
connection tasks are detached and tracked by watch receiver ownership.

## Connection setup and protocol adapter

`handle_connection` is the shared seam between the accept loop and protocol
execution (`axum/src/serve/mod.rs:368-439`):

```text
owned L::Io
  -> TokioIo<L::Io>
  -> M::ready()
  -> M::call(IncomingStream { &io, remote_addr })
  -> per-connection Tower service
  -> map Request<Incoming> to Request<Body>
  -> TowerToHyperService
  -> direct Tokio task
  -> Hyper auto builder / upgraded connection future
```

Important ownership details:

- The `IncomingStream` borrows the `TokioIo` wrapper only during the
  make-service call. The wrapper is then moved into the connection task.
- The make service is borrowed mutably during readiness and construction,
  while the produced request service is moved into the task.
- The connection task receives cloned `signal_tx` and `close_rx` values.
- The task retains `close_rx` until its protocol loop exits, so its drop is the
  completion signal used by graceful shutdown.
- `serve_connection_with_upgrades` is used rather than the lower-level
  non-upgrade form, preserving the current WebSocket/upgrade behavior.

The builder is configured conditionally:

- `Builder::new(TokioExecutor::new())` is always the executor choice for this
  path.
- `http1().timer(TokioTimer::new())` is compiled for HTTP/1.
- `http2().enable_connect_protocol()` is compiled for HTTP/2.

These protocol settings are local implementation details in `serve/mod.rs`;
they are not exposed through the Axum serve API.

## Service composition boundary

The make-service contract is intentionally Axum/Tower-facing. `Router`,
`MethodRouter`, and `HandlerService` each implement a service from
`IncomingStream` to a request service, allowing `serve` to accept the common
forms documented by Axum:

- `Router<()>` clones and resolves its state for the connection.
- `MethodRouter<()>` does the same for method routes.
- Handler services clone the handler service for each connection.

The connection request service is then adapted to Hyper only inside
`handle_connection`. The public `IncomingStream` exposes Axum's IO/address
information without exposing Hyper's builder or service adapter. This is the
current architectural basis for the frozen task's requirement that Hyper
implementation details not become Axum's public contract.

## Task scheduling design

### Direct Axum tasks

There are two direct `tokio::spawn` calls in the serving module:

- `WithGracefulShutdown::run` spawns a task that awaits the shutdown signal
  and drops `signal_rx` (`axum/src/serve/mod.rs:290-295`).
- `handle_connection` spawns one task per accepted connection
  (`axum/src/serve/mod.rs:403-438`).

The non-graceful mode has no signal waiter but still uses the per-connection
spawn. The task itself drives the Hyper connection future and controls when
the close receiver is dropped.

### Indirect Hyper tasks

The Hyper auto builder receives `TokioExecutor::new()` at
`axum/src/serve/mod.rs:407-419`. The local low-level serving example explains
the intended relationship: `TokioExecutor` tells Hyper to use `tokio::spawn`
for tasks it manages (`examples/serve-with-hyper/src/main.rs:64-75`).

Therefore, changing only the direct connection-task spawn would not cover the
full scheduling topology named by the frozen task. Conversely, changing only
the Hyper executor would not cover Axum's signal task or the outer connection
driver task. The baseline has no shared executor value, trait, or helper that
could coordinate both classes of spawn.

The exact internal Hyper task graph is intentionally left unspecified here:
the pinned Axum source selects `TokioExecutor` but does not define Hyper's
internal implementation. That detail is an implementation input to a later
candidate, not a current Axum public contract.

## Graceful-shutdown design in detail

The signal channel and close channel have different ownership purposes:

| Channel | Sender owner | Receiver owners | Meaning of closure |
| --- | --- | --- | --- |
| `signal_tx/signal_rx` | Serve loop and cloned connection tasks | Signal waiter in graceful mode; an intentionally held receiver in non-graceful mode | Signal receiver drop causes accept loop and connection tasks to observe shutdown. |
| `close_tx/close_rx` | Serve loop | Serve loop plus each connection task | All receivers gone means every connection task has ended and released its tracking handle. |

On signal completion, the signal task logs and drops its receiver. Existing
connection tasks select on a pinned `signal_tx.closed()` future. Once it fires,
they call `graceful_shutdown` on the in-flight Hyper connection and continue
polling it until completion. This allows outstanding work to finish according
to Hyper's connection semantics instead of immediately dropping the future.

The serve loop does not accept new connections after signal closure. It drops
the listener before waiting for tracked connection receivers. The current
design has no explicit deadline or forced-abort phase in `WithGracefulShutdown`;
if a connection never completes, the serving future can remain pending. The
graceful-shutdown example adds an application-level timeout layer for slow or
never-ending requests (`examples/graceful-shutdown/src/main.rs:34-51`), which
is outside `serve` itself.

## Listener boundary

`Listener` is the transport abstraction that lets Axum serve Tokio TCP, Unix,
and custom IO types without exposing a Hyper listener type
(`axum/src/serve/listener.rs:18-72`). It requires:

- `Send + 'static` listener;
- `AsyncRead + AsyncWrite + Unpin + Send + 'static` IO;
- an address type that is `Send`;
- an async `accept` returning `(Io, Addr)`;
- `local_addr` returning `io::Result<Addr>`.

`ConnLimiter` holds a semaphore permit inside each accepted IO wrapper, so the
permit is released when the connection IO is dropped
(`axum/src/serve/listener.rs:129-163`). `TapIo` runs a caller closure on each
accepted IO before returning it (`axum/src/serve/listener.rs:207-243`). These
wrappers sit before `handle_connection` and are orthogonal to task spawning.

Built-in TCP and Unix listener implementations retry accept errors. The
listener module treats connection-refused/aborted/reset errors as transient
without logging; other errors are logged and followed by a one-second sleep
before retry (`axum/src/serve/listener.rs:245-272`).

## Diagnostics and trait surfaces

`Serve` and `WithGracefulShutdown` have custom `Debug` implementations that
show their stored listener, make service, and (for graceful mode) signal. They
do not show task executors because no executor is stored
(`axum/src/serve/mod.rs:205-224`, `322-344`). Their `IntoFuture` implementations
wrap the async runs in a private boxed future, keeping the concrete async
future type private (`axum/src/serve/mod.rs:226-245`, `346-366`, `470-493`).

The source uses `Infallible` for the make-service and request-service errors at
the serving boundary. Protocol failures are logged inside the detached
connection task rather than returned from the serve future. This explains why
the public future's concrete outputs do not carry per-connection errors.

## Existing test and example architecture

The serving unit tests define `ReadyListener<T>` over an in-memory IO type,
which isolates serving from a real socket while preserving the `Listener`
contract (`axum/src/serve/mod.rs:528-545`). The real request test starts
`serve` with a duplex connection, performs Hyper HTTP/1 client handshake, and
asserts the response status and body (`axum/src/serve/mod.rs:788-810`). Other
tests cover local-address access, header timeouts, graceful shutdown, use of
custom IO and body types, and constructing the future outside a Tokio context
(`axum/src/serve/mod.rs:688-849`).

The `serve-with-hyper` example is the architectural escape hatch available to
applications that need low-level Hyper control: it reimplements the accept
loop, directly calls `tokio::spawn`, and passes `TokioExecutor` to Hyper
(`examples/serve-with-hyper/src/main.rs:30-75`). That example demonstrates the
capability the frozen task wants to make available through `axum::serve`
without requiring callers to reimplement this loop.

## Later-delta seams and constraints

The following are current implementation seams, not candidate decisions:

1. **Serve-state seam:** both `Serve` and `WithGracefulShutdown` are concrete
   public generic state types. Any configuration that must survive the
   graceful transition must be moved from the first state into the second.
2. **Shared connection seam:** `handle_connection` is the only common path for
   both serving modes and owns the direct per-connection spawn plus Hyper
   executor construction. It is the narrowest place where those two scheduling
   choices meet.
3. **Signal-task seam:** the graceful run creates its own direct spawn before
   entering the accept loop. A complete customization must account for this
   separate task if graceful shutdown is to be observable through one caller
   abstraction.
4. **Public-boundary seam:** `serve` is root-re-exported, while `Serve`,
   `WithGracefulShutdown`, and `IncomingStream` are named in the public module.
   A future executor surface must remain Axum-facing and avoid requiring users
   to name Hyper builder/service implementation types.
5. **Compatibility seam:** default construction must continue to select Tokio
   for both direct Axum work and Hyper-managed work, preserving current tests,
   HTTP/1 timeout setup, HTTP/2 CONNECT setup, upgrades, and graceful close
   tracking.

The baseline does not select a trait shape, closure shape, default type,
method name, ordering strategy, or bounds for the requested executor. Those
are unknown until the later delta is designed and implemented.

## Boundary and validation

Confirmed facts are limited to the pinned Axum source, its in-tree examples,
and the source-level tests listed above. This document does not establish
Hyper's internal implementation beyond the local evidence that Axum selects
`TokioExecutor` and the example's explanation of that selection. It also does
not establish runtime task counts, scheduler placement, or instrumentation
events.

No command was run to discover dependencies or caches, and no tests were run
because the frozen baseline bootstrap explicitly limits this phase to static
inspection. The later Candidate workflow should validate API compilation in
both builder orderings, real request handling, observation of direct Axum task
submission, Hyper task submission, and graceful-shutdown completion.
