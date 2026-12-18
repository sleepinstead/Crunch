//! The HTTP API and file serving the canvas UI talks to: paths, validation, error messages
//! and security headers are a fixed contract, covered by test/api.test.ts.

use crate::archive::{canvas_manifest, export_library, import_library, manifest};
use crate::assets::{
    clean_name, flush_file_deletes, get_asset, hex, image_path, mime_for_ext, store_asset, store_thumb, store_upload, temp_upload,
    thumb_name, thumb_path, MAX_FILE, is_image_mime,
};
use crate::db::{backup_database, tx, Paths, Store};
use crate::error::{HttpError, Result};
use crate::fetch::fetch_image;
use crate::util::*;
use axum::body::{Body, Bytes};
use axum::extract::{Path as UrlPath, RawQuery, Request, State};
use axum::http::{header, HeaderMap, HeaderValue, Method, StatusCode};
use axum::middleware::{self, Next};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post, put};
use axum::{Json, Router};
use futures_util::StreamExt;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Map, Value};
use std::io::Write;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

/* ---------- options and state ---------- */

/// At most `n` of a kind of request at once; the rest get a 429 instead of piling up in memory.
struct Limit {
    active: AtomicUsize,
    n: usize,
    message: &'static str,
}

struct Slot(Arc<Limit>);
impl Drop for Slot {
    fn drop(&mut self) {
        self.0.active.fetch_sub(1, Ordering::SeqCst);
    }
}

fn take(l: &Arc<Limit>) -> Result<Slot> {
    if l.active.fetch_add(1, Ordering::SeqCst) >= l.n {
        l.active.fetch_sub(1, Ordering::SeqCst);
        return Err(HttpError::new(429, l.message));
    }
    Ok(Slot(l.clone()))
}

#[derive(Clone)]
pub struct AppState {
    pub store: Arc<Store>,
    allowed: Arc<Vec<String>>,
    uploads: Arc<Limit>,
    downloads: Arc<Limit>,
    imports: Arc<Limit>,
}

impl AppState {
    /// Run database work off the async threads, one request at a time.
    async fn db<T: Send + 'static>(&self, f: impl FnOnce(&Connection, &Paths) -> Result<T> + Send + 'static) -> Result<T> {
        let store = self.store.clone();
        tokio::task::spawn_blocking(move || {
            let c = store.conn();
            f(&c, &store.paths)
        })
        .await
        .map_err(HttpError::internal)?
    }
}

/* ---------- validation ---------- */

fn valid_id(s: &str) -> bool {
    (1..=64).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

fn id(v: Option<&Value>, name: &str) -> Result<String> {
    as_str(v).filter(|s| valid_id(s)).map(String::from).ok_or_else(|| HttpError::new(400, format!("Invalid {name}.")))
}

fn path_id(s: &str) -> Result<String> {
    id(Some(&Value::String(s.to_string())), "id")
}

fn num(v: Option<&Value>, name: &str, min: f64, max: f64) -> Result<f64> {
    finite(v).filter(|n| *n >= min && *n <= max).ok_or_else(|| HttpError::new(400, format!("Invalid {name}.")))
}

fn coord(v: Option<&Value>, name: &str) -> Result<f64> {
    num(v, name, -1e9, 1e9)
}

fn ids(v: Option<&Value>, max: usize) -> Result<Vec<String>> {
    let list = v.and_then(Value::as_array).filter(|a| a.len() <= max).ok_or_else(|| HttpError::new(400, "ids required."))?;
    list.iter().map(|x| id(Some(x), "id")).collect()
}

fn norm_deg(d: f64) -> f64 {
    (((d + 180.0) % 360.0) + 360.0) % 360.0 - 180.0
}

/* ---------- bodies ---------- */

const TOO_LARGE: &str = "That file is too large.";

async fn raw_body(body: Body, limit: usize) -> Result<Bytes> {
    axum::body::to_bytes(body, limit).await.map_err(|e| {
        let mut src: Option<&(dyn std::error::Error + 'static)> = Some(&e);
        while let Some(s) = src {
            if s.to_string().to_ascii_lowercase().contains("length limit") {
                return HttpError::new(413, TOO_LARGE);
            }
            src = s.source();
        }
        HttpError::new(400, "The request body couldn’t be read.")
    })
}

/// A JSON body of at most 8 MB: a parsed object or array, or Null where the body is
/// `req.body` undefined (no body, or not sent as JSON).
async fn json_body(headers: &HeaderMap, body: Body) -> Result<Value> {
    let ty = headers.get(header::CONTENT_TYPE).and_then(|v| v.to_str().ok()).unwrap_or("");
    let essence = ty.split(';').next().unwrap_or("").trim().to_ascii_lowercase();
    let is_json = essence == "application/json" || (essence.starts_with("application/") && essence.ends_with("+json"));
    let has_body = headers.contains_key(header::CONTENT_LENGTH) || headers.contains_key(header::TRANSFER_ENCODING);
    if !is_json || !has_body {
        return Ok(Value::Null);
    }
    let bytes = raw_body(body, 8 * 1024 * 1024).await?;
    let text = std::str::from_utf8(&bytes).map_err(|_| bad_json())?;
    let trimmed = text.trim_start_matches([' ', '\t', '\n', '\r']);
    if trimmed.is_empty() {
        return Ok(json!({}));
    }
    if !trimmed.starts_with(['{', '[']) {
        return Err(bad_json());
    }
    serde_json::from_str(text).map_err(|_| bad_json())
}

fn bad_json() -> HttpError {
    HttpError::new(400, "The request wasn’t valid JSON.")
}

fn ok() -> Json<Value> {
    Json(json!({ "ok": true }))
}

/* ---------- rows ---------- */

fn project_json(p: &Map<String, Value>) -> Value {
    json!({
        "id": p["id"],
        "name": p["name"],
        "position": p["position"],
        "pattern": p["pattern"],
        "bgColor": p["bg_color"],
        "density": if p.get("density").is_none_or(Value::is_null) { json!(1) } else { p["density"].clone() },
        "view": { "x": p["view_x"], "y": p["view_y"], "zoom": p["zoom"] },
        "look": look(p.get("look")).and_then(|s| serde_json::from_str::<Value>(&s).ok()),
        "usedAt": or(p, "used_at", "updated_at"),
        "imageCount": p.get("image_count").cloned().unwrap_or(json!(0)),
    })
}

fn or<'a>(m: &'a Map<String, Value>, k: &str, fallback: &'a str) -> &'a Value {
    match m.get(k) {
        Some(v) if !v.is_null() => v,
        _ => &m[fallback],
    }
}

fn item_json(i: &Map<String, Value>, paths: &Paths) -> Value {
    let file = as_str(i.get("file")).unwrap_or("");
    let thumb = (!file.is_empty() && thumb_path(paths, file).exists()).then(|| format!("/files/thumbs/{}", thumb_name(file)));
    json!({
        "id": i["id"],
        "projectId": i["project_id"],
        "kind": layer_kind(i.get("kind")),
        "assetId": if i["asset_id"].is_null() { json!("") } else { i["asset_id"].clone() },
        "text": i["text"],
        "fontSize": i["font_size"],
        "color": i["color"],
        "groupId": i["group_id"],
        "name": i["name"],
        "locked": truthy(i.get("locked")),
        "hidden": truthy(i.get("hidden")),
        "opacity": if i["opacity"].is_null() { json!(1) } else { i["opacity"].clone() },
        "fontWeight": i["font_weight"],
        "fontFamily": i["font_family"],
        "note": note_json(i.get("note")),
        "shape": shape_json(i.get("shape")),
        "corners": corners(i.get("corners")).and_then(|s| serde_json::from_str::<Value>(&s).ok()),
        "shadow": shadow(i.get("shadow")).map(|b| b != 0),
        "x": i["x"],
        "y": i["y"],
        "w": i["w"],
        "h": i["h"],
        "z": i["z"],
        "rotation": i["rotation"],
        "src": if file.is_empty() { String::new() } else { format!("/files/{file}") },
        "thumb": thumb,
        "naturalW": or(i, "nw", "w"),
        "naturalH": or(i, "nh", "h"),
        "sourceUrl": i["source_url"],
        "fileName": i.get("file_name").cloned().unwrap_or(Value::Null),
        "fileBytes": i.get("file_bytes").cloned().unwrap_or(Value::Null),
        "mime": i.get("file_mime").cloned().unwrap_or(Value::Null),
    })
}

/// A layer's kind as the app reads it: text, an image, a video or a file.
pub fn layer_kind(v: Option<&Value>) -> &'static str {
    match as_str(v) {
        Some("text") => "text",
        Some("video") => "video",
        Some("file") => "file",
        _ => "image",
    }
}

/// Settings are a flat bag of small values the client understands; anything else is dropped.
fn clean_settings(patch: &Map<String, Value>) -> Map<String, Value> {
    let mut out = Map::new();
    for (k, v) in patch.iter().take(100) {
        let mut chars = k.chars();
        let key_ok = k.len() <= 40 && chars.next().is_some_and(|c| c.is_ascii_alphabetic()) && chars.all(|c| c.is_ascii_alphanumeric());
        if !key_ok {
            continue;
        }
        let keep = match v {
            Value::Bool(_) => true,
            Value::Number(n) => n.as_f64().is_some_and(f64::is_finite),
            Value::String(s) => js_len(s) <= 200,
            _ => false,
        };
        if keep {
            out.insert(k.clone(), v.clone());
        }
    }
    out
}

fn read_settings(conn: &Connection) -> Result<Value> {
    let raw: Option<String> =
        conn.query_row("SELECT value FROM settings WHERE key = 'app'", [], |r| r.get(0)).optional()?;
    Ok(raw.and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_else(|| json!({})))
}

fn get_project(conn: &Connection, pid: &str) -> Result<Option<Map<String, Value>>> {
    Ok(query_map(conn, "SELECT * FROM projects WHERE id = ?", [pid])?)
}

fn project_exists(conn: &Connection, pid: &str) -> Result<bool> {
    Ok(conn.prepare_cached("SELECT 1 FROM projects WHERE id = ?")?.exists([pid])?)
}

fn create_project(conn: &Connection, name: &str) -> Result<Map<String, Value>> {
    let max: Option<f64> = conn.query_row("SELECT MAX(position) FROM projects", [], |r| r.get(0))?;
    let now = now_ms();
    let pid = uuid();
    let s = read_settings(conn)?;
    let pattern = match s.get("newPattern").and_then(Value::as_str) {
        Some(p @ ("dots" | "grid" | "lines" | "plain")) => p.to_string(),
        _ => "dots".into(),
    };
    let color = hex_color(s.get("newColor")).unwrap_or_else(|| "#FFFFFF".into());
    conn.execute(
        "INSERT INTO projects (id, name, position, pattern, bg_color, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
        params![pid, name, max.unwrap_or(0.0) + 1.0, pattern, color, now, now],
    )?;
    get_project(conn, &pid)?.ok_or_else(|| HttpError::internal("project vanished"))
}

type Target = (String, Option<String>);

/// Permanently delete trash rows; files are queued and removed only when nothing else uses them.
fn purge_trash(conn: &Connection, paths: &Paths, targets: &[Target]) -> Result<usize> {
    let mut queued = 0;
    tx(conn, || -> Result<()> {
        for (tid, _) in targets {
            conn.execute("DELETE FROM trash WHERE id = ?", [tid])?;
        }
        let mut seen = std::collections::HashSet::new();
        for asset in targets.iter().filter_map(|t| t.1.as_deref()) {
            if !seen.insert(asset) {
                continue;
            }
            let used = conn
                .prepare_cached("SELECT 1 FROM items WHERE asset_id = ? UNION ALL SELECT 1 FROM trash WHERE asset_id = ? LIMIT 1")?
                .exists([asset, asset])?;
            if used {
                continue;
            }
            let file: Option<String> = conn.query_row("SELECT file FROM assets WHERE id = ?", [asset], |r| r.get(0)).optional()?;
            conn.execute("DELETE FROM assets WHERE id = ?", [asset])?;
            if let Some(f) = file {
                conn.execute("INSERT OR IGNORE INTO pending_file_deletes (file) VALUES (?)", [f])?;
                queued += 1;
            }
        }
        Ok(())
    })?;
    flush_file_deletes(conn, paths)?;
    Ok(queued)
}

fn targets(conn: &Connection, sql: &str, p: impl rusqlite::Params) -> Result<Vec<Target>> {
    let mut stmt = conn.prepare(sql)?;
    let rows = stmt.query_map(p, |r| Ok((r.get(0)?, r.get(1)?)))?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

/// "Empty Recently deleted after N days": run at start-up and hourly.
pub fn auto_empty_trash(conn: &Connection, paths: &Paths) -> Result<usize> {
    let days = js_number(read_settings(conn)?.get("trashDays"));
    if days != 30.0 && days != 90.0 {
        return Ok(0);
    }
    let cutoff = now_ms() - (days as i64) * 86_400_000;
    let old = targets(conn, "SELECT id, asset_id FROM trash WHERE deleted_at < ?", [cutoff])?;
    if !old.is_empty() {
        purge_trash(conn, paths, &old)?;
    }
    Ok(old.len())
}

/* ---------- guards ---------- */

fn host_name(host: &str) -> String {
    let h = host.to_ascii_lowercase();
    match h.rfind(':') {
        Some(i) if !h[i + 1..].is_empty() && h[i + 1..].bytes().all(|b| b.is_ascii_digit()) => h[..i].to_string(),
        _ => h,
    }
}

/// Only answer requests addressed to this machine (blocks DNS rebinding), and set
/// the headers that stop framing, MIME sniffing and referrer leaks.
async fn host_guard(State(st): State<AppState>, req: Request, next: Next) -> Response {
    let host = req.headers().get(header::HOST).and_then(|v| v.to_str().ok()).unwrap_or("");
    if !st.allowed.contains(&host_name(host)) {
        return HttpError::new(403, "Host not allowed.").into_response();
    }
    let mut res = next.run(req).await;
    let h = res.headers_mut();
    h.insert("X-Frame-Options", HeaderValue::from_static("DENY"));
    h.insert("X-Content-Type-Options", HeaderValue::from_static("nosniff"));
    h.insert("Referrer-Policy", HeaderValue::from_static("no-referrer"));
    h.insert("Cross-Origin-Opener-Policy", HeaderValue::from_static("same-origin"));
    if !h.contains_key(header::CONTENT_SECURITY_POLICY) {
        // Nothing here is a page: no scripts, frames or plugins, whatever a response holds.
        h.insert(header::CONTENT_SECURITY_POLICY, HeaderValue::from_static("default-src 'none'; frame-ancestors 'none'; base-uri 'none'"));
    }
    res
}

/// Writes must come from this app: same origin, and a custom header a cross-site form
/// or <img> can't send without a CORS preflight (which is never granted).
fn write_allowed(h: &HeaderMap) -> bool {
    let get = |k: &str| h.get(k).and_then(|v| v.to_str().ok());
    if get("x-crunch") != Some("1") {
        return false;
    }
    if let Some(origin) = get("origin") {
        let host = get("host").unwrap_or("").to_ascii_lowercase();
        return url::Url::parse(origin)
            .ok()
            .and_then(|u| u.host_str().map(|hs| match u.port() {
                Some(p) => format!("{hs}:{p}"),
                None => hs.to_string(),
            }))
            .is_some_and(|o| o.to_ascii_lowercase() == host);
    }
    if let Some(site) = get("sec-fetch-site") {
        return site == "same-origin" || site == "none";
    }
    true
}

async fn api_guard(req: Request, next: Next) -> Response {
    let mut res = if req.method() == Method::GET || req.method() == Method::HEAD || write_allowed(req.headers()) {
        next.run(req).await
    } else {
        HttpError::new(403, "Cross-site request blocked.").into_response()
    };
    let h = res.headers_mut();
    h.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    h.insert("Cross-Origin-Resource-Policy", HeaderValue::from_static("same-origin"));
    res
}

/* ---------- settings and stats ---------- */

async fn get_settings(State(st): State<AppState>) -> Result<Json<Value>> {
    Ok(Json(st.db(|c, _| read_settings(c)).await?))
}

async fn patch_settings(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Json<Value>> {
    let patch = json_body(&headers, body).await?;
    let Value::Object(patch) = patch else { return Err(HttpError::new(400, "Expected an object.")) };
    st.db(move |c, p| {
        let mut merged = match read_settings(c)? {
            Value::Object(m) => m,
            _ => Map::new(),
        };
        for (k, v) in &patch {
            merged.insert(k.clone(), v.clone());
        }
        let next = clean_settings(&merged);
        c.execute(
            "INSERT INTO settings (key, value) VALUES ('app', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            [Value::Object(next.clone()).to_string()],
        )?;
        if patch.contains_key("trashDays") {
            auto_empty_trash(c, p)?;
        }
        Ok(Json(Value::Object(next)))
    })
    .await
}

async fn stats(State(st): State<AppState>) -> Result<Json<Value>> {
    st.db(|c, _| {
        let (n, bytes): (i64, i64) =
            c.query_row("SELECT COUNT(*), COALESCE(SUM(bytes), 0) FROM assets", [], |r| Ok((r.get(0)?, r.get(1)?)))?;
        let projects: i64 = c.query_row("SELECT COUNT(*) FROM projects", [], |r| r.get(0))?;
        Ok(Json(json!({ "images": n, "bytes": bytes, "projects": projects })))
    })
    .await
}

/* ---------- projects ---------- */

async fn list_projects(State(st): State<AppState>) -> Result<Json<Value>> {
    st.db(|c, _| {
        let all = "SELECT p.*, (SELECT COUNT(*) FROM items i WHERE i.project_id = p.id AND i.kind != 'text') AS image_count
                   FROM projects p ORDER BY position";
        // A new library starts with no canvases: Home invites making the first one.
        let rows = query_maps(c, all, [])?;
        Ok(Json(rows.iter().map(project_json).collect()))
    })
    .await
}

async fn post_project(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Response> {
    let b = json_body(&headers, body).await?;
    let raw = js_string(b.get("name"));
    let name = match js_trim(&raw) {
        "" => "Untitled".to_string(),
        t => js_slice(t, 120),
    };
    let p = st
        .db(move |c, _| {
            tx(c, || -> Result<Map<String, Value>> {
                let p = create_project(c, &name)?;
                let pid = as_str(p.get("id")).unwrap_or("").to_string();
                apply_project(c, &pid, &json!({
                    "pattern": b.get("pattern"), "bgColor": b.get("bgColor"), "density": b.get("density"), "look": b.get("look"), "used": true,
                }))
            })
        })
        .await?;
    Ok((StatusCode::CREATED, Json(project_json(&p))).into_response())
}

async fn patch_project(
    State(st): State<AppState>,
    UrlPath(pid): UrlPath<String>,
    headers: HeaderMap,
    body: Body,
) -> Result<Json<Value>> {
    let pid = path_id(&pid)?;
    let b = json_body(&headers, body).await?;
    st.db(move |c, _| Ok(Json(project_json(&apply_project(c, &pid, &b)?)))).await
}

/// Change a canvas: only the fields given, and only valid ones.
fn apply_project(c: &Connection, pid: &str, b: &Value) -> Result<Map<String, Value>> {
    let mut p = get_project(c, pid)?.ok_or_else(|| HttpError::new(404, "Project not found."))?;
    if let Some(name) = as_str(b.get("name")) {
        let t = js_slice(js_trim(name), 120);
        p.insert("name".into(), json!(if t.is_empty() { "Untitled".to_string() } else { t }));
    }
    if let Some(pat @ ("dots" | "grid" | "lines" | "plain")) = as_str(b.get("pattern")) {
        p.insert("pattern".into(), json!(pat));
    }
    if let Some(color) = hex_color(b.get("bgColor")) {
        p.insert("bg_color".into(), json!(color));
    }
    if let Some(d) = b.get("density").and_then(Value::as_f64).filter(|d| (0.25..=4.0).contains(d)) {
        p.insert("density".into(), json!(d));
    }
    if let Some(l) = b.get("look") {
        p.insert("look".into(), json!(look(Some(l))));
    }
    let now = now_ms();
    if b.get("used").and_then(Value::as_bool) == Some(true) {
        p.insert("used_at".into(), json!(now));
    }
    if truthy(b.get("view")) {
        let v = &b["view"];
        p.insert("view_x".into(), json!(coord(v.get("x"), "view")?));
        p.insert("view_y".into(), json!(coord(v.get("y"), "view")?));
        p.insert("zoom".into(), json!(num(v.get("zoom"), "zoom", 0.01, 64.0)?));
    }
    let f = |k: &str| p[k].as_f64().unwrap_or(0.0);
    c.execute(
        "UPDATE projects SET name = ?, pattern = ?, bg_color = ?, density = ?, view_x = ?, view_y = ?, zoom = ?, look = ?, used_at = ?, updated_at = ? WHERE id = ?",
        params![
            p["name"].as_str(),
            p["pattern"].as_str(),
            p["bg_color"].as_str(),
            p.get("density").and_then(Value::as_f64).unwrap_or(1.0),
            f("view_x"),
            f("view_y"),
            f("zoom"),
            as_str(p.get("look")),
            p.get("used_at").and_then(Value::as_i64),
            now,
            pid
        ],
    )?;
    get_project(c, pid)?.ok_or_else(HttpError::not_found)
}

/// A canvas's own look, cleaned and as the JSON the library stores; None when it has none. Takes the
/// object the app sends or the stored JSON.
pub fn look(v: Option<&Value>) -> Option<String> {
    let parsed;
    let o = match v? {
        Value::Object(o) => o,
        Value::String(s) if s.len() <= 500 => {
            parsed = serde_json::from_str::<Value>(s).ok()?;
            parsed.as_object()?
        }
        _ => return None,
    };
    let mut out = Map::new();
    if let Some(n) = o.get("strength").and_then(Value::as_f64).filter(|n| (0.1..=4.0).contains(n)) {
        out.insert("strength".into(), json!(n));
    }
    (!out.is_empty()).then(|| Value::Object(out).to_string())
}

/// A copy of a canvas with everything on it.
async fn duplicate_project(State(st): State<AppState>, UrlPath(pid): UrlPath<String>) -> Result<Response> {
    let pid = path_id(&pid)?;
    let p = st
        .db(move |c, _| {
            tx(c, || -> Result<Map<String, Value>> {
                let p = get_project(c, &pid)?.ok_or_else(|| HttpError::new(404, "Project not found."))?;
                let max: Option<f64> = c.query_row("SELECT MAX(position) FROM projects", [], |r| r.get(0))?;
                let (new, now) = (uuid(), now_ms());
                let name = format!("{} copy", js_slice(as_str(p.get("name")).unwrap_or("Untitled"), 115));
                c.execute(
                    "INSERT INTO projects (id, name, position, pattern, bg_color, density, view_x, view_y, zoom, look, used_at, created_at, updated_at)
                     SELECT ?, ?, ?, pattern, bg_color, density, view_x, view_y, zoom, look, ?, ?, ? FROM projects WHERE id = ?",
                    params![new, name, max.unwrap_or(0.0) + 1.0, now, now, now, pid],
                )?;
                let ids = |sql: &str| -> Result<Vec<String>> {
                    Ok(c.prepare(sql)?.query_map([&pid], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?)
                };
                let mut groups = std::collections::HashMap::new();
                for g in ids("SELECT id FROM groups WHERE project_id = ?")? {
                    let copy = uuid();
                    c.execute(
                        "INSERT INTO groups (id, project_id, name, created_at) SELECT ?, ?, name, ? FROM groups WHERE id = ?",
                        params![copy, new, now, g],
                    )?;
                    groups.insert(g, copy);
                }
                for i in ids("SELECT id FROM items WHERE project_id = ?")? {
                    let group: Option<String> = c.query_row("SELECT group_id FROM items WHERE id = ?", [&i], |r| r.get(0))?;
                    c.execute(
                        "INSERT INTO items (id, project_id, kind, asset_id, text, font_size, color, font_weight, font_family, note, shape, corners, shadow, group_id, name,
                           locked, hidden, opacity, x, y, w, h, z, rotation, created_at, updated_at)
                         SELECT ?, ?, kind, asset_id, text, font_size, color, font_weight, font_family, note, shape, corners, shadow, ?, name,
                           locked, hidden, opacity, x, y, w, h, z, rotation, ?, ? FROM items WHERE id = ?",
                        params![uuid(), new, group.and_then(|g| groups.get(&g).cloned()), now, now, i],
                    )?;
                }
                get_project(c, &new)?.ok_or_else(HttpError::not_found)
            })
        })
        .await?;
    Ok((StatusCode::CREATED, Json(project_json(&p))).into_response())
}

async fn reorder_projects(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Json<Value>> {
    let b = json_body(&headers, body).await?;
    let list = ids(b.get("ids"), 1000)?;
    st.db(move |c, _| {
        tx(c, || -> Result<()> {
            for (i, pid) in list.iter().enumerate() {
                c.execute("UPDATE projects SET position = ? WHERE id = ?", params![(i + 1) as f64, pid])?;
            }
            Ok(())
        })?;
        Ok(ok())
    })
    .await
}

/// A text layer's typeface: one of the families the app offers; anything else is the default sans.
pub fn font_family(v: Option<&Value>) -> Option<String> {
    v.and_then(Value::as_str).filter(|f| ["serif", "mono", "display", "hand"].contains(f)).map(String::from)
}

/// A sticky note's colour and style, cleaned and as the JSON the library stores; None for plain text.
/// Takes the object the app sends or the stored JSON.
pub fn note(v: Option<&Value>) -> Option<String> {
    let parsed;
    let o = match v? {
        Value::Object(o) => o,
        Value::String(s) if s.len() <= 500 => {
            parsed = serde_json::from_str::<Value>(s).ok()?;
            parsed.as_object()?
        }
        _ => return None,
    };
    let one_of = |k: &str, all: &[&'static str]| {
        let got = o.get(k).and_then(Value::as_str);
        all.iter().find(|a| Some(**a) == got).copied().unwrap_or(all[0])
    };
    let on = |k: &str| o.get(k).and_then(Value::as_bool).unwrap_or(false);
    Some(
        json!({
            "color": one_of("color", &["yellow", "purple", "red", "orange", "green", "blue", "gray"]),
            "align": one_of("align", &["center", "left", "right"]),
            "valign": one_of("valign", &["middle", "top", "bottom"]),
            "italic": on("italic"),
            "underline": on("underline"),
        })
        .to_string(),
    )
}

/// An image's corner radii, clockwise from the top left, as the JSON the library stores; None for the
/// app's setting. Takes the array the app sends or the stored JSON.
pub fn corners(v: Option<&Value>) -> Option<String> {
    let parsed;
    let a = match v? {
        Value::Array(a) => a,
        Value::String(s) if s.len() <= 200 => {
            parsed = serde_json::from_str::<Value>(s).ok()?;
            parsed.as_array()?
        }
        _ => return None,
    };
    let r: Vec<f64> = a.iter().filter_map(Value::as_f64).filter(|n| (0.0..=100_000.0).contains(n)).collect();
    (a.len() == 4 && r.len() == 4).then(|| json!(r).to_string())
}

/// Whether an image has a shadow (the app's true or false, or the stored 1 or 0); None for the app's setting.
pub fn shadow(v: Option<&Value>) -> Option<i64> {
    match v? {
        Value::Bool(b) => Some(i64::from(*b)),
        Value::Number(n) => n.as_i64().map(|n| i64::from(n != 0)),
        _ => None,
    }
}

/// The outlines a shape can have.
pub const SHAPES: [&str; 15] = [
    "square", "rounded", "circle", "triangle", "right-triangle", "diamond", "pentagon", "hexagon", "star", "heart", "bubble",
    "arrow-shape", "double-arrow", "line", "arrow",
];

/// A shape's outline, fill and stroke, cleaned and as the JSON the library stores; None when the
/// layer isn't a shape. Takes the object the app sends or the stored JSON.
pub fn shape(v: Option<&Value>) -> Option<String> {
    let parsed;
    let o = match v? {
        Value::Object(o) => o,
        Value::String(s) if s.len() <= 500 => {
            parsed = serde_json::from_str::<Value>(s).ok()?;
            parsed.as_object()?
        }
        _ => return None,
    };
    let kind = SHAPES.iter().find(|k| o.get("type").and_then(Value::as_str) == Some(**k))?;
    let line = *kind == "line" || *kind == "arrow";
    // Lines have no fill; anything else may have none (null).
    let fill = if line { None } else { hex_color(o.get("fill")) };
    let stroke = hex_color(o.get("stroke")).unwrap_or_else(|| "#191919".into());
    let width = finite(o.get("width")).map(|w| w.clamp(0.0, 40.0)).unwrap_or(if line { 3.0 } else { 0.0 });
    Some(json!({ "type": kind, "fill": fill, "stroke": stroke, "width": if line { width.max(0.5) } else { width } }).to_string())
}

fn shape_json(v: Option<&Value>) -> Value {
    shape(v).and_then(|s| serde_json::from_str(&s).ok()).unwrap_or(Value::Null)
}

/// The stored note as the app reads it: an object, or null.
fn note_json(v: Option<&Value>) -> Value {
    note(v).and_then(|s| serde_json::from_str(&s).ok()).unwrap_or(Value::Null)
}

const TRASH_ITEM: &str = "INSERT OR REPLACE INTO trash (id, project_id, project_name, kind, asset_id, text, font_size, color, font_weight, font_family, note, shape, corners, shadow,
     group_id, group_name, name, locked, hidden, opacity, x, y, w, h, z, rotation, deleted_at)
   SELECT i.id, i.project_id, p.name, i.kind, i.asset_id, i.text, i.font_size, i.color, i.font_weight, i.font_family, i.note, i.shape, i.corners, i.shadow,
     i.group_id, g.name, i.name, i.locked, i.hidden, i.opacity, i.x, i.y, i.w, i.h, i.z, i.rotation, ?
   FROM items i JOIN projects p ON p.id = i.project_id LEFT JOIN groups g ON g.id = i.group_id
   WHERE i.id = ?";

// Removes the canvas. Its layers (images and text) move to Recently deleted.
async fn delete_project(State(st): State<AppState>, UrlPath(pid): UrlPath<String>) -> Result<Json<Value>> {
    let pid = path_id(&pid)?;
    st.db(move |c, _| {
        tx(c, || -> Result<()> {
            let rows: Vec<String> = c
                .prepare("SELECT id FROM items WHERE project_id = ?")?
                .query_map([&pid], |r| r.get(0))?
                .collect::<rusqlite::Result<_>>()?;
            let now = now_ms();
            for r in rows {
                c.execute(TRASH_ITEM, params![now, r])?;
            }
            c.execute("DELETE FROM projects WHERE id = ?", [&pid])?;
            Ok(())
        })?;
        Ok(ok())
    })
    .await
}

/* ---------- recently deleted ---------- */

async fn list_trash(State(st): State<AppState>) -> Result<Json<Value>> {
    st.db(|c, p| {
        let rows = query_maps(
            c,
            "SELECT t.*, a.file, a.width AS nw, a.height AS nh, a.source_url, a.name AS file_name, a.bytes AS file_bytes,
                    (SELECT 1 FROM projects p WHERE p.id = t.project_id) AS project_exists
             FROM trash t LEFT JOIN assets a ON a.id = t.asset_id ORDER BY t.deleted_at DESC",
            [],
        )?;
        let out: Vec<Value> = rows
            .iter()
            .filter(|r| as_str(r.get("kind")) == Some("text") || truthy(r.get("file")))
            .map(|r| {
                let file = as_str(r.get("file")).unwrap_or("");
                json!({
                    "id": r["id"],
                    "kind": layer_kind(r.get("kind")),
                    "text": r["text"],
                    "note": note_json(r.get("note")),
                    "shape": shape_json(r.get("shape")),
                    "name": r["name"],
                    "projectId": r["project_id"],
                    "projectName": r["project_name"],
                    "projectExists": truthy(r.get("project_exists")),
                    "deletedAt": r["deleted_at"],
                    "src": if file.is_empty() { String::new() } else { format!("/files/{file}") },
                    "width": or(r, "nw", "w"),
                    "height": or(r, "nh", "h"),
                    "sourceUrl": r["source_url"],
                    "thumb": (!file.is_empty() && thumb_path(p, file).exists()).then(|| format!("/files/thumbs/{}", thumb_name(file))),
                    "fileName": r.get("file_name").cloned().unwrap_or(Value::Null),
                    "fileBytes": r.get("file_bytes").cloned().unwrap_or(Value::Null),
                })
            })
            .collect();
        Ok(Json(Value::Array(out)))
    })
    .await
}

// Put layers back on their canvas (or onto `fallbackProjectId` if that project is gone),
// with their name, lock, visibility, opacity and group.
async fn restore_trash(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Json<Value>> {
    let b = json_body(&headers, body).await?;
    let list = ids(b.get("ids"), 10_000)?;
    let fallback = as_str(b.get("fallbackProjectId")).unwrap_or("").to_string();
    st.db(move |c, _| {
        let mut restored = Vec::new();
        tx(c, || -> Result<()> {
            let now = now_ms();
            for tid in &list {
                let Some(t) = query_map(c, "SELECT * FROM trash WHERE id = ?", [tid])? else { continue };
                let own = as_str(t.get("project_id")).unwrap_or("").to_string();
                let project_id = if project_exists(c, &own)? { own } else { fallback.clone() };
                if !project_exists(c, &project_id)? {
                    return Err(HttpError::new(409, "No project to restore into."));
                }
                let mut group_id = as_str(t.get("group_id")).map(String::from);
                if let Some(g) = group_id.clone() {
                    let owner: Option<String> =
                        c.query_row("SELECT project_id FROM groups WHERE id = ?", [&g], |r| r.get(0)).optional()?;
                    match owner {
                        None => {
                            let name = match as_str(t.get("group_name")) {
                                Some(n) if !n.is_empty() => n.to_string(),
                                _ => "Group".into(),
                            };
                            c.execute(
                                "INSERT INTO groups (id, project_id, name, created_at) VALUES (?, ?, ?, ?)",
                                params![g, project_id, name, now],
                            )?;
                        }
                        Some(o) if o != project_id => group_id = None,
                        _ => {}
                    }
                }
                let f = |k: &str, d: f64| t.get(k).and_then(Value::as_f64).unwrap_or(d);
                let sv = |k: &str| as_str(t.get(k)).map(String::from);
                c.execute(
                    "INSERT OR REPLACE INTO items (id, project_id, kind, asset_id, text, font_size, color, font_weight, font_family, note, shape, corners, shadow, group_id, name,
                       locked, hidden, opacity, x, y, w, h, z, rotation, created_at, updated_at)
                     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    params![
                        tid,
                        project_id,
                        layer_kind(t.get("kind")),
                        sv("asset_id"),
                        sv("text"),
                        t.get("font_size").and_then(Value::as_f64),
                        sv("color"),
                        t.get("font_weight").and_then(Value::as_i64),
                        font_family(t.get("font_family")),
                        note(t.get("note")),
                        shape(t.get("shape")),
                        corners(t.get("corners")),
                        shadow(t.get("shadow")),
                        group_id,
                        sv("name"),
                        i64::from(truthy(t.get("locked"))),
                        i64::from(truthy(t.get("hidden"))),
                        f("opacity", 1.0),
                        f("x", 0.0),
                        f("y", 0.0),
                        f("w", 0.0),
                        f("h", 0.0),
                        f("z", 0.0),
                        f("rotation", 0.0),
                        now,
                        now
                    ],
                )?;
                c.execute("DELETE FROM trash WHERE id = ?", [tid])?;
                restored.push(json!({ "id": tid, "projectId": project_id }));
            }
            Ok(())
        })?;
        Ok(Json(json!({ "restored": restored })))
    })
    .await
}

// Permanently delete the listed entries, or everything deleted at or before `before`
// (so entries another window adds after the user confirmed are not swept up).
async fn purge(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Json<Value>> {
    let b = json_body(&headers, body).await?;
    let before = finite(b.get("before"));
    let list = if before.is_none() { Some(ids(b.get("ids"), 10_000)?) } else { None };
    st.db(move |c, p| {
        let t = match (before, list) {
            (Some(before), _) => targets(c, "SELECT id, asset_id FROM trash WHERE deleted_at <= ?", [before])?,
            (None, Some(list)) => {
                let mut out = Vec::new();
                for tid in list {
                    out.extend(targets(c, "SELECT id, asset_id FROM trash WHERE id = ?", [tid])?);
                }
                out
            }
            _ => Vec::new(),
        };
        let removed = purge_trash(c, p, &t)?;
        Ok(Json(json!({ "ok": true, "filesRemoved": removed })))
    })
    .await
}

/* ---------- layers ---------- */

async fn list_items(State(st): State<AppState>, UrlPath(pid): UrlPath<String>) -> Result<Json<Value>> {
    let pid = path_id(&pid)?;
    st.db(move |c, p| {
        let rows = query_maps(
            c,
            "SELECT i.*, a.file, a.width AS nw, a.height AS nh, a.source_url, a.name AS file_name, a.bytes AS file_bytes, a.mime AS file_mime
             FROM items i LEFT JOIN assets a ON a.id = i.asset_id
             WHERE i.project_id = ? ORDER BY i.z",
            [pid],
        )?;
        Ok(Json(rows.iter().map(|r| item_json(r, p)).collect()))
    })
    .await
}

// Upsert layers (move, resize, reorder, create, undo).
async fn put_items(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Json<Value>> {
    let b = json_body(&headers, body).await?;
    let list = match b {
        Value::Array(a) if a.len() <= 5000 => a,
        _ => return Err(HttpError::new(400, "Expected an array of up to 5000 items.")),
    };
    st.db(move |c, _| {
        let now = now_ms();
        tx(c, || -> Result<()> {
            for it in &list {
                let it = it.as_object().ok_or_else(|| HttpError::new(400, "Invalid item."))?;
                let iid = id(it.get("id"), "id")?;
                let project_id = id(it.get("projectId"), "project")?;
                // A layer belongs to one board; a write that names another board is a bug or tampering.
                let owner: Option<String> =
                    c.query_row("SELECT project_id FROM items WHERE id = ?", [&iid], |r| r.get(0)).optional()?;
                if owner.is_some_and(|o| o != project_id) {
                    return Err(HttpError::new(409, "That layer belongs to another board."));
                }
                c.execute("DELETE FROM trash WHERE id = ?", [&iid])?;
                let is_text = as_str(it.get("kind")) == Some("text");
                let text = as_str(it.get("text"));
                if is_text && !text.is_some_and(|t| js_len(t) <= 20000) {
                    return Err(HttpError::new(400, "Invalid text."));
                }
                let mut group_id = match as_str(it.get("groupId")) {
                    Some(g) if !g.is_empty() => Some(id(it.get("groupId"), "group")?),
                    _ => None,
                };
                if let Some(g) = &group_id {
                    let gp: Option<String> =
                        c.query_row("SELECT project_id FROM groups WHERE id = ?", [g], |r| r.get(0)).optional()?;
                    if gp.is_some_and(|gp| gp != project_id) {
                        group_id = None;
                    }
                }
                let asset_id = if is_text { None } else { Some(id(it.get("assetId"), "image")?) };
                let font_size = if is_text { Some(num(it.get("fontSize"), "font size", 1.0, 2000.0)?) } else { None };
                let color = if is_text { hex_color(it.get("color")) } else { None };
                let x = coord(it.get("x"), "x")?;
                let y = coord(it.get("y"), "y")?;
                let w = num(it.get("w"), "width", 0.1, 1e6)?;
                let h = num(it.get("h"), "height", 0.1, 1e6)?;
                let z = num(it.get("z"), "z", -1e15, 1e15)?;
                let rotation = match it.get("rotation") {
                    None => 0.0,
                    v => norm_deg(num(v, "rotation", -1e6, 1e6)?),
                };
                let name = as_str(it.get("name")).map(js_trim).filter(|n| !n.is_empty()).map(|n| js_slice(n, 200));
                let opacity = finite(it.get("opacity")).map(|o| o.clamp(0.0, 1.0)).unwrap_or(1.0);
                let family = if is_text { font_family(it.get("fontFamily")) } else { None };
                let sticky = if is_text { note(it.get("note")) } else { None };
                let outline = if is_text { shape(it.get("shape")) } else { None };
                let weight = if is_text {
                    finite(it.get("fontWeight")).filter(|w| [300.0, 400.0, 500.0, 600.0, 700.0].contains(w)).map(|w| w as i64)
                } else {
                    None
                };
                c.prepare_cached(
                    "INSERT INTO items (id, project_id, kind, asset_id, text, font_size, color, x, y, w, h, z, rotation,
                       group_id, name, locked, hidden, opacity, font_weight, font_family, note, shape, corners, shadow, created_at, updated_at)
                     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                     ON CONFLICT(id) DO UPDATE SET x = excluded.x, y = excluded.y, w = excluded.w, h = excluded.h,
                       z = excluded.z, rotation = excluded.rotation, text = excluded.text, font_size = excluded.font_size,
                       color = excluded.color, group_id = excluded.group_id, name = excluded.name, locked = excluded.locked,
                       hidden = excluded.hidden, opacity = excluded.opacity, font_weight = excluded.font_weight, font_family = excluded.font_family,
                       note = excluded.note, shape = excluded.shape, corners = excluded.corners, shadow = excluded.shadow,
                       updated_at = excluded.updated_at",
                )?
                .execute(params![
                    iid,
                    project_id,
                    layer_kind(it.get("kind")),
                    asset_id,
                    if is_text { text } else { None },
                    font_size,
                    color,
                    x,
                    y,
                    w,
                    h,
                    z,
                    rotation,
                    group_id,
                    name,
                    i64::from(truthy(it.get("locked"))),
                    i64::from(truthy(it.get("hidden"))),
                    opacity,
                    weight,
                    family,
                    sticky,
                    outline,
                    if is_text { None } else { corners(it.get("corners")) },
                    if is_text { None } else { shadow(it.get("shadow")) },
                    now,
                    now
                ])?;
            }
            Ok(())
        })?;
        Ok(ok())
    })
    .await
}

async fn delete_items(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Json<Value>> {
    let b = json_body(&headers, body).await?;
    let list = ids(b.get("ids"), 10_000)?;
    st.db(move |c, _| {
        let now = now_ms();
        tx(c, || -> Result<()> {
            for iid in &list {
                c.execute(TRASH_ITEM, params![now, iid])?;
                c.execute("DELETE FROM items WHERE id = ?", [iid])?;
            }
            Ok(())
        })?;
        Ok(ok())
    })
    .await
}

/* ---------- groups ---------- */

async fn list_groups(State(st): State<AppState>, UrlPath(pid): UrlPath<String>) -> Result<Json<Value>> {
    let pid = path_id(&pid)?;
    st.db(move |c, _| Ok(Json(Value::Array(
        query_maps(c, "SELECT id, name FROM groups WHERE project_id = ?", [pid])?.into_iter().map(Value::Object).collect(),
    ))))
    .await
}

async fn put_groups(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Json<Value>> {
    let b = json_body(&headers, body).await?;
    let list = match b {
        Value::Array(a) if a.len() <= 5000 => a,
        _ => return Err(HttpError::new(400, "Expected an array of groups.")),
    };
    st.db(move |c, _| {
        tx(c, || -> Result<()> {
            for g in &list {
                let gid = id(g.get("id"), "group")?;
                let project_id = id(g.get("projectId"), "project")?;
                let owner: Option<String> =
                    c.query_row("SELECT project_id FROM groups WHERE id = ?", [&gid], |r| r.get(0)).optional()?;
                if owner.is_some_and(|o| o != project_id) {
                    return Err(HttpError::new(409, "That group belongs to another board."));
                }
                let raw = match g.get("name") {
                    None | Some(Value::Null) => "Group".to_string(),
                    v => js_string(v),
                };
                let name = match js_slice(js_trim(&raw), 200) {
                    n if n.is_empty() => "Group".to_string(),
                    n => n,
                };
                c.execute(
                    "INSERT INTO groups (id, project_id, name, created_at) VALUES (?, ?, ?, ?)
                     ON CONFLICT(id) DO UPDATE SET name = excluded.name",
                    params![gid, project_id, name, now_ms()],
                )?;
            }
            Ok(())
        })?;
        Ok(ok())
    })
    .await
}

/* ---------- images ---------- */

// A small preview of an image, made by the browser, used at low zoom.
async fn put_thumb(State(st): State<AppState>, UrlPath(aid): UrlPath<String>, body: Body) -> Result<Json<Value>> {
    let aid = path_id(&aid)?;
    let buf = raw_body(body, 2 * 1024 * 1024).await?;
    st.db(move |c, p| {
        let a = get_asset(c, &aid)?.ok_or_else(|| HttpError::new(404, "Image not found."))?;
        store_thumb(p, &a.file, &buf)?;
        Ok(Json(json!({ "thumb": format!("/files/thumbs/{}", thumb_name(&a.file)) })))
    })
    .await
}

async fn get_asset_json(State(st): State<AppState>, UrlPath(aid): UrlPath<String>) -> Result<Json<Value>> {
    let aid = path_id(&aid)?;
    st.db(move |c, _| Ok(Json(get_asset(c, &aid)?.ok_or_else(|| HttpError::new(404, "Image not found."))?.json()))).await
}

// Raw image bytes (drag and drop, clipboard paste). A few at a time keeps memory bounded.
async fn upload(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Response> {
    let _slot = take(&st.uploads)?;
    let buf = raw_body(body, 100 * 1024 * 1024).await?;
    let source = headers
        .get("x-source-url")
        .and_then(|v| v.to_str().ok())
        .filter(|s| !s.is_empty())
        .and_then(decode_uri_component)
        .and_then(|s| http_url(&s));
    let a = st.db(move |c, p| store_asset(c, p, &buf, source)).await?;
    Ok((StatusCode::CREATED, Json(a.json())).into_response())
}

// A video or any other file (or an image), streamed to disk: at most 2 GB, a few at a time.
// X-File-Name: the file's own name (URI-encoded); X-Width / X-Height: a video's size, as the app measured it.
async fn upload_file(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Response> {
    let _slot = take(&st.uploads)?;
    let header = |k: &str| headers.get(k).and_then(|v| v.to_str().ok()).map(String::from);
    let name = header("x-file-name").and_then(|s| decode_uri_component(&s)).and_then(|s| clean_name(&s));
    let dim = |k: &str| header(k).and_then(|s| s.parse::<i64>().ok()).filter(|n| (1..=100_000).contains(n));
    let size = dim("x-width").zip(dim("x-height"));
    if header("content-length").and_then(|s| s.parse::<u64>().ok()).is_some_and(|n| n > MAX_FILE) {
        return Err(HttpError::new(413, "That file is larger than 2 GB."));
    }
    let tmp = temp_upload(&st.store.paths)?;
    let saved = async {
        use sha2::{Digest, Sha256};
        use tokio::io::AsyncWriteExt;
        let mut out = tokio::fs::File::create(&tmp).await?;
        let mut hasher = Sha256::new();
        let mut total: u64 = 0;
        let mut stream = body.into_data_stream();
        while let Some(chunk) = stream.next().await {
            let chunk = chunk.map_err(|_| HttpError::new(400, "The upload was interrupted."))?;
            total += chunk.len() as u64;
            if total > MAX_FILE {
                return Err(HttpError::new(413, "That file is larger than 2 GB."));
            }
            hasher.update(&chunk);
            if let Err(e) = out.write_all(&chunk).await {
                if crate::error::is_disk_full(&e) {
                    return Err(HttpError::new(507, "The disk is full, so the file wasn’t saved."));
                }
                return Err(e.into());
            }
        }
        out.flush().await?;
        out.sync_all().await?;
        Ok::<(String, u64), HttpError>((hex(&hasher.finalize()), total))
    }
    .await;
    let (hash, bytes) = match saved {
        Ok(v) => v,
        Err(e) => {
            let _ = tokio::fs::remove_file(&tmp).await;
            return Err(e);
        }
    };
    let t = tmp.clone();
    let stored = st.db(move |c, p| store_upload(c, p, &t, &hash, bytes, name, size)).await;
    if stored.is_err() {
        let _ = tokio::fs::remove_file(&tmp).await;
    }
    Ok((StatusCode::CREATED, Json(stored?.json())).into_response())
}

// Download from the web and store locally.
async fn from_url(State(st): State<AppState>, headers: HeaderMap, body: Body) -> Result<Response> {
    let _slot = take(&st.downloads)?;
    let b = json_body(&headers, body).await?;
    let url = js_trim(&js_string(b.get("url"))).to_string();
    if url.is_empty() {
        return Err(HttpError::new(400, "URL required."));
    }
    if js_len(&url) > 8 * 1024 * 1024 {
        return Err(HttpError::new(413, "That link is too long."));
    }
    let (buf, final_url) = fetch_image(&url).await?;
    let source = if url.starts_with("data:") {
        None
    } else {
        http_url(if final_url.is_empty() { &url } else { &final_url })
    };
    let link = if final_url.is_empty() { url.clone() } else { final_url.clone() };
    let a = st.db(move |c, p| crate::assets::store_download(c, p, &buf, &link, source)).await?;
    Ok((StatusCode::CREATED, Json(a.json())).into_response())
}

/* ---------- export / import ---------- */

/// A `Write` that hands bytes to an HTTP response body in large chunks.
struct ChannelWriter {
    tx: tokio::sync::mpsc::Sender<std::io::Result<Bytes>>,
    buf: Vec<u8>,
}

impl Write for ChannelWriter {
    fn write(&mut self, data: &[u8]) -> std::io::Result<usize> {
        self.buf.extend_from_slice(data);
        if self.buf.len() >= 256 * 1024 {
            self.flush()?;
        }
        Ok(data.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        if self.buf.is_empty() {
            return Ok(());
        }
        let chunk = Bytes::from(std::mem::take(&mut self.buf));
        self.tx.blocking_send(Ok(chunk)).map_err(|_| std::io::Error::from(std::io::ErrorKind::BrokenPipe))
    }
}

/// The whole library, or with `?ids=a,b` just those canvases.
async fn export(State(st): State<AppState>, RawQuery(q): RawQuery) -> Result<Response> {
    let ids = q.as_deref().and_then(|q| q.split('&').find_map(|p| p.strip_prefix("ids=")));
    let Some(ids) = ids else {
        let m = st.db(|c, _| manifest(c)).await?;
        return Ok(send_archive(st, m, &format!("crunch-backup-{}", iso_day())));
    };
    let ids = ids.split(',').filter(|s| !s.is_empty()).map(path_id).collect::<Result<Vec<_>>>()?;
    if ids.is_empty() || ids.len() > 1000 {
        return Err(HttpError::new(400, "Invalid ids."));
    }
    let m = st
        .db(move |c, _| {
            for pid in &ids {
                if !project_exists(c, pid)? {
                    return Err(HttpError::new(404, "Project not found."));
                }
            }
            canvas_manifest(c, &ids)
        })
        .await?;
    Ok(send_archive(st, m, "crunch-canvases"))
}

async fn export_project(State(st): State<AppState>, UrlPath(pid): UrlPath<String>) -> Result<Response> {
    let pid = path_id(&pid)?;
    let m = st
        .db(move |c, _| {
            if !project_exists(c, &pid)? {
                return Err(HttpError::new(404, "Project not found."));
            }
            canvas_manifest(c, std::slice::from_ref(&pid))
        })
        .await?;
    Ok(send_archive(st, m, "crunch-canvas"))
}

fn send_archive(st: AppState, m: Value, name: &str) -> Response {
    let paths = st.store.paths.clone();
    let (tx, mut rx) = tokio::sync::mpsc::channel::<std::io::Result<Bytes>>(4);
    tokio::task::spawn_blocking(move || {
        let mut w = ChannelWriter { tx: tx.clone(), buf: Vec::new() };
        match export_library(&m, &paths, &mut w).and_then(|missing| w.flush().map(|_| missing)) {
            Ok(missing) if !missing.is_empty() => {
                eprintln!("  Export: {} image file(s) were missing on disk.", missing.len())
            }
            Ok(_) => {}
            Err(e) => {
                eprintln!("  Export failed: {e}");
                let _ = tx.blocking_send(Err(e));
            }
        }
    });
    let stream = futures_util::stream::poll_fn(move |cx| rx.poll_recv(cx));
    (
        [
            (header::CONTENT_TYPE, "application/x-tar".to_string()),
            (header::CONTENT_DISPOSITION, format!("attachment; filename=\"{name}.crunch\"")),
        ],
        Body::from_stream(stream),
    )
        .into_response()
}

async fn import(State(st): State<AppState>, body: Body) -> Result<Json<Value>> {
    let _slot = take(&st.imports)?;
    let dir = st.store.paths.data_dir.join("tmp");
    tokio::fs::create_dir_all(&dir).await?;
    let file = dir.join(format!("import-{}.tar", uuid()));
    let saved = async {
        use tokio::io::AsyncWriteExt;
        let mut out = tokio::fs::File::create(&file).await?;
        let mut total: u64 = 0;
        let mut stream = body.into_data_stream();
        while let Some(chunk) = stream.next().await {
            let chunk = chunk.map_err(|_| HttpError::new(400, "The upload was interrupted."))?;
            total += chunk.len() as u64;
            if total > 20 * 1024 * 1024 * 1024 {
                return Err(HttpError::new(413, "That backup is too large."));
            }
            out.write_all(&chunk).await?;
        }
        out.flush().await?;
        Ok::<(), HttpError>(())
    }
    .await;
    if let Err(e) = saved {
        let _ = tokio::fs::remove_file(&file).await;
        return Err(e);
    }
    let f = file.clone();
    let result = st
        .db(move |c, p| {
            backup_database(c, &p.backups_dir, "before-import")?;
            Ok(import_library(c, p, &f)?.json())
        })
        .await;
    let _ = tokio::fs::remove_file(&file).await;
    Ok(Json(result?))
}

/* ---------- image files ---------- */

const DAYS: [&str; 7] = ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"];
const MONTHS: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/// An HTTP date (RFC 7231), e.g. "Thu, 26 Nov 2026 01:02:03 GMT".
pub fn http_date(ms: i64) -> String {
    let iso = iso_string(ms);
    let day = DAYS[ms.div_euclid(86_400_000).rem_euclid(7) as usize];
    let month = MONTHS[iso[5..7].parse::<usize>().unwrap_or(1) - 1];
    format!("{day}, {} {month} {} {} GMT", &iso[8..10], &iso[0..4], &iso[11..19])
}

async fn files(State(st): State<AppState>, UrlPath(rel): UrlPath<String>, headers: HeaderMap) -> Response {
    let mut res = serve_file(&st.store.paths, &rel, &headers).await.unwrap_or_else(IntoResponse::into_response);
    let h = res.headers_mut();
    // Files are content-addressed, so they never change. Sandboxed so an SVG can't run script.
    h.insert(header::CONTENT_SECURITY_POLICY, HeaderValue::from_static("default-src 'none'; style-src 'unsafe-inline'; sandbox"));
    h.insert("Cross-Origin-Resource-Policy", HeaderValue::from_static("same-origin"));
    res
}

async fn serve_file(paths: &Paths, rel: &str, headers: &HeaderMap) -> Result<Response> {
    let path = if let Some(t) = rel.strip_prefix("thumbs/") {
        let ok = t.len() == 37 && t.ends_with(".webp") && t[..32].bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'));
        ok.then(|| paths.images_dir.join("thumbs").join(t))
    } else {
        image_path(paths, rel)
    }
    .ok_or_else(HttpError::not_found)?;
    let meta = tokio::fs::metadata(&path).await.map_err(|_| HttpError::not_found())?;
    let mtime = meta.modified().ok().and_then(|m| m.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_millis() as i64).unwrap_or(0);
    let etag = format!("W/\"{:x}-{:x}\"", meta.len(), mtime);
    let ext = rel.rsplit('.').next().unwrap_or("");
    let mut h = HeaderMap::new();
    h.insert(header::CACHE_CONTROL, HeaderValue::from_static("public, max-age=31536000, immutable"));
    h.insert(header::ETAG, HeaderValue::from_str(&etag).unwrap());
    h.insert(header::LAST_MODIFIED, HeaderValue::from_str(&http_date(mtime - mtime % 1000)).unwrap());
    if headers.get(header::IF_NONE_MATCH).and_then(|v| v.to_str().ok()).is_some_and(|v| v.split(',').any(|t| t.trim() == etag)) {
        return Ok((StatusCode::NOT_MODIFIED, h).into_response());
    }
    let mime = mime_for_ext(ext).unwrap_or("application/octet-stream");
    h.insert(header::CONTENT_TYPE, HeaderValue::from_static(mime));
    h.insert(header::CONTENT_LENGTH, HeaderValue::from(meta.len()));
    if ext == "svg" {
        h.insert(header::CONTENT_DISPOSITION, HeaderValue::from_static("inline; filename=\"image.svg\""));
    } else if !is_image_mime(mime) && !mime.starts_with("video/") {
        // Other files are downloads, never shown in place.
        h.insert(header::CONTENT_DISPOSITION, HeaderValue::from_static("attachment"));
    }
    // Streamed, so a large video isn't read into memory.
    let file = tokio::fs::File::open(&path).await.map_err(|_| HttpError::not_found())?;
    let stream = futures_util::stream::unfold(file, |mut f| async move {
        use tokio::io::AsyncReadExt;
        let mut buf = vec![0u8; 256 * 1024];
        match f.read(&mut buf).await {
            Ok(0) => None,
            Ok(n) => {
                buf.truncate(n);
                Some((Ok::<Bytes, std::io::Error>(Bytes::from(buf)), f))
            }
            Err(e) => Some((Err(e), f)),
        }
    });
    Ok((h, Body::from_stream(stream)).into_response())
}

/* ---------- the app ---------- */

async fn api_not_found() -> HttpError {
    HttpError::not_found()
}

pub fn router(store: Arc<Store>) -> Router {
    let allowed: Vec<String> = ["localhost", "127.0.0.1", "[::1]"].iter().map(|s| s.to_string()).collect();
    let limit = |n, message| Arc::new(Limit { active: AtomicUsize::new(0), n, message });
    let state = AppState {
        store,
        allowed: Arc::new(allowed),
        uploads: limit(4, "Too many uploads at once. Try again in a moment."),
        downloads: limit(4, "Too many downloads at once. Try again in a moment."),
        imports: limit(1, "An import is already running."),
    };

    let api = Router::new()
        .route("/settings", get(get_settings).patch(patch_settings))
        .route("/stats", get(stats))
        .route("/projects", get(list_projects).post(post_project))
        .route("/projects/reorder", post(reorder_projects))
        .route("/projects/{id}", axum::routing::patch(patch_project).delete(delete_project))
        .route("/projects/{id}/export", get(export_project))
        .route("/projects/{id}/duplicate", post(duplicate_project))
        .route("/projects/{id}/items", get(list_items))
        .route("/projects/{id}/groups", get(list_groups))
        .route("/trash", get(list_trash).delete(purge))
        .route("/trash/restore", post(restore_trash))
        .route("/items", put(put_items).delete(delete_items))
        .route("/groups", put(put_groups))
        .route("/assets/upload", post(upload))
        .route("/assets/file", post(upload_file))
        .route("/assets/url", post(from_url))
        .route("/assets/{id}", get(get_asset_json))
        .route("/assets/{id}/thumb", put(put_thumb))
        .route("/export", get(export))
        .route("/import", post(import))
        .fallback(api_not_found)
        .method_not_allowed_fallback(api_not_found)
        .layer(middleware::from_fn(api_guard));

    Router::new()
        .nest("/api", api)
        .route("/files/{*path}", get(files))
        .fallback(api_not_found)
        .layer(axum::extract::DefaultBodyLimit::disable())
        .layer(middleware::from_fn_with_state(state.clone(), host_guard))
        .with_state(state)
}

/// Start-up housekeeping, each step allowed to fail on its own without taking the app down.
pub fn startup_housekeeping(store: &Store) {
    let safely = |name: &str, r: std::result::Result<(), String>| {
        if let Err(e) = r {
            eprintln!("  {name} failed: {e}");
        }
    };
    safely("Cleanup", crate::assets::collect_garbage(&store.conn(), &store.paths, 3_600_000).map_err(|e| e.to_string()));
    safely("Backup", crate::db::daily_backup(store).map_err(|e| e.to_string()));
    safely("Emptying Recently deleted", {
        match auto_empty_trash(&store.conn(), &store.paths) {
            Ok(n) if n > 0 => {
                println!("  Emptied {n} item(s) from Recently deleted.");
                Ok(())
            }
            Ok(_) => Ok(()),
            Err(e) => Err(e.to_string()),
        }
    });
}

/// Hourly: empty old Recently deleted entries and take the day's backup.
pub fn hourly_housekeeping(store: &Store) {
    if let Err(e) = auto_empty_trash(&store.conn(), &store.paths) {
        eprintln!("  Emptying Recently deleted failed: {e}");
    }
    if let Err(e) = crate::db::daily_backup(store) {
        eprintln!("  Backup failed: {e}");
    }
}

/// Bind `127.0.0.1:port` (0 = any free port) and serve until the process ends.
pub async fn serve(store: Arc<Store>, port: u16) -> std::io::Result<(u16, tokio::task::JoinHandle<()>)> {
    let listener = tokio::net::TcpListener::bind(("127.0.0.1", port)).await?;
    let port = listener.local_addr()?.port();
    let app = router(store.clone());
    let handle = tokio::spawn(async move {
        if let Err(e) = axum::serve(listener, app).await {
            eprintln!("  Server stopped: {e}");
        }
    });
    tokio::spawn(async move {
        let mut tick = tokio::time::interval(std::time::Duration::from_secs(3600));
        tick.tick().await;
        loop {
            tick.tick().await;
            let s = store.clone();
            let _ = tokio::task::spawn_blocking(move || hourly_housekeeping(&s)).await;
        }
    });
    Ok((port, handle))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn http_dates_are_formatted() {
        assert_eq!(http_date(0), "Thu, 01 Jan 1970 00:00:00 GMT");
        assert_eq!(http_date(1_795_000_000_000), "Wed, 18 Nov 2026 11:06:40 GMT");
    }

    #[test]
    fn host_names_drop_the_port() {
        assert_eq!(host_name("LocalHost:3210"), "localhost");
        assert_eq!(host_name("[::1]:80"), "[::1]");
        assert_eq!(host_name("[::1]"), "[::1]");
    }

    #[test]
    fn settings_keep_simple_values_only() {
        let m = json!({ "imageRadius": 4, "weird": { "nested": true }, "bad key": 1, "long": "x".repeat(500), "ok": "y", "b": false });
        let out = clean_settings(m.as_object().unwrap());
        assert_eq!(Value::Object(out), json!({ "imageRadius": 4, "ok": "y", "b": false }));
    }

    #[test]
    fn rotation_normalises_like_javascript() {
        assert_eq!(norm_deg(190.0), -170.0);
        assert_eq!(norm_deg(-190.0), 170.0);
        assert_eq!(norm_deg(180.0), -180.0);
        assert_eq!(norm_deg(720.5), 0.5);
    }

    #[test]
    fn writes_need_the_app_header_and_the_same_origin() {
        let h = |pairs: &[(&'static str, &'static str)]| {
            let mut m = HeaderMap::new();
            for (k, v) in pairs {
                m.insert(*k, HeaderValue::from_static(v));
            }
            m
        };
        assert!(!write_allowed(&h(&[])));
        assert!(write_allowed(&h(&[("x-crunch", "1")])));
        assert!(write_allowed(&h(&[("x-crunch", "1"), ("host", "127.0.0.1:5000"), ("origin", "http://127.0.0.1:5000")])));
        assert!(!write_allowed(&h(&[("x-crunch", "1"), ("host", "127.0.0.1:5000"), ("origin", "https://evil.example")])));
        assert!(!write_allowed(&h(&[("x-crunch", "1"), ("sec-fetch-site", "cross-site")])));
        assert!(write_allowed(&h(&[("x-crunch", "1"), ("sec-fetch-site", "same-origin")])));
    }
}
