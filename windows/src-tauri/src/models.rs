//! Wire-compatible data models matching `macos/AgentBridge/Sources/AgentBridge/AgentModels.swift`.
//! Field names use camelCase so the existing iOS Safari web app and Android APK work unchanged.

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RiskTier {
    Safe,
    Standard,
    Elevated,
    Critical,
}

impl RiskTier {
    /// Hard non-bypassable guardrail: Elevated & Critical actions NEVER allow ambient/earbud approval.
    pub fn allows_pinch_approval(self) -> bool {
        matches!(self, RiskTier::Safe)
    }

    pub fn allows_voice_approval(self) -> bool {
        matches!(self, RiskTier::Safe | RiskTier::Standard)
    }

    pub fn display_badge(self) -> &'static str {
        match self {
            RiskTier::Safe => "SAFE",
            RiskTier::Standard => "STANDARD",
            RiskTier::Elevated => "ELEVATED",
            RiskTier::Critical => "CRITICAL",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AgentSessionStatus {
    Running,
    WaitingApproval,
    WaitingInput,
    Completed,
    Errored,
    Idle,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ApprovalResolution {
    Allow,
    Deny,
    Passthrough,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PresenceState {
    AtDesk,
    Away,
    InMeeting,
    Sleeping,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum GuardMode {
    MonitorOnly,
    GuardSafe,
    GuardAll,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentSession {
    pub id: String,
    pub agent_name: String,
    pub repo_name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub repo_path: Option<String>,
    pub status: AgentSessionStatus,
    pub last_summary: String,
    pub started_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
    pub completed_count: u32,
    pub approval_count: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub terminal_app: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub session_pid: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingApproval {
    pub id: String,
    pub short_number: u32,
    pub session_id: String,
    pub agent_name: String,
    pub repo_name: String,
    pub repo_path: String,
    pub tool_name: String,
    pub raw_command: String,
    pub humanized_summary: String,
    pub risk_tier: RiskTier,
    pub risk_reason: String,
    pub created_at: DateTime<Utc>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub diff_preview: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub terminal_app: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub session_pid: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub matched_rule: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mcp_server: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ApprovalDecision {
    pub approval_id: String,
    pub resolution: ApprovalResolution,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub steer_message: Option<String>,
    pub decided_by: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingQuestion {
    pub id: String,
    pub question: String,
    pub options: Vec<String>,
    pub agent_name: String,
    pub repo_name: String,
    pub created_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
    pub is_risky: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QuestionAnswer {
    pub id: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub choice: Option<String>,
    pub timed_out: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub answered_by: Option<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BudsBridgeState {
    pub connected: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub device_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub left_battery: Option<u8>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub right_battery: Option<u8>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub case_battery: Option<u8>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub noise_mode: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub firmware: Option<String>,
    pub capture_active: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub eq_preset: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub low_latency: Option<bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PairedDeviceInfo {
    pub family: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub client_header: Option<String>,
    pub is_android_app: bool,
    pub last_seen_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PairedDeviceRecord {
    pub id: String,
    pub name: String,
    pub platform: String,
    pub device_key_b64: String,
    pub paired_at: DateTime<Utc>,
    pub last_seen_at: DateTime<Utc>,
    pub trust_level: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PairingTokenRecord {
    pub token: String,
    pub created_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
    /// When created by `/v1/pair/handoff`, stores the source device ID to revoke on claim (1-for-1 replacement).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub replaces_device_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingPairingClaim {
    pub id: String,
    pub device_name: String,
    pub platform: String,
    pub ephemeral_pub_key_base64: String,
    pub token: String,
    pub created_at: DateTime<Utc>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub replaces_device_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionInboxItem {
    pub id: String,
    pub repo_pattern: String,
    pub message: String,
    pub source: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BridgeEndpoint {
    pub kind: String,
    pub url: String,
    pub preferred: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaNowPlaying {
    pub active: bool,
    pub playing: bool,
    pub title: String,
    pub artist: String,
    pub source_app: String,
}

impl Default for MediaNowPlaying {
    fn default() -> Self {
        Self {
            active: false,
            playing: false,
            title: String::new(),
            artist: String::new(),
            source_app: String::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AwayReceipt {
    pub id: String,
    pub summary: String,
    pub resolution: String,
    pub timestamp: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentBridgeSnapshot {
    pub sessions: Vec<AgentSession>,
    pub pending_approvals: Vec<PendingApproval>,
    pub pending_questions: Vec<PendingQuestion>,
    pub presence: PresenceState,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_paired_device: Option<PairedDeviceInfo>,
    pub revision: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub buds: Option<BudsBridgeState>,
    pub snooze_remaining_minutes: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub endpoints: Option<Vec<BridgeEndpoint>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub network_trust: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mac_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub inbox_items: Option<Vec<SessionInboxItem>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pending_phone_media_command: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub web_push_subscribed_count: Option<usize>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PilotStatusPayload {
    pub bridge_running: bool,
    pub port: u16,
    pub presence: PresenceState,
    pub guard_mode: GuardMode,
    pub muted: bool,
    pub snooze_remaining_minutes: u32,
    pub pending_approvals: usize,
    pub pending_questions: usize,
    pub sessions: usize,
    pub phone_connected: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub phone_family: Option<String>,
    pub buds: BudsBridgeState,
    pub meeting_mode: String,
    pub platform: String,
    pub version: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppSettings {
    pub onboarding_completed: bool,
    pub guard_mode: GuardMode,
    pub muted: bool,
    pub voice_announcements: bool,
    pub speak_completions: bool,
    pub call_auto_silence: bool,
    pub auto_keep_awake: bool,
    pub launch_at_login: bool,
    pub presentation_mode: bool,
    pub auto_anc_enabled: bool,
    pub update_channel: String, // "stable" | "beta"
    pub check_updates_auto: bool,
    pub hud_expanded_default: bool,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            onboarding_completed: false,
            guard_mode: GuardMode::GuardSafe,
            muted: false,
            voice_announcements: true,
            speak_completions: true,
            call_auto_silence: true,
            auto_keep_awake: true,
            launch_at_login: false,
            presentation_mode: false,
            auto_anc_enabled: false,
            update_channel: "stable".to_string(),
            check_updates_auto: true,
            hud_expanded_default: false,
        }
    }
}

/// Full UI state payload pushed to the Tauri HUD, Setup, and Settings windows.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UiStatePayload {
    pub version: String,
    pub host_name: String,
    pub lan_ip: String,
    pub port: u16,
    pub connected_tools: Vec<String>,
    pub settings: AppSettings,
    pub snapshot: AgentBridgeSnapshot,
    pub pending_claims: Vec<PendingPairingClaim>,
    pub paired_devices: Vec<PairedDevicePublic>,
    pub media: MediaNowPlaying,
    pub in_call: bool,
    pub away_receipts: Vec<AwayReceipt>,
    pub available_update: Option<UpdateInfoPayload>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PairedDevicePublic {
    pub id: String,
    pub name: String,
    pub platform: String,
    pub paired_at: DateTime<Utc>,
    pub last_seen_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateInfoPayload {
    pub version: String,
    pub date: String,
    pub download_url: String,
    pub sha256: String,
    pub notes: Vec<String>,
    pub changelog_url: String,
}
