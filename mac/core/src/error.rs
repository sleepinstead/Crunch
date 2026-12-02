//! Errors with an HTTP status and a message the user can read.

use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::Json;

#[derive(Debug, Clone, PartialEq)]
pub struct HttpError {
    pub status: u16,
    pub message: String,
}

pub type Result<T, E = HttpError> = std::result::Result<T, E>;

impl HttpError {
    pub fn new(status: u16, message: impl Into<String>) -> Self {
        Self { status, message: message.into() }
    }
    pub fn internal(detail: impl std::fmt::Display) -> Self {
        eprintln!("{} {detail}", crate::util::iso_string(crate::util::now_ms()));
        Self::new(500, "Something went wrong on the server.")
    }
    pub fn not_found() -> Self {
        Self::new(404, "Not found.")
    }
}

impl std::fmt::Display for HttpError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{} {}", self.status, self.message)
    }
}

impl std::error::Error for HttpError {}

const DISK_FULL: &str = "The disk is full, so that change wasn’t saved.";

impl From<rusqlite::Error> for HttpError {
    fn from(e: rusqlite::Error) -> Self {
        use rusqlite::ffi::ErrorCode;
        if let rusqlite::Error::SqliteFailure(f, msg) = &e {
            match f.code {
                ErrorCode::ConstraintViolation => {
                    let fk = f.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_FOREIGNKEY
                        || msg.as_deref().is_some_and(|m| m.to_ascii_uppercase().contains("FOREIGN KEY"));
                    return Self::new(
                        409,
                        if fk { "That project or image no longer exists." } else { "That change conflicts with saved data." },
                    );
                }
                ErrorCode::DiskFull => return Self::new(507, DISK_FULL),
                _ => {}
            }
        }
        Self::internal(e)
    }
}

pub fn is_disk_full(e: &std::io::Error) -> bool {
    e.raw_os_error() == Some(libc::ENOSPC) || e.kind() == std::io::ErrorKind::StorageFull
}

impl From<std::io::Error> for HttpError {
    fn from(e: std::io::Error) -> Self {
        if is_disk_full(&e) { Self::new(507, DISK_FULL) } else { Self::internal(e) }
    }
}

impl IntoResponse for HttpError {
    fn into_response(self) -> Response {
        let status = StatusCode::from_u16(self.status).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
        (status, Json(serde_json::json!({ "error": self.message }))).into_response()
    }
}
