use std::{
    future::Future,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    },
};

use axum::{routing::get, serve::Executor, Router};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    task::JoinHandle,
};

#[derive(Clone, Debug)]
struct CountingExecutor(Arc<AtomicUsize>);

impl CountingExecutor {
    fn new() -> Self {
        Self(Arc::new(AtomicUsize::new(0)))
    }

    fn count(&self) -> usize {
        self.0.load(Ordering::SeqCst)
    }
}

impl Executor for CountingExecutor {
    fn execute<Fut>(&self, future: Fut) -> JoinHandle<Fut::Output>
    where
        Fut: Future + Send + 'static,
        Fut::Output: Send + 'static,
    {
        self.0.fetch_add(1, Ordering::SeqCst);
        tokio::spawn(future)
    }
}

#[tokio::test]
async fn selected_executor_handles_shutdown_and_connection_tasks() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let (shutdown_tx, shutdown_rx) = tokio::sync::oneshot::channel::<()>();
    let executor = CountingExecutor::new();
    let observed = executor.clone();
    let app = Router::new().route("/", get(|| async { "custom executor" }));

    let server = tokio::spawn(async move {
        axum::serve(listener, app)
            .with_executor(executor)
            .with_graceful_shutdown(async move {
                let _ = shutdown_rx.await;
            })
            .await;
    });

    let mut stream = TcpStream::connect(address).await.unwrap();
    stream
        .write_all(b"GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
        .await
        .unwrap();
    let mut response = Vec::new();
    stream.read_to_end(&mut response).await.unwrap();
    let response = String::from_utf8(response).unwrap();
    assert!(response.contains("200 OK"));
    assert!(response.contains("custom executor"));
    assert!(observed.count() >= 2, "shutdown watcher and connection must use the custom executor");

    shutdown_tx.send(()).unwrap();
    tokio::time::timeout(std::time::Duration::from_secs(5), server)
        .await
        .unwrap()
        .unwrap();
}

#[tokio::test]
async fn executor_composes_in_both_builder_orders_and_through_arc() {
    let app = Router::new();
    let executor = Arc::new(CountingExecutor::new());

    let first = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let before = axum::serve(first, app.clone())
        .with_executor(executor.clone())
        .with_graceful_shutdown(std::future::pending());
    assert!(format!("{before:?}").contains("WithGracefulShutdown"));

    let second = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let after = axum::serve(second, app)
        .with_graceful_shutdown(std::future::pending())
        .with_executor(executor);
    assert!(format!("{after:?}").contains("WithGracefulShutdown"));
}
