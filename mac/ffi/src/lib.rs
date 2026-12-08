//! The native Mac app's way into crunch-core: start the library server, import another library
//! folder, and check update signatures. Plain C functions (see `include/crunch_ffi.h`); every
//! string the caller gets back must be released with `crunch_string_free`.

// Only the Swift app calls these, with strings it owns: pointers are checked for null, and nothing else can be.
#![allow(clippy::not_unsafe_ptr_arg_deref)]

use base64::Engine;
use crunch_core::archive::import_from_dir;
use crunch_core::{open_store, serve, startup_housekeeping, LibraryLock, Store};
use std::ffi::{c_char, CStr, CString};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};

struct Running {
    store: Arc<Store>,
    lock: LibraryLock,
    _runtime: tokio::runtime::Runtime,
}

static RUNNING: OnceLock<Mutex<Option<Running>>> = OnceLock::new();

fn running() -> &'static Mutex<Option<Running>> {
    RUNNING.get_or_init(|| Mutex::new(None))
}

fn to_c(s: String) -> *mut c_char {
    CString::new(s.replace('\0', "")).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

unsafe fn from_c(p: *const c_char) -> Option<String> {
    if p.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(p) }.to_str().ok().map(str::to_owned)
}

/// Releases a string returned by this library.
#[unsafe(no_mangle)]
pub extern "C" fn crunch_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

/// Opens the library in `data_dir`, serves its API on 127.0.0.1, and returns `{"port": n}` or
/// `{"error": "…"}` as JSON. The port is kept in `data_dir/.mac-port` so it stays the same
/// between launches.
#[unsafe(no_mangle)]
pub extern "C" fn crunch_start(data_dir: *const c_char) -> *mut c_char {
    let result = (|| -> Result<u16, String> {
        let dir = PathBuf::from(unsafe { from_c(data_dir) }.ok_or("No library folder given.")?);
        let mut slot = running().lock().map_err(|_| "The library is in a bad state.")?;
        if slot.is_some() {
            return Err("The library is already open.".into());
        }
        let lock = LibraryLock::acquire(&dir)?;
        let store = Arc::new(open_store(&dir)?);
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .thread_name("crunch-server")
            .build()
            .map_err(|e| e.to_string())?;
        {
            let s = store.clone();
            runtime.spawn_blocking(move || startup_housekeeping(&s));
        }
        let want = std::fs::read_to_string(dir.join(".mac-port")).ok().and_then(|s| s.trim().parse().ok()).unwrap_or(0);
        let (port, _) = runtime
            .block_on(async {
                match serve(store.clone(), want).await {
                    Ok(r) => Ok(r),
                    Err(_) if want != 0 => serve(store.clone(), 0).await,
                    Err(e) => Err(e),
                }
            })
            .map_err(|e| format!("Couldn’t start the library server: {e}"))?;
        let _ = std::fs::write(dir.join(".mac-port"), port.to_string());
        *slot = Some(Running { store, lock, _runtime: runtime });
        Ok(port)
    })();
    to_c(match result {
        Ok(port) => serde_json::json!({ "port": port }).to_string(),
        Err(e) => serde_json::json!({ "error": e }).to_string(),
    })
}

/// Writes everything to disk and releases the library (call when quitting).
#[unsafe(no_mangle)]
pub extern "C" fn crunch_stop() {
    if let Ok(slot) = running().lock() {
        if let Some(r) = slot.as_ref() {
            r.store.checkpoint();
            r.lock.release();
        }
    }
}

/// The open library's folder, or null.
#[unsafe(no_mangle)]
pub extern "C" fn crunch_data_dir() -> *mut c_char {
    let slot = running().lock().ok();
    match slot.as_ref().and_then(|s| s.as_ref()) {
        Some(r) => to_c(r.store.paths.data_dir.to_string_lossy().into_owned()),
        None => std::ptr::null_mut(),
    }
}

/// Adds the boards of another Crunch library folder to this one (after a backup), leaving that
/// folder unchanged. Returns `{"message": "…"}` or `{"error": "…"}`.
#[unsafe(no_mangle)]
pub extern "C" fn crunch_import_folder(folder: *const c_char) -> *mut c_char {
    let result = (|| -> Result<String, String> {
        let folder = PathBuf::from(unsafe { from_c(folder) }.ok_or("No folder given.")?);
        let slot = running().lock().map_err(|_| "The library is in a bad state.")?;
        let r = slot.as_ref().ok_or("The library isn’t open.")?;
        if folder == r.store.paths.data_dir {
            return Err("That is the library Crunch already has open.".into());
        }
        let c = r.store.conn();
        crunch_core::db::backup_database(&c, &r.store.paths.backups_dir, "before-import").map_err(|e| e.to_string())?;
        let res = import_from_dir(&c, &r.store.paths, &folder).map_err(|e| e.message)?;
        let skipped = if res.skipped_images > 0 {
            format!(" {} image(s) couldn’t be read and were skipped.", res.skipped_images)
        } else {
            String::new()
        };
        Ok(format!(
            "Added {} board(s), {} layer(s) and {} image(s), plus {} item(s) in Recently deleted. The chosen library was not changed.{skipped}",
            res.projects, res.items, res.images, res.trash
        ))
    })();
    to_c(match result {
        Ok(m) => serde_json::json!({ "message": m }).to_string(),
        Err(e) => serde_json::json!({ "error": e }).to_string(),
    })
}

/// Checks that the file at `path` was signed with the updater key (minisign):
/// `signature` and `public_key` are base64 of minisign's text formats. When the signature records
/// the version it was made for, that must equal `version`. Returns null when valid, otherwise
/// the reason (free it).
#[unsafe(no_mangle)]
pub extern "C" fn crunch_verify_update(
    path: *const c_char,
    signature: *const c_char,
    public_key: *const c_char,
    version: *const c_char,
) -> *mut c_char {
    match verify(
        unsafe { from_c(path) }.as_deref(),
        unsafe { from_c(signature) }.as_deref(),
        unsafe { from_c(public_key) }.as_deref(),
        unsafe { from_c(version) }.as_deref(),
    ) {
        Ok(()) => std::ptr::null_mut(),
        Err(e) => to_c(e),
    }
}

fn b64_text(s: &str) -> Result<String, String> {
    let bytes = base64::engine::general_purpose::STANDARD.decode(s.trim()).map_err(|e| e.to_string())?;
    String::from_utf8(bytes).map_err(|e| e.to_string())
}

fn verify(path: Option<&str>, signature: Option<&str>, key: Option<&str>, version: Option<&str>) -> Result<(), String> {
    let (Some(path), Some(signature), Some(key), Some(version)) = (path, signature, key, version) else {
        return Err("Missing update details.".into());
    };
    let public_key = minisign_verify::PublicKey::decode(&b64_text(key)?).map_err(|e| e.to_string())?;
    let sig = minisign_verify::Signature::decode(&b64_text(signature)?).map_err(|e| e.to_string())?;
    let data = std::fs::read(Path::new(path)).map_err(|e| e.to_string())?;
    public_key.verify(&data, &sig, true).map_err(|e| format!("signature: {e}"))?;
    // Only trusted now that the global signature (which covers it) has been checked.
    if let Some(signed) = sig
        .trusted_comment()
        .split('\t')
        .find_map(|kv| kv.strip_prefix("version:"))
    {
        let same = match (semver::Version::parse(signed.trim_start_matches('v')), semver::Version::parse(version.trim_start_matches('v'))) {
            (Ok(a), Ok(b)) => a == b,
            _ => signed == version,
        };
        if !same {
            return Err(format!("signature is for version {signed}, not {version}"));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_garbage() {
        assert!(verify(Some("/nonexistent"), Some("e30="), Some("e30="), Some("1.0.0")).is_err());
        assert!(verify(None, None, None, None).is_err());
    }
}
