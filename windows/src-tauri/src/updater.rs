//! Native Ed25519-signed release updater matching `AppUpdater.swift`.
//! Beta channel always compares both `release-beta.json` and `release.json` and picks whichever is newer.

use crate::brand::{ALLOWED_DOWNLOAD_HOSTS, PINNED_UPDATE_PUBKEY_B64, UPDATE_BASE_URLS, VERSION};
use crate::models::UpdateInfoPayload;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use serde::Deserialize;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SignedReleaseManifest {
    pub version: String,
    #[serde(default)]
    pub win_version: Option<String>,
    pub date: String,
    pub public: bool,
    #[serde(default)]
    pub win_zip_url: Option<String>,
    #[serde(default)]
    pub win_sha256: Option<String>,
    #[serde(default)]
    pub notes: Option<Vec<String>>,
    #[serde(default)]
    pub changelog_url: Option<String>,
}

impl SignedReleaseManifest {
    pub fn effective_win_version(&self) -> &str {
        self.win_version.as_deref().unwrap_or(&self.version)
    }
}

pub fn verify_ed25519_signature(manifest_bytes: &[u8], sig_b64: &str, pubkey_b64: &str) -> bool {
    let Ok(pub_bytes) = B64.decode(pubkey_b64.trim()) else {
        return false;
    };
    let Ok(sig_bytes) = B64.decode(sig_b64.trim()) else {
        return false;
    };
    let Ok(pub_arr): Result<[u8; 32], _> = pub_bytes.try_into() else {
        return false;
    };
    let Ok(sig_arr): Result<[u8; 64], _> = sig_bytes.try_into() else {
        return false;
    };
    let Ok(vk) = VerifyingKey::from_bytes(&pub_arr) else {
        return false;
    };
    let sig = Signature::from_bytes(&sig_arr);
    vk.verify(manifest_bytes, &sig).is_ok()
}

pub fn is_semver_greater(candidate: &str, current: &str) -> bool {
    let parse = |s: &str| -> Vec<u64> {
        s.trim()
            .trim_start_matches('v')
            .split('-')
            .next()
            .unwrap_or("")
            .split('.')
            .map(|p| p.parse::<u64>().unwrap_or(0))
            .collect()
    };
    let a = parse(candidate);
    let b = parse(current);
    let len = a.len().max(b.len());
    for i in 0..len {
        let av = *a.get(i).unwrap_or(&0);
        let bv = *b.get(i).unwrap_or(&0);
        if av != bv {
            return av > bv;
        }
    }
    false
}

pub fn is_allowed_download_url(raw: &str) -> bool {
    if !raw.starts_with("https://") {
        return false;
    }
    let rest = &raw["https://".len()..];
    let host = rest.split('/').next().unwrap_or("").to_lowercase();
    ALLOWED_DOWNLOAD_HOSTS.iter().any(|h| *h == host)
}

async fn fetch_verified(client: &reqwest::Client, file: &str) -> Option<SignedReleaseManifest> {
    for base in UPDATE_BASE_URLS {
        let m_url = format!("{base}/{file}");
        let s_url = format!("{base}/{file}.sig");
        let Ok(m_resp) = client.get(&m_url).send().await else { continue };
        if !m_resp.status().is_success() { continue; }
        let Ok(m_bytes) = m_resp.bytes().await else { continue };

        let Ok(s_resp) = client.get(&s_url).send().await else { continue };
        if !s_resp.status().is_success() { continue; }
        let Ok(sig_text) = s_resp.text().await else { continue };

        if !verify_ed25519_signature(&m_bytes, &sig_text, PINNED_UPDATE_PUBKEY_B64) {
            continue;
        }
        if let Ok(manifest) = serde_json::from_slice::<SignedReleaseManifest>(&m_bytes) {
            if manifest.public {
                return Some(manifest);
            }
        }
    }
    None
}

pub async fn check_for_updates(channel: &str) -> Option<UpdateInfoPayload> {
    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(10))
        .user_agent(format!("Earshot-Windows/{VERSION}"))
        .build()
        .ok()?;

    let candidate = if channel == "beta" {
        let (beta, stable) = tokio::join!(
            fetch_verified(&client, "release-beta.json"),
            fetch_verified(&client, "release.json")
        );
        match (beta, stable) {
            (Some(b), Some(s)) => {
                if is_semver_greater(s.effective_win_version(), b.effective_win_version()) { Some(s) } else { Some(b) }
            }
            (Some(b), None) => Some(b),
            (None, Some(s)) => Some(s),
            (None, None) => None,
        }
    } else {
        fetch_verified(&client, "release.json").await
    }?;

    let target_ver = candidate.effective_win_version().to_string();
    if !is_semver_greater(&target_ver, VERSION) {
        return None;
    }
    let dl = candidate.win_zip_url?;
    if !is_allowed_download_url(&dl) {
        return None;
    }
    Some(UpdateInfoPayload {
        version: target_ver,
        date: candidate.date,
        download_url: dl,
        sha256: candidate.win_sha256.unwrap_or_default(),
        notes: candidate.notes.unwrap_or_default(),
        changelog_url: candidate
            .changelog_url
            .unwrap_or_else(|| "https://tryearshot.vercel.app/changelog".to_string()),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn semver_comparison_works() {
        assert!(is_semver_greater("1.2.1", "1.2.0"));
        assert!(is_semver_greater("1.10.0", "1.2.9"));
        assert!(!is_semver_greater("1.2.0", "1.2.0"));
        assert!(!is_semver_greater("1.1.3", "1.2.0"));
    }

    #[test]
    fn host_allowlist_blocks_non_github() {
        assert!(is_allowed_download_url("https://github.com/shivambhotika/earshot/releases/download/v1.2.0/Earshot.zip"));
        assert!(!is_allowed_download_url("http://github.com/shivambhotika/earshot/Earshot.zip"));
        assert!(!is_allowed_download_url("https://evil.example/Earshot.zip"));
    }
}
