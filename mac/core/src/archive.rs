//! Library export and import: the `.crunch` format (an uncompressed tar of crunch.json and images/).
//!
//! An export is a plain (uncompressed) tar file holding
//!   crunch.json      projects, layers, groups, Recently deleted, settings, image list
//!   images/<file>    every image file, by its content-hash name
//! Import adds the backup's boards next to the current ones (fresh ids, duplicate images
//! stored once), so it never overwrites anything.

use crate::assets::{asset_kind, clean_name, copy_hashing, image_path, is_file_name, store_asset, store_blob, temp_upload, BlobMeta, MAX_FILE};
use crate::db::{tx, Paths};
use crate::error::{HttpError, Result};
use crate::util::{iso_string, js_slice, now_ms, query_maps, uuid};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::Path;

pub const ARCHIVE_FORMAT: &str = "crunch-library";
pub const ARCHIVE_VERSION: i64 = 1;
const MANIFEST: &str = "crunch.json";

/* ---------- tar ---------- */

fn put(h: &mut [u8; 512], at: usize, s: &str, max: usize) {
    let b = s.as_bytes();
    let n = b.len().min(max);
    h[at..at + n].copy_from_slice(&b[..n]);
}

/// A ustar header, byte for byte the format existing `.crunch` files use.
pub fn header(name: &str, size: u64, mtime_ms: i64) -> [u8; 512] {
    let mut h = [0u8; 512];
    put(&mut h, 0, name, 100);
    put(&mut h, 100, "0000644\0", 8);
    put(&mut h, 108, "0000000\0", 8);
    put(&mut h, 116, "0000000\0", 8);
    put(&mut h, 124, &format!("{size:011o}\0"), 12);
    put(&mut h, 136, &format!("{:011o}\0", mtime_ms.max(0) / 1000), 12);
    put(&mut h, 148, "        ", 8);
    put(&mut h, 156, "0", 1);
    put(&mut h, 257, "ustar\0", 6);
    put(&mut h, 263, "00", 2);
    let sum: u32 = h.iter().map(|&b| u32::from(b)).sum();
    put(&mut h, 148, &format!("{sum:06o}\0 "), 8);
    h
}

fn pad(size: u64) -> Vec<u8> {
    vec![0; ((512 - (size % 512)) % 512) as usize]
}

/* ---------- export ---------- */

/// Everything in the library except the image bytes.
pub fn manifest(conn: &Connection) -> Result<Value> {
    let settings: Option<String> =
        conn.query_row("SELECT value FROM settings WHERE key = 'app'", [], |r| r.get(0)).ok();
    let parsed = settings.and_then(|s| serde_json::from_str::<Value>(&s).ok()).unwrap_or_else(|| json!({}));
    let rows = |sql: &str| -> Result<Value> {
        Ok(Value::Array(query_maps(conn, sql, [])?.into_iter().map(Value::Object).collect()))
    };
    Ok(json!({
        "format": ARCHIVE_FORMAT,
        "version": ARCHIVE_VERSION,
        "exportedAt": iso_string(now_ms()),
        "settings": parsed,
        "projects": rows("SELECT * FROM projects ORDER BY position")?,
        "groups": rows("SELECT * FROM groups")?,
        "items": rows("SELECT * FROM items ORDER BY project_id, z")?,
        "trash": rows("SELECT * FROM trash ORDER BY deleted_at")?,
        "assets": rows("SELECT * FROM assets")?,
    }))
}

/// Some canvases and what is on them, with only the images they use: no settings, nothing deleted.
pub fn canvas_manifest(conn: &Connection, projects: &[String]) -> Result<Value> {
    let list = serde_json::to_string(projects).unwrap_or_else(|_| "[]".into());
    let rows = |sql: &str| -> Result<Value> {
        let sql = sql.replace("= ?", "IN (SELECT value FROM json_each(?1))");
        Ok(Value::Array(query_maps(conn, &sql, [&list])?.into_iter().map(Value::Object).collect()))
    };
    Ok(json!({
        "format": ARCHIVE_FORMAT,
        "version": ARCHIVE_VERSION,
        "exportedAt": iso_string(now_ms()),
        "settings": {},
        "projects": rows("SELECT * FROM projects WHERE id = ?")?,
        "groups": rows("SELECT * FROM groups WHERE project_id = ?")?,
        "items": rows("SELECT * FROM items WHERE project_id = ? ORDER BY z")?,
        "trash": [],
        "assets": rows("SELECT * FROM assets WHERE id IN (SELECT asset_id FROM items WHERE project_id = ?)")?,
    }))
}

/// Write a manifest and its images as a tar archive. Images missing on disk are skipped and listed.
pub fn export_library(m: &Value, paths: &Paths, out: &mut impl Write) -> std::io::Result<Vec<String>> {
    let body = serde_json::to_vec_pretty(m).map_err(std::io::Error::other)?;
    let now = now_ms();
    out.write_all(&header(MANIFEST, body.len() as u64, now))?;
    out.write_all(&body)?;
    out.write_all(&pad(body.len() as u64))?;
    let mut missing = Vec::new();
    for a in m["assets"].as_array().into_iter().flatten() {
        let file = a["file"].as_str().unwrap_or_default();
        let Some(mut f) = image_path(paths, file).and_then(|p| fs::File::open(p).ok()) else {
            missing.push(file.to_string());
            continue;
        };
        let size = f.metadata()?.len();
        out.write_all(&header(&format!("images/{file}"), size, now))?;
        let copied = std::io::copy(&mut (&mut f).take(size), out)?;
        // A file that shrank while being read is padded so the archive stays well-formed.
        out.write_all(&vec![0; (size - copied) as usize])?;
        out.write_all(&pad(size))?;
    }
    out.write_all(&[0; 1024])?; // end-of-archive marker
    Ok(missing)
}

/* ---------- import ---------- */

#[derive(Debug, Clone)]
pub struct Entry {
    pub name: String,
    pub offset: u64,
    pub size: u64,
}

fn damaged() -> HttpError {
    HttpError::new(400, "That backup file is damaged.")
}

fn cstr(b: &[u8]) -> String {
    let end = b.iter().position(|&c| c == 0).unwrap_or(b.len());
    String::from_utf8_lossy(&b[..end]).into_owned()
}

/// List the entries of a tar file on disk (regular files only).
pub fn read_entries(file: &Path) -> Result<Vec<Entry>> {
    let mut f = fs::File::open(file)?;
    let total = f.metadata()?.len();
    let mut entries = Vec::new();
    let mut h = [0u8; 512];
    let mut pos = 0u64;
    while pos + 512 <= total {
        f.seek(SeekFrom::Start(pos))?;
        f.read_exact(&mut h)?;
        if h.iter().all(|&b| b == 0) {
            break;
        }
        let name = cstr(&h[0..100]);
        let prefix = cstr(&h[345..500]);
        let raw = cstr(&h[124..136]);
        let digits: String = raw.trim().chars().take_while(|c| ('0'..='7').contains(c)).collect();
        let size = if raw.trim().is_empty() {
            0
        } else {
            u64::from_str_radix(&digits, 8).map_err(|_| damaged())?
        };
        let kind = if h[156] == 0 { b'0' } else { h[156] };
        let full = if prefix.is_empty() { name } else { format!("{prefix}/{name}") };
        if kind == b'0' {
            entries.push(Entry { name: full, offset: pos + 512, size });
        }
        pos += 512 + size + (512 - size % 512) % 512;
    }
    Ok(entries)
}

pub fn read_entry(file: &Path, e: &Entry) -> std::io::Result<Vec<u8>> {
    let mut f = fs::File::open(file)?;
    f.seek(SeekFrom::Start(e.offset))?;
    let mut buf = Vec::with_capacity(e.size as usize);
    f.take(e.size).read_to_end(&mut buf)?;
    buf.resize(e.size as usize, 0);
    Ok(buf)
}

/* Coercion of untrusted manifest values (the archive may be hand-edited or damaged). */

fn s(v: &Value, max: usize, fallback: &str) -> String {
    v.as_str().map(|x| js_slice(x, max)).unwrap_or_else(|| fallback.to_string())
}
fn fin(v: &Value, fallback: f64, min: f64, max: f64) -> f64 {
    v.as_f64().filter(|f| f.is_finite()).map(|f| f.clamp(min, max)).unwrap_or(fallback)
}
fn coord(v: &Value, fallback: f64) -> f64 {
    fin(v, fallback, -1e7, 1e7)
}
fn hex(v: &Value) -> Option<String> {
    crate::util::hex_color(Some(v))
}
fn pattern(v: &Value) -> &'static str {
    match v.as_str() {
        Some("grid") => "grid",
        Some("lines") => "lines",
        Some("plain") => "plain",
        _ => "dots",
    }
}
fn weight(v: &Value) -> Option<i64> {
    v.as_f64().filter(|w| [300.0, 400.0, 500.0, 600.0, 700.0].contains(w)).map(|w| w as i64)
}
/// The objects in an array (indexing a missing key on a `Value` gives Null, like `undefined`).
fn list(v: &Value) -> Vec<&Value> {
    v.as_array().map(|a| a.iter().filter(|x| x.is_object()).collect()).unwrap_or_default()
}
fn truthy(m: &Value, k: &str) -> i64 {
    i64::from(crate::util::truthy(m.get(k)))
}
fn non_empty(v: String) -> Option<String> {
    let t = crate::util::js_trim(&v).to_string();
    (!t.is_empty()).then_some(t)
}

#[derive(Debug, Default, Clone, PartialEq)]
pub struct ImportResult {
    pub projects: u64,
    pub items: u64,
    pub images: u64,
    pub trash: u64,
    pub skipped_images: u64,
}

impl ImportResult {
    pub fn json(&self) -> Value {
        json!({
            "projects": self.projects,
            "items": self.items,
            "images": self.images,
            "trash": self.trash,
            "skippedImages": self.skipped_images,
        })
    }
}

const MAX_IMAGE: u64 = 200 * 1024 * 1024;

/// Add everything in a `.crunch` archive (already saved to `file`) to the library.
pub fn import_library(conn: &Connection, paths: &Paths, file: &Path) -> Result<ImportResult> {
    let entries = read_entries(file)?;
    let man = entries
        .iter()
        .find(|e| e.name == MANIFEST)
        .ok_or_else(|| HttpError::new(400, "That isn’t a Crunch backup (crunch.json is missing)."))?;
    if man.size > 512 * 1024 * 1024 {
        return Err(damaged());
    }
    let data: Value = serde_json::from_slice(&read_entry(file, man)?)
        .ok()
        .filter(Value::is_object)
        .ok_or_else(|| HttpError::new(400, "That backup file is damaged (crunch.json can’t be read)."))?;
    if data["format"] != ARCHIVE_FORMAT {
        return Err(HttpError::new(400, "That isn’t a Crunch backup."));
    }
    if !data["version"].as_f64().is_some_and(|v| v <= ARCHIVE_VERSION as f64) {
        return Err(HttpError::new(400, "That backup was made by a newer version of Crunch. Update Crunch to import it."));
    }
    let files: HashMap<String, Entry> = entries
        .iter()
        .filter_map(|e| e.name.strip_prefix("images/").map(|n| (n.to_string(), e.clone())))
        .collect();
    import_manifest(conn, paths, &data, &mut |name| {
        let e = files.get(name)?;
        let mut f = fs::File::open(file).ok()?;
        f.seek(SeekFrom::Start(e.offset)).ok()?;
        Some((Box::new(f.take(e.size)) as Box<dyn Read>, e.size))
    })
}

/// Add another Crunch library folder without changing it.
pub fn import_from_dir(conn: &Connection, paths: &Paths, other: &Path) -> Result<ImportResult> {
    let db = other.join("crunch.db");
    if !db.is_file() {
        return Err(HttpError::new(400, "That folder has no Crunch library (crunch.db is missing)."));
    }
    let src = crate::db::open_read_only(&db).map_err(|e| HttpError::new(400, format!("Couldn’t read that library: {e}")))?;
    let data = manifest(&src)?;
    drop(src);
    let images = other.join("images");
    import_manifest(conn, paths, &data, &mut |name| {
        let p = images.join(name);
        let size = fs::metadata(&p).ok()?.len();
        Some((Box::new(fs::File::open(p).ok()?) as Box<dyn Read>, size))
    })
}

/// Import a manifest whose stored files come from `open_file` (by stored file name: a reader and
/// its length).
pub fn import_manifest(
    conn: &Connection,
    paths: &Paths,
    data: &Value,
    open_file: &mut dyn FnMut(&str) -> Option<(Box<dyn Read>, u64)>,
) -> Result<ImportResult> {
    // 1. Images, videos and files: store each (deduplicated by content), mapping old asset ids to
    // the stored rows. Images are read whole (they are checked); videos and files are streamed.
    let mut asset_map: HashMap<String, String> = HashMap::new();
    let mut result = ImportResult::default();
    for a in list(&data["assets"]) {
        let name = s(&a["file"], 64, "");
        let opened = if is_file_name(&name) { open_file(&name) } else { None };
        let Some((mut reader, size)) = opened else {
            result.skipped_images += 1;
            continue;
        };
        let src = s(&a["source_url"], 2048, "");
        let source = crate::util::starts_with_http(&src).then_some(src);
        let mime = s(&a["mime"], 200, "");
        let stored = if asset_kind(&mime) == "image" || mime.is_empty() {
            if size > MAX_IMAGE {
                result.skipped_images += 1;
                continue;
            }
            let mut buf = Vec::with_capacity(size as usize);
            if reader.read_to_end(&mut buf).is_err() {
                result.skipped_images += 1;
                continue;
            }
            store_asset(conn, paths, &buf, source)
        } else {
            let ext = name.rsplit_once('.').map(|(_, e)| e.to_string()).unwrap_or_else(|| "bin".into());
            let meta = BlobMeta {
                ext,
                mime: mime.clone(),
                name: a["name"].as_str().and_then(clean_name),
                width: fin(&a["width"], 0.0, 0.0, 100_000.0) as i64,
                height: fin(&a["height"], 0.0, 0.0, 100_000.0) as i64,
            };
            temp_upload(paths).and_then(|tmp| {
                let r = copy_hashing(&mut reader, &tmp, MAX_FILE).and_then(|(hash, bytes)| store_blob(conn, paths, &tmp, &hash, bytes, meta, source));
                if r.is_err() {
                    let _ = fs::remove_file(&tmp);
                }
                r
            })
        };
        match stored {
            Ok(row) => {
                asset_map.insert(s(&a["id"], 64, ""), row.id);
                result.images += 1;
            }
            Err(_) => result.skipped_images += 1,
        }
    }

    // 2. Boards, groups, layers and Recently deleted, all with fresh ids, in one transaction.
    tx(conn, || -> Result<()> {
        let now = now_ms();
        let mut project_map: HashMap<String, String> = HashMap::new();
        let mut group_map: HashMap<String, String> = HashMap::new();
        let mut position: f64 =
            conn.query_row("SELECT MAX(position) FROM projects", [], |r| r.get::<_, Option<f64>>(0))?.unwrap_or(0.0);

        for p in list(&data["projects"]) {
            let id = uuid();
            project_map.insert(s(&p["id"], 64, ""), id.clone());
            position += 1.0;
            conn.execute(
                "INSERT INTO projects (id, name, position, pattern, bg_color, density, view_x, view_y, zoom, created_at, updated_at, look)
                 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                params![
                    id,
                    non_empty(s(&p["name"], 120, "Imported")).unwrap_or_else(|| "Imported".into()),
                    position,
                    pattern(&p["pattern"]),
                    hex(&p["bg_color"]).unwrap_or_else(|| "#FFFFFF".into()),
                    fin(&p["density"], 1.0, 0.25, 4.0),
                    coord(&p["view_x"], 0.0),
                    coord(&p["view_y"], 0.0),
                    fin(&p["zoom"], 1.0, 0.02, 64.0),
                    fin(&p["created_at"], now as f64, 0.0, 1e13) as i64,
                    now,
                    crate::server::look(p.get("look")),
                ],
            )?;
            result.projects += 1;
        }

        for g in list(&data["groups"]) {
            let Some(project_id) = project_map.get(&s(&g["project_id"], 64, "")) else { continue };
            let id = uuid();
            group_map.insert(s(&g["id"], 64, ""), id.clone());
            conn.execute(
                "INSERT INTO groups (id, project_id, name, created_at) VALUES (?, ?, ?, ?)",
                params![id, project_id, non_empty(s(&g["name"], 200, "Group")).unwrap_or_else(|| "Group".into()), now],
            )?;
        }

        for i in list(&data["items"]) {
            let Some(project_id) = project_map.get(&s(&i["project_id"], 64, "")) else { continue };
            let is_text = i.get("kind").and_then(Value::as_str) == Some("text");
            let asset_id = if is_text { None } else { asset_map.get(&s(&i["asset_id"], 64, "")).cloned() };
            if !is_text && asset_id.is_none() {
                continue;
            }
            conn.execute(
                "INSERT INTO items (id, project_id, kind, asset_id, text, font_size, color, font_weight, font_family, note, shape, corners, shadow, group_id, name,
                   locked, hidden, opacity, x, y, w, h, z, rotation, created_at, updated_at)
                 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                params![
                    uuid(),
                    project_id,
                    crate::server::layer_kind(i.get("kind")),
                    asset_id,
                    is_text.then(|| s(&i["text"], 20000, "")),
                    is_text.then(|| fin(&i["font_size"], 32.0, 1.0, 1000.0)),
                    if is_text { hex(&i["color"]) } else { None },
                    if is_text { weight(&i["font_weight"]) } else { None },
                    if is_text { crate::server::font_family(i.get("font_family")) } else { None },
                    if is_text { crate::server::note(i.get("note")) } else { None },
                    if is_text { crate::server::shape(i.get("shape")) } else { None },
                    if is_text { None } else { crate::server::corners(i.get("corners")) },
                    if is_text { None } else { crate::server::shadow(i.get("shadow")) },
                    group_map.get(&s(&i["group_id"], 64, "")),
                    non_empty(s(&i["name"], 200, "")),
                    truthy(i, "locked"),
                    truthy(i, "hidden"),
                    fin(&i["opacity"], 1.0, 0.0, 1.0),
                    coord(&i["x"], 0.0),
                    coord(&i["y"], 0.0),
                    fin(&i["w"], 100.0, 1.0, 1e6),
                    fin(&i["h"], 100.0, 1.0, 1e6),
                    fin(&i["z"], 0.0, -1e12, 1e12),
                    fin(&i["rotation"], 0.0, -180.0, 180.0),
                    now,
                    now,
                ],
            )?;
            result.items += 1;
        }

        for t in list(&data["trash"]) {
            let is_text = t.get("kind").and_then(Value::as_str) == Some("text");
            let asset_id = if is_text { None } else { asset_map.get(&s(&t["asset_id"], 64, "")).cloned() };
            if !is_text && asset_id.is_none() {
                continue;
            }
            let old_project = s(&t["project_id"], 64, "");
            conn.execute(
                "INSERT INTO trash (id, project_id, project_name, kind, asset_id, text, font_size, color, font_weight, font_family, note, shape, corners, shadow,
                   group_id, group_name, name, locked, hidden, opacity, x, y, w, h, z, rotation, deleted_at)
                 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                params![
                    uuid(),
                    project_map.get(&old_project).cloned().unwrap_or(old_project),
                    s(&t["project_name"], 120, "Imported"),
                    crate::server::layer_kind(t.get("kind")),
                    asset_id,
                    is_text.then(|| s(&t["text"], 20000, "")),
                    is_text.then(|| fin(&t["font_size"], 32.0, 1.0, 1000.0)),
                    if is_text { hex(&t["color"]) } else { None },
                    if is_text { weight(&t["font_weight"]) } else { None },
                    if is_text { crate::server::font_family(t.get("font_family")) } else { None },
                    if is_text { crate::server::note(t.get("note")) } else { None },
                    if is_text { crate::server::shape(t.get("shape")) } else { None },
                    if is_text { None } else { crate::server::corners(t.get("corners")) },
                    if is_text { None } else { crate::server::shadow(t.get("shadow")) },
                    Option::<String>::None,
                    Some(s(&t["group_name"], 200, "")).filter(|g| !g.is_empty()),
                    non_empty(s(&t["name"], 200, "")),
                    truthy(t, "locked"),
                    truthy(t, "hidden"),
                    fin(&t["opacity"], 1.0, 0.0, 1.0),
                    coord(&t["x"], 0.0),
                    coord(&t["y"], 0.0),
                    fin(&t["w"], 100.0, 1.0, 1e6),
                    fin(&t["h"], 100.0, 1.0, 1e6),
                    fin(&t["z"], 0.0, -1e12, 1e12),
                    fin(&t["rotation"], 0.0, -180.0, 180.0),
                    fin(&t["deleted_at"], now as f64, 0.0, 1e13) as i64,
                ],
            )?;
            result.trash += 1;
        }
        Ok(())
    })?;
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::assets::tests::png;
    use crate::db::{open_store, tests::temp_dir};

    fn seed(conn: &Connection, paths: &Paths) -> String {
        let a = store_asset(conn, paths, &png(3), Some("https://example.com/p.png".into())).unwrap();
        conn.execute_batch(&format!(
            "INSERT INTO projects (id, name, position, pattern, bg_color, created_at, updated_at) VALUES ('p1', 'Moodboard', 1, 'grid', '#112233', 5, 5);
             INSERT INTO groups (id, project_id, name, created_at) VALUES ('g1', 'p1', 'Hero', 1);
             INSERT INTO items (id, project_id, kind, asset_id, x, y, w, h, z, group_id, name, opacity, created_at, updated_at)
               VALUES ('i1', 'p1', 'image', '{0}', 10, 20, 30, 40, 1, 'g1', 'Poster', 0.8, 1, 1);
             INSERT INTO items (id, project_id, kind, text, font_size, x, y, w, h, z, created_at, updated_at)
               VALUES ('t1', 'p1', 'text', 'Warm, flat shapes.', 32, 0, 0, 200, 40, 2, 1, 1);
             INSERT INTO trash (id, project_id, project_name, kind, text, font_size, x, y, w, h, z, deleted_at)
               VALUES ('t2', 'p1', 'Moodboard', 'text', 'gone', 20, 0, 0, 50, 20, 3, 1234);
             INSERT INTO settings (key, value) VALUES ('app', '{{\"imageRadius\":4}}');",
            a.id
        ))
        .unwrap();
        a.file
    }

    #[test]
    fn tar_headers_are_stable_byte_for_byte() {
        // Header for a 5-byte crunch.json at t=1_700_000_000_000, as Node writes it.
        let h = header("crunch.json", 5, 1_700_000_000_000);
        assert_eq!(&h[124..136], b"00000000005\0");
        assert_eq!(&h[136..148], b"14524770400\0");
        assert_eq!(&h[257..265], b"ustar\x0000");
        let mut check = h;
        check[148..156].copy_from_slice(b"        ");
        let sum: u32 = check.iter().map(|&b| u32::from(b)).sum();
        assert_eq!(&h[148..156], format!("{sum:06o}\0 ").as_bytes());
    }

    #[test]
    fn export_then_import_brings_everything_across_and_dedupes_images() {
        let (da, db) = (temp_dir("exp-a"), temp_dir("exp-b"));
        let a = open_store(&da).unwrap();
        let file = seed(&a.conn(), &a.paths);
        let m = manifest(&a.conn()).unwrap();
        assert_eq!(m["projects"][0]["position"], json!(1));
        assert_eq!(m["items"].as_array().unwrap().len(), 2);
        let archive = da.join("out.crunch");
        let missing = export_library(&m, &a.paths, &mut fs::File::create(&archive).unwrap()).unwrap();
        assert!(missing.is_empty());
        assert_eq!(fs::metadata(&archive).unwrap().len() % 512, 0);
        let names: Vec<String> = read_entries(&archive).unwrap().into_iter().map(|e| e.name).collect();
        assert_eq!(names, vec!["crunch.json".to_string(), format!("images/{file}")]);

        let b = open_store(&db).unwrap();
        let r = import_library(&b.conn(), &b.paths, &archive).unwrap();
        assert_eq!(r, ImportResult { projects: 1, items: 2, images: 1, trash: 1, skipped_images: 0 });
        let c = b.conn();
        let (name, pattern, color): (String, String, String) =
            c.query_row("SELECT name, pattern, bg_color FROM projects", [], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))).unwrap();
        assert_eq!((name.as_str(), pattern.as_str(), color.as_str()), ("Moodboard", "grid", "#112233"));
        let (iname, opacity, gname): (String, f64, String) = c
            .query_row(
                "SELECT i.name, i.opacity, g.name FROM items i JOIN groups g ON g.id = i.group_id WHERE i.kind = 'image'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap();
        assert_eq!((iname.as_str(), opacity, gname.as_str()), ("Poster", 0.8, "Hero"));
        let deleted_at: i64 = c.query_row("SELECT deleted_at FROM trash", [], |r| r.get(0)).unwrap();
        assert_eq!(deleted_at, 1234);
        assert!(b.paths.images_dir.join(&file).exists());
        // Importing again adds the boards a second time but stores the image once.
        import_library(&c, &b.paths, &archive).unwrap();
        let (projects, assets): (i64, i64) = c
            .query_row("SELECT (SELECT COUNT(*) FROM projects), (SELECT COUNT(*) FROM assets)", [], |r| Ok((r.get(0)?, r.get(1)?)))
            .unwrap();
        assert_eq!((projects, assets), (2, 1));
        drop(c);
        drop((a, b));
        fs::remove_dir_all(da).unwrap();
        fs::remove_dir_all(db).unwrap();
    }

    #[test]
    fn a_library_folder_imports_without_being_changed() {
        let (src, dst) = (temp_dir("dir-src"), temp_dir("dir-dst"));
        let a = open_store(&src).unwrap();
        seed(&a.conn(), &a.paths);
        a.checkpoint();
        drop(a);
        let before = fs::read(src.join("crunch.db")).unwrap();
        let b = open_store(&dst).unwrap();
        let r = import_from_dir(&b.conn(), &b.paths, &src).unwrap();
        assert_eq!((r.projects, r.items, r.images, r.trash), (1, 2, 1, 1));
        assert_eq!(fs::read(src.join("crunch.db")).unwrap(), before);
        assert_eq!(import_from_dir(&b.conn(), &b.paths, &dst.join("nope")).unwrap_err().status, 400);
        drop(b);
        fs::remove_dir_all(src).unwrap();
        fs::remove_dir_all(dst).unwrap();
    }

    #[test]
    fn non_backups_and_newer_backups_are_refused_and_change_nothing() {
        let d = temp_dir("bad");
        let s = open_store(&d).unwrap();
        let junk = d.join("junk");
        fs::write(&junk, b"hello").unwrap();
        assert_eq!(import_library(&s.conn(), &s.paths, &junk).unwrap_err().status, 400);

        let newer = d.join("newer.crunch");
        let m = json!({ "format": ARCHIVE_FORMAT, "version": 2, "projects": [{ "id": "x", "name": "X" }] });
        export_library(&m, &s.paths, &mut fs::File::create(&newer).unwrap()).unwrap();
        let e = import_library(&s.conn(), &s.paths, &newer).unwrap_err();
        assert!(e.message.contains("newer version"));
        let n: i64 = s.conn().query_row("SELECT COUNT(*) FROM projects", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 0);
        drop(s);
        fs::remove_dir_all(d).unwrap();
    }

    #[test]
    fn hand_edited_values_are_coerced() {
        let d = temp_dir("coerce");
        let s = open_store(&d).unwrap();
        let m = json!({
            "format": ARCHIVE_FORMAT, "version": 1,
            "projects": [{ "id": "p", "name": "  ", "pattern": "zigzag", "bg_color": "red", "zoom": 1000, "density": "x" }],
            "items": [
                { "project_id": "p", "kind": "text", "text": "hi", "font_size": 1e9, "font_weight": 650, "x": 1e99, "w": -5, "rotation": 720 },
                { "project_id": "p", "kind": "image", "asset_id": "missing" },
                { "project_id": "other", "kind": "text", "text": "orphan" }
            ],
            "assets": [{ "id": "a", "file": "../../etc/passwd" }],
        });
        let r = import_manifest(&s.conn(), &s.paths, &m, &mut |_| panic!("bad names are never read")).unwrap();
        assert_eq!((r.projects, r.items, r.skipped_images), (1, 1, 1));
        let c = s.conn();
        let p: (String, String, String, f64, f64) = c
            .query_row("SELECT name, pattern, bg_color, zoom, density FROM projects", [], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
            })
            .unwrap();
        assert_eq!(p, ("Imported".into(), "dots".into(), "#FFFFFF".into(), 64.0, 1.0));
        let i: (f64, Option<i64>, f64, f64, f64) = c
            .query_row("SELECT font_size, font_weight, x, w, rotation FROM items", [], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
            })
            .unwrap();
        assert_eq!(i, (1000.0, None, 1e7, 1.0, 180.0));
        drop(c);
        drop(s);
        fs::remove_dir_all(d).unwrap();
    }
}
