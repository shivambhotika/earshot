//! Earshot for Windows — Tauri v2 desktop runtime, System Tray, Global Hotkeys,
//! pre-warmed Nothing HUD pill, and background OS pollers.

pub mod brand;
pub mod hooks;
pub mod humanizer;
pub mod models;
pub mod nothing_protocol;
pub mod risk;
pub mod security;
pub mod server;
pub mod state;
pub mod updater;
pub mod win_platform;

use crate::models::{AppSettings, ApprovalResolution, UiStatePayload};
use crate::state::AppState;
use serde::Serialize;
use std::path::PathBuf;
use tauri::{
    menu::{Menu, MenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    Emitter, LogicalPosition, LogicalSize, Manager, State, WindowEvent,
};
use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct PairingQrPayload {
    token: String,
    url: String,
    svg: String,
}

#[tauri::command]
fn get_ui_state(state: State<'_, AppState>) -> UiStatePayload {
    state.ui_state()
}

#[tauri::command]
fn set_hud_expanded(app: tauri::AppHandle, expanded: bool) -> Result<(), String> {
    if let Some(win) = app.get_webview_window("hud") {
        let (w, h) = if expanded { (388.0, 446.0) } else { (310.0, 42.0) };
        let _ = win.set_size(LogicalSize::new(w, h));
        position_hud_top_center(&win, w);
        let _ = win.show();
        if expanded {
            let _ = win.set_focus();
        }
    }
    Ok(())
}

#[tauri::command]
fn open_window(app: tauri::AppHandle, label: String) -> Result<(), String> {
    if let Some(win) = app.get_webview_window(&label) {
        let _ = win.show();
        let _ = win.unminimize();
        let _ = win.set_focus();
    }
    Ok(())
}

#[tauri::command]
fn hide_window(app: tauri::AppHandle, label: String) -> Result<(), String> {
    if let Some(win) = app.get_webview_window(&label) {
        let _ = win.hide();
    }
    Ok(())
}

#[tauri::command]
fn decide_approval(
    state: State<'_, AppState>,
    approval_id: String,
    resolution: ApprovalResolution,
    steer_message: Option<String>,
) -> Result<(), String> {
    state
        .decide_approval(&approval_id, resolution, steer_message, "windows", "desktop")
        .map(|_| ())
}

#[tauri::command]
fn approve_all_safe(state: State<'_, AppState>) -> usize {
    state.approve_all_safe("windows")
}

#[tauri::command]
fn generate_pairing_qr(state: State<'_, AppState>) -> PairingQrPayload {
    let (token, url, svg) = state.create_pairing_qr(None);
    PairingQrPayload { token, url, svg }
}

#[tauri::command]
fn resolve_pairing_claim(state: State<'_, AppState>, claim_id: String, approve: bool) -> Result<(), String> {
    state.resolve_pairing_claim(&claim_id, approve)
}

#[tauri::command]
fn revoke_device(state: State<'_, AppState>, device_id: String) {
    state.revoke_device(&device_id);
}

#[tauri::command]
fn update_settings(state: State<'_, AppState>, settings: AppSettings) -> Result<(), String> {
    let prev_login = state.inner.lock().unwrap().settings.launch_at_login;
    if prev_login != settings.launch_at_login {
        let _ = win_platform::set_launch_at_login(settings.launch_at_login);
    }
    {
        let mut st = state.inner.lock().unwrap();
        st.settings = settings;
    }
    state.persist_settings();
    state.bump_revision();
    Ok(())
}

#[tauri::command]
fn install_agent_hooks(state: State<'_, AppState>) -> Result<Vec<String>, String> {
    let installed = hooks::install_all_hooks()?;
    {
        let mut st = state.inner.lock().unwrap();
        st.connected_tools = installed.clone();
    }
    state.bump_revision();
    Ok(installed)
}

#[tauri::command]
fn control_media(action: String) -> bool {
    win_platform::control_media(&action)
}

#[tauri::command]
fn set_snooze(state: State<'_, AppState>, minutes: i64) {
    {
        let mut st = state.inner.lock().unwrap();
        st.snooze_until = if minutes > 0 {
            Some(chrono::Utc::now() + chrono::Duration::minutes(minutes))
        } else {
            None
        };
    }
    state.bump_revision();
}

#[tauri::command]
fn set_buds_noise(state: State<'_, AppState>, mode: String) {
    state.inner.lock().unwrap().buds.noise_mode = Some(mode.to_uppercase());
    state.bump_revision();
}

#[tauri::command]
fn set_buds_eq(state: State<'_, AppState>, preset: String) {
    state.inner.lock().unwrap().buds.eq_preset = Some(preset.to_uppercase());
    state.bump_revision();
}

#[tauri::command]
fn test_voice_announcement() {
    win_platform::speak_async("Earshot is ready. Your AI agents are connected.".to_string());
}

#[tauri::command]
async fn check_updates_now(state: State<'_, AppState>) -> Result<Option<models::UpdateInfoPayload>, String> {
    let ch = state.inner.lock().unwrap().settings.update_channel.clone();
    let upd = updater::check_for_updates(&ch).await;
    state.inner.lock().unwrap().available_update = upd.clone();
    state.bump_revision();
    Ok(upd)
}

fn position_hud_top_center(win: &tauri::WebviewWindow, logical_width: f64) {
    if let Ok(Some(monitor)) = win.current_monitor() {
        let scale = monitor.scale_factor();
        let mon_w = monitor.size().width as f64 / scale;
        let mon_x = monitor.position().x as f64 / scale;
        let mon_y = monitor.position().y as f64 / scale;
        let x = mon_x + (mon_w - logical_width) / 2.0;
        let y = mon_y + 10.0;
        let _ = win.set_position(LogicalPosition::new(x, y));
    }
}

fn resolve_mobile_dir(app: &tauri::AppHandle) -> PathBuf {
    if let Ok(res_dir) = app.path().resource_dir() {
        let bundled = res_dir.join("mobile");
        if bundled.join("index.html").exists() {
            return bundled;
        }
    }
    // Dev fallback relative to repo root
    PathBuf::from("../../mobile")
}

pub fn run_gui() {
    tauri::Builder::default()
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .setup(|app| {
            let mobile_dir = resolve_mobile_dir(app.handle());
            let app_state = AppState::new(mobile_dir);
            app.manage(app_state.clone());

            // 1. Position pre-warmed floating HUD pill at top-center
            if let Some(hud) = app.get_webview_window("hud") {
                position_hud_top_center(&hud, 310.0);
            }

            // Show Welcome & Setup wizard on first launch
            if !app_state.inner.lock().unwrap().settings.onboarding_completed {
                if let Some(setup_win) = app.get_webview_window("setup") {
                    let _ = setup_win.show();
                    let _ = setup_win.set_focus();
                }
            }

            // Intercept close on setup/settings windows so they hide instead of exiting the app
            for label in ["setup", "settings"] {
                if let Some(w) = app.get_webview_window(label) {
                    let w_clone = w.clone();
                    w.on_window_event(move |ev| {
                        if let WindowEvent::CloseRequested { api, .. } = ev {
                            api.prevent_close();
                            let _ = w_clone.hide();
                        }
                    });
                }
            }

            // 2. Build System Tray icon & menu
            let show_hud = MenuItem::with_id(app, "show_hud", "Toggle HUD Pill  (Alt+Shift+Z)", true, None::<&str>)?;
            let approve_safe = MenuItem::with_id(app, "approve_safe", "Approve All Safe  (Alt+Shift+Y)", true, None::<&str>)?;
            let open_setup = MenuItem::with_id(app, "open_setup", "Setup & Pair Phone…", true, None::<&str>)?;
            let open_settings = MenuItem::with_id(app, "open_settings", "Settings…", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "Quit Earshot", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&show_hud, &approve_safe, &open_setup, &open_settings, &quit])?;

            let mut tray_builder = TrayIconBuilder::with_id("earshot-tray")
                .tooltip("Earshot — Ready")
                .menu(&menu)
                .on_menu_event(|app, event| {
                    let st = app.state::<AppState>();
                    match event.id.as_ref() {
                        "show_hud" => {
                            let _ = app.emit("earshot-toggle-hud", ());
                        }
                        "approve_safe" => {
                            st.approve_all_safe("tray");
                        }
                        "open_setup" => {
                            if let Some(w) = app.get_webview_window("setup") {
                                let _ = w.show();
                                let _ = w.set_focus();
                            }
                        }
                        "open_settings" => {
                            if let Some(w) = app.get_webview_window("settings") {
                                let _ = w.show();
                                let _ = w.set_focus();
                            }
                        }
                        "quit" => {
                            win_platform::set_keep_awake(false);
                            app.exit(0);
                        }
                        _ => {}
                    }
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        let _ = tray.app_handle().emit("earshot-toggle-hud", ());
                    }
                });

            if let Some(icon) = app.default_window_icon() {
                tray_builder = tray_builder.icon(icon.clone());
            }
            let _ = tray_builder.build(app);

            // 3. Global Hotkeys (Alt+Shift+Y / N / Z / M)
            let handle_hk = app.handle().clone();
            let _ = app.global_shortcut().on_shortcuts(
                ["Alt+Shift+Y", "Alt+Shift+N", "Alt+Shift+Z", "Alt+Shift+M"],
                move |app, shortcut, event| {
                    if event.state() != ShortcutState::Pressed {
                        return;
                    }
                    let st = app.state::<AppState>();
                    let sc = shortcut.to_string();
                    if sc.contains("KeyY") {
                        st.approve_all_safe("hotkey");
                    } else if sc.contains("KeyN") {
                        let first_id = st.inner.lock().unwrap().pending_approvals.first().map(|a| a.id.clone());
                        if let Some(id) = first_id {
                            let _ = st.decide_approval(&id, ApprovalResolution::Deny, None, "hotkey", "desktop");
                        }
                    } else if sc.contains("KeyZ") {
                        let _ = handle_hk.emit("earshot-toggle-hud", ());
                    } else if sc.contains("KeyM") {
                        let mut inner = st.inner.lock().unwrap();
                        inner.settings.muted = !inner.settings.muted;
                        drop(inner);
                        st.persist_settings();
                        st.bump_revision();
                    }
                },
            );

            // 4. Start Axum LAN Bridge Server
            let server_state = app_state.clone();
            tauri::async_runtime::spawn(async move {
                if let Err(e) = server::start_server(server_state).await {
                    eprintln!("Earshot bridge server error: {e}");
                }
            });

            // 5. Push real-time state updates to all Tauri windows + Tray tooltip on revision change
            let ui_handle = app.handle().clone();
            let ui_state = app_state.clone();
            tauri::async_runtime::spawn(async move {
                let mut rx = ui_state.rev_tx.subscribe();
                while rx.recv().await.is_ok() {
                    let payload = ui_state.ui_state();
                    let pending = payload.snapshot.pending_approvals.len();
                    let tip = if pending > 0 {
                        format!("Earshot — {pending} approval{} waiting", if pending == 1 { "" } else { "s" })
                    } else {
                        "Earshot — Ready".to_string()
                    };
                    if let Some(tray) = ui_handle.tray_by_id("earshot-tray") {
                        let _ = tray.set_tooltip(Some(tip));
                    }
                    let _ = ui_handle.emit("earshot-state", &payload);
                }
            });

            // 6. Background OS Poller (Now Playing SMTC, Call Auto-Silence, Keep-Awake, Buds Discovery)
            let poll_state = app_state.clone();
            tauri::async_runtime::spawn(async move {
                let mut tick: u64 = 0;
                loop {
                    tokio::time::sleep(std::time::Duration::from_secs(3)).await;
                    tick += 1;

                    let media = win_platform::poll_now_playing();
                    let in_call = win_platform::is_microphone_in_use();
                    let buds_scan = if tick % 4 == 1 {
                        nothing_protocol::scan_paired_nothing_buds()
                    } else {
                        None
                    };

                    let changed = {
                        let mut st = poll_state.inner.lock().unwrap();
                        let mut dirty = false;
                        if st.media.title != media.title || st.media.playing != media.playing {
                            st.media = media;
                            dirty = true;
                        }
                        if st.in_call != in_call {
                            st.in_call = in_call;
                            dirty = true;
                        }
                        if let Some((name, _addr)) = buds_scan {
                            if !st.buds.connected || st.buds.device_name.as_deref() != Some(&name) {
                                st.buds.connected = true;
                                st.buds.device_name = Some(name);
                                dirty = true;
                            }
                        }
                        // Keep-Awake while any agent session is actively running
                        let keep_awake = st.settings.auto_keep_awake
                            && st.sessions.values().any(|s| s.status == models::AgentSessionStatus::Running);
                        win_platform::set_keep_awake(keep_awake);
                        dirty
                    };

                    if changed {
                        poll_state.bump_revision();
                    }

                    // Check for signed updates once shortly after startup
                    if tick == 3 {
                        let (auto, ch) = {
                            let st = poll_state.inner.lock().unwrap();
                            (st.settings.check_updates_auto, st.settings.update_channel.clone())
                        };
                        if auto {
                            if let Some(upd) = updater::check_for_updates(&ch).await {
                                poll_state.inner.lock().unwrap().available_update = Some(upd);
                                poll_state.bump_revision();
                            }
                        }
                    }
                }
            });

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_ui_state,
            set_hud_expanded,
            open_window,
            hide_window,
            decide_approval,
            approve_all_safe,
            generate_pairing_qr,
            resolve_pairing_claim,
            revoke_device,
            update_settings,
            install_agent_hooks,
            control_media,
            set_snooze,
            set_buds_noise,
            set_buds_eq,
            test_voice_announcement,
            check_updates_now,
        ])
        .run(tauri::generate_context!())
        .expect("error while running Earshot for Windows");
}
