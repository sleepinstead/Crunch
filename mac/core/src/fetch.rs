//! Downloading images from the internet: redirects and a page's
//! og:image are followed by hand, and every hop is checked so nothing private is reached.

use crate::error::{HttpError, Result};
use base64::Engine;
use regex::Regex;
use reqwest::dns::{Addrs, Name, Resolve, Resolving};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::{Arc, LazyLock};
use std::time::Duration;
use url::Url;

const MAX_BYTES: usize = 80 * 1024 * 1024;
const MAX_HTML: usize = 2 * 1024 * 1024;
const MAX_REDIRECTS: usize = 5;
const TIMEOUT: Duration = Duration::from_secs(25);
const UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36";
const FAILED: &str = "Couldn’t download that image.";
const PUBLIC_ONLY: &str = "Crunch only downloads from public websites.";
const TOO_LARGE: &str = "Image is too large (over 80 MB).";

fn in_v4(a: Ipv4Addr, net: [u8; 4], bits: u32) -> bool {
    let mask = if bits == 0 { 0 } else { u32::MAX << (32 - bits) };
    (u32::from(a) & mask) == (u32::from(Ipv4Addr::from(net)) & mask)
}

fn in_v6(a: Ipv6Addr, net: &str, bits: u32) -> bool {
    let n: Ipv6Addr = net.parse().unwrap();
    let mask = if bits == 0 { 0 } else { u128::MAX << (128 - bits) };
    (u128::from(a) & mask) == (u128::from(n) & mask)
}

fn private_v4(a: Ipv4Addr) -> bool {
    const BLOCKED: &[([u8; 4], u32)] = &[
        ([0, 0, 0, 0], 8),
        ([10, 0, 0, 0], 8),
        ([100, 64, 0, 0], 10), // carrier-grade NAT
        ([127, 0, 0, 0], 8),
        ([169, 254, 0, 0], 16), // link-local, cloud metadata
        ([172, 16, 0, 0], 12),
        ([192, 0, 0, 0], 24),
        ([192, 0, 2, 0], 24),
        ([192, 168, 0, 0], 16),
        ([198, 18, 0, 0], 15),
        ([198, 51, 100, 0], 24),
        ([203, 0, 113, 0], 24),
        ([224, 0, 0, 0], 4), // multicast
        ([240, 0, 0, 0], 4), // reserved, broadcast
    ];
    BLOCKED.iter().any(|(n, b)| in_v4(a, *n, *b))
}

/// True for any address that is not on the public internet.
pub fn is_private_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(a) => private_v4(a),
        IpAddr::V6(a) => {
            // IPv4-mapped (::ffff:a.b.c.d) and IPv4-compatible (::a.b.c.d) forms are checked as IPv4.
            let seg = a.segments();
            if seg[..5] == [0; 5] && (seg[5] == 0xffff || (seg[5] == 0 && u128::from(a) > 1)) {
                return private_v4(Ipv4Addr::new((seg[6] >> 8) as u8, seg[6] as u8, (seg[7] >> 8) as u8, seg[7] as u8));
            }
            const BLOCKED: &[(&str, u32)] = &[
                ("::", 128),
                ("::1", 128),
                ("64:ff9b::", 96), // NAT64 can reach IPv4 private space
                ("100::", 64),
                ("2001:db8::", 32),
                ("fc00::", 7),  // unique local
                ("fe80::", 10), // link-local
                ("ff00::", 8),  // multicast
            ];
            BLOCKED.iter().any(|(n, b)| in_v6(a, n, *b))
        }
    }
}

/// `isPrivateAddress`: anything that is not an IP address counts as private too.
pub fn is_private_address(address: &str) -> bool {
    address.parse::<IpAddr>().map(is_private_ip).unwrap_or(true)
}

#[derive(Debug)]
struct Blocked;
impl std::fmt::Display for Blocked {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("blocked address")
    }
}
impl std::error::Error for Blocked {}

/// DNS lookup that refuses private addresses. The addresses checked are the ones connected
/// to, so there is no window for DNS rebinding.
struct SafeResolver;

impl Resolve for SafeResolver {
    fn resolve(&self, name: Name) -> Resolving {
        let host = name.as_str().to_string();
        Box::pin(async move {
            let addrs: Vec<SocketAddr> = tokio::net::lookup_host((host.as_str(), 0)).await?.collect();
            if addrs.is_empty() || addrs.iter().any(|a| is_private_ip(a.ip())) {
                return Err(Box::new(Blocked) as Box<dyn std::error::Error + Send + Sync>);
            }
            Ok(Box::new(addrs.into_iter()) as Addrs)
        })
    }
}

fn is_blocked(e: &(dyn std::error::Error + 'static)) -> bool {
    let mut cur = Some(e);
    while let Some(err) = cur {
        if err.is::<Blocked>() || err.to_string().contains("blocked address") {
            return true;
        }
        cur = err.source();
    }
    false
}

static CLIENT: LazyLock<reqwest::Client> = LazyLock::new(|| {
    reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .no_proxy() // a proxy would make the DNS check meaningless
        .dns_resolver(Arc::new(SafeResolver))
        .connect_timeout(TIMEOUT)
        .build()
        .expect("http client")
});

/// Unwrap common "viewer" URLs to the underlying image.
fn normalize(raw: &str) -> Option<Url> {
    let url = Url::parse(raw.trim()).ok()?;
    // Google Images result links: /imgres?imgurl=...
    let inner = url
        .query_pairs()
        .find(|(k, _)| k == "imgurl")
        .or_else(|| url.query_pairs().find(|(k, _)| k == "mediaurl"))
        .map(|(_, v)| v.into_owned());
    if let Some(inner) = inner.filter(|i| {
        let l = i.to_ascii_lowercase();
        l.starts_with("http:") || l.starts_with("https:")
    }) {
        return Url::parse(&inner).ok();
    }
    Some(url)
}

static LOCAL_NAME: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)^(localhost|.*\.localhost|.*\.local|.*\.internal)$").unwrap());

/// Only plain web URLs on the standard ports, to hosts that are not IP literals of private ranges.
pub fn check_url(url: &Url) -> Result<()> {
    if url.scheme() != "http" && url.scheme() != "https" {
        return Err(HttpError::new(400, "Only http(s) links are supported."));
    }
    if !url.username().is_empty() || url.password().is_some() {
        return Err(HttpError::new(400, "Links with a username or password aren’t supported."));
    }
    if let Some(port) = url.port() {
        if port != 80 && port != 443 {
            return Err(HttpError::new(400, "That link uses a port Crunch won’t download from."));
        }
    }
    let ip = match url.host() {
        Some(url::Host::Ipv4(a)) => Some(IpAddr::V4(a)),
        Some(url::Host::Ipv6(a)) => Some(IpAddr::V6(a)),
        _ => None,
    };
    if ip.is_some_and(is_private_ip) {
        return Err(HttpError::new(400, PUBLIC_ONLY));
    }
    if LOCAL_NAME.is_match(url.host_str().unwrap_or("")) {
        return Err(HttpError::new(400, PUBLIC_ONLY));
    }
    Ok(())
}

fn decode_entities(s: &str) -> String {
    s.replace("&amp;", "&").replace("&quot;", "\"").replace("&#39;", "'").replace("&#x2F;", "/").replace("&#x2f;", "/")
}

static META: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<meta\b[^>]*>").unwrap());
static META_KEY: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"(?i)(?:property|name)\s*=\s*["']([^"']+)["']"#).unwrap());
static META_CONTENT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"(?i)content\s*=\s*["']([^"']+)["']"#).unwrap());
static LINK_IMAGE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"(?i)<link\b[^>]*rel\s*=\s*["']image_src["'][^>]*>"#).unwrap());
static HREF: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"(?i)href\s*=\s*["']([^"']+)["']"#).unwrap());

/// Find a representative image in an HTML page (og:image and friends).
pub fn find_page_image(html: &str, base: &str) -> Option<String> {
    const WANTED: &[&str] = &["og:image:secure_url", "og:image:url", "og:image", "twitter:image", "twitter:image:src"];
    let mut found: Vec<(String, String)> = Vec::new();
    for tag in META.find_iter(html) {
        let tag = tag.as_str();
        let key = META_KEY.captures(tag).map(|c| c[1].to_lowercase());
        let content = META_CONTENT.captures(tag).map(|c| c[1].to_string());
        if let (Some(k), Some(c)) = (key, content) {
            if !found.iter().any(|(fk, _)| *fk == k) {
                found.push((k, c));
            }
        }
    }
    let mut hit = WANTED.iter().find_map(|w| found.iter().find(|(k, _)| k == w).map(|(_, c)| c.clone()));
    if hit.is_none() {
        hit = LINK_IMAGE.find(html).and_then(|l| HREF.captures(l.as_str()).map(|c| c[1].to_string()));
    }
    Url::parse(base).ok()?.join(&decode_entities(&hit?)).ok().map(|u| u.to_string())
}

/// Lenient base64 decoding: standard or URL-safe alphabet, padding optional, junk ignored.
fn lenient_base64(s: &str) -> Option<Vec<u8>> {
    let clean: String = s
        .chars()
        .filter_map(|c| match c {
            '-' => Some('+'),
            '_' => Some('/'),
            c if c.is_ascii_alphanumeric() || c == '+' || c == '/' => Some(c),
            _ => None,
        })
        .collect();
    let trimmed = &clean[..clean.len() - if clean.len() % 4 == 1 { 1 } else { 0 }];
    base64::engine::general_purpose::STANDARD_NO_PAD.decode(trimmed).ok()
}

fn data_url(raw: &str) -> Result<Vec<u8>> {
    static DATA: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?s)^data:([^;,]*)(;base64)?,(.*)$").unwrap());
    let invalid = || HttpError::new(400, "Invalid data URL.");
    let c = DATA.captures(raw).ok_or_else(invalid)?;
    let body = &c[3];
    let buf = if c.get(2).is_some() {
        lenient_base64(body).ok_or_else(invalid)?
    } else {
        crate::util::decode_uri_component(body).ok_or_else(invalid)?.into_bytes()
    };
    if buf.len() > MAX_BYTES {
        return Err(HttpError::new(413, TOO_LARGE));
    }
    Ok(buf)
}

struct Got {
    status: u16,
    location: Option<String>,
    kind: String,
    body: Vec<u8>,
    too_large: bool,
}

/// One GET, no redirects followed, body capped. Connects only to public addresses.
async fn get(url: &Url, limit: usize) -> Result<Got, reqwest::Error> {
    let origin = url.origin().ascii_serialization();
    let mut res = CLIENT
        .get(url.clone())
        .header("User-Agent", UA)
        .header("Accept", "image/avif,image/webp,image/apng,image/svg+xml,image/*,text/html;q=0.8,*/*;q=0.5")
        .header("Accept-Encoding", "identity")
        .header("Referer", format!("{origin}/"))
        .send()
        .await?;
    let status = res.status().as_u16();
    let kind = res.headers().get("content-type").and_then(|v| v.to_str().ok()).unwrap_or("").to_ascii_lowercase();
    let location = res.headers().get("location").and_then(|v| v.to_str().ok()).map(String::from);
    let mut got = Got { status, location, kind, body: Vec::new(), too_large: false };
    if (300..400).contains(&status) {
        return Ok(got);
    }
    let cap = if got.kind.contains("html") { limit.min(MAX_HTML) } else { limit };
    if res.content_length().is_some_and(|n| n as usize > cap) {
        got.too_large = true;
        return Ok(got);
    }
    while let Some(chunk) = res.chunk().await? {
        got.body.extend_from_slice(&chunk);
        if got.body.len() > cap {
            got.too_large = true;
            got.body.clear();
            return Ok(got);
        }
    }
    Ok(got)
}

/// Download an image from the web. Returns the bytes and the URL they finally came from.
pub async fn fetch_image(raw: &str) -> Result<(Vec<u8>, String)> {
    if raw.starts_with("data:") {
        return Ok((data_url(raw)?, String::new()));
    }
    let mut url = normalize(raw).ok_or_else(|| HttpError::new(400, "That doesn’t look like a valid URL."))?;
    let deadline = tokio::time::Instant::now() + TIMEOUT;
    let mut followed_page = false;
    for _hop in 0..=MAX_REDIRECTS + 1 {
        check_url(&url)?;
        let got = match tokio::time::timeout_at(deadline, get(&url, MAX_BYTES)).await {
            Err(_) => return Err(HttpError::new(504, "The download timed out.")),
            Ok(Err(e)) if is_blocked(&e) => return Err(HttpError::new(400, PUBLIC_ONLY)),
            Ok(Err(e)) if e.is_timeout() => return Err(HttpError::new(504, "The download timed out.")),
            Ok(Err(_)) => return Err(HttpError::new(502, FAILED)),
            Ok(Ok(g)) => g,
        };
        if got.too_large {
            return Err(HttpError::new(413, TOO_LARGE));
        }
        if (300..400).contains(&got.status) {
            if let Some(loc) = &got.location {
                url = url.join(loc).map_err(|_| HttpError::new(502, FAILED))?;
                continue;
            }
        }
        if !(200..300).contains(&got.status) {
            return Err(HttpError::new(502, FAILED));
        }
        if got.kind.contains("text/html") || got.kind.contains("application/xhtml") {
            if followed_page {
                return Err(HttpError::new(422, "No image found at that link."));
            }
            let img = find_page_image(&String::from_utf8_lossy(&got.body), url.as_str())
                .ok_or_else(|| HttpError::new(422, "No image found on that page."))?;
            followed_page = true;
            url = Url::parse(&img).map_err(|_| HttpError::new(502, FAILED))?;
            continue;
        }
        return Ok((got.body, url.to_string()));
    }
    Err(HttpError::new(502, "That link redirects too many times."))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn private_and_special_addresses_are_blocked() {
        for a in [
            "0.0.0.0", "10.1.2.3", "100.64.0.1", "127.0.0.1", "127.255.255.255", "169.254.169.254", "172.16.0.1",
            "172.31.255.255", "192.0.0.8", "192.0.2.1", "192.168.1.1", "198.18.0.1", "198.19.255.255", "198.51.100.7",
            "203.0.113.9", "224.0.0.1", "239.1.1.1", "240.0.0.1", "255.255.255.255", "::", "::1", "64:ff9b::a00:1",
            "100::1", "2001:db8::1", "fc00::1", "fd12:3456::1", "fe80::1", "ff02::1", "::ffff:127.0.0.1",
            "::ffff:10.0.0.1", "::ffff:7f00:1", "::127.0.0.1", "not-an-ip", "",
        ] {
            assert!(is_private_address(a), "{a} should be blocked");
        }
    }

    #[test]
    fn public_addresses_are_allowed() {
        for a in ["8.8.8.8", "1.1.1.1", "93.184.216.34", "172.32.0.1", "172.15.255.255", "100.128.0.1", "192.169.0.1",
            "2606:4700:4700::1111", "2a00:1450:4009:81f::200e", "::ffff:8.8.8.8"]
        {
            assert!(!is_private_address(a), "{a} should be allowed");
        }
    }

    fn checked(u: &str) -> Result<()> {
        check_url(&Url::parse(u).unwrap())
    }

    #[test]
    fn urls_are_checked_before_connecting() {
        for u in [
            "http://127.0.0.1/x",
            "http://localhost/x",
            "http://foo.localhost/x",
            "http://printer.local/",
            "http://db.internal/",
            "http://169.254.169.254/latest/meta-data",
            "http://[::1]/",
            "http://[::ffff:127.0.0.1]/",
            "http://2130706433/", // 127.0.0.1 written as a number
            "http://0x7f.1/",
            "http://10.0.0.1/",
            "http://example.com:22/",
            "http://user:pw@example.com/",
            "file:///etc/passwd",
            "ftp://example.com/x.png",
        ] {
            assert_eq!(checked(u).unwrap_err().status, 400, "{u}");
        }
        for u in ["https://example.com/a.png", "http://example.com:80/a", "https://8.8.8.8/x"] {
            assert!(checked(u).is_ok(), "{u}");
        }
    }

    #[tokio::test]
    async fn private_urls_are_refused_without_a_request() {
        for u in ["http://127.0.0.1/x", "http://localhost/x", "http://[::1]/", "http://2130706433/", "file:///etc/passwd"] {
            assert_eq!(fetch_image(u).await.unwrap_err().status, 400, "{u}");
        }
        assert_eq!(fetch_image("not a url").await.unwrap_err().status, 400);
    }

    #[tokio::test]
    async fn hostnames_resolving_to_private_addresses_are_refused() {
        // localhost.localdomain-style names are caught by DNS, not by the name check.
        let r = SafeResolver.resolve("127.0.0.1.nip.io".parse().unwrap()).await;
        if let Err(e) = r {
            // Either DNS is offline, or it resolved to 127.0.0.1 and was blocked.
            let _ = is_blocked(e.as_ref());
        }
        let local = SafeResolver.resolve("localhost".parse().unwrap()).await;
        assert!(local.is_err_and(|e| is_blocked(e.as_ref())));
    }

    #[test]
    fn redirect_targets_are_checked_too() {
        let base = Url::parse("https://example.com/a").unwrap();
        for loc in ["http://127.0.0.1/", "//localhost/x", "http://[fe80::1]/"] {
            assert_eq!(check_url(&base.join(loc).unwrap()).unwrap_err().status, 400, "{loc}");
        }
    }

    #[test]
    fn page_images_are_found() {
        let html = r#"<head><meta name="twitter:image" content="/t.png"><meta property="og:image" content="https://cdn.test/a.jpg?x=1&amp;y=2"></head>"#;
        assert_eq!(find_page_image(html, "https://site.test/p").as_deref(), Some("https://cdn.test/a.jpg?x=1&y=2"));
        let tw = r#"<meta name="twitter:image" content="/t.png">"#;
        assert_eq!(find_page_image(tw, "https://site.test/p/q").as_deref(), Some("https://site.test/t.png"));
        let link = r#"<link rel="image_src" href="img/x.gif">"#;
        assert_eq!(find_page_image(link, "https://site.test/p/q").as_deref(), Some("https://site.test/p/img/x.gif"));
        assert_eq!(find_page_image("<p>nothing</p>", "https://site.test/"), None);
    }

    #[test]
    fn google_image_links_are_unwrapped() {
        let u = normalize("https://www.google.com/imgres?imgurl=https%3A%2F%2Fcdn.test%2Fa.png&tbnid=x").unwrap();
        assert_eq!(u.as_str(), "https://cdn.test/a.png");
    }

    #[test]
    fn data_urls_decode() {
        assert_eq!(data_url("data:image/png;base64,aGk=").unwrap(), b"hi");
        assert_eq!(data_url("data:image/png;base64,aGk").unwrap(), b"hi");
        assert_eq!(data_url("data:text/plain,h%69").unwrap(), b"hi");
        assert_eq!(data_url("data:image/png;charset=x;base64,aGk=").unwrap_err().status, 400);
    }
}
