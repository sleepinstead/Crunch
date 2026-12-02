//! Crunch's library server for the Mac app: the `/api` and `/files` contract the canvas UI
//! uses, and the on-disk library (SQLite, content-addressed images, backups).

pub mod archive;
pub mod assets;
pub mod db;
pub mod error;
pub mod fetch;
pub mod server;
pub mod util;

pub use db::{open_store, LibraryLock, Store};
pub use server::{serve, startup_housekeeping};
