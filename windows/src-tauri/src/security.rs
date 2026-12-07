//! Security primitives matching `BridgeSecurity.swift` & `PairingClaimV3.swift` byte-for-byte:
//! - HMAC-SHA256 request signing & replay rejection (±30s skew)
//! - Constant-time equality
//! - Sliding-window per-IP rate limiter (10 failures / 60s -> 429)
//! - Server-enforced approval channel policy
//! - Pairing v3: X25519 + HKDF-SHA256 ("earshot-pair-v3") + AES-256-GCM
//! - Windows DPAPI encrypted local secret storage

use crate::models::{ApprovalResolution, RiskTier};
use aes_gcm::{
    aead::{Aead, KeyInit},
    Aes256Gcm, Nonce,
};
use base64::{engine::general_purpose::STANDARD as B64, engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use chrono::{DateTime, Duration, Utc};
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use rand::RngCore;
use serde::{Deserialize, Serialize};
use sha2::Sha256;
use std::collections::HashMap;
use std::net::IpAddr;
use std::path::Path;
use x25519_dalek::{PublicKey, StaticSecret};

type HmacSha256 = Hmac<Sha256>;

pub const HKDF_INFO: &[u8] = b"earshot-pair-v3";

/// Computes lowercase hex `HMAC-SHA256(key, METHOD + path + timestamp + [channel] + body)`.
pub fn hmac_signature_hex(
    key: &str,
    method: &str,
    path: &str,
    timestamp: &str,
    body: &[u8],
    channel: Option<&str>,
) -> String {
    let mut mac = <HmacSha256 as Mac>::new_from_slice(key.as_bytes()).expect("HMAC accepts any key size");
    mac.update(method.to_uppercase().as_bytes());
    mac.update(path.as_bytes());
    mac.update(timestamp.as_bytes());
    if let Some(ch) = channel {
        let trimmed = ch.trim().to_lowercase();
        if !trimmed.is_empty() {
            mac.update(trimmed.as_bytes());
        }
    }
    mac.update(body);
    hex::encode(mac.finalize().into_bytes())
}

pub fn constant_time_equals(a: &str, b: &str) -> bool {
    let ab = a.as_bytes();
    let bb = b.as_bytes();
    if ab.len() != bb.len() {
        return false;
    }
    let mut diff: u8 = 0;
    for (x, y) in ab.iter().zip(bb.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

pub fn is_loopback_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => v4.is_loopback(),
        IpAddr::V6(v6) => v6.is_loopback() || v6.to_ipv4_mapped().map(|v4| v4.is_loopback()).unwrap_or(false),
    }
}

pub fn is_private_lan_ip(ip: IpAddr) -> bool {
    if is_loopback_ip(ip) {
        return true;
    }
    match ip {
        IpAddr::V4(v4) => {
            let [a, b, _, _] = v4.octets();
            a == 10 || (a == 172 && (16..=31).contains(&b)) || (a == 192 && b == 168) || (a == 100 && (64..=127).contains(&b))
        }
        IpAddr::V6(v6) => {
            if let Some(v4) = v6.to_ipv4_mapped() {
                return is_private_lan_ip(IpAddr::V4(v4));
            }
            (v6.segments()[0] & 0xfe00) == 0xfc00 || (v6.segments()[0] & 0xffc0) == 0xfe80
        }
    }
}

/// Sliding-window failed-authentication rate limiter (10 failures / 60s -> 429).
pub struct AuthRateLimiter {
    max_failures: usize,
    window: Duration,
    failures_by_ip: HashMap<String, Vec<DateTime<Utc>>>,
}

impl AuthRateLimiter {
    pub fn new(max_failures: usize, window_seconds: i64) -> Self {
        Self {
            max_failures,
            window: Duration::seconds(window_seconds),
            failures_by_ip: HashMap::new(),
        }
    }

    pub fn is_rate_limited(&mut self, ip: &str, now: DateTime<Utc>) -> bool {
        self.prune(ip, now);
        self.failures_by_ip.get(ip).map(|v| v.len()).unwrap_or(0) >= self.max_failures
    }

    pub fn record_failure(&mut self, ip: &str, now: DateTime<Utc>) -> bool {
        self.prune(ip, now);
        let entry = self.failures_by_ip.entry(ip.to_string()).or_default();
        entry.push(now);
        entry.len() >= self.max_failures
    }

    pub fn reset(&mut self, ip: &str) {
        self.failures_by_ip.remove(ip);
    }

    fn prune(&mut self, ip: &str, now: DateTime<Utc>) {
        let cutoff = now - self.window;
        if let Some(list) = self.failures_by_ip.get_mut(ip) {
            list.retain(|ts| *ts >= cutoff);
            if list.is_empty() {
                self.failures_by_ip.remove(ip);
            }
        }
    }
}

/// Validates per-request HMAC-SHA256 signatures with ±30s freshness and replay rejection.
pub struct HmacAuthValidator {
    max_skew_seconds: f64,
    seen_signatures: HashMap<String, DateTime<Utc>>,
}

impl HmacAuthValidator {
    pub fn new(max_skew_seconds: f64) -> Self {
        Self {
            max_skew_seconds,
            seen_signatures: HashMap::new(),
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub fn verify(
        &mut self,
        key: &str,
        method: &str,
        path: &str,
        timestamp_header: Option<&str>,
        signature_header: Option<&str>,
        body: &[u8],
        channel_header: Option<&str>,
        now: DateTime<Utc>,
    ) -> bool {
        let Some(ts_str) = timestamp_header.map(|s| s.trim()).filter(|s| !s.is_empty()) else {
            return false;
        };
        let Some(sig) = signature_header.map(|s| s.trim().to_lowercase()).filter(|s| !s.is_empty()) else {
            return false;
        };
        let Ok(ts_val) = ts_str.parse::<f64>() else {
            return false;
        };
        let now_secs = now.timestamp() as f64 + (now.timestamp_subsec_nanos() as f64 / 1e9);
        if (now_secs - ts_val).abs() > self.max_skew_seconds {
            return false;
        }

        let cutoff = now - Duration::seconds((self.max_skew_seconds * 2.0) as i64);
        self.seen_signatures.retain(|_, seen_at| *seen_at >= cutoff);
        if self.seen_signatures.contains_key(&sig) {
            return false;
        }

        let expected = hmac_signature_hex(key, method, path, ts_str, body, channel_header);
        if !constant_time_equals(&sig, &expected) {
            return false;
        }
        self.seen_signatures.insert(sig, now);
        true
    }
}

/// Server-enforced approval channel policy: Elevated/Critical can NEVER be approved off-screen/ambient.
pub fn is_channel_decision_allowed(channel: &str, resolution: ApprovalResolution, risk: RiskTier) -> bool {
    if resolution == ApprovalResolution::Deny {
        return true; // Deny is ALWAYS allowed from any authenticated surface
    }
    match channel.trim().to_lowercase().as_str() {
        "mac" | "desktop" | "windows" => true,
        "app" | "phone" | "web" => !matches!(risk, RiskTier::Critical),
        "voice" => risk.allows_voice_approval(),
        "pinch" | "buds" | "shortcut" => risk.allows_pinch_approval(),
        _ => matches!(risk, RiskTier::Safe),
    }
}

// ---- Pairing v3 (X25519 + HKDF-SHA256 + AES-256-GCM) ----

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PairingClaimSecretPayload {
    pub device_id: String,
    pub device_key_base64: String,
    pub mac_name: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PairingClaimEncryptedResponse {
    pub ok: bool,
    pub mac_ephemeral_pub_key_base64: String,
    pub encrypted_payload_base64: String,
}

pub fn generate_one_time_token() -> String {
    let mut bytes = [0u8; 16];
    rand::thread_rng().fill_bytes(&mut bytes);
    URL_SAFE_NO_PAD.encode(bytes)
}

pub fn generate_random_secret_b64() -> String {
    let mut bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut bytes);
    B64.encode(bytes)
}

pub fn one_time_pairing_url(token: &str, host: &str, port: u16) -> String {
    format!("http://{host}:{port}/mobile#t={token}&h={host}&p={port}&v=3")
}

fn derive_wrap_key(shared_secret: &[u8; 32], token: &str) -> [u8; 32] {
    let hk = Hkdf::<Sha256>::new(Some(token.as_bytes()), shared_secret);
    let mut okm = [0u8; 32];
    hk.expand(HKDF_INFO, &mut okm).expect("32-byte HKDF output");
    okm
}

pub fn encrypt_claim_response(
    payload: &PairingClaimSecretPayload,
    phone_ephemeral_pub_b64: &str,
    token: &str,
) -> Result<PairingClaimEncryptedResponse, String> {
    let phone_pub_bytes = B64
        .decode(phone_ephemeral_pub_b64.trim())
        .map_err(|_| "Invalid base64 phone public key".to_string())?;
    if phone_pub_bytes.len() != 32 {
        return Err("Invalid X25519 public key length".to_string());
    }
    let mut phone_pub_arr = [0u8; 32];
    phone_pub_arr.copy_from_slice(&phone_pub_bytes);
    let phone_pub = PublicKey::from(phone_pub_arr);

    let mut secret_bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut secret_bytes);
    let host_priv = StaticSecret::from(secret_bytes);
    let host_pub = PublicKey::from(&host_priv);
    let shared = host_priv.diffie_hellman(&phone_pub);

    let wrap_key = derive_wrap_key(shared.as_bytes(), token);
    let cipher = Aes256Gcm::new_from_slice(&wrap_key).map_err(|_| "AES-GCM init failed".to_string())?;

    let mut nonce_bytes = [0u8; 12];
    rand::thread_rng().fill_bytes(&mut nonce_bytes);
    let nonce = Nonce::from_slice(&nonce_bytes);

    let plaintext = serde_json::to_vec(payload).map_err(|e| e.to_string())?;
    let ciphertext_and_tag = cipher
        .encrypt(nonce, plaintext.as_ref())
        .map_err(|_| "AES-GCM seal failed".to_string())?;

    // CryptoKit combined format: 12-byte nonce || ciphertext || 16-byte tag
    let mut combined = Vec::with_capacity(12 + ciphertext_and_tag.len());
    combined.extend_from_slice(&nonce_bytes);
    combined.extend_from_slice(&ciphertext_and_tag);

    Ok(PairingClaimEncryptedResponse {
        ok: true,
        mac_ephemeral_pub_key_base64: B64.encode(host_pub.as_bytes()),
        encrypted_payload_base64: B64.encode(combined),
    })
}

// ---- Windows DPAPI Secret Persistence ----

/// Saves secret bytes encrypted with Windows DPAPI (`CryptProtectData`, current user scope).
/// Falls back to plain file on non-Windows hosts (for unit tests).
pub fn save_protected_file(path: &Path, plaintext: &[u8]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let data_to_write = protect_bytes(plaintext)?;
    std::fs::write(path, data_to_write).map_err(|e| e.to_string())
}

pub fn load_protected_file(path: &Path) -> Result<Vec<u8>, String> {
    let raw = std::fs::read(path).map_err(|e| e.to_string())?;
    unprotect_bytes(&raw)
}

#[cfg(target_os = "windows")]
fn protect_bytes(plaintext: &[u8]) -> Result<Vec<u8>, String> {
    use windows::Win32::Foundation::LocalFree;
    use windows::Win32::Security::Cryptography::{CryptProtectData, CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN};

    let input = CRYPT_INTEGER_BLOB {
        cbData: plaintext.len() as u32,
        pbData: plaintext.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB::default();
    unsafe {
        CryptProtectData(
            &input,
            None,
            None,
            None,
            None,
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut output,
        )
        .map_err(|e| format!("DPAPI CryptProtectData failed: {e}"))?;
        let slice = std::slice::from_raw_parts(output.pbData, output.cbData as usize);
        let result = slice.to_vec();
        let _ = LocalFree(windows::Win32::Foundation::HLOCAL(output.pbData as *mut _));
        Ok(result)
    }
}

#[cfg(target_os = "windows")]
fn unprotect_bytes(ciphertext: &[u8]) -> Result<Vec<u8>, String> {
    use windows::Win32::Foundation::LocalFree;
    use windows::Win32::Security::Cryptography::{CryptUnprotectData, CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN};

    let input = CRYPT_INTEGER_BLOB {
        cbData: ciphertext.len() as u32,
        pbData: ciphertext.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB::default();
    unsafe {
        CryptUnprotectData(
            &input,
            None,
            None,
            None,
            None,
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut output,
        )
        .map_err(|e| format!("DPAPI CryptUnprotectData failed: {e}"))?;
        let slice = std::slice::from_raw_parts(output.pbData, output.cbData as usize);
        let result = slice.to_vec();
        let _ = LocalFree(windows::Win32::Foundation::HLOCAL(output.pbData as *mut _));
        Ok(result)
    }
}

#[cfg(not(target_os = "windows"))]
fn protect_bytes(plaintext: &[u8]) -> Result<Vec<u8>, String> {
    Ok(plaintext.to_vec())
}

#[cfg(not(target_os = "windows"))]
fn unprotect_bytes(ciphertext: &[u8]) -> Result<Vec<u8>, String> {
    Ok(ciphertext.to_vec())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hmac_verify_and_replay_rejection() {
        let mut validator = HmacAuthValidator::new(30.0);
        let now = Utc::now();
        let ts = now.timestamp().to_string();
        let sig = hmac_signature_hex("secret-key", "POST", "/v1/state", &ts, b"{}", Some("web"));

        assert!(validator.verify("secret-key", "POST", "/v1/state", Some(&ts), Some(&sig), b"{}", Some("web"), now));
        // Replay must fail
        assert!(!validator.verify("secret-key", "POST", "/v1/state", Some(&ts), Some(&sig), b"{}", Some("web"), now));
        // Wrong key must fail
        assert!(!validator.verify("wrong-key", "POST", "/v1/state", Some(&ts), Some(&sig), b"{}", Some("web"), now));
    }

    #[test]
    fn pairing_v3_x25519_hkdf_aes_gcm_roundtrip() {
        let mut phone_priv_bytes = [0u8; 32];
        rand::thread_rng().fill_bytes(&mut phone_priv_bytes);
        let phone_priv = StaticSecret::from(phone_priv_bytes);
        let phone_pub = PublicKey::from(&phone_priv);
        let token = generate_one_time_token();

        let payload = PairingClaimSecretPayload {
            device_id: "dev-123".to_string(),
            device_key_base64: generate_random_secret_b64(),
            mac_name: "DESKTOP-WIN11".to_string(),
        };

        let enc = encrypt_claim_response(&payload, &B64.encode(phone_pub.as_bytes()), &token).unwrap();
        assert!(enc.ok);

        // Phone side decrypt
        let host_pub_bytes = B64.decode(&enc.mac_ephemeral_pub_key_base64).unwrap();
        let mut host_pub_arr = [0u8; 32];
        host_pub_arr.copy_from_slice(&host_pub_bytes);
        let shared = phone_priv.diffie_hellman(&PublicKey::from(host_pub_arr));
        let wrap_key = derive_wrap_key(shared.as_bytes(), &token);

        let combined = B64.decode(&enc.encrypted_payload_base64).unwrap();
        let cipher = Aes256Gcm::new_from_slice(&wrap_key).unwrap();
        let pt = cipher.decrypt(Nonce::from_slice(&combined[..12]), &combined[12..]).unwrap();
        let decoded: PairingClaimSecretPayload = serde_json::from_slice(&pt).unwrap();
        assert_eq!(decoded.device_id, "dev-123");
        assert_eq!(decoded.mac_name, "DESKTOP-WIN11");
    }

    #[test]
    fn rate_limiter_blocks_at_10_failures() {
        let mut rl = AuthRateLimiter::new(10, 60);
        let now = Utc::now();
        for _ in 0..9 {
            assert!(!rl.record_failure("192.168.1.50", now));
        }
        assert!(rl.record_failure("192.168.1.50", now));
        assert!(rl.is_rate_limited("192.168.1.50", now));
        rl.reset("192.168.1.50");
        assert!(!rl.is_rate_limited("192.168.1.50", now));
    }
}
