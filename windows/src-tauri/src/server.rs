//! Axum HTTP LAN Bridge Server on `0.0.0.0:47321`.
//! Wire-compatible with `AgentServer.swift` so existing iOS Safari & Android APK work unchanged.

use crate::brand::{DEFAULT_PORT, VERSION};
use crate::humanizer;
use crate::models::*;
use crate::risk;
use crate::security;
use crate::state::AppState;
use crate::win_platform;
use axum::{
    body::Bytes,
    extract::{ConnectInfo, Path, Query, State},
    http::{header, HeaderMap, Method, StatusCode},
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use chrono::Utc;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::net::SocketAddr;
use std::time::Duration;
use tokio::sync::oneshot;
use tower_http::cors::{Any, CorsLayer};
use uuid::Uuid;

pub async fn start_server(state: AppState) -> Result<(), String> {
    let cors = CorsLayer::new()
        .allow_origin(Any)
        .allow_methods(Any)
        .allow_headers(Any);

    let app = Router::new()
        // Static mobile web UI (iPhone Safari + Android APK fallback)
        .route("/mobile", get(serve_mobile_index))
        .route("/mobile/", get(serve_mobile_index))
        .route("/mobile/*file", get(serve_mobile_asset))
        // Pairing v3
        .route("/v1/pair/claim", post(handle_pair_claim))
        .route("/v1/pair/handoff", post(handle_pair_handoff))
        .route("/v1/pair/token", post(handle_pair_token))
        // State & Long-Poll
        .route("/v1/state", get(handle_get_state))
        .route("/v1/wait", get(handle_wait_state))
        .route("/v1/status", get(handle_status))
        // Approvals & Events (Hooks + Phone)
        .route("/v1/approvals", post(handle_create_approval))
        .route("/v1/approvals/:id/decide", post(handle_decide_approval))
        .route("/v1/approvals/approve-safe", post(handle_approve_safe))
        .route("/v1/events", post(handle_event))
        // Questions & Notifications
        .route("/v1/ask", post(handle_ask))
        .route("/v1/ask/:id/answer", post(handle_answer_question))
        .route("/v1/notify", post(handle_notify))
        .route("/v1/mute", post(handle_mute))
        .route("/v1/snooze", post(handle_snooze))
        // Inbox & Media & Buds
        .route("/v1/inbox", post(handle_inbox_add))
        .route("/v1/inbox/pop", get(handle_inbox_pop))
        .route("/v1/policies/allow-safe", post(handle_allow_safe_policy))
        .route("/v1/push/vapid-key", get(handle_push_vapid_key))
        .route("/v1/push/subscribe", post(handle_push_subscribe).delete(handle_push_subscribe))
        .route("/v1/phone/media", post(handle_media_control))
        .route("/v1/buds/state", get(handle_buds_state))
        .route("/v1/buds/noise", post(handle_buds_noise))
        .route("/v1/buds/eq", post(handle_buds_eq))
        .route("/v1/buds/ring", post(handle_buds_ring))
        .layer(cors)
        .with_state(state);

    let addr = SocketAddr::from(([0, 0, 0, 0], DEFAULT_PORT));
    let listener = tokio::net::TcpListener::bind(addr)
        .await
        .map_err(|e| format!("Failed to bind {addr}: {e}"))?;

    axum::serve(listener, app.into_make_service_with_connect_info::<SocketAddr>())
        .await
        .map_err(|e| format!("HTTP server error: {e}"))
}

// ---- Auth Helpers ----

enum AuthResult {
    LocalLoopback,
    PairedDevice { device_id: String, device_name: String, channel: String },
}

fn verify_auth(
    state: &AppState,
    addr: SocketAddr,
    headers: &HeaderMap,
    method: &Method,
    path: &str,
    body: &[u8],
) -> Result<AuthResult, (StatusCode, Json<Value>)> {
    let ip_str = addr.ip().to_string();
    let now = Utc::now();

    // 1. Local loopback bearer token (for `earshot.exe hook` & local CLI)
    if security::is_loopback_ip(addr.ip()) {
        if let Some(auth) = headers.get(header::AUTHORIZATION).and_then(|v| v.to_str().ok()) {
            if let Some(tok) = auth.strip_prefix("Bearer ") {
                let local_tok = state.inner.lock().unwrap().local_token.clone();
                if security::constant_time_equals(tok.trim(), &local_tok) {
                    return Ok(AuthResult::LocalLoopback);
                }
            }
        }
    }

    // 2. Private LAN check & rate limiter
    if !security::is_private_lan_ip(addr.ip()) {
        return Err((StatusCode::FORBIDDEN, Json(json!({ "error": "Private LAN only" }))));
    }

    let mut st = state.inner.lock().unwrap();
    if st.rate_limiter.is_rate_limited(&ip_str, now) {
        return Err((StatusCode::TOO_MANY_REQUESTS, Json(json!({ "error": "Too many auth failures" }))));
    }

    let ts = headers.get("x-pilot-ts").and_then(|v| v.to_str().ok());
    let sig = headers.get("x-pilot-sig").and_then(|v| v.to_str().ok());
    let channel = headers
        .get("x-pilot-channel")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("web")
        .to_string();
    let req_dev_id = headers.get("x-pilot-device").and_then(|v| v.to_str().ok());

    // Look up matching paired device key (prefer X-Pilot-Device, fallback to trying all paired devices)
    let candidates: Vec<(String, String, String)> = st
        .paired_devices
        .iter()
        .filter(|d| req_dev_id.map(|id| id == d.id).unwrap_or(true))
        .map(|d| (d.id.clone(), d.name.clone(), d.device_key_b64.clone()))
        .collect();

    for (dev_id, dev_name, dev_key) in candidates {
        let ch_opt = if headers.contains_key("x-pilot-channel") {
            Some(channel.as_str())
        } else {
            None
        };
        if st.hmac_validator.verify(&dev_key, method.as_str(), path, ts, sig, body, ch_opt, now) {
            st.rate_limiter.reset(&ip_str);
            if let Some(dev) = st.paired_devices.iter_mut().find(|d| d.id == dev_id) {
                dev.last_seen_at = now;
                st.last_paired_device = Some(PairedDeviceInfo {
                    family: dev.platform.clone(),
                    client_header: Some(dev.name.clone()),
                    is_android_app: dev.platform.to_lowercase().contains("android"),
                    last_seen_at: now,
                });
            }
            return Ok(AuthResult::PairedDevice {
                device_id: dev_id,
                device_name: dev_name,
                channel,
            });
        }
    }

    st.rate_limiter.record_failure(&ip_str, now);
    Err((StatusCode::UNAUTHORIZED, Json(json!({ "error": "Invalid or expired signature" }))))
}

// ---- Mobile Web Static Assets ----

fn is_allowed_mobile_asset(rel: &str) -> bool {
    let root = ["index.html", "app.js", "styles.css", "manifest.json", "sw.js", "brand.js", "pair-v3.js"];
    if root.contains(&rel) {
        return true;
    }
    if let Some(rest) = rel.strip_prefix("icons/") {
        return !rest.contains('/') && !rest.contains("..") && (rest.ends_with(".png") || rest.ends_with(".svg"));
    }
    false
}

fn content_type_for(rel: &str) -> &'static str {
    if rel.ends_with(".html") { "text/html; charset=utf-8" }
    else if rel.ends_with(".js") { "application/javascript; charset=utf-8" }
    else if rel.ends_with(".css") { "text/css; charset=utf-8" }
    else if rel.ends_with(".json") { "application/json; charset=utf-8" }
    else if rel.ends_with(".svg") { "image/svg+xml" }
    else if rel.ends_with(".png") { "image/png" }
    else { "application/octet-stream" }
}

async fn serve_mobile_index(State(state): State<AppState>) -> Response {
    serve_mobile_file(&state, "index.html")
}

async fn serve_mobile_asset(State(state): State<AppState>, Path(file): Path<String>) -> Response {
    let clean = file.trim_start_matches('/');
    serve_mobile_file(&state, clean)
}

fn serve_mobile_file(state: &AppState, rel: &str) -> Response {
    if !is_allowed_mobile_asset(rel) {
        return (StatusCode::NOT_FOUND, "Not found").into_response();
    }
    let full = state.inner.lock().unwrap().mobile_dir.join(rel);
    match std::fs::read(&full) {
        Ok(bytes) => (
            StatusCode::OK,
            [
                (header::CONTENT_TYPE, content_type_for(rel)),
                (header::CACHE_CONTROL, "no-store"),
            ],
            bytes,
        )
            .into_response(),
        Err(_) => (StatusCode::NOT_FOUND, "Asset missing").into_response(),
    }
}

// ---- Pairing v3 Handlers ----

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ClaimRequest {
    token: String,
    device_name: String,
    platform: String,
    ephemeral_pub_key_base64: String,
}

async fn handle_pair_claim(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    Json(req): Json<ClaimRequest>,
) -> impl IntoResponse {
    if !security::is_private_lan_ip(addr.ip()) {
        return (StatusCode::FORBIDDEN, Json(json!({ "error": "Private LAN only" })));
    }
    let now = Utc::now();
    let token_rec = {
        let mut st = state.inner.lock().unwrap();
        st.pairing_tokens.retain(|_, t| t.expires_at > now);
        st.pairing_tokens.remove(req.token.trim())
    };
    let Some(token_rec) = token_rec else {
        return (StatusCode::UNAUTHORIZED, Json(json!({ "error": "Pairing code expired or already used" })));
    };

    let claim_id = Uuid::new_v4().to_string();
    let (tx, rx) = oneshot::channel();
    let claim = PendingPairingClaim {
        id: claim_id.clone(),
        device_name: req.device_name.chars().take(48).collect(),
        platform: req.platform.chars().take(24).collect(),
        ephemeral_pub_key_base64: req.ephemeral_pub_key_base64,
        token: token_rec.token,
        created_at: now,
        replaces_device_id: token_rec.replaces_device_id,
    };

    {
        let mut st = state.inner.lock().unwrap();
        st.pending_claims.push(claim);
        st.claim_waiters.insert(claim_id.clone(), tx);
    }
    state.bump_revision();

    // Wait up to 60s for user to tap Allow on Windows HUD
    match tokio::time::timeout(Duration::from_secs(60), rx).await {
        Ok(Ok(Ok(enc))) => (StatusCode::OK, Json(serde_json::to_value(enc).unwrap())),
        Ok(Ok(Err(msg))) => (StatusCode::FORBIDDEN, Json(json!({ "error": msg }))),
        _ => {
            let mut st = state.inner.lock().unwrap();
            st.pending_claims.retain(|c| c.id != claim_id);
            st.claim_waiters.remove(&claim_id);
            drop(st);
            state.bump_revision();
            (StatusCode::REQUEST_TIMEOUT, Json(json!({ "error": "Pairing prompt timed out on PC" })))
        }
    }
}

/// 1-for-1 secure device handoff: paired phone requests a short-lived token that replaces itself on claim.
async fn handle_pair_handoff(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    let auth = match verify_auth(&state, addr, &headers, &Method::POST, "/v1/pair/handoff", &body) {
        Ok(a) => a,
        Err(e) => return e,
    };
    let replaces = match auth {
        AuthResult::PairedDevice { device_id, .. } => Some(device_id),
        AuthResult::LocalLoopback => None,
    };
    let (token, url, _) = state.create_pairing_qr(replaces);
    (StatusCode::OK, Json(json!({ "ok": true, "token": token, "url": url })))
}

async fn handle_pair_token(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/pair/token", &body) {
        return e;
    }
    let (token, url, _) = state.create_pairing_qr(None);
    (StatusCode::OK, Json(json!({ "ok": true, "token": token, "url": url })))
}

// ---- State & Long-Poll ----

async fn handle_get_state(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::GET, "/v1/state", &[]) {
        return e;
    }
    (StatusCode::OK, Json(serde_json::to_value(state.snapshot()).unwrap()))
}

async fn handle_wait_state(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Query(q): Query<HashMap<String, String>>,
) -> impl IntoResponse {
    let since: u64 = q.get("since").and_then(|s| s.parse().ok()).unwrap_or(0);
    let path_with_q = if let Some(s) = q.get("since") {
        format!("/v1/wait?since={s}")
    } else {
        "/v1/wait".to_string()
    };
    if verify_auth(&state, addr, &headers, &Method::GET, &path_with_q, &[]).is_err()
        && verify_auth(&state, addr, &headers, &Method::GET, "/v1/wait", &[]).is_err()
    {
        return (StatusCode::UNAUTHORIZED, Json(json!({ "error": "Unauthorized" })));
    }

    if state.inner.lock().unwrap().revision > since {
        return (StatusCode::OK, Json(serde_json::to_value(state.snapshot()).unwrap()));
    }

    let mut rx = state.rev_tx.subscribe();
    let _ = tokio::time::timeout(Duration::from_secs(25), async {
        while let Ok(rev) = rx.recv().await {
            if rev > since {
                break;
            }
        }
    })
    .await;
    (StatusCode::OK, Json(serde_json::to_value(state.snapshot()).unwrap()))
}

async fn handle_status(State(state): State<AppState>) -> impl IntoResponse {
    let snap = state.snapshot();
    let st = state.inner.lock().unwrap();
    let payload = PilotStatusPayload {
        bridge_running: true,
        port: DEFAULT_PORT,
        presence: snap.presence,
        guard_mode: st.settings.guard_mode,
        muted: st.settings.muted,
        snooze_remaining_minutes: snap.snooze_remaining_minutes,
        pending_approvals: snap.pending_approvals.len(),
        pending_questions: snap.pending_questions.len(),
        sessions: snap.sessions.len(),
        phone_connected: snap.last_paired_device.is_some(),
        phone_family: snap.last_paired_device.map(|d| d.family),
        buds: st.buds.clone(),
        meeting_mode: if st.in_call { "IN CALL".to_string() } else { "FREE".to_string() },
        platform: "windows".to_string(),
        version: VERSION.to_string(),
    };
    (StatusCode::OK, Json(payload))
}

// ---- Approvals & Events ----

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct CreateApprovalReq {
    session_id: String,
    agent_name: String,
    repo_name: String,
    #[serde(default)]
    repo_path: String,
    tool_name: String,
    #[serde(default)]
    raw_command: String,
    #[serde(default)]
    diff_preview: Option<String>,
}

async fn handle_create_approval(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/approvals", &body) {
        return e;
    }
    let Ok(req) = serde_json::from_slice::<CreateApprovalReq>(&body) else {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Invalid JSON" })));
    };

    let assessment = risk::classify(&req.tool_name, &req.raw_command, &[]);
    let summary = humanizer::humanize(&req.tool_name, &req.raw_command, &req.repo_name);
    let now = Utc::now();

    // Check Guard Mode: MonitorOnly passes straight through while still updating session state.
    let guard_mode = state.inner.lock().unwrap().settings.guard_mode;
    if guard_mode == GuardMode::MonitorOnly {
        let mut st = state.inner.lock().unwrap();
        upsert_session(&mut st, &req.session_id, &req.agent_name, &req.repo_name, &req.repo_path, AgentSessionStatus::Running, &summary);
        drop(st);
        state.bump_revision();
        return (
            StatusCode::OK,
            Json(serde_json::to_value(ApprovalDecision {
                approval_id: Uuid::new_v4().to_string(),
                resolution: ApprovalResolution::Passthrough,
                steer_message: None,
                decided_by: "monitor-only".to_string(),
            }).unwrap()),
        );
    }

    let id = Uuid::new_v4().to_string();
    let (tx, rx) = oneshot::channel();
    {
        let mut st = state.inner.lock().unwrap();
        let num = st.next_approval_number;
        st.next_approval_number += 1;
        upsert_session(&mut st, &req.session_id, &req.agent_name, &req.repo_name, &req.repo_path, AgentSessionStatus::WaitingApproval, &summary);
        st.pending_approvals.push(PendingApproval {
            id: id.clone(),
            short_number: num,
            session_id: req.session_id.clone(),
            agent_name: req.agent_name.clone(),
            repo_name: req.repo_name.clone(),
            repo_path: req.repo_path,
            tool_name: req.tool_name,
            raw_command: req.raw_command,
            humanized_summary: summary.clone(),
            risk_tier: assessment.tier,
            risk_reason: assessment.reason,
            created_at: now,
            diff_preview: req.diff_preview,
            terminal_app: Some("Windows Terminal".to_string()),
            session_pid: None,
            matched_rule: None,
            mcp_server: None,
        });
        st.approval_waiters.insert(id.clone(), tx);
    }
    state.bump_revision();

    if state.should_speak() {
        let tier_word = if assessment.tier == RiskTier::Critical {
            "Critical approval needed. "
        } else {
            ""
        };
        win_platform::speak_async(format!("{tier_word}{} wants to {summary}", req.agent_name));
    }

    match tokio::time::timeout(Duration::from_secs(240), rx).await {
        Ok(Ok(decision)) => (StatusCode::OK, Json(serde_json::to_value(decision).unwrap())),
        _ => {
            let mut st = state.inner.lock().unwrap();
            st.pending_approvals.retain(|a| a.id != id);
            st.approval_waiters.remove(&id);
            drop(st);
            state.bump_revision();
            (
                StatusCode::OK,
                Json(serde_json::to_value(ApprovalDecision {
                    approval_id: id,
                    resolution: ApprovalResolution::Passthrough,
                    steer_message: None,
                    decided_by: "timeout".to_string(),
                }).unwrap()),
            )
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DecideReq {
    resolution: ApprovalResolution,
    #[serde(default)]
    steer_message: Option<String>,
}

async fn handle_decide_approval(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    Path(id): Path<String>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    let path = format!("/v1/approvals/{id}/decide");
    let auth = match verify_auth(&state, addr, &headers, &Method::POST, &path, &body) {
        Ok(a) => a,
        Err(e) => return e,
    };
    let Ok(req) = serde_json::from_slice::<DecideReq>(&body) else {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Invalid JSON" })));
    };
    let (by, channel) = match auth {
        AuthResult::LocalLoopback => ("windows".to_string(), "desktop".to_string()),
        AuthResult::PairedDevice { device_name, channel, .. } => (device_name, channel),
    };
    match state.decide_approval(&id, req.resolution, req.steer_message, &by, &channel) {
        Ok(dec) => (StatusCode::OK, Json(serde_json::to_value(dec).unwrap())),
        Err(msg) => (StatusCode::FORBIDDEN, Json(json!({ "error": msg }))),
    }
}

async fn handle_approve_safe(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/approvals/approve-safe", &body) {
        return e;
    }
    let count = state.approve_all_safe("phone");
    (StatusCode::OK, Json(json!({ "ok": true, "approved": count })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AgentEventReq {
    session_id: String,
    agent_name: String,
    repo_name: String,
    event: String,
    #[serde(default)]
    summary: String,
}

async fn handle_event(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/events", &body) {
        return e;
    }
    let Ok(req) = serde_json::from_slice::<AgentEventReq>(&body) else {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Invalid JSON" })));
    };

    let status = match req.event.to_lowercase().as_str() {
        "completed" | "done" | "stop" => AgentSessionStatus::Completed,
        "error" | "failed" => AgentSessionStatus::Errored,
        _ => AgentSessionStatus::Running,
    };

    {
        let mut st = state.inner.lock().unwrap();
        upsert_session(&mut st, &req.session_id, &req.agent_name, &req.repo_name, "", status, &req.summary);
        if status == AgentSessionStatus::Completed {
            if let Some(s) = st.sessions.get_mut(&req.session_id) {
                s.completed_count += 1;
            }
        }
    }
    state.bump_revision();

    if status == AgentSessionStatus::Completed && state.should_speak() && state.inner.lock().unwrap().settings.speak_completions {
        win_platform::speak_async(format!("{} finished in {}", req.agent_name, req.repo_name));
    }
    (StatusCode::OK, Json(json!({ "ok": true })))
}

// ---- Questions, Notify, Mute, Snooze, Inbox, Media, Buds ----

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AskReq {
    question: String,
    options: Vec<String>,
    #[serde(default = "default_cli")]
    agent_name: String,
    #[serde(default = "default_ws")]
    repo_name: String,
    #[serde(default)]
    is_risky: bool,
}
fn default_cli() -> String { "CLI".to_string() }
fn default_ws() -> String { "workspace".to_string() }

async fn handle_ask(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/ask", &body) {
        return e;
    }
    let Ok(req) = serde_json::from_slice::<AskReq>(&body) else {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Invalid JSON" })));
    };
    let id = Uuid::new_v4().to_string();
    let now = Utc::now();
    let q = PendingQuestion {
        id: id.clone(),
        question: req.question,
        options: req.options,
        agent_name: req.agent_name,
        repo_name: req.repo_name,
        created_at: now,
        expires_at: now + chrono::Duration::seconds(60),
        is_risky: req.is_risky,
    };
    let (tx, _rx) = oneshot::channel();
    {
        let mut st = state.inner.lock().unwrap();
        st.pending_questions.push(q.clone());
        st.question_waiters.insert(id, tx);
    }
    state.bump_revision();
    (StatusCode::OK, Json(serde_json::to_value(q).unwrap()))
}

#[derive(Deserialize)]
struct AnswerReq {
    choice: String,
}

async fn handle_answer_question(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    Path(id): Path<String>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    let path = format!("/v1/ask/{id}/answer");
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, &path, &body) {
        return e;
    }
    let Ok(req) = serde_json::from_slice::<AnswerReq>(&body) else {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Invalid JSON" })));
    };
    let ans = QuestionAnswer {
        id: id.clone(),
        choice: Some(req.choice),
        timed_out: false,
        answered_by: Some("user".to_string()),
    };
    let waiter = {
        let mut st = state.inner.lock().unwrap();
        st.pending_questions.retain(|q| q.id != id);
        st.question_waiters.remove(&id)
    };
    if let Some(tx) = waiter {
        let _ = tx.send(ans.clone());
    }
    state.bump_revision();
    (StatusCode::OK, Json(serde_json::to_value(ans).unwrap()))
}

#[derive(Deserialize)]
struct NotifyReq {
    text: String,
}

async fn handle_notify(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/notify", &body) {
        return e;
    }
    if let Ok(req) = serde_json::from_slice::<NotifyReq>(&body) {
        if state.should_speak() {
            win_platform::speak_async(req.text);
        }
    }
    (StatusCode::OK, Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
struct MuteReq {
    muted: bool,
}

async fn handle_mute(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/mute", &body) {
        return e;
    }
    if let Ok(req) = serde_json::from_slice::<MuteReq>(&body) {
        state.inner.lock().unwrap().settings.muted = req.muted;
        state.persist_settings();
        state.bump_revision();
    }
    (StatusCode::OK, Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
struct SnoozeReq {
    minutes: i64,
}

async fn handle_snooze(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/snooze", &body) {
        return e;
    }
    if let Ok(req) = serde_json::from_slice::<SnoozeReq>(&body) {
        let mut st = state.inner.lock().unwrap();
        st.snooze_until = if req.minutes > 0 {
            Some(Utc::now() + chrono::Duration::minutes(req.minutes))
        } else {
            None
        };
        drop(st);
        state.bump_revision();
    }
    (StatusCode::OK, Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct InboxReq {
    #[serde(default = "default_star")]
    repo_pattern: String,
    message: String,
}
fn default_star() -> String { "*".to_string() }

async fn handle_inbox_add(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/inbox", &body) {
        return e;
    }
    let Ok(req) = serde_json::from_slice::<InboxReq>(&body) else {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Invalid JSON" })));
    };
    let item = SessionInboxItem {
        id: Uuid::new_v4().to_string(),
        repo_pattern: req.repo_pattern,
        message: req.message,
        source: "phone".to_string(),
        created_at: Utc::now(),
    };
    {
        let mut st = state.inner.lock().unwrap();
        st.inbox_items.push(item.clone());
        if st.inbox_items.len() > 20 {
            st.inbox_items.remove(0);
        }
    }
    state.bump_revision();
    (StatusCode::OK, Json(serde_json::to_value(item).unwrap()))
}

async fn handle_inbox_pop(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::GET, "/v1/inbox/pop", &[]) {
        return e;
    }
    let items: Vec<SessionInboxItem> = {
        let mut st = state.inner.lock().unwrap();
        std::mem::take(&mut st.inbox_items)
    };
    state.bump_revision();
    (StatusCode::OK, Json(json!({ "items": items })))
}

async fn handle_allow_safe_policy(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/policies/allow-safe", &body) {
        return e;
    }
    let approved = state.approve_all_safe("policy-allow-safe");
    (StatusCode::OK, Json(json!({ "ok": true, "approved": approved })))
}

async fn handle_push_vapid_key(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::GET, "/v1/push/vapid-key", &[]) {
        return e;
    }
    (StatusCode::OK, Json(json!({ "publicKey": "", "supported": false })))
}

async fn handle_push_subscribe(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/push/subscribe", &body) {
        if verify_auth(&state, addr, &headers, &Method::DELETE, "/v1/push/subscribe", &body).is_err() {
            return e;
        }
    }
    (StatusCode::OK, Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
struct MediaReq {
    action: String,
}

async fn handle_media_control(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/phone/media", &body) {
        return e;
    }
    let ok = serde_json::from_slice::<MediaReq>(&body)
        .map(|r| win_platform::control_media(&r.action))
        .unwrap_or(false);
    (StatusCode::OK, Json(json!({ "ok": ok })))
}

async fn handle_buds_state(State(state): State<AppState>) -> impl IntoResponse {
    let buds = state.inner.lock().unwrap().buds.clone();
    (StatusCode::OK, Json(buds))
}

#[derive(Deserialize)]
struct BudsNoiseReq {
    mode: String,
}

async fn handle_buds_noise(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/buds/noise", &body) {
        return e;
    }
    if let Ok(req) = serde_json::from_slice::<BudsNoiseReq>(&body) {
        state.inner.lock().unwrap().buds.noise_mode = Some(req.mode.to_uppercase());
        state.bump_revision();
    }
    (StatusCode::OK, Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
struct BudsEqReq {
    preset: String,
}

async fn handle_buds_eq(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/buds/eq", &body) {
        return e;
    }
    if let Ok(req) = serde_json::from_slice::<BudsEqReq>(&body) {
        state.inner.lock().unwrap().buds.eq_preset = Some(req.preset.to_uppercase());
        state.bump_revision();
    }
    (StatusCode::OK, Json(json!({ "ok": true })))
}

async fn handle_buds_ring(
    State(state): State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    if let Err(e) = verify_auth(&state, addr, &headers, &Method::POST, "/v1/buds/ring", &body) {
        return e;
    }
    (StatusCode::OK, Json(json!({ "ok": true })))
}

fn upsert_session(
    st: &mut crate::state::InnerState,
    id: &str,
    agent_name: &str,
    repo_name: &str,
    repo_path: &str,
    status: AgentSessionStatus,
    summary: &str,
) {
    let now = Utc::now();
    st.sessions
        .entry(id.to_string())
        .and_modify(|s| {
            s.status = status;
            s.last_summary = summary.to_string();
            s.updated_at = now;
        })
        .or_insert_with(|| AgentSession {
            id: id.to_string(),
            agent_name: agent_name.to_string(),
            repo_name: repo_name.to_string(),
            repo_path: if repo_path.is_empty() { None } else { Some(repo_path.to_string()) },
            status,
            last_summary: summary.to_string(),
            started_at: now,
            updated_at: now,
            completed_count: 0,
            approval_count: 0,
            terminal_app: Some("Windows Terminal".to_string()),
            session_pid: None,
        });
}
