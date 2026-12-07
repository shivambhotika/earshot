//! Native Windows OS integrations:
//! - Universal Now Playing & Media Controls (WinRT GlobalSystemMediaTransportControls)
//! - Call Auto-Silence (Windows Privacy Microphone Active-In-Use Registry check)
//! - Non-blocking Windows TTS voice announcements
//! - Auto-Keep-Awake (SetThreadExecutionState)
//! - Launch at Login (HKCU\Software\Microsoft\Windows\CurrentVersion\Run)
//! - Private LAN IPv4 + hostname discovery

use crate::models::MediaNowPlaying;

pub fn machine_name() -> String {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| "Windows PC".to_string())
}

pub fn local_lan_ip() -> String {
    local_ip_address::local_ip()
        .map(|ip| ip.to_string())
        .unwrap_or_else(|_| "127.0.0.1".to_string())
}

/// Speaks a short status announcement asynchronously on Windows (non-blocking, zero extra deps).
#[cfg(target_os = "windows")]
pub fn speak_async(text: String) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x08000000;
    let clean: String = text
        .chars()
        .filter(|c| !matches!(c, '\'' | '"' | '`' | '$' | ';' | '|' | '\n' | '\r'))
        .take(180)
        .collect();
    if clean.is_empty() {
        return;
    }
    std::thread::spawn(move || {
        let script = format!(
            "Add-Type -AssemblyName System.Speech; $s = New-Object System.Speech.Synthesis.SpeechSynthesizer; $s.Rate = 1; $s.Speak('{clean}');"
        );
        let _ = std::process::Command::new("powershell.exe")
            .args(["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", &script])
            .creation_flags(CREATE_NO_WINDOW)
            .output();
    });
}

#[cfg(not(target_os = "windows"))]
pub fn speak_async(_text: String) {}

/// Detects whether any Windows app (Zoom, Teams, Discord, Chrome Meet, Slack) is actively using the microphone.
#[cfg(target_os = "windows")]
pub fn is_microphone_in_use() -> bool {
    use windows::core::PCWSTR;
    use windows::Win32::System::Registry::{
        RegCloseKey, RegEnumKeyExW, RegOpenKeyExW, RegQueryValueExW, HKEY, HKEY_CURRENT_USER, KEY_READ,
    };

    fn check_branch(subpath: &str) -> bool {
        let wide: Vec<u16> = subpath.encode_utf16().chain(std::iter::once(0)).collect();
        let mut root = HKEY::default();
        let ok = unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, PCWSTR(wide.as_ptr()), 0, KEY_READ, &mut root).is_ok() };
        if !ok {
            return false;
        }
        let mut idx = 0u32;
        let mut active = false;
        loop {
            let mut name_buf = [0u16; 256];
            let mut name_len = name_buf.len() as u32;
            let res = unsafe {
                RegEnumKeyExW(
                    root,
                    idx,
                    windows::core::PWSTR(name_buf.as_mut_ptr()),
                    &mut name_len,
                    None,
                    windows::core::PWSTR::null(),
                    None,
                    None,
                )
            };
            if res.is_err() {
                break;
            }
            idx += 1;
            let mut child = HKEY::default();
            if unsafe { RegOpenKeyExW(root, PCWSTR(name_buf.as_ptr()), 0, KEY_READ, &mut child).is_ok() } {
                let val_name: Vec<u16> = "LastUsedTimeStop\0".encode_utf16().collect();
                let mut val_data = [0u8; 8];
                let mut val_size = val_data.len() as u32;
                let q = unsafe {
                    RegQueryValueExW(
                        child,
                        PCWSTR(val_name.as_ptr()),
                        None,
                        None,
                        Some(val_data.as_mut_ptr()),
                        Some(&mut val_size),
                    )
                };
                unsafe { let _ = RegCloseKey(child); }
                // LastUsedTimeStop == 0 means the app is CURRENTLY holding the microphone open.
                if q.is_ok() && val_size == 8 && u64::from_le_bytes(val_data) == 0 {
                    active = true;
                    break;
                }
            }
        }
        unsafe { let _ = RegCloseKey(root); }
        active
    }

    check_branch(r"SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\NonPackaged")
        || check_branch(r"SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone")
}

#[cfg(not(target_os = "windows"))]
pub fn is_microphone_in_use() -> bool {
    false
}

/// Reads active system media playback via WinRT GlobalSystemMediaTransportControls (works for Chrome, Edge, Spotify, VLC, etc.).
#[cfg(target_os = "windows")]
pub fn poll_now_playing() -> MediaNowPlaying {
    use windows::Media::Control::{
        GlobalSystemMediaTransportControlsSessionManager,
        GlobalSystemMediaTransportControlsSessionPlaybackStatus,
    };

    let Ok(mgr_op) = GlobalSystemMediaTransportControlsSessionManager::RequestAsync() else {
        return MediaNowPlaying::default();
    };
    let Ok(mgr) = mgr_op.get() else {
        return MediaNowPlaying::default();
    };
    let Ok(session) = mgr.GetCurrentSession() else {
        return MediaNowPlaying::default();
    };

    let playing = session
        .GetPlaybackInfo()
        .and_then(|p| p.PlaybackStatus())
        .map(|s| s == GlobalSystemMediaTransportControlsSessionPlaybackStatus::Playing)
        .unwrap_or(false);

    let source_app = session
        .SourceAppUserModelId()
        .map(|s| s.to_string())
        .unwrap_or_default();

    let (title, artist) = session
        .TryGetMediaPropertiesAsync()
        .ok()
        .and_then(|op| op.get().ok())
        .map(|props| {
            let t = props.Title().map(|s| s.to_string()).unwrap_or_default();
            let a = props.Artist().map(|s| s.to_string()).unwrap_or_default();
            (t, a)
        })
        .unwrap_or_default();

    MediaNowPlaying {
        active: !title.is_empty(),
        playing,
        title,
        artist,
        source_app,
    }
}

#[cfg(not(target_os = "windows"))]
pub fn poll_now_playing() -> MediaNowPlaying {
    MediaNowPlaying::default()
}

/// Sends a media transport command (`playpause` | `next` | `previous`) via WinRT SMTC.
#[cfg(target_os = "windows")]
pub fn control_media(action: &str) -> bool {
    use windows::Media::Control::GlobalSystemMediaTransportControlsSessionManager;

    let Ok(mgr_op) = GlobalSystemMediaTransportControlsSessionManager::RequestAsync() else {
        return false;
    };
    let Ok(mgr) = mgr_op.get() else {
        return false;
    };
    let Ok(session) = mgr.GetCurrentSession() else {
        return false;
    };
    match action.to_lowercase().as_str() {
        "playpause" | "toggle" => session.TryTogglePlayPauseAsync().and_then(|o| o.get()).unwrap_or(false),
        "play" => session.TryPlayAsync().and_then(|o| o.get()).unwrap_or(false),
        "pause" => session.TryPauseAsync().and_then(|o| o.get()).unwrap_or(false),
        "next" => session.TrySkipNextAsync().and_then(|o| o.get()).unwrap_or(false),
        "previous" | "prev" => session.TrySkipPreviousAsync().and_then(|o| o.get()).unwrap_or(false),
        _ => false,
    }
}

#[cfg(not(target_os = "windows"))]
pub fn control_media(_action: &str) -> bool {
    false
}

/// Prevents Windows idle sleep while agents are actively running.
#[cfg(target_os = "windows")]
pub fn set_keep_awake(active: bool) {
    use windows::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS, ES_SYSTEM_REQUIRED};
    unsafe {
        if active {
            let _ = SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED);
        } else {
            let _ = SetThreadExecutionState(ES_CONTINUOUS);
        }
    }
}

#[cfg(not(target_os = "windows"))]
pub fn set_keep_awake(_active: bool) {}

/// Enables or disables Launch at Login via `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\Earshot`.
#[cfg(target_os = "windows")]
pub fn set_launch_at_login(enabled: bool) -> Result<(), String> {
    use windows::core::PCWSTR;
    use windows::Win32::System::Registry::{
        RegCloseKey, RegDeleteValueW, RegOpenKeyExW, RegSetValueExW, HKEY, HKEY_CURRENT_USER, KEY_WRITE, REG_SZ,
    };

    let run_path: Vec<u16> = "Software\\Microsoft\\Windows\\CurrentVersion\\Run\0".encode_utf16().collect();
    let val_name: Vec<u16> = "Earshot\0".encode_utf16().collect();
    let mut key = HKEY::default();
    unsafe {
        RegOpenKeyExW(HKEY_CURRENT_USER, PCWSTR(run_path.as_ptr()), 0, KEY_WRITE, &mut key)
            .ok()
            .map_err(|e| format!("RegOpenKeyExW failed: {e}"))?;
        let res = if enabled {
            let exe = std::env::current_exe().map_err(|e| e.to_string())?;
            let quoted = format!("\"{}\"\0", exe.display());
            let wide: Vec<u16> = quoted.encode_utf16().collect();
            let bytes: &[u8] = std::slice::from_raw_parts(wide.as_ptr() as *const u8, wide.len() * 2);
            RegSetValueExW(key, PCWSTR(val_name.as_ptr()), 0, REG_SZ, Some(bytes))
                .ok()
                .map_err(|e| format!("RegSetValueExW failed: {e}"))
        } else {
            let _ = RegDeleteValueW(key, PCWSTR(val_name.as_ptr()));
            Ok(())
        };
        let _ = RegCloseKey(key);
        res
    }
}

#[cfg(not(target_os = "windows"))]
pub fn set_launch_at_login(_enabled: bool) -> Result<(), String> {
    Ok(())
}
