//! Signs an update bundle the way the in-app updater checks it (ffi/src/lib.rs `verify`):
//! a minisign signature, base64-encoded, whose trusted comment names the version.
//!
//!   crunch-sign <file> <version>     writes <file>.sig
//!
//! The key is the updater's private key: base64 of a minisign secret key, as in
//! ~/.tauri/crunch-updater.key (or CRUNCH_SIGNING_KEY), unlocked with
//! CRUNCH_SIGNING_KEY_PASSWORD (empty when unset). Never commit the key.

use base64::Engine;
use std::io::Cursor;

const B64: base64::engine::GeneralPurpose = base64::engine::general_purpose::STANDARD;

/// The signature file's contents for `data`, signed for `version`.
pub fn sign(data: &[u8], file_name: &str, version: &str, key_b64: &str, password: &str) -> Result<String, String> {
    let key_text = String::from_utf8(B64.decode(key_b64.trim()).map_err(|e| format!("key: {e}"))?).map_err(|e| format!("key: {e}"))?;
    let sk = unlock(&key_text, password)?;
    let stamp = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let trusted = format!("timestamp:{stamp}\tfile:{file_name}\tversion:{version}");
    let sig = minisign::sign(None, &sk, Cursor::new(data), Some(&trusted), Some("signature from crunch-sign"))
        .map_err(|e| format!("sign: {e}"))?;
    Ok(B64.encode(sig.to_string()))
}

/// The secret key from its minisign box. minisign 0.7.9 treats an empty password as "not
/// encrypted", but keys made by `tauri signer generate` with no password are still encrypted
/// (with the empty password), so that case is decrypted here; minisign then checks the result.
fn unlock(key_text: &str, password: &str) -> Result<minisign::SecretKey, String> {
    let open = |text: &str, pw: &str| minisign::SecretKeyBox::from_string(text).and_then(|b| b.into_secret_key(Some(pw.to_string())));
    if !password.is_empty() {
        return open(key_text, password).map_err(|e| format!("key: {e}"));
    }
    if let Ok(sk) = open(key_text, "") {
        return Ok(sk);
    }
    let mut lines = key_text.lines();
    let (Some(comment), Some(encoded)) = (lines.next(), lines.next()) else { return Err("key: not a minisign secret key".into()) };
    let mut raw = B64.decode(encoded.trim()).map_err(|e| format!("key: {e}"))?;
    // sig_alg 2, kdf_alg 2, chk_alg 2, salt 32, opslimit 8, memlimit 8, then keynum 8, sk 64, chk 32.
    if raw.len() != 158 || &raw[2..4] != b"Sc" {
        return Err("key: wrong password for that key".into());
    }
    let le = |b: &[u8]| u64::from_le_bytes(b.try_into().unwrap());
    let params = scrypt_params(le(&raw[46..54]) as usize, le(&raw[38..46]))?;
    let mut stream = [0u8; 104];
    scrypt::scrypt(b"", &raw[6..38], &params, &mut stream).map_err(|e| format!("key: {e}"))?;
    for (b, s) in raw[54..].iter_mut().zip(stream) {
        *b ^= s;
    }
    open(&format!("{comment}\n{}\n", B64.encode(&raw)), "").map_err(|_| "key: wrong password for that key (set CRUNCH_SIGNING_KEY_PASSWORD)".into())
}

/// libsodium's scrypt parameters from opslimit and memlimit, as minisign derives them.
fn scrypt_params(memlimit: usize, opslimit: u64) -> Result<scrypt::Params, String> {
    let opslimit = opslimit.max(32768);
    let r = 8u32;
    let mut n_log2 = 1u8;
    let p;
    if opslimit < (memlimit / 32) as u64 {
        p = 1;
        let maxn = opslimit / (u64::from(r) * 4);
        while n_log2 < 63 && 1u64 << n_log2 <= maxn / 2 {
            n_log2 += 1;
        }
    } else {
        let maxn = memlimit as u64 / (u64::from(r) * 128);
        while n_log2 < 63 && 1u64 << n_log2 <= maxn / 2 {
            n_log2 += 1;
        }
        p = (((opslimit / 4) / (1u64 << n_log2)) as u32).min(0x3fff_ffff) / r;
    }
    if n_log2 > 20 || memlimit > 1_073_741_824 {
        return Err("key: scrypt parameters too high".into());
    }
    scrypt::Params::new(n_log2, r, p, scrypt::Params::RECOMMENDED_LEN).map_err(|e| format!("key: {e}"))
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [file, version] = args.as_slice() else {
        eprintln!("usage: crunch-sign <file> <version>");
        std::process::exit(2);
    };
    let fail = |m: String| -> ! {
        eprintln!("crunch-sign: {m}");
        std::process::exit(1);
    };
    let key = std::env::var("CRUNCH_SIGNING_KEY").ok().filter(|k| !k.trim().is_empty()).unwrap_or_else(|| {
        let path = std::env::var("HOME").map(|h| format!("{h}/.tauri/crunch-updater.key")).unwrap_or_default();
        std::fs::read_to_string(&path).unwrap_or_else(|e| fail(format!("no signing key ({path}: {e})")))
    });
    let password = std::env::var("CRUNCH_SIGNING_KEY_PASSWORD").unwrap_or_default();
    let data = std::fs::read(file).unwrap_or_else(|e| fail(format!("{file}: {e}")));
    let name = std::path::Path::new(file).file_name().and_then(|n| n.to_str()).unwrap_or("bundle");
    let sig = sign(&data, name, version, &key, &password).unwrap_or_else(|e| fail(e));
    std::fs::write(format!("{file}.sig"), sig).unwrap_or_else(|e| fail(format!("{file}.sig: {e}")));
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A signature from this tool passes the app's own check (the same steps as ffi `verify`).
    #[test]
    fn signatures_pass_the_updaters_check() {
        let kp = minisign::KeyPair::generate_encrypted_keypair(Some("pw".into())).unwrap();
        let key_b64 = B64.encode(kp.sk.to_box(None).unwrap().to_string());
        let pk_b64 = B64.encode(kp.pk.to_box().unwrap().to_string());
        let data = b"bundle bytes".to_vec();
        let sig_b64 = sign(&data, "Crunch.app.tar.gz", "1.0.0", &key_b64, "pw").unwrap();

        let text = |b: &str| String::from_utf8(B64.decode(b).unwrap()).unwrap();
        let pk = minisign_verify::PublicKey::decode(&text(&pk_b64)).unwrap();
        let sig = minisign_verify::Signature::decode(&text(&sig_b64)).unwrap();
        pk.verify(&data, &sig, true).unwrap();
        assert!(sig.trusted_comment().split('\t').any(|kv| kv == "version:1.0.0"));
        assert!(pk.verify(b"tampered", &sig, true).is_err());
        assert!(sign(&data, "x", "1.0.0", &key_b64, "wrong").is_err());
        assert!(sign(&data, "x", "1.0.0", &key_b64, "").is_err());
    }
}
