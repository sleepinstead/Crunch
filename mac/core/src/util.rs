//! Small helpers that make Rust produce exactly the values and JSON the canvas UI (JavaScript)
//! expects: number formatting, UTF-16 slicing, URI decoding and JS-style coercions.

use rusqlite::types::ValueRef;
use serde_json::{Map, Number, Value};
use std::time::{SystemTime, UNIX_EPOCH};

/// Milliseconds since the epoch (JavaScript's `Date.now()`).
pub fn now_ms() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0)
}

/// Days since 1970-01-01 to a civil date (Howard Hinnant's algorithm).
fn civil_from_days(z: i64) -> (i64, u32, u32) {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (if m <= 2 { y + 1 } else { y }, m, d)
}

/// `new Date(ms).toISOString()`, e.g. 2026-11-26T01:02:03.456Z
pub fn iso_string(ms: i64) -> String {
    let days = ms.div_euclid(86_400_000);
    let rem = ms.rem_euclid(86_400_000);
    let (y, m, d) = civil_from_days(days);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}.{:03}Z",
        rem / 3_600_000,
        (rem / 60_000) % 60,
        (rem / 1000) % 60,
        rem % 1000
    )
}

/// Today's date in UTC, `YYYY-MM-DD`.
pub fn iso_day() -> String {
    iso_string(now_ms())[..10].to_string()
}

/// Length in UTF-16 code units, as JavaScript's `string.length` counts.
pub fn js_len(s: &str) -> usize {
    s.encode_utf16().count()
}

/// `string.slice(0, n)` in UTF-16 code units (never splitting a character).
pub fn js_slice(s: &str, n: usize) -> String {
    let mut units = 0;
    for (i, c) in s.char_indices() {
        units += c.len_utf16();
        if units > n {
            return s[..i].to_string();
        }
    }
    s.to_string()
}

/// JavaScript's `String.prototype.trim` (Unicode whitespace plus the BOM).
pub fn js_trim(s: &str) -> &str {
    s.trim_matches(|c: char| c.is_whitespace() || c == '\u{feff}')
}

/// A number as JavaScript would serialise it: whole numbers without a decimal point.
pub fn num_json(n: f64) -> Value {
    if n.is_finite() && n.fract() == 0.0 && n.abs() < 9_007_199_254_740_992.0 {
        Value::Number(Number::from(n as i64))
    } else {
        Number::from_f64(n).map(Value::Number).unwrap_or(Value::Null)
    }
}

/// One SQLite value as node:sqlite returns it.
pub fn sql_json(v: ValueRef<'_>) -> Value {
    match v {
        ValueRef::Null => Value::Null,
        ValueRef::Integer(i) => Value::Number(i.into()),
        ValueRef::Real(f) => num_json(f),
        ValueRef::Text(t) => Value::String(String::from_utf8_lossy(t).into_owned()),
        ValueRef::Blob(b) => Value::Array(b.iter().map(|x| Value::Number((*x).into())).collect()),
    }
}

/// Every row of a query as a JSON object keyed by column name (`stmt.all()`).
pub fn query_maps(
    conn: &rusqlite::Connection,
    sql: &str,
    params: impl rusqlite::Params,
) -> rusqlite::Result<Vec<Map<String, Value>>> {
    let mut stmt = conn.prepare_cached(sql)?;
    let names: Vec<String> = stmt.column_names().map(|s| s.to_string()).collect();
    let rows = stmt.query_map(params, |row| {
        let mut m = Map::new();
        for (i, n) in names.iter().enumerate() {
            m.insert(n.clone(), sql_json(row.get_ref(i)?));
        }
        Ok(m)
    })?;
    rows.collect()
}

/// The first row of a query, if any (`stmt.get()`).
pub fn query_map(
    conn: &rusqlite::Connection,
    sql: &str,
    params: impl rusqlite::Params,
) -> rusqlite::Result<Option<Map<String, Value>>> {
    Ok(query_maps(conn, sql, params)?.into_iter().next())
}

/// JavaScript truthiness.
pub fn truthy(v: Option<&Value>) -> bool {
    match v {
        None | Some(Value::Null) => false,
        Some(Value::Bool(b)) => *b,
        Some(Value::Number(n)) => n.as_f64().is_some_and(|f| f != 0.0 && !f.is_nan()),
        Some(Value::String(s)) => !s.is_empty(),
        Some(_) => true,
    }
}

/// `typeof v === 'number' && Number.isFinite(v)`
pub fn finite(v: Option<&Value>) -> Option<f64> {
    v.and_then(Value::as_f64).filter(|f| f.is_finite())
}

/// JavaScript's `Number(v)`.
pub fn js_number(v: Option<&Value>) -> f64 {
    match v {
        None => f64::NAN,
        Some(Value::Null) => 0.0,
        Some(Value::Bool(b)) => f64::from(u8::from(*b)),
        Some(Value::Number(n)) => n.as_f64().unwrap_or(f64::NAN),
        Some(Value::String(s)) => {
            let t = js_trim(s);
            if t.is_empty() { 0.0 } else { t.parse().unwrap_or(f64::NAN) }
        }
        Some(_) => f64::NAN,
    }
}

/// JavaScript's `String(v ?? '')` for the values a request body can hold.
pub fn js_string(v: Option<&Value>) -> String {
    match v {
        None | Some(Value::Null) => String::new(),
        Some(Value::String(s)) => s.clone(),
        Some(Value::Bool(b)) => b.to_string(),
        Some(Value::Number(n)) => match n.as_f64() {
            Some(f) if f.fract() == 0.0 && f.abs() < 1e21 => format!("{}", f as i64),
            Some(f) => f.to_string(),
            None => n.to_string(),
        },
        Some(Value::Array(a)) => a
            .iter()
            .map(|x| if x.is_null() { String::new() } else { js_string(Some(x)) })
            .collect::<Vec<_>>()
            .join(","),
        Some(Value::Object(_)) => "[object Object]".into(),
    }
}

/// `typeof v === 'string' ? v : null`
pub fn as_str(v: Option<&Value>) -> Option<&str> {
    v.and_then(Value::as_str)
}

/// `/^#[0-9a-f]{6}$/i`
pub fn hex_color(v: Option<&Value>) -> Option<String> {
    let s = as_str(v)?;
    (s.len() == 7 && s.starts_with('#') && s[1..].bytes().all(|b| b.is_ascii_hexdigit())).then(|| s.to_string())
}

/// `/^https?:\/\//i` and at most 2048 characters.
pub fn http_url(s: &str) -> Option<String> {
    (js_len(s) <= 2048 && starts_with_http(s)).then(|| s.to_string())
}

pub fn starts_with_http(s: &str) -> bool {
    let l = s.get(..8).unwrap_or(s).to_ascii_lowercase();
    l.starts_with("http://") || l.starts_with("https://")
}

/// JavaScript's `decodeURIComponent`: None where it would throw.
pub fn decode_uri_component(s: &str) -> Option<String> {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' {
            let hex = s.get(i + 1..i + 3)?;
            out.push(u8::from_str_radix(hex, 16).ok()?);
            i += 3;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8(out).ok()
}

/// A random lowercase UUID (crypto.randomUUID()).
pub fn uuid() -> String {
    uuid::Uuid::new_v4().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iso_dates_match_javascript() {
        assert_eq!(iso_string(0), "1970-01-01T00:00:00.000Z");
        assert_eq!(iso_string(1_795_000_000_123), "2026-11-18T11:06:40.123Z");
        assert_eq!(iso_string(951_782_400_000), "2000-02-29T00:00:00.000Z");
    }

    #[test]
    fn numbers_serialise_like_javascript() {
        assert_eq!(num_json(1.0).to_string(), "1");
        assert_eq!(num_json(0.5).to_string(), "0.5");
        assert_eq!(num_json(-3.0).to_string(), "-3");
    }

    #[test]
    fn slicing_counts_utf16_units() {
        assert_eq!(js_slice("héllo", 2), "hé");
        assert_eq!(js_slice("a😀b", 2), "a");
        assert_eq!(js_slice("a😀b", 3), "a😀");
        assert_eq!(js_len("😀"), 2);
    }

    #[test]
    fn uri_decoding_fails_where_javascript_throws() {
        assert_eq!(decode_uri_component("https%3A%2F%2Fa.b%2F%C3%A9").as_deref(), Some("https://a.b/é"));
        assert_eq!(decode_uri_component("%E0%A4%A"), None);
        assert_eq!(decode_uri_component("%FF"), None);
    }

    #[test]
    fn js_coercions() {
        assert_eq!(js_number(Some(&Value::String(" 30 ".into()))), 30.0);
        assert!(js_number(None).is_nan());
        assert!(truthy(Some(&Value::String("x".into()))));
        assert!(!truthy(Some(&serde_json::json!(0))));
        assert_eq!(js_string(Some(&serde_json::json!(5))), "5");
        assert_eq!(hex_color(Some(&serde_json::json!("#A0b1C2"))).as_deref(), Some("#A0b1C2"));
        assert_eq!(hex_color(Some(&serde_json::json!("#A0b1C"))), None);
    }
}
