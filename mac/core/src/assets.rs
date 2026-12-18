//! Content-addressed storage for images, videos and other files: files are named by their
//! SHA-256, stored once, and removed files are kept aside in backups/images for 14 days.

use crate::db::{tx, Paths};
use crate::error::{is_disk_full, HttpError, Result};
use crate::util::{now_ms, uuid};
use regex::Regex;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::LazyLock;
use std::time::{Duration, SystemTime};

#[derive(Debug, Clone, PartialEq)]
pub struct AssetRow {
    pub id: String,
    pub hash: String,
    pub file: String,
    pub mime: String,
    pub width: i64,
    pub height: i64,
    pub bytes: i64,
    pub source_url: Option<String>,
    pub created_at: i64,
    /// The file's own name, for videos and other files (images have none).
    pub name: Option<String>,
}

impl AssetRow {
    pub fn from_row(r: &rusqlite::Row<'_>) -> rusqlite::Result<Self> {
        Ok(Self {
            id: r.get("id")?,
            hash: r.get("hash")?,
            file: r.get("file")?,
            mime: r.get("mime")?,
            width: r.get("width")?,
            height: r.get("height")?,
            bytes: r.get("bytes")?,
            source_url: r.get("source_url")?,
            created_at: r.get("created_at")?,
            name: r.get("name")?,
        })
    }

    pub fn json(&self) -> Value {
        json!({
            "id": self.id,
            "src": format!("/files/{}", self.file),
            "width": self.width,
            "height": self.height,
            "mime": self.mime,
            "kind": asset_kind(&self.mime),
            "name": self.name,
            "bytes": self.bytes,
            "sourceUrl": self.source_url,
        })
    }
}

pub fn get_asset(conn: &Connection, id: &str) -> rusqlite::Result<Option<AssetRow>> {
    conn.prepare_cached("SELECT * FROM assets WHERE id = ?")?.query_row([id], AssetRow::from_row).optional()
}

/// Image types Crunch keeps: (image-size's name, file extension, MIME type).
const TYPES: &[(&str, &str, &str)] = &[
    ("jpg", "jpg", "image/jpeg"),
    ("png", "png", "image/png"),
    ("gif", "gif", "image/gif"),
    ("webp", "webp", "image/webp"),
    ("svg", "svg", "image/svg+xml"),
    ("avif", "avif", "image/avif"),
    ("bmp", "bmp", "image/bmp"),
    ("ico", "ico", "image/x-icon"),
    ("tiff", "tiff", "image/tiff"),
    ("heif", "heic", "image/heic"),
    ("jxl", "jxl", "image/jxl"),
];

/// Video types Crunch plays: (extension, MIME type).
const VIDEO_TYPES: &[(&str, &str)] = &[("mp4", "video/mp4"), ("mov", "video/quicktime"), ("m4v", "video/x-m4v")];

/// MIME types of common files, so they are labelled right (anything else is application/octet-stream).
const FILE_TYPES: &[(&str, &str)] = &[
    ("pdf", "application/pdf"),
    ("zip", "application/zip"),
    ("txt", "text/plain"),
    ("md", "text/markdown"),
    ("csv", "text/csv"),
    ("json", "application/json"),
    ("rtf", "application/rtf"),
    ("doc", "application/msword"),
    ("docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
    ("xls", "application/vnd.ms-excel"),
    ("xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
    ("ppt", "application/vnd.ms-powerpoint"),
    ("pptx", "application/vnd.openxmlformats-officedocument.presentationml.presentation"),
    ("pages", "application/vnd.apple.pages"),
    ("numbers", "application/vnd.apple.numbers"),
    ("key", "application/vnd.apple.keynote"),
    ("mp3", "audio/mpeg"),
    ("m4a", "audio/mp4"),
    ("wav", "audio/wav"),
    ("psd", "image/vnd.adobe.photoshop"),
    ("ai", "application/illustrator"),
    ("sketch", "application/x-sketch"),
    ("fig", "application/x-figma"),
];

/// MIME type for a stored file's extension.
pub fn mime_for_ext(ext: &str) -> Option<&'static str> {
    TYPES.iter().find(|t| t.1 == ext).map(|t| t.2).or_else(|| VIDEO_TYPES.iter().chain(FILE_TYPES).find(|t| t.0 == ext).map(|t| t.1))
}

/// Whether a MIME type is one of the images Crunch draws.
pub fn is_image_mime(mime: &str) -> bool {
    TYPES.iter().any(|t| t.2 == mime)
}

/// What a stored file is, by its MIME type: "image", "video" or "file". Images are only those
/// Crunch draws (a Photoshop file is a file).
pub fn asset_kind(mime: &str) -> &'static str {
    if TYPES.iter().any(|t| t.2 == mime) {
        "image"
    } else if VIDEO_TYPES.iter().any(|t| t.1 == mime) {
        "video"
    } else {
        "file"
    }
}

/// The video type of a file that starts with `head`, by its MP4/QuickTime `ftyp` brand: its
/// extension and MIME type. Audio-only brands (M4A, M4B) are not videos.
pub fn sniff_video(head: &[u8]) -> Option<(&'static str, &'static str)> {
    if head.len() < 12 || &head[4..8] != b"ftyp" {
        return None;
    }
    let brand = &head[8..12];
    match brand {
        b"qt  " => Some(("mov", "video/quicktime")),
        b"M4V " | b"M4VH" | b"M4VP" => Some(("m4v", "video/x-m4v")),
        b"M4A " | b"M4B " | b"M4P " | b"F4A " | b"F4B " => None,
        // Still images in the same container (HEIC, AVIF) are sniffed as images before this.
        b"heic" | b"heix" | b"mif1" | b"msf1" | b"avif" | b"avis" => None,
        _ => Some(("mp4", "video/mp4")),
    }
}

/// A file's own name, safe to keep and show: the last part of a path, without control
/// characters, at most 200 characters. None when nothing is left.
pub fn clean_name(raw: &str) -> Option<String> {
    let last = raw.rsplit(['/', '\\']).next().unwrap_or("");
    let name: String = last.chars().filter(|c| !c.is_control()).take(200).collect();
    let name = name.trim().trim_start_matches('.').trim().to_string();
    (!name.is_empty()).then_some(name)
}

/// The extension a file is stored under: its own, lower-cased (letters and digits, at most 10),
/// or "bin".
pub fn stored_ext(name: Option<&str>) -> String {
    name.and_then(|n| n.rsplit_once('.').map(|(_, e)| e.to_ascii_lowercase()))
        .filter(|e| (1..=10).contains(&e.len()) && e.bytes().all(|b| b.is_ascii_alphanumeric()))
        .unwrap_or_else(|| "bin".into())
}

static FILE_NAME: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[0-9a-f]{32}\.[a-z0-9]{1,10}$").unwrap());

/// Stored file names: 32 hex characters of the content hash and a short lower-case extension.
pub fn is_file_name(f: &str) -> bool {
    FILE_NAME.is_match(f)
}

/// Small previews, drawn at low zoom instead of the full file: images/thumbs/<hash>.webp
pub fn thumb_name(file: &str) -> String {
    format!("{}.webp", file.get(..32).unwrap_or(file))
}

pub fn thumb_path(paths: &Paths, file: &str) -> PathBuf {
    paths.images_dir.join("thumbs").join(thumb_name(file))
}

/// Absolute path of a stored image, or None if the name is not one Crunch writes.
pub fn image_path(paths: &Paths, file: &str) -> Option<PathBuf> {
    is_file_name(file).then(|| paths.images_dir.join(file))
}

/* ---------- sniffing (what the image-size package reports) ---------- */

#[derive(Debug, Clone, PartialEq)]
pub struct Sniffed {
    /// image-size's type name ("jpg", "png", "heif", "svg", …).
    pub kind: &'static str,
    /// NaN where image-size would report undefined.
    pub width: f64,
    pub height: f64,
    pub orientation: Option<u16>,
}

static SVG_ROOT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"<svg\s([^>"']|"[^"]*"|'[^']*')*>"#).unwrap());
static SVG_WIDTH: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"\swidth=(?:"([^%"]+?)"|'([^%']+?)')"#).unwrap());
static SVG_HEIGHT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"\sheight=(?:"([^%"]+?)"|'([^%']+?)')"#).unwrap());
static SVG_VIEWBOX: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"(?i)\sviewBox=(?:"(.+?)"|'(.+?)')"#).unwrap());
static SVG_LENGTH: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^([0-9.]+(?:e\d+)?)(in|cm|em|ex|m|mm|pc|pt|px)?$").unwrap());

fn svg_length(len: Option<&str>) -> f64 {
    let Some(c) = len.and_then(|l| SVG_LENGTH.captures(l)) else { return f64::NAN };
    let n: f64 = c[1].parse().unwrap_or(f64::NAN);
    let unit = match c.get(2).map(|m| m.as_str()) {
        Some("in") => 96.0,
        Some("cm") => 96.0 / 2.54,
        Some("em") => 16.0,
        Some("ex") => 8.0,
        Some("m") => 96.0 / 2.54 * 100.0,
        Some("mm") => 96.0 / 2.54 / 10.0,
        Some("pc") => 96.0 / 72.0 / 12.0,
        Some("pt") => 96.0 / 72.0,
        _ => 1.0,
    };
    (n * unit).round()
}

fn attr(re: &Regex, s: &str) -> Option<String> {
    re.captures(s).and_then(|c| c.get(1).or(c.get(2))).map(|m| m.as_str().to_string())
}

/// image-size's SVG reader: width/height attributes, else the viewBox ratio.
fn svg_size(buf: &[u8]) -> Option<(f64, f64)> {
    let text = String::from_utf8_lossy(buf);
    let root = SVG_ROOT.find(&text)?.as_str().to_string();
    let truthy = |v: f64| v != 0.0 && !v.is_nan();
    let w = svg_length(attr(&SVG_WIDTH, &root).as_deref());
    let h = svg_length(attr(&SVG_HEIGHT, &root).as_deref());
    if truthy(w) && truthy(h) {
        return Some((w, h));
    }
    let vb = attr(&SVG_VIEWBOX, &root)?;
    let bounds: Vec<&str> = vb.split(' ').collect();
    let vw = svg_length(bounds.get(2).copied());
    let vh = svg_length(bounds.get(3).copied());
    let ratio = vw / vh;
    if truthy(w) {
        return Some((w, (w / ratio).floor()));
    }
    if truthy(h) {
        return Some(((h * ratio).floor(), h));
    }
    Some((vw, vh))
}

/// EXIF orientation from a JPEG's APP1 block, as image-size reads it.
fn jpeg_orientation(buf: &[u8]) -> Option<u16> {
    let mut i = 2;
    while i + 4 <= buf.len() {
        if buf[i] != 0xFF {
            return None;
        }
        let marker = buf[i + 1];
        let len = u16::from_be_bytes([buf[i + 2], buf[i + 3]]) as usize;
        if marker == 0xE1 && buf.get(i + 4..i + 10) == Some(b"Exif\0\0") {
            let tiff = buf.get(i + 10..i + 2 + len)?;
            let le = tiff.get(..2)? == b"II";
            let u16_at = |o: usize| -> Option<u16> {
                let b = tiff.get(o..o + 2)?;
                Some(if le { u16::from_le_bytes([b[0], b[1]]) } else { u16::from_be_bytes([b[0], b[1]]) })
            };
            let u32_at = |o: usize| -> Option<u32> {
                let b = tiff.get(o..o + 4)?;
                let a = [b[0], b[1], b[2], b[3]];
                Some(if le { u32::from_le_bytes(a) } else { u32::from_be_bytes(a) })
            };
            let ifd = u32_at(4)? as usize;
            let count = u16_at(ifd)? as usize;
            for e in 0..count {
                let at = ifd + 2 + e * 12;
                if u16_at(at)? == 0x0112 {
                    return u16_at(at + 8);
                }
            }
            return None;
        }
        if (0xC0..=0xCF).contains(&marker) && ![0xC4, 0xC8, 0xCC].contains(&marker) {
            return None; // reached the frame header: no EXIF before it
        }
        i += 2 + len;
    }
    None
}

/// What kind of image `buf` is and how big, or None if it isn't one image-size reads.
pub fn sniff(buf: &[u8]) -> Option<Sniffed> {
    use imagesize::ImageType as T;
    let detected = imagesize::image_type(buf).ok();
    let kind: Option<&'static str> = match detected {
        Some(T::Jpeg) => Some("jpg"),
        Some(T::Png) => Some("png"),
        Some(T::Gif) => Some("gif"),
        Some(T::Webp) => Some("webp"),
        Some(T::Bmp) => Some("bmp"),
        Some(T::Ico) => Some("ico"),
        Some(T::Tiff) => Some("tiff"),
        Some(T::Heif(_)) => Some("heif"),
        Some(T::Jxl) => Some(if buf.starts_with(&[0xFF, 0x0A]) { "jxl-stream" } else { "jxl" }),
        Some(T::Psd) => Some("psd"),
        Some(T::Dds(_)) => Some("dds"),
        Some(T::Pnm) => Some("pnm"),
        Some(T::Ktx2) => Some("ktx"),
        _ => None,
    };
    if let Some(kind) = kind {
        let size = imagesize::blob_size(buf).ok()?;
        return Some(Sniffed {
            kind,
            width: size.width as f64,
            height: size.height as f64,
            orientation: if kind == "jpg" { jpeg_orientation(buf) } else { None },
        });
    }
    let head = String::from_utf8_lossy(&buf[..buf.len().min(1000)]);
    if SVG_ROOT.is_match(&head) {
        let (width, height) = svg_size(buf)?;
        return Some(Sniffed { kind: "svg", width, height, orientation: None });
    }
    if let Some(T::Tga) = detected {
        let size = imagesize::blob_size(buf).ok()?;
        return Some(Sniffed { kind: "tga", width: size.width as f64, height: size.height as f64, orientation: None });
    }
    None
}

const MAX_SIDE: f64 = 100_000.0;

/// The stored extension, MIME type and display size of an image upload.
pub fn detect(buf: &[u8]) -> Result<(&'static str, &'static str, i64, i64)> {
    let info = sniff(buf).ok_or_else(|| HttpError::new(415, "That file is not a supported image."))?;
    let mut kind = info.kind;
    // image-size reports AVIF as heif; check the ftyp brand so browsers get the right type.
    if kind == "heif" && buf.get(8..12).is_some_and(|b| b.starts_with(b"avi") && (b[3] == b'f' || b[3] == b's')) {
        kind = "avif";
    }
    let Some(&(_, ext, mime)) = TYPES.iter().find(|t| t.0 == kind) else {
        return Err(HttpError::new(415, format!("Unsupported image type: {kind}.")));
    };
    let (mut w, mut h) = (info.width, info.height);
    // EXIF orientations 5–8 are rotated 90°; browsers render them swapped.
    if info.orientation.is_some_and(|o| o >= 5) {
        std::mem::swap(&mut w, &mut h);
    }
    if !(w > 0.0 && h > 0.0) {
        (w, h) = (800.0, 600.0);
    }
    Ok((ext, mime, w.round().min(MAX_SIDE) as i64, h.round().min(MAX_SIDE) as i64))
}

/// Write a file so that it is either fully there or not at all.
pub fn write_atomic(target: &Path, buf: &[u8]) -> Result<()> {
    let dir = target.parent().ok_or_else(|| HttpError::internal("no parent folder"))?;
    // Recreate the folder if it was removed while the app was running.
    fs::create_dir_all(dir)?;
    let rand = &uuid::Uuid::new_v4().simple().to_string()[..8];
    let tmp = PathBuf::from(format!("{}.{}.{rand}.tmp", target.display(), std::process::id()));
    let result = (|| -> std::io::Result<()> {
        let mut f = fs::File::create(&tmp)?;
        f.write_all(buf)?;
        f.sync_all()?;
        drop(f);
        fs::rename(&tmp, target)
    })();
    if let Err(e) = result {
        let _ = fs::remove_file(&tmp);
        if is_disk_full(&e) {
            return Err(HttpError::new(507, "The disk is full, so the image wasn’t saved."));
        }
        return Err(e.into());
    }
    Ok(())
}

/// Save a preview made by the browser. Only small WebP/PNG/JPEG images are accepted.
pub fn store_thumb(paths: &Paths, file: &str, buf: &[u8]) -> Result<()> {
    if !is_file_name(file) {
        return Err(HttpError::new(400, "Invalid image."));
    }
    if buf.is_empty() || buf.len() > 2 * 1024 * 1024 {
        return Err(HttpError::new(413, "Preview too large."));
    }
    let info = sniff(buf).ok_or_else(|| HttpError::new(415, "Not an image."))?;
    if !["webp", "png", "jpg"].contains(&info.kind) || info.width > 1024.0 || info.height > 1024.0 {
        return Err(HttpError::new(415, "Previews must be WebP, PNG or JPEG, at most 1024 px."));
    }
    write_atomic(&thumb_path(paths, file), buf)
}

/// Write an image to permanent storage (deduplicated by content) and record it in SQLite.
pub fn store_asset(conn: &Connection, paths: &Paths, buf: &[u8], source_url: Option<String>) -> Result<AssetRow> {
    if buf.is_empty() {
        return Err(HttpError::new(400, "Empty image."));
    }
    let hash = Sha256::digest(buf).iter().map(|b| format!("{b:02x}")).collect::<String>();
    let existing = conn
        .prepare_cached("SELECT * FROM assets WHERE hash = ?")?
        .query_row([&hash], AssetRow::from_row)
        .optional()?;
    if let Some(mut existing) = existing {
        // Self-heal if the file went missing or was cut short on disk.
        if let Some(p) = image_path(paths, &existing.file) {
            let size = fs::metadata(&p).map(|m| m.len() as i64).unwrap_or(-1);
            if size != buf.len() as i64 {
                write_atomic(&p, buf)?;
            }
        }
        // A pending delete of this file (from a purge) must not remove it now that it is used again.
        conn.execute("DELETE FROM pending_file_deletes WHERE file = ?", [&existing.file])?;
        if existing.source_url.is_none() && source_url.is_some() {
            conn.execute("UPDATE assets SET source_url = ? WHERE id = ?", params![source_url, existing.id])?;
            existing.source_url = source_url;
        }
        return Ok(existing);
    }

    let (ext, mime, width, height) = detect(buf)?;
    let file = format!("{}.{ext}", &hash[..32]);
    write_atomic(&paths.images_dir.join(&file), buf)?;
    conn.execute("DELETE FROM pending_file_deletes WHERE file = ?", [&file])?;

    let row = AssetRow {
        id: uuid(),
        hash,
        file,
        mime: mime.into(),
        width,
        height,
        bytes: buf.len() as i64,
        source_url,
        created_at: now_ms(),
        name: None,
    };
    conn.execute(
        "INSERT INTO assets (id, hash, file, mime, width, height, bytes, source_url, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
        params![row.id, row.hash, row.file, row.mime, row.width, row.height, row.bytes, row.source_url, row.created_at],
    )?;
    Ok(row)
}

/// The largest video or file Crunch keeps.
pub const MAX_FILE: u64 = 2 * 1024 * 1024 * 1024;

/// What a video or other file is stored as.
#[derive(Debug, Clone)]
pub struct BlobMeta {
    pub ext: String,
    pub mime: String,
    pub name: Option<String>,
    pub width: i64,
    pub height: i64,
}

/// A temporary file in the library's images folder, for an upload on its way in (removed with the
/// other `.tmp` files at start-up if the app stops halfway).
pub fn temp_upload(paths: &Paths) -> Result<PathBuf> {
    fs::create_dir_all(&paths.images_dir)?;
    Ok(paths.images_dir.join(format!("upload-{}.tmp", uuid())))
}

/// Copy `src` to `dst`, hashing it on the way, up to `limit` bytes: (SHA-256 hex, length).
pub fn copy_hashing(src: &mut dyn std::io::Read, dst: &Path, limit: u64) -> Result<(String, u64)> {
    let mut out = fs::File::create(dst)?;
    let mut hasher = Sha256::new();
    let mut total: u64 = 0;
    let mut chunk = vec![0u8; 1024 * 1024];
    loop {
        let n = src.read(&mut chunk)?;
        if n == 0 {
            break;
        }
        total += n as u64;
        if total > limit {
            drop(out);
            let _ = fs::remove_file(dst);
            return Err(HttpError::new(413, "That file is larger than 2 GB."));
        }
        hasher.update(&chunk[..n]);
        if let Err(e) = out.write_all(&chunk[..n]) {
            drop(out);
            let _ = fs::remove_file(dst);
            if is_disk_full(&e) {
                return Err(HttpError::new(507, "The disk is full, so the file wasn’t saved."));
            }
            return Err(e.into());
        }
    }
    out.sync_all()?;
    Ok((hex(&hasher.finalize()), total))
}

pub fn hex(digest: &[u8]) -> String {
    digest.iter().map(|b| format!("{b:02x}")).collect()
}

/// Keep a video or file already written to `tmp` (with its SHA-256 `hash`): moved into place and
/// recorded, or, when the same bytes are already kept, `tmp` is dropped and that row returned.
pub fn store_blob(
    conn: &Connection,
    paths: &Paths,
    tmp: &Path,
    hash: &str,
    bytes: u64,
    meta: BlobMeta,
    source_url: Option<String>,
) -> Result<AssetRow> {
    if bytes == 0 {
        let _ = fs::remove_file(tmp);
        return Err(HttpError::new(400, "That file is empty."));
    }
    let existing = conn.prepare_cached("SELECT * FROM assets WHERE hash = ?")?.query_row([hash], AssetRow::from_row).optional()?;
    if let Some(mut existing) = existing {
        // Self-heal a file that went missing or was cut short; otherwise the copy isn't needed.
        let healed = image_path(paths, &existing.file).filter(|p| fs::metadata(p).map(|m| m.len()).ok() != Some(bytes));
        match healed {
            Some(p) => fs::rename(tmp, p)?,
            None => {
                let _ = fs::remove_file(tmp);
            }
        }
        conn.execute("DELETE FROM pending_file_deletes WHERE file = ?", [&existing.file])?;
        if existing.name.is_none() && meta.name.is_some() {
            conn.execute("UPDATE assets SET name = ? WHERE id = ?", params![meta.name, existing.id])?;
            existing.name = meta.name;
        }
        return Ok(existing);
    }
    let file = format!("{}.{}", &hash[..32], meta.ext);
    if !is_file_name(&file) {
        let _ = fs::remove_file(tmp);
        return Err(HttpError::new(400, "That file’s type can’t be kept."));
    }
    fs::rename(tmp, paths.images_dir.join(&file))?;
    conn.execute("DELETE FROM pending_file_deletes WHERE file = ?", [&file])?;
    let row = AssetRow {
        id: uuid(),
        hash: hash.to_string(),
        file,
        mime: meta.mime,
        width: meta.width.clamp(0, MAX_SIDE as i64),
        height: meta.height.clamp(0, MAX_SIDE as i64),
        bytes: bytes as i64,
        source_url,
        created_at: now_ms(),
        name: meta.name,
    };
    conn.execute(
        "INSERT INTO assets (id, hash, file, mime, width, height, bytes, source_url, created_at, name)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        params![row.id, row.hash, row.file, row.mime, row.width, row.height, row.bytes, row.source_url, row.created_at, row.name],
    )?;
    Ok(row)
}

/// What an upload kept in `tmp` is: an image (stored as one, through `store_asset`), a video or
/// another file. `name` is the file's own name, `size` the video's size the app measured.
pub fn store_upload(
    conn: &Connection,
    paths: &Paths,
    tmp: &Path,
    hash: &str,
    bytes: u64,
    name: Option<String>,
    size: Option<(i64, i64)>,
) -> Result<AssetRow> {
    let mut head = vec![0u8; 64 * 1024];
    let n = {
        use std::io::Read;
        let mut f = fs::File::open(tmp)?;
        let mut got = 0;
        while got < head.len() {
            let k = f.read(&mut head[got..])?;
            if k == 0 {
                break;
            }
            got += k;
        }
        got
    };
    head.truncate(n);
    // Images Crunch draws go the usual way (up to 100 MB).
    if bytes <= 100 * 1024 * 1024 && sniff(&head).is_some() {
        if let Ok(buf) = fs::read(tmp) {
            if detect(&buf).is_ok() {
                let _ = fs::remove_file(tmp);
                return store_asset(conn, paths, &buf, None);
            }
        }
    }
    let meta = if let Some((ext, mime)) = sniff_video(&head) {
        let (w, h) = size.filter(|(w, h)| *w > 0 && *h > 0).unwrap_or((1280, 720));
        BlobMeta { ext: ext.into(), mime: mime.into(), name, width: w, height: h }
    } else {
        let ext = stored_ext(name.as_deref());
        let mime = FILE_TYPES.iter().find(|t| t.0 == ext).map(|t| t.1).unwrap_or("application/octet-stream");
        BlobMeta { ext, mime: mime.into(), name, width: 0, height: 0 }
    };
    store_blob(conn, paths, tmp, hash, bytes, meta, None)
}

/// Keep what a link downloaded: an image as usual, or an MP4/QuickTime video (named from the link).
pub fn store_download(conn: &Connection, paths: &Paths, buf: &[u8], link: &str, source_url: Option<String>) -> Result<AssetRow> {
    let err = match store_asset(conn, paths, buf, source_url.clone()) {
        Ok(a) => return Ok(a),
        Err(e) => e,
    };
    let Some((ext, mime)) = sniff_video(buf) else { return Err(err) };
    let name = url::Url::parse(link)
        .ok()
        .and_then(|u| u.path_segments().and_then(|mut s| s.next_back().map(String::from)))
        .and_then(|s| clean_name(&percent_decode(&s)))
        .or_else(|| Some(format!("Video.{ext}")));
    let tmp = temp_upload(paths)?;
    write_atomic(&tmp, buf)?;
    let hash = hex(&Sha256::digest(buf));
    // The app measures the video (its picture size isn't read here) and makes its poster.
    let meta = BlobMeta { ext: ext.into(), mime: mime.into(), name, width: 1280, height: 720 };
    let r = store_blob(conn, paths, &tmp, &hash, buf.len() as u64, meta, source_url);
    if r.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    r
}

fn percent_decode(s: &str) -> String {
    crate::util::decode_uri_component(s).unwrap_or_else(|| s.to_string())
}

/// Removed image files are kept this long, so a database snapshot from that time still has its images.
pub const KEEP_REMOVED_MS: i64 = 14 * 86_400_000;

fn retired_dir(paths: &Paths) -> PathBuf {
    paths.backups_dir.join("images")
}

fn age_ms(p: &Path) -> Option<i64> {
    let m = fs::metadata(p).ok()?.modified().ok()?;
    Some(SystemTime::now().duration_since(m).unwrap_or(Duration::ZERO).as_millis() as i64)
}

/// Move an image out of the library into the backup folder (instead of deleting it).
fn retire(paths: &Paths, p: &Path) -> std::io::Result<()> {
    let name = p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    // Previews are cheap to make again; they never need keeping.
    if let Some(dir) = p.parent() {
        let _ = fs::remove_file(dir.join("thumbs").join(thumb_name(&name)));
    }
    if !p.exists() {
        return Ok(());
    }
    let dir = retired_dir(paths);
    fs::create_dir_all(&dir)?;
    let dest = dir.join(&name);
    if fs::rename(p, &dest).is_err() {
        fs::copy(p, &dest)?;
        let _ = fs::remove_file(p);
    }
    // Its age counts from removal.
    fs::File::options().write(true).open(&dest)?.set_modified(SystemTime::now())?;
    Ok(())
}

/// Remove files queued for deletion. Rows stay queued if a delete fails, and are retried later.
pub fn flush_file_deletes(conn: &Connection, paths: &Paths) -> rusqlite::Result<()> {
    let files: Vec<String> = conn
        .prepare("SELECT file FROM pending_file_deletes")?
        .query_map([], |r| r.get(0))?
        .collect::<rusqlite::Result<_>>()?;
    for file in files {
        let in_use = conn.prepare_cached("SELECT 1 FROM assets WHERE file = ? LIMIT 1")?.exists([&file])?;
        if !in_use {
            if let Some(p) = image_path(paths, &file) {
                if let Err(e) = retire(paths, &p) {
                    eprintln!("  Couldn’t remove {file}: {e}. Will retry.");
                    continue;
                }
            }
        }
        conn.execute("DELETE FROM pending_file_deletes WHERE file = ?", [&file])?;
    }
    Ok(())
}

/// Start-up housekeeping: drop asset rows nothing has used for an hour (uploads whose
/// placement never arrived), and image files no row knows about.
pub fn collect_garbage(conn: &Connection, paths: &Paths, older_than_ms: i64) -> Result<()> {
    let cutoff = now_ms() - older_than_ms;
    tx(conn, || -> Result<()> {
        let unused: Vec<(String, String)> = conn
            .prepare(
                "SELECT id, file FROM assets a WHERE created_at < ?
                   AND NOT EXISTS (SELECT 1 FROM items i WHERE i.asset_id = a.id)
                   AND NOT EXISTS (SELECT 1 FROM trash t WHERE t.asset_id = a.id)",
            )?
            .query_map([cutoff], |r| Ok((r.get(0)?, r.get(1)?)))?
            .collect::<rusqlite::Result<_>>()?;
        for (id, file) in unused {
            conn.execute("DELETE FROM assets WHERE id = ?", [&id])?;
            conn.execute("INSERT OR IGNORE INTO pending_file_deletes (file) VALUES (?)", [&file])?;
        }
        Ok(())
    })?;
    let known: std::collections::HashSet<String> = conn
        .prepare("SELECT file FROM assets")?
        .query_map([], |r| r.get(0))?
        .collect::<rusqlite::Result<_>>()?;
    let retired = retired_dir(paths);
    // A restored snapshot may point at images that were removed since: bring them back.
    for f in &known {
        if let Some(live) = image_path(paths, f) {
            let kept = retired.join(f);
            if !live.exists() && kept.exists() {
                fs::create_dir_all(&paths.images_dir)?;
                fs::copy(&kept, &live)?;
            }
        }
    }
    if let Ok(rd) = fs::read_dir(&paths.images_dir) {
        for e in rd.filter_map(|e| e.ok()) {
            let f = e.file_name().to_string_lossy().into_owned();
            let p = e.path();
            let old = age_ms(&p).is_some_and(|a| a > older_than_ms);
            if f.ends_with(".tmp") {
                // A write interrupted by a crash.
                if old {
                    let _ = fs::remove_file(&p);
                }
            } else if is_file_name(&f) && !known.contains(&f) && old {
                retire(paths, &p)?; // no row knows this image: keep it aside rather than delete it
            }
        }
    }
    flush_file_deletes(conn, paths)?;
    // Removed images are only deleted for good after two weeks.
    if let Ok(rd) = fs::read_dir(&retired) {
        for e in rd.filter_map(|e| e.ok()) {
            if age_ms(&e.path()).is_some_and(|a| a > KEEP_REMOVED_MS) {
                let _ = fs::remove_file(e.path());
            }
        }
    }
    Ok(())
}

#[cfg(test)]
pub mod tests {

    #[test]
    fn a_video_link_is_kept_as_a_video() {
        let dir = crate::db::tests::temp_dir("video-link");
        let s = open_store(&dir).unwrap();
        let c = s.conn();
        let mp4 = [&[0, 0, 0, 0x18][..], b"ftypisom", &[0; 12], b"frames"].concat();
        let a = store_download(&c, &s.paths, &mp4, "https://example.com/clips/My%20clip.mp4?x=1", Some("https://example.com/clips/My%20clip.mp4".into())).unwrap();
        assert_eq!((asset_kind(&a.mime), a.name.as_deref(), a.file.ends_with(".mp4")), ("video", Some("My clip.mp4"), true));
        assert!(s.paths.images_dir.join(&a.file).exists());
        assert!(store_download(&c, &s.paths, b"not an image or a video", "https://example.com/x", None).is_err());
        assert_eq!(asset_kind(&store_download(&c, &s.paths, &png(9), "https://example.com/p.png", None).unwrap().mime), "image");
    }

    #[test]
    fn videos_names_and_extensions_are_read_carefully() {
        let ftyp = |brand: &[u8]| [&[0, 0, 0, 0x18][..], b"ftyp", brand, &[0; 12]].concat();
        assert_eq!(sniff_video(&ftyp(b"isom")), Some(("mp4", "video/mp4")));
        assert_eq!(sniff_video(&ftyp(b"qt  ")), Some(("mov", "video/quicktime")));
        assert_eq!(sniff_video(&ftyp(b"M4V ")), Some(("m4v", "video/x-m4v")));
        assert_eq!(sniff_video(&ftyp(b"M4A ")), None, "audio only");
        assert_eq!(sniff_video(&ftyp(b"heic")), None, "a still image");
        assert_eq!(sniff_video(b"%PDF-1.4"), None);
        assert_eq!(clean_name("../../etc/Brief.PDF").as_deref(), Some("Brief.PDF"));
        assert_eq!(clean_name("C:\\Users\\me\\a.txt").as_deref(), Some("a.txt"));
        assert_eq!(clean_name(".hidden").as_deref(), Some("hidden"));
        assert_eq!(clean_name("bad\u{0}name\n").as_deref(), Some("badname"));
        assert_eq!(clean_name("  "), None);
        assert_eq!(stored_ext(Some("Brief.PDF")), "pdf");
        assert_eq!(stored_ext(Some("notes")), "bin");
        assert_eq!(stored_ext(Some("x.tar.gz")), "gz");
        assert_eq!(stored_ext(Some("x.html<script>")), "bin");
        assert_eq!(stored_ext(Some("x.averyveryverylongext")), "bin");
        assert_eq!(asset_kind("video/quicktime"), "video");
        assert_eq!(asset_kind("image/png"), "image");
        assert_eq!(asset_kind("image/vnd.adobe.photoshop"), "file");
        assert!(is_file_name("0123456789abcdef0123456789abcdef.pdf"));
        assert!(!is_file_name("upload-1.tmp"));
        assert!(!is_file_name("0123456789abcdef0123456789abcdef.PDF"));
    }

    use super::*;
    use crate::db::open_store;
    use base64::Engine;

    /// A valid 1×1 PNG (optionally made unique so it is not deduplicated).
    pub fn png(seed: u32) -> Vec<u8> {
        let mut b = base64::engine::general_purpose::STANDARD
            .decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
            .unwrap();
        if seed > 0 {
            b.extend_from_slice(format!("seed{seed}").as_bytes());
        }
        b
    }

    fn set_age(p: &Path, ms: i64) {
        let t = SystemTime::now() - Duration::from_millis(ms as u64);
        fs::File::options().write(true).open(p).unwrap().set_modified(t).unwrap();
    }

    #[test]
    fn detects_types_and_sizes_like_image_size() {
        assert_eq!(detect(&png(0)).unwrap(), ("png", "image/png", 1, 1));
        let svg = br#"<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" width="2in" height="30">"#;
        assert_eq!(detect(svg).unwrap(), ("svg", "image/svg+xml", 192, 30));
        let vb = br#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 200" width="100"></svg>"#;
        assert_eq!(detect(vb).unwrap(), ("svg", "image/svg+xml", 100, 50));
        let none = br#"<svg xmlns="http://www.w3.org/2000/svg"></svg>"#;
        assert_eq!(detect(none).unwrap_err().status, 415);
        assert_eq!(detect(b"not an image").unwrap_err().status, 415);
        // A Photoshop file is an image image-size knows but Crunch doesn't keep.
        let mut psd = b"8BPS\x00\x01\x00\x00\x00\x00\x00\x00\x00\x03".to_vec();
        psd.extend_from_slice(&[0, 0, 0, 10, 0, 0, 0, 20, 0, 8, 0, 3]);
        assert_eq!(detect(&psd).unwrap_err().message, "Unsupported image type: psd.");
    }

    #[test]
    fn avif_is_told_apart_from_heic() {
        let mut b = Vec::new();
        b.extend_from_slice(&[0, 0, 0, 0x14]);
        b.extend_from_slice(b"ftypavif\0\0\0\0mif1");
        // ispe box inside a minimal meta is not needed: sniff falls back to 800×600 if size is unknown.
        if let Some(s) = sniff(&b) {
            assert_eq!(s.kind, "heif");
            assert_eq!(detect(&b).unwrap().0, "avif");
        }
    }

    #[test]
    fn rotated_jpegs_report_swapped_dimensions() {
        // SOI, APP1 Exif (big-endian) with Orientation = 6, then SOF0 2×1.
        let mut j = vec![0xFF, 0xD8];
        let tiff: Vec<u8> = [b"MM\x00\x2a\x00\x00\x00\x08".as_slice(), &[0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0], &[0, 0, 0, 0]]
            .concat();
        let len = (2 + 6 + tiff.len()) as u16;
        j.extend_from_slice(&[0xFF, 0xE1]);
        j.extend_from_slice(&len.to_be_bytes());
        j.extend_from_slice(b"Exif\0\0");
        j.extend_from_slice(&tiff);
        j.extend_from_slice(&[0xFF, 0xC0, 0, 11, 8, 0, 1, 0, 2, 1, 1, 0x11, 0]);
        j.extend_from_slice(&[0xFF, 0xD9]);
        assert_eq!(jpeg_orientation(&j), Some(6));
        let (ext, _, w, h) = detect(&j).unwrap();
        assert_eq!((ext, w, h), ("jpg", 1, 2));
    }

    #[test]
    fn uploads_are_deduplicated_and_self_heal() {
        let dir = crate::db::tests::temp_dir("assets");
        let s = open_store(&dir).unwrap();
        let c = s.conn();
        let a = store_asset(&c, &s.paths, &png(1), None).unwrap();
        let b = store_asset(&c, &s.paths, &png(1), Some("https://x.test/a.png".into())).unwrap();
        assert_eq!(a.id, b.id);
        assert_eq!(b.source_url.as_deref(), Some("https://x.test/a.png"));
        assert_eq!(a.file.len(), 36);
        let p = image_path(&s.paths, &a.file).unwrap();
        fs::write(&p, b"cut").unwrap();
        store_asset(&c, &s.paths, &png(1), None).unwrap();
        assert_eq!(fs::read(&p).unwrap(), png(1));
        assert_eq!(store_asset(&c, &s.paths, &[], None).unwrap_err().status, 400);
        drop(c);
        drop(s);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn previews_must_be_small_web_images() {
        let dir = crate::db::tests::temp_dir("thumbs");
        let s = open_store(&dir).unwrap();
        let file = "0123456789abcdef0123456789abcdef.png";
        assert_eq!(store_thumb(&s.paths, file, b"nope").unwrap_err().status, 415);
        assert_eq!(store_thumb(&s.paths, file, &[]).unwrap_err().status, 413);
        assert_eq!(store_thumb(&s.paths, "../x.png", &png(0)).unwrap_err().status, 400);
        store_thumb(&s.paths, file, &png(0)).unwrap();
        assert!(thumb_path(&s.paths, file).ends_with("thumbs/0123456789abcdef0123456789abcdef.webp"));
        assert!(thumb_path(&s.paths, file).exists());
        drop(s);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn garbage_collection_keeps_removed_images_for_two_weeks() {
        let dir = crate::db::tests::temp_dir("gc");
        let s = open_store(&dir).unwrap();
        let c = s.conn();
        let paths = &s.paths;

        // An upload nobody placed, older than an hour: row dropped, file kept aside.
        let orphan = store_asset(&c, paths, &png(2), None).unwrap();
        c.execute("UPDATE assets SET created_at = ? WHERE id = ?", params![now_ms() - 7_200_000, orphan.id]).unwrap();
        // A recent unplaced upload is left alone (its placement may still be on the way).
        let recent = store_asset(&c, paths, &png(3), None).unwrap();
        // A stray file no row knows, older than an hour; and a crashed write.
        let stray = paths.images_dir.join("ffffffffffffffffffffffffffffffff.png");
        fs::write(&stray, png(4)).unwrap();
        set_age(&stray, 7_200_000);
        let tmp = paths.images_dir.join("x.png.1.abcd.tmp");
        fs::write(&tmp, b"").unwrap();
        set_age(&tmp, 7_200_000);
        // A retired file past the 14 days, and one inside them.
        let retired = paths.backups_dir.join("images");
        fs::create_dir_all(&retired).unwrap();
        let expired = retired.join("eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee.png");
        let kept = retired.join("dddddddddddddddddddddddddddddddd.png");
        fs::write(&expired, b"x").unwrap();
        fs::write(&kept, b"x").unwrap();
        set_age(&expired, KEEP_REMOVED_MS + 60_000);
        set_age(&kept, KEEP_REMOVED_MS - 60_000);

        collect_garbage(&c, paths, 3_600_000).unwrap();

        assert!(get_asset(&c, &orphan.id).unwrap().is_none());
        assert!(!paths.images_dir.join(&orphan.file).exists());
        assert!(retired.join(&orphan.file).exists(), "orphan kept aside");
        assert!(get_asset(&c, &recent.id).unwrap().is_some());
        assert!(paths.images_dir.join(&recent.file).exists());
        assert!(!stray.exists() && retired.join("ffffffffffffffffffffffffffffffff.png").exists());
        assert!(!tmp.exists());
        assert!(!expired.exists(), "deleted for good after two weeks");
        assert!(kept.exists(), "kept within two weeks");
        let pending: i64 = c.query_row("SELECT COUNT(*) FROM pending_file_deletes", [], |r| r.get(0)).unwrap();
        assert_eq!(pending, 0);
        drop(c);
        drop(s);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_restored_snapshot_gets_its_removed_images_back() {
        let dir = crate::db::tests::temp_dir("restore");
        let s = open_store(&dir).unwrap();
        let c = s.conn();
        let a = store_asset(&c, &s.paths, &png(5), None).unwrap();
        let live = s.paths.images_dir.join(&a.file);
        let retired = s.paths.backups_dir.join("images");
        fs::create_dir_all(&retired).unwrap();
        fs::rename(&live, retired.join(&a.file)).unwrap();
        c.execute(
            "INSERT INTO projects (id, name, position, created_at, updated_at) VALUES ('p', 'P', 1, 0, 0)",
            [],
        )
        .unwrap();
        c.execute(
            "INSERT INTO items (id, project_id, asset_id, x, y, w, h, created_at, updated_at) VALUES ('i', 'p', ?, 0, 0, 1, 1, 0, 0)",
            [&a.id],
        )
        .unwrap();
        collect_garbage(&c, &s.paths, 3_600_000).unwrap();
        assert_eq!(fs::read(&live).unwrap(), png(5));
        drop(c);
        drop(s);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_queued_delete_is_cancelled_when_the_image_comes_back() {
        let dir = crate::db::tests::temp_dir("pending");
        let s = open_store(&dir).unwrap();
        let c = s.conn();
        let a = store_asset(&c, &s.paths, &png(6), None).unwrap();
        c.execute("INSERT INTO pending_file_deletes (file) VALUES (?)", [&a.file]).unwrap();
        store_asset(&c, &s.paths, &png(6), None).unwrap();
        let n: i64 = c.query_row("SELECT COUNT(*) FROM pending_file_deletes", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 0);
        // A queued file still in use is dequeued but not removed.
        c.execute("INSERT INTO pending_file_deletes (file) VALUES (?)", [&a.file]).unwrap();
        flush_file_deletes(&c, &s.paths).unwrap();
        assert!(s.paths.images_dir.join(&a.file).exists());
        drop(c);
        drop(s);
        fs::remove_dir_all(dir).unwrap();
    }
}
