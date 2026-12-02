//! The Mac app's server without the window, for development and for the API tests
//! (test/*.test.ts).
//!
//!   crunch-server --data <dir> [--port 0]
//!
//! Prints `listening <port>` once it is ready.

use crunch_core::{open_store, serve, startup_housekeeping, LibraryLock};
use std::sync::Arc;

#[tokio::main]
async fn main() {
    let mut args = std::env::args().skip(1);
    let (mut data, mut port) = (None, 0u16);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--data" => data = args.next(),
            "--port" => port = args.next().and_then(|p| p.parse().ok()).unwrap_or(0),
            _ => {
                eprintln!("usage: crunch-server --data <dir> [--port N]");
                std::process::exit(2);
            }
        }
    }
    let Some(data) = data else {
        eprintln!("--data is required (the library folder to serve)");
        std::process::exit(2);
    };
    let data = std::path::PathBuf::from(data);
    let lock = LibraryLock::acquire(&data).unwrap_or_else(|e| {
        eprintln!("{e}");
        std::process::exit(1);
    });
    let store = Arc::new(open_store(&data).unwrap_or_else(|e| {
        eprintln!("{e}");
        std::process::exit(1);
    }));
    startup_housekeeping(&store);
    let (port, _server) = serve(store.clone(), port).await.unwrap_or_else(|e| {
        eprintln!("Couldn’t start: {e}");
        std::process::exit(1);
    });
    println!("listening {port}");
    let _ = tokio::signal::ctrl_c().await;
    store.checkpoint();
    drop(lock);
}
