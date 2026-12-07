//! Shared thread-safe application state for Earshot on Windows.

use crate::brand::{DEFAULT_PORT, VERSION};
use crate::hooks;
use crate::models::*;
use crate::security::{
    self, AuthRateLimiter, HmacAuthValidator, PairingClaimEncryptedResponse,
    PairingClaimSecretPayload,
};
use crate::win_platform;
use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use tokio::sync::{broadcast, oneshot};
use uuid::Uuid;

#[derive(Debug, Default, Serialize, Deserialize)]
struct PersistedSecrets {
    local_token: String,
    paired_devices: Vec<PairedDeviceRecord>,
}

pub struct InnerState {
    pub local_token: String,
    pub revision: u64,
    pub settings: AppSettings,
    pub presence: PresenceState,
    pub snooze_until: Option<DateTime<Utc>>,
    pub sessions: HashMap<String, AgentSession>,
    pub pending_approvals: Vec<PendingApproval>,
    pub approval_waiters: HashMap<String, oneshot::Sender<ApprovalDecision>>,
    pub next_approval_number: u32,
    pub pending_questions: Vec<PendingQuestion>,
    pub question_waiters: HashMap<String, oneshot::Sender<QuestionAnswer>>,
    pub pairing_tokens: HashMap<String, PairingTokenRecord>,
    pub pending_claims: Vec<PendingPairingClaim>,
    pub claim_waiters: HashMap<String, oneshot::Sender<Result<PairingClaimEncryptedResponse, String>>>,
    pub paired_devices: Vec<PairedDeviceRecord>,
    pub last_paired_device: Option<PairedDeviceInfo>,
    pub inbox_items: Vec<SessionInboxItem>,
    pub buds: BudsBridgeState,
    pub media: MediaNowPlaying,
    pub in_call: bool,
    pub away_receipts: Vec<AwayReceipt>,
    pub available_update: Option<UpdateInfoPayload>,
    pub rate_limiter: AuthRateLimiter,
    pub hmac_validator: HmacAuthValidator,
    pub connected_tools: Vec<String>,
    pub mobile_dir: PathBuf,
}

#[derive(Clone)]
pub struct AppState {
    pub inner: Arc<Mutex<InnerState>>,
    pub rev_tx: broadcast::Sender<u64>,
}

impl AppState {
    pub fn new(mobile_dir: PathBuf) -> Self {
        let data_dir = hooks::data_dir();
        let _ = std::fs::create_dir_all(&data_dir);

        let settings = load_settings(&data_dir.join("settings.json"));
        let secrets = load_or_create_secrets(&data_dir);

        // Mirror local loopback token to `local-token.txt` so `earshot.exe hook` can read it in <1ms.
        let _ = std::fs::write(data_dir.join("local-token.txt"), &secrets.local_token);

        let connected_tools = hooks::detect_installed_tools();
        let (rev_tx, _) = broadcast::channel(64);

        let inner = InnerState {
            local_token: secrets.local_token,
            revision: 1,
            settings,
            presence: PresenceState::AtDesk,
            snooze_until: None,
            sessions: HashMap::new(),
            pending_approvals: Vec::new(),
            approval_waiters: HashMap::new(),
            next_approval_number: 1,
            pending_questions: Vec::new(),
            question_waiters: HashMap::new(),
            pairing_tokens: HashMap::new(),
            pending_claims: Vec::new(),
            claim_waiters: HashMap::new(),
            paired_devices: secrets.paired_devices,
            last_paired_device: None,
            inbox_items: Vec::new(),
            buds: BudsBridgeState::default(),
            media: MediaNowPlaying::default(),
            in_call: false,
            away_receipts: Vec::new(),
            available_update: None,
            rate_limiter: AuthRateLimiter::new(10, 60),
            hmac_validator: HmacAuthValidator::new(30.0),
            connected_tools,
            mobile_dir,
        };

        Self {
            inner: Arc::new(Mutex::new(inner)),
            rev_tx,
        }
    }

    pub fn bump_revision(&self) {
        let rev = {
            let mut st = self.inner.lock().unwrap();
            st.revision += 1;
            st.revision
        };
        let _ = self.rev_tx.send(rev);
    }

    pub fn persist_settings(&self) {
        let settings = self.inner.lock().unwrap().settings.clone();
        let path = hooks::data_dir().join("settings.json");
        if let Ok(json) = serde_json::to_string_pretty(&settings) {
            let _ = std::fs::write(path, json);
        }
    }

    pub fn persist_secrets(&self) {
        let (local_token, paired_devices) = {
            let st = self.inner.lock().unwrap();
            (st.local_token.clone(), st.paired_devices.clone())
        };
        let payload = PersistedSecrets {
            local_token,
            paired_devices,
        };
        if let Ok(bytes) = serde_json::to_vec(&payload) {
            let _ = security::save_protected_file(&hooks::data_dir().join("secrets.dpapi"), &bytes);
        }
    }

    pub fn snapshot(&self) -> AgentBridgeSnapshot {
        let st = self.inner.lock().unwrap();
        let now = Utc::now();
        let snooze_remaining_minutes = st
            .snooze_until
            .and_then(|until| {
                let secs = (until - now).num_seconds();
                if secs > 0 { Some(((secs + 59) / 60) as u32) } else { None }
            })
            .unwrap_or(0);

        let lan_ip = win_platform::local_lan_ip();
        let endpoints = vec![BridgeEndpoint {
            kind: "lan".to_string(),
            url: format!("http://{lan_ip}:{DEFAULT_PORT}"),
            preferred: true,
        }];

        let mut sessions: Vec<AgentSession> = st.sessions.values().cloned().collect();
        sessions.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));

        AgentBridgeSnapshot {
            sessions,
            pending_approvals: st.pending_approvals.clone(),
            pending_questions: st.pending_questions.clone(),
            presence: st.presence,
            last_paired_device: st.last_paired_device.clone(),
            revision: st.revision,
            buds: Some(st.buds.clone()),
            snooze_remaining_minutes,
            endpoints: Some(endpoints),
            network_trust: Some("private-lan".to_string()),
            mac_name: Some(win_platform::machine_name()),
            inbox_items: Some(st.inbox_items.clone()),
            pending_phone_media_command: None,
            web_push_subscribed_count: Some(0),
        }
    }

    pub fn ui_state(&self) -> UiStatePayload {
        let snapshot = self.snapshot();
        let st = self.inner.lock().unwrap();
        let paired_devices = st
            .paired_devices
            .iter()
            .map(|d| PairedDevicePublic {
                id: d.id.clone(),
                name: d.name.clone(),
                platform: d.platform.clone(),
                paired_at: d.paired_at,
                last_seen_at: d.last_seen_at,
            })
            .collect();

        UiStatePayload {
            version: VERSION.to_string(),
            host_name: win_platform::machine_name(),
            lan_ip: win_platform::local_lan_ip(),
            port: DEFAULT_PORT,
            connected_tools: st.connected_tools.clone(),
            settings: st.settings.clone(),
            snapshot,
            pending_claims: st.pending_claims.clone(),
            paired_devices,
            media: st.media.clone(),
            in_call: st.in_call,
            away_receipts: st.away_receipts.clone(),
            available_update: st.available_update.clone(),
        }
    }

    pub fn should_speak(&self) -> bool {
        let st = self.inner.lock().unwrap();
        if st.settings.muted || !st.settings.voice_announcements || st.settings.presentation_mode {
            return false;
        }
        if st.settings.call_auto_silence && st.in_call {
            return false;
        }
        if let Some(until) = st.snooze_until {
            if Utc::now() < until {
                return false;
            }
        }
        true
    }

    /// Creates a 2-minute one-time pairing token and returns `(token, pairing_url, svg_qr)`.
    pub fn create_pairing_qr(&self, replaces_device_id: Option<String>) -> (String, String, String) {
        let token = security::generate_one_time_token();
        let now = Utc::now();
        let rec = PairingTokenRecord {
            token: token.clone(),
            created_at: now,
            expires_at: now + Duration::seconds(120),
            replaces_device_id,
        };
        {
            let mut st = self.inner.lock().unwrap();
            st.pairing_tokens.retain(|_, t| t.expires_at > now);
            st.pairing_tokens.insert(token.clone(), rec);
        }
        let host = win_platform::local_lan_ip();
        let url = security::one_time_pairing_url(&token, &host, DEFAULT_PORT);
        let svg = qrcode::QrCode::new(url.as_bytes())
            .map(|code| {
                code.render::<qrcode::render::svg::Color>()
                    .min_dimensions(180, 180)
                    .dark_color(qrcode::render::svg::Color("#FFFFFF"))
                    .light_color(qrcode::render::svg::Color("#000000"))
                    .quiet_zone(true)
                    .build()
            })
            .unwrap_or_default();
        (token, url, svg)
    }

    /// Resolves a pending pairing claim (Approve or Deny) from the desktop HUD.
    pub fn resolve_pairing_claim(&self, claim_id: &str, approve: bool) -> Result<(), String> {
        let (claim, waiter) = {
            let mut st = self.inner.lock().unwrap();
            let pos = st.pending_claims.iter().position(|c| c.id == claim_id);
            let claim = pos.map(|i| st.pending_claims.remove(i));
            let waiter = st.claim_waiters.remove(claim_id);
            (claim, waiter)
        };
        let Some(claim) = claim else {
            return Err("Pairing claim not found or expired".to_string());
        };

        if !approve {
            if let Some(tx) = waiter {
                let _ = tx.send(Err("Pairing denied on PC".to_string()));
            }
            self.bump_revision();
            return Ok(());
        }

        let new_device_id = Uuid::new_v4().to_string();
        let new_device_key = security::generate_random_secret_b64();
        let payload = PairingClaimSecretPayload {
            device_id: new_device_id.clone(),
            device_key_base64: new_device_key.clone(),
            mac_name: win_platform::machine_name(),
        };
        let encrypted = security::encrypt_claim_response(&payload, &claim.ephemeral_pub_key_base64, &claim.token)?;

        let now = Utc::now();
        {
            let mut st = self.inner.lock().unwrap();
            // 1-for-1 handoff replacement: revoke source device when claiming a handoff token.
            if let Some(ref old_id) = claim.replaces_device_id {
                st.paired_devices.retain(|d| d.id != *old_id);
            }
            st.paired_devices.push(PairedDeviceRecord {
                id: new_device_id,
                name: claim.device_name.clone(),
                platform: claim.platform.clone(),
                device_key_b64: new_device_key,
                paired_at: now,
                last_seen_at: now,
                trust_level: "full".to_string(),
            });
            st.last_paired_device = Some(PairedDeviceInfo {
                family: claim.platform.clone(),
                client_header: Some(claim.device_name.clone()),
                is_android_app: claim.platform.to_lowercase().contains("android"),
                last_seen_at: now,
            });
        }
        self.persist_secrets();
        if let Some(tx) = waiter {
            let _ = tx.send(Ok(encrypted));
        }
        self.bump_revision();
        Ok(())
    }

    /// Resolves a pending approval by ID from desktop HUD, phone, or global hotkey.
    pub fn decide_approval(
        &self,
        approval_id: &str,
        resolution: ApprovalResolution,
        steer_message: Option<String>,
        decided_by: &str,
        channel: &str,
    ) -> Result<ApprovalDecision, String> {
        let (approval, waiter) = {
            let mut st = self.inner.lock().unwrap();
            let Some(pos) = st.pending_approvals.iter().position(|a| a.id == approval_id) else {
                return Err("Approval not found".to_string());
            };
            let item = &st.pending_approvals[pos];
            if !security::is_channel_decision_allowed(channel, resolution, item.risk_tier) {
                return Err(format!(
                    "{} actions require on-screen approval",
                    item.risk_tier.display_badge()
                ));
            }
            let item = st.pending_approvals.remove(pos);
            let waiter = st.approval_waiters.remove(approval_id);

            if let Some(sess) = st.sessions.get_mut(&item.session_id) {
                sess.status = AgentSessionStatus::Running;
                sess.updated_at = Utc::now();
                sess.approval_count += 1;
            }
            st.away_receipts.insert(
                0,
                AwayReceipt {
                    id: item.id.clone(),
                    summary: item.humanized_summary.clone(),
                    resolution: format!("{:?}", resolution).to_uppercase(),
                    timestamp: Utc::now(),
                },
            );
            st.away_receipts.truncate(25);
            (item, waiter)
        };

        let decision = ApprovalDecision {
            approval_id: approval.id,
            resolution,
            steer_message,
            decided_by: decided_by.to_string(),
        };
        if let Some(tx) = waiter {
            let _ = tx.send(decision.clone());
        }
        self.bump_revision();
        Ok(decision)
    }

    /// Approves all currently queued SAFE approvals in one tap/hotkey.
    pub fn approve_all_safe(&self, decided_by: &str) -> usize {
        let safe_ids: Vec<String> = {
            let st = self.inner.lock().unwrap();
            st.pending_approvals
                .iter()
                .filter(|a| a.risk_tier == RiskTier::Safe)
                .map(|a| a.id.clone())
                .collect()
        };
        let mut count = 0;
        for id in safe_ids {
            if self
                .decide_approval(&id, ApprovalResolution::Allow, None, decided_by, "desktop")
                .is_ok()
            {
                count += 1;
            }
        }
        count
    }

    pub fn revoke_device(&self, device_id: &str) {
        {
            let mut st = self.inner.lock().unwrap();
            st.paired_devices.retain(|d| d.id != device_id);
        }
        self.persist_secrets();
        self.bump_revision();
    }
}

fn load_settings(path: &PathBuf) -> AppSettings {
    std::fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

fn load_or_create_secrets(data_dir: &PathBuf) -> PersistedSecrets {
    let dpapi_path = data_dir.join("secrets.dpapi");
    if let Ok(bytes) = security::load_protected_file(&dpapi_path) {
        if let Ok(parsed) = serde_json::from_slice::<PersistedSecrets>(&bytes) {
            if !parsed.local_token.is_empty() {
                return parsed;
            }
        }
    }
    let fresh = PersistedSecrets {
        local_token: security::generate_random_secret_b64(),
        paired_devices: Vec::new(),
    };
    if let Ok(bytes) = serde_json::to_vec(&fresh) {
        let _ = security::save_protected_file(&dpapi_path, &bytes);
    }
    fresh
}
