//! The library on disk: SQLite schema and numbered migrations,
//! so a library written by either app opens in the other.

use crate::util::{iso_string, now_ms};
use rusqlite::{Connection, OpenFlags};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};

/// The schema version this code expects (PRAGMA user_version).
pub const SCHEMA_VERSION: i64 = 2;

/// Where one library's files live.
#[derive(Debug, Clone)]
pub struct Paths {
    pub data_dir: PathBuf,
    pub images_dir: PathBuf,
    pub backups_dir: PathBuf,
}

impl Paths {
    pub fn new(data_dir: &Path) -> Self {
        Self {
            data_dir: data_dir.to_path_buf(),
            images_dir: data_dir.join("images"),
            backups_dir: data_dir.join("backups"),
        }
    }
}

/// Everything the server needs to reach one library on disk.
pub struct Store {
    conn: Mutex<Connection>,
    pub paths: Paths,
}

impl Store {
    /// The database, for one request at a time.
    pub fn conn(&self) -> MutexGuard<'_, Connection> {
        self.conn.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Fold the write-ahead log into the database file (on quit).
    pub fn checkpoint(&self) {
        let _ = self.conn().query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(()));
    }
}

const BASE_SCHEMA: &str = r#"
  CREATE TABLE IF NOT EXISTS projects (
    id         TEXT PRIMARY KEY,
    name       TEXT NOT NULL,
    position   REAL NOT NULL,
    pattern    TEXT NOT NULL DEFAULT 'dots',
    bg_color   TEXT NOT NULL DEFAULT '#F7F7F5',
    view_x     REAL NOT NULL DEFAULT 0,
    view_y     REAL NOT NULL DEFAULT 0,
    zoom       REAL NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
  );

  -- One row per unique image file on disk (deduplicated by content hash).
  CREATE TABLE IF NOT EXISTS assets (
    id         TEXT PRIMARY KEY,
    hash       TEXT NOT NULL UNIQUE,
    file       TEXT NOT NULL,
    mime       TEXT NOT NULL,
    width      INTEGER NOT NULL,
    height     INTEGER NOT NULL,
    bytes      INTEGER NOT NULL,
    source_url TEXT,
    created_at INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS items (
    id         TEXT PRIMARY KEY,
    project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    asset_id   TEXT NOT NULL REFERENCES assets(id),
    x          REAL NOT NULL,
    y          REAL NOT NULL,
    w          REAL NOT NULL,
    h          REAL NOT NULL,
    z          REAL NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS trash (
    id           TEXT PRIMARY KEY,
    project_id   TEXT NOT NULL,
    project_name TEXT NOT NULL,
    asset_id     TEXT NOT NULL REFERENCES assets(id),
    x            REAL NOT NULL,
    y            REAL NOT NULL,
    w            REAL NOT NULL,
    h            REAL NOT NULL,
    z            REAL NOT NULL,
    rotation     REAL NOT NULL DEFAULT 0,
    deleted_at   INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS groups (
    id         TEXT PRIMARY KEY,
    project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    name       TEXT NOT NULL,
    created_at INTEGER NOT NULL
  );

  CREATE TABLE IF NOT EXISTS settings (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
  );
"#;

/// Column names of a table.
pub fn cols(conn: &Connection, table: &str) -> rusqlite::Result<Vec<String>> {
    let mut stmt = conn.prepare(&format!("PRAGMA table_info({table})"))?;
    let names = stmt.query_map([], |r| r.get::<_, String>("name"))?;
    names.collect()
}

fn migrate_v1(db: &Connection) -> rusqlite::Result<()> {
    if !cols(db, "projects")?.iter().any(|c| c == "density") {
        db.execute_batch("ALTER TABLE projects ADD COLUMN density REAL NOT NULL DEFAULT 1")?;
    }
    if !cols(db, "items")?.iter().any(|c| c == "rotation") {
        db.execute_batch("ALTER TABLE items ADD COLUMN rotation REAL NOT NULL DEFAULT 0")?;
    }
    // Text items: asset_id becomes optional, which SQLite only allows by rebuilding the table.
    if !cols(db, "items")?.iter().any(|c| c == "kind") {
        db.execute_batch(
            r#"
          CREATE TABLE items_new (
            id         TEXT PRIMARY KEY,
            project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
            kind       TEXT NOT NULL DEFAULT 'image',
            asset_id   TEXT REFERENCES assets(id),
            text       TEXT,
            font_size  REAL,
            color      TEXT,
            x          REAL NOT NULL,
            y          REAL NOT NULL,
            w          REAL NOT NULL,
            h          REAL NOT NULL,
            z          REAL NOT NULL DEFAULT 0,
            rotation   REAL NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          );
          INSERT INTO items_new (id, project_id, asset_id, x, y, w, h, z, rotation, created_at, updated_at)
            SELECT id, project_id, asset_id, x, y, w, h, z, rotation, created_at, updated_at FROM items;
          DROP TABLE items;
          ALTER TABLE items_new RENAME TO items;
        "#,
        )?;
    }
    let item = cols(db, "items")?;
    for (c, ty) in [
        ("group_id", "TEXT"),
        ("name", "TEXT"),
        ("locked", "INTEGER NOT NULL DEFAULT 0"),
        ("hidden", "INTEGER NOT NULL DEFAULT 0"),
        ("opacity", "REAL NOT NULL DEFAULT 1"),
        ("font_weight", "INTEGER"),
    ] {
        if !item.iter().any(|x| x == c) {
            db.execute_batch(&format!("ALTER TABLE items ADD COLUMN {c} {ty}"))?;
        }
    }
    if cols(db, "items")?.iter().any(|c| c == "free_ratio") {
        db.execute_batch("ALTER TABLE items DROP COLUMN free_ratio")?;
    }
    Ok(())
}

fn migrate_v2(db: &Connection) -> rusqlite::Result<()> {
    // Recently deleted holds text items too, and everything a layer had.
    db.execute_batch(
        r#"
        CREATE TABLE trash_new (
          id           TEXT PRIMARY KEY,
          project_id   TEXT NOT NULL,
          project_name TEXT NOT NULL,
          kind         TEXT NOT NULL DEFAULT 'image',
          asset_id     TEXT REFERENCES assets(id),
          text         TEXT,
          font_size    REAL,
          color        TEXT,
          font_weight  INTEGER,
          group_id     TEXT,
          group_name   TEXT,
          name         TEXT,
          locked       INTEGER NOT NULL DEFAULT 0,
          hidden       INTEGER NOT NULL DEFAULT 0,
          opacity      REAL NOT NULL DEFAULT 1,
          x            REAL NOT NULL,
          y            REAL NOT NULL,
          w            REAL NOT NULL,
          h            REAL NOT NULL,
          z            REAL NOT NULL,
          rotation     REAL NOT NULL DEFAULT 0,
          deleted_at   INTEGER NOT NULL
        );
        INSERT INTO trash_new (id, project_id, project_name, asset_id, x, y, w, h, z, rotation, deleted_at)
          SELECT id, project_id, project_name, asset_id, x, y, w, h, z, rotation, deleted_at FROM trash;
        DROP TABLE trash;
        ALTER TABLE trash_new RENAME TO trash;

        -- Files whose rows were deleted; removed after commit, retried at start-up.
        CREATE TABLE IF NOT EXISTS pending_file_deletes (file TEXT PRIMARY KEY);

        CREATE INDEX IF NOT EXISTS items_project ON items(project_id, z);
        CREATE INDEX IF NOT EXISTS items_asset ON items(asset_id);
        CREATE INDEX IF NOT EXISTS trash_asset ON trash(asset_id);
        CREATE INDEX IF NOT EXISTS trash_deleted ON trash(deleted_at);
        CREATE INDEX IF NOT EXISTS groups_project ON groups(project_id);
      "#,
    )
}

/// Columns added without a schema version: nullable, and ignored by versions that don't know them,
/// so a library opened here still opens in an older Crunch. Runs on every open; a no-op once the columns exist.
fn ensure_optional_columns(db: &Connection) -> rusqlite::Result<()> {
    // font_family: a text layer's typeface (null: the default sans).
    // note: a text layer drawn as a sticky note, with its colour and style as JSON (null: plain text).
    // corners: an image's own corner radii as JSON, clockwise from the top left (null: the app's setting).
    // shadow: whether an image has a shadow (null: the app's setting).
    // look: a canvas's own pattern strength as JSON (null: the usual).
    // used_at: when a canvas was last open (null: use updated_at).
    // name: a video's or file's own name (null for images).
    // shape: a text layer drawn as a shape (its outline, fill and stroke as JSON; null: not a shape).
    for (t, columns) in [
        ("items", &["font_family TEXT", "note TEXT", "corners TEXT", "shadow INTEGER", "shape TEXT"][..]),
        ("trash", &["font_family TEXT", "note TEXT", "corners TEXT", "shadow INTEGER", "shape TEXT"]),
        ("projects", &["look TEXT", "used_at INTEGER"]),
        ("assets", &["name TEXT"]),
    ] {
        let have = cols(db, t)?;
        for c in columns {
            let name = c.split(' ').next().unwrap_or(c);
            if !have.iter().any(|h| h == name) {
                db.execute_batch(&format!("ALTER TABLE {t} ADD COLUMN {c}"))?;
            }
        }
    }
    Ok(())
}

type Migration = (i64, &'static str, fn(&Connection) -> rusqlite::Result<()>);

/// Numbered migrations. Each runs once, inside a transaction, after a backup of the database.
const MIGRATIONS: &[Migration] = &[
    (1, "baseline", migrate_v1),
    (2, "trash keeps text and layer properties; indexes; file-delete journal", migrate_v2),
];

/// Run `f` in a write transaction (BEGIN IMMEDIATE), rolling back on error.
pub fn tx<T, E: From<rusqlite::Error>>(conn: &Connection, f: impl FnOnce() -> Result<T, E>) -> Result<T, E> {
    conn.execute_batch("BEGIN IMMEDIATE")?;
    match f() {
        Ok(v) => {
            if let Err(e) = conn.execute_batch("COMMIT") {
                let _ = conn.execute_batch("ROLLBACK");
                return Err(e.into());
            }
            Ok(v)
        }
        Err(e) => {
            let _ = conn.execute_batch("ROLLBACK");
            Err(e)
        }
    }
}

/// `new Date().toISOString().replace(/[:.]/g, '-')`
fn stamp() -> String {
    iso_string(now_ms()).replace([':', '.'], "-")
}

/// A consistent copy of the live database (safe while it is open, WAL included).
pub fn backup_database(conn: &Connection, backups_dir: &Path, label: &str) -> rusqlite::Result<PathBuf> {
    fs::create_dir_all(backups_dir).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?;
    let file = backups_dir.join(format!("crunch-{label}-{}.db", stamp()));
    conn.execute("VACUUM INTO ?", [file.to_string_lossy()])?;
    Ok(file)
}

/// Keep the newest `keep` backups whose name starts with `prefix`.
pub fn prune_backups(backups_dir: &Path, prefix: &str, keep: usize) {
    let Ok(rd) = fs::read_dir(backups_dir) else { return };
    let mut files: Vec<String> = rd
        .filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|f| f.starts_with(prefix) && f.ends_with(".db"))
        .collect();
    files.sort();
    files.reverse();
    for f in files.into_iter().skip(keep) {
        let _ = fs::remove_file(backups_dir.join(f));
    }
}

/// A dated copy of the database once a day, keeping the last 14.
pub fn daily_backup(store: &Store) -> rusqlite::Result<()> {
    let day = crate::util::iso_day();
    let dir = &store.paths.backups_dir;
    let have = fs::read_dir(dir).is_ok_and(|rd| {
        rd.filter_map(|e| e.ok())
            .any(|e| e.file_name().to_string_lossy().starts_with(&format!("crunch-daily-{day}")))
    });
    if have {
        return Ok(());
    }
    backup_database(&store.conn(), dir, &format!("daily-{day}"))?;
    prune_backups(dir, "crunch-daily-", 14);
    Ok(())
}

/// Open (and if needed create and migrate) the library in `data_dir`.
pub fn open_store(data_dir: &Path) -> Result<Store, String> {
    let data_dir = std::path::absolute(data_dir).map_err(|e| e.to_string())?;
    let paths = Paths::new(&data_dir);
    fs::create_dir_all(&paths.images_dir).map_err(|e| format!("Couldn’t create {}: {e}", paths.images_dir.display()))?;

    let db_file = data_dir.join("crunch.db");
    let fresh = !db_file.exists();
    let conn = Connection::open_with_flags(
        &db_file,
        OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_CREATE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .map_err(|e| format!("Couldn’t open the library: {e}"))?;
    let setup = || -> rusqlite::Result<i64> {
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "synchronous", "NORMAL")?;
        conn.pragma_update(None, "busy_timeout", 5000)?;
        conn.pragma_update(None, "foreign_keys", "ON")?;
        conn.execute_batch(BASE_SCHEMA)?;
        conn.query_row("PRAGMA user_version", [], |r| r.get(0))
    };
    let current = setup().map_err(|e| format!("Couldn’t open the library: {e}"))?;
    if current > SCHEMA_VERSION {
        return Err(format!(
            "This library was written by a newer version of Crunch (schema {current}). Update Crunch to open it."
        ));
    }
    let pending: Vec<&Migration> = MIGRATIONS.iter().filter(|m| m.0 > current).collect();
    if let (Some(last), false) = (pending.last(), fresh) {
        backup_database(&conn, &paths.backups_dir, &format!("before-v{}", last.0))
            .map_err(|e| format!("Couldn’t back up the library before upgrading it: {e}"))?;
    }
    for (version, name, run) in pending {
        // Table rebuilds need foreign keys off; it can only change outside a transaction.
        conn.pragma_update(None, "foreign_keys", "OFF").map_err(|e| e.to_string())?;
        let result = tx(&conn, || {
            run(&conn)?;
            conn.pragma_update(None, "user_version", version)
        });
        if result.is_ok() {
            let broken = conn
                .prepare("PRAGMA foreign_key_check")
                .map(|mut s| s.query_map([], |_| Ok(())).map(|r| r.count()).unwrap_or(0))
                .unwrap_or(0);
            if broken > 0 {
                eprintln!("  Migration {version}: {broken} row(s) point at missing records.");
            }
        }
        conn.pragma_update(None, "foreign_keys", "ON").map_err(|e| e.to_string())?;
        result.map_err(|e| format!("Couldn’t upgrade the library ({name}): {e}"))?;
    }
    ensure_optional_columns(&conn).map_err(|e| format!("Couldn’t upgrade the library: {e}"))?;
    Ok(Store { conn: Mutex::new(conn), paths })
}

/// Open another library's database without changing it (for Import Library Folder).
pub fn open_read_only(db_file: &Path) -> rusqlite::Result<Connection> {
    let conn = Connection::open_with_flags(db_file, OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX)?;
    conn.pragma_update(None, "busy_timeout", 5000)?;
    let v: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if v > SCHEMA_VERSION {
        return Err(rusqlite::Error::InvalidParameterName(format!(
            "That library was written by a newer version of Crunch (schema {v})."
        )));
    }
    Ok(conn)
}

/// One running app per library: a second one would race the first on the same files.
/// A `.lock` file holding the owning process id.
pub struct LibraryLock(PathBuf);

impl LibraryLock {
    pub fn acquire(data_dir: &Path) -> Result<Self, String> {
        use std::io::Write;
        fs::create_dir_all(data_dir).map_err(|e| e.to_string())?;
        let file = data_dir.join(".lock");
        let me = std::process::id();
        match fs::OpenOptions::new().write(true).create_new(true).open(&file) {
            Ok(mut f) => {
                let _ = write!(f, "{me}");
            }
            Err(_) => {
                let pid: i32 = fs::read_to_string(&file).ok().and_then(|s| s.trim().parse().ok()).unwrap_or(0);
                // SAFETY: kill with signal 0 only checks that the process exists.
                let alive = pid > 0 && pid as u32 != me && (unsafe { libc::kill(pid, 0) } == 0 || std::io::Error::last_os_error().raw_os_error() == Some(libc::EPERM));
                if alive {
                    return Err(format!("Another copy of Crunch (process {pid}) is already using {}.", data_dir.display()));
                }
                fs::write(&file, me.to_string()).map_err(|e| e.to_string())?; // stale lock from a crash
            }
        }
        Ok(Self(file))
    }

    pub fn release(&self) {
        let _ = fs::remove_file(&self.0);
    }
}

impl Drop for LibraryLock {
    fn drop(&mut self) {
        self.release();
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// The oldest schema Crunch shipped: image-only items, no rotation, layers or text.
    const LEGACY: &str = r#"
      CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL, position REAL NOT NULL,
        pattern TEXT NOT NULL DEFAULT 'dots', bg_color TEXT NOT NULL DEFAULT '#F7F7F5',
        view_x REAL NOT NULL DEFAULT 0, view_y REAL NOT NULL DEFAULT 0, zoom REAL NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);
      CREATE TABLE assets (id TEXT PRIMARY KEY, hash TEXT NOT NULL UNIQUE, file TEXT NOT NULL, mime TEXT NOT NULL,
        width INTEGER NOT NULL, height INTEGER NOT NULL, bytes INTEGER NOT NULL, source_url TEXT, created_at INTEGER NOT NULL);
      CREATE TABLE items (id TEXT PRIMARY KEY, project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
        asset_id TEXT NOT NULL REFERENCES assets(id), x REAL NOT NULL, y REAL NOT NULL, w REAL NOT NULL, h REAL NOT NULL,
        z REAL NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);
      CREATE TABLE trash (id TEXT PRIMARY KEY, project_id TEXT NOT NULL, project_name TEXT NOT NULL,
        asset_id TEXT NOT NULL REFERENCES assets(id), x REAL NOT NULL, y REAL NOT NULL, w REAL NOT NULL, h REAL NOT NULL,
        z REAL NOT NULL, rotation REAL NOT NULL DEFAULT 0, deleted_at INTEGER NOT NULL);
      CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      INSERT INTO projects VALUES ('p1', 'Old board', 1, 'grid', '#FFFFFF', 5, 6, 2, 1, 1);
      INSERT INTO assets VALUES ('a1', 'h1', '00000000000000000000000000000000.png', 'image/png', 10, 20, 100, NULL, 1);
      INSERT INTO items VALUES ('i1', 'p1', 'a1', 1, 2, 3, 4, 5, 1, 1);
      INSERT INTO trash VALUES ('t1', 'p1', 'Old board', 'a1', 1, 2, 3, 4, 5, 0, 1);
    "#;

    pub fn temp_dir(tag: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("crunch-{tag}-{}", crate::util::uuid()));
        fs::create_dir_all(&d).unwrap();
        d
    }

    fn version(s: &Store) -> i64 {
        s.conn().query_row("PRAGMA user_version", [], |r| r.get(0)).unwrap()
    }

    #[test]
    fn a_fresh_library_gets_the_full_schema_and_no_backup() {
        let dir = temp_dir("fresh");
        let s = open_store(&dir).unwrap();
        assert_eq!(version(&s), SCHEMA_VERSION);
        let c = s.conn();
        let items = cols(&c, "items").unwrap();
        for col in ["kind", "text", "font_size", "color", "rotation", "group_id", "name", "locked", "hidden", "opacity", "font_weight", "font_family", "note", "shape"] {
            assert!(items.iter().any(|x| x == col), "items.{col}");
        }
        assert!(!items.iter().any(|x| x == "free_ratio"));
        let trash = cols(&c, "trash").unwrap();
        for col in ["kind", "text", "group_name", "opacity", "font_family", "note", "shape"] {
            assert!(trash.iter().any(|x| x == col), "trash.{col}");
        }
        assert!(cols(&c, "projects").unwrap().iter().any(|x| x == "density"));
        assert!(!cols(&c, "pending_file_deletes").unwrap().is_empty());
        let mode: String = c.query_row("PRAGMA journal_mode", [], |r| r.get(0)).unwrap();
        assert_eq!(mode, "wal");
        assert!(!dir.join("backups").exists(), "no backup for a brand-new library");
        drop(c);
        drop(s);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_legacy_library_upgrades_in_place_keeps_rows_and_is_backed_up_first() {
        let dir = temp_dir("mig");
        Connection::open(dir.join("crunch.db")).unwrap().execute_batch(LEGACY).unwrap();

        let s = open_store(&dir).unwrap();
        assert_eq!(version(&s), SCHEMA_VERSION);
        {
            let c = s.conn();
            let (kind, rotation, opacity, x): (String, f64, f64, f64) = c
                .query_row("SELECT kind, rotation, opacity, x FROM items WHERE id = 'i1'", [], |r| {
                    Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))
                })
                .unwrap();
            assert_eq!((kind.as_str(), rotation, opacity, x), ("image", 0.0, 1.0, 1.0));
            let (tk, ta): (String, String) =
                c.query_row("SELECT kind, asset_id FROM trash WHERE id = 't1'", [], |r| Ok((r.get(0)?, r.get(1)?))).unwrap();
            assert_eq!((tk.as_str(), ta.as_str()), ("image", "a1"));
            let density: f64 = c.query_row("SELECT density FROM projects", [], |r| r.get(0)).unwrap();
            assert_eq!(density, 1.0);
            let broken = c.prepare("PRAGMA foreign_key_check").unwrap().query_map([], |_| Ok(())).unwrap().count();
            assert_eq!(broken, 0);
        }
        let backups: Vec<String> =
            fs::read_dir(dir.join("backups")).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
        assert!(backups.iter().any(|f| f.starts_with("crunch-before-v2-")), "{backups:?}");
        drop(s);

        // Opening again is a no-op.
        let again = open_store(&dir).unwrap();
        assert_eq!(fs::read_dir(dir.join("backups")).unwrap().count(), backups.len());
        drop(again);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_v1_library_only_runs_the_second_migration() {
        let dir = temp_dir("v1");
        {
            let c = Connection::open(dir.join("crunch.db")).unwrap();
            c.execute_batch(LEGACY).unwrap();
            migrate_v1(&c).unwrap();
            c.pragma_update(None, "user_version", 1).unwrap();
        }
        let s = open_store(&dir).unwrap();
        assert_eq!(version(&s), SCHEMA_VERSION);
        let backups: Vec<String> =
            fs::read_dir(dir.join("backups")).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
        assert_eq!(backups.len(), 1);
        assert!(backups[0].starts_with("crunch-before-v2-"));
        drop(s);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_library_from_a_newer_crunch_is_refused_rather_than_damaged() {
        let dir = temp_dir("newer");
        Connection::open(dir.join("crunch.db")).unwrap().pragma_update(None, "user_version", SCHEMA_VERSION + 1).unwrap();
        let err = open_store(&dir).err().unwrap();
        assert!(err.contains("newer version"), "{err}");
        let v: i64 =
            Connection::open(dir.join("crunch.db")).unwrap().query_row("PRAGMA user_version", [], |r| r.get(0)).unwrap();
        assert_eq!(v, SCHEMA_VERSION + 1);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_failed_transaction_leaves_nothing_behind() {
        let dir = temp_dir("tx");
        let s = open_store(&dir).unwrap();
        let c = s.conn();
        let r: Result<(), rusqlite::Error> = tx(&c, || {
            c.execute("INSERT INTO settings (key, value) VALUES ('a', '1')", [])?;
            Err(rusqlite::Error::InvalidQuery)
        });
        assert!(r.is_err());
        let n: i64 = c.query_row("SELECT COUNT(*) FROM settings", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 0);
        drop(c);
        drop(s);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn daily_backups_keep_the_newest_fourteen() {
        let dir = temp_dir("prune");
        let b = dir.join("backups");
        fs::create_dir_all(&b).unwrap();
        for d in 1..=20 {
            fs::write(b.join(format!("crunch-daily-2026-01-{d:02}T00-00-00-000Z.db")), "").unwrap();
        }
        fs::write(b.join("crunch-before-import-x.db"), "").unwrap();
        prune_backups(&b, "crunch-daily-", 14);
        let mut left: Vec<String> = fs::read_dir(&b).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
        left.sort();
        assert_eq!(left.len(), 15);
        assert!(left.contains(&"crunch-before-import-x.db".to_string()));
        assert!(left.contains(&"crunch-daily-2026-01-07T00-00-00-000Z.db".to_string()));
        assert!(!left.contains(&"crunch-daily-2026-01-06T00-00-00-000Z.db".to_string()));
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn the_library_lock_refuses_a_second_live_owner_and_clears_stale_ones() {
        let dir = temp_dir("lock");
        // A live process that is not us (our parent) holds it.
        fs::write(dir.join(".lock"), unsafe { libc::getppid() }.to_string()).unwrap();
        assert!(LibraryLock::acquire(&dir).is_err());
        // A dead process's lock is taken over.
        fs::write(dir.join(".lock"), "999999").unwrap();
        let lock = LibraryLock::acquire(&dir).unwrap();
        assert_eq!(fs::read_to_string(dir.join(".lock")).unwrap(), std::process::id().to_string());
        drop(lock);
        assert!(!dir.join(".lock").exists());
        fs::remove_dir_all(dir).unwrap();
    }
}
