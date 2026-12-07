//! Fast headless CLI & AI agent hook shim (`earshot.exe hook claude <Event>`, `doctor`, `notify`, `install-hooks`).
//! Runs in ~3ms without spawning WebView2.

use crate::brand::{DEFAULT_PORT, VERSION};
use crate::humanizer;
use serde_json::{json, Value};
use std::io::Read;
use std::path::{Path, PathBuf};

/// Returns `Some(exit_code)` if CLI args handled a headless subcommand, or `None` to launch the GUI app.
pub fn maybe_run_cli(args: &[String]) -> Option<i32> {
    let sub = args.get(1)?.as_str();
    match sub {
        "--version" | "-V" | "version" => {
            println!("Earshot {VERSION} (Windows)");
            Some(0)
        }
        "hook" => {
            let harness = args.get(2).map(|s| s.as_str()).unwrap_or("claude");
            let event = args.get(3).map(|s| s.as_str()).unwrap_or("PreToolUse");
            Some(run_hook(harness, event))
        }
        "doctor" => Some(run_doctor()),
        "install-hooks" => match install_all_hooks() {
            Ok(installed) => {
                println!("Installed Earshot hooks for: {}", installed.join(", "));
                Some(0)
            }
            Err(e) => {
                eprintln!("Hook installation failed: {e}");
                Some(1)
            }
        },
        "notify" => {
            let msg = args[2..].join(" ");
            Some(run_notify(&msg))
        }
        "uninstall" => Some(run_uninstall()),
        _ => None,
    }
}

pub fn data_dir() -> PathBuf {
    dirs::data_local_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join("Earshot")
}

pub fn load_local_token() -> Option<String> {
    let p = data_dir().join("local-token.txt");
    std::fs::read_to_string(p)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

/// Detects installed AI coding tools on Windows (`Claude Code`, `Cursor`, `Codex`, `Windsurf`, `OpenCode`).
pub fn detect_installed_tools() -> Vec<String> {
    let mut found = Vec::new();
    let Some(home) = dirs::home_dir() else {
        return found;
    };
    if home.join(".claude").exists() {
        found.push("Claude Code".to_string());
    }
    if home.join(".cursor").exists()
        || dirs::config_dir().map(|d| d.join("Cursor").exists()).unwrap_or(false)
    {
        found.push("Cursor".to_string());
    }
    if home.join(".codex").exists() {
        found.push("Codex".to_string());
    }
    if home.join(".codeium").join("windsurf").exists() {
        found.push("Windsurf".to_string());
    }
    if home.join(".opencode").exists() {
        found.push("OpenCode".to_string());
    }
    found
}

/// Installs Earshot hooks into `~/.claude/settings.json` safely without clobbering existing user settings.
pub fn install_all_hooks() -> Result<Vec<String>, String> {
    let home = dirs::home_dir().ok_or("Could not locate user home directory")?;
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let exe_str = exe.display().to_string();

    let claude_dir = home.join(".claude");
    std::fs::create_dir_all(&claude_dir).map_err(|e| e.to_string())?;
    let settings_path = claude_dir.join("settings.json");

    let mut root: Value = if settings_path.exists() {
        let raw = std::fs::read_to_string(&settings_path).unwrap_or_else(|_| "{}".to_string());
        serde_json::from_str(&raw).unwrap_or_else(|_| json!({}))
    } else {
        json!({})
    };

    let hooks = root
        .as_object_mut()
        .ok_or("settings.json is not a JSON object")?
        .entry("hooks")
        .or_insert_with(|| json!({}));

    let hooks_obj = hooks.as_object_mut().ok_or("hooks is not a JSON object")?;

    for event in ["PreToolUse", "Stop", "Notification"] {
        let cmd = format!("\"{exe_str}\" hook claude {event}");
        let entry = json!({
            "matcher": "",
            "hooks": [{ "type": "command", "command": cmd }]
        });
        let arr = hooks_obj
            .entry(event)
            .or_insert_with(|| json!([]))
            .as_array_mut()
            .ok_or("hook event is not an array")?;

        let already = arr.iter().any(|item| item.to_string().contains("hook claude"));
        if !already {
            arr.push(entry);
        }
    }

    let formatted = serde_json::to_string_pretty(&root).map_err(|e| e.to_string())?;
    std::fs::write(&settings_path, formatted).map_err(|e| e.to_string())?;

    let mut installed = vec!["Claude Code".to_string()];
    for t in detect_installed_tools() {
        if !installed.contains(&t) {
            installed.push(t);
        }
    }
    Ok(installed)
}

fn run_hook(harness: &str, event: &str) -> i32 {
    let mut stdin_buf = String::new();
    let _ = std::io::stdin().read_to_string(&mut stdin_buf);
    let payload: Value = serde_json::from_str(&stdin_buf).unwrap_or_else(|_| json!({}));

    let Some(token) = load_local_token() else {
        return 0; // Earshot not initialized — fail open so user isn't blocked
    };

    let client = match reqwest::blocking::Client::builder()
        .timeout(std::time::Duration::from_secs(300))
        .build()
    {
        Ok(c) => c,
        Err(_) => return 0,
    };

    let cwd = payload
        .get("cwd")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let repo_name = Path::new(&cwd)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("workspace")
        .to_string();
    let session_id = payload
        .get("session_id")
        .and_then(|v| v.as_str())
        .unwrap_or("local-session")
        .to_string();

    if event.eq_ignore_ascii_case("PreToolUse") {
        let tool_name = payload
            .get("tool_name")
            .and_then(|v| v.as_str())
            .unwrap_or("Tool");
        let tool_input = payload.get("tool_input").cloned().unwrap_or_else(|| json!({}));
        let raw_cmd = tool_input
            .get("command")
            .or_else(|| tool_input.get("file_path"))
            .or_else(|| tool_input.get("path"))
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let diff_preview = humanizer::build_diff_preview(
            tool_input.get("old_string").and_then(|v| v.as_str()),
            tool_input.get("new_string").and_then(|v| v.as_str()),
        );

        let req_body = json!({
            "sessionId": session_id,
            "agentName": harness,
            "repoName": repo_name,
            "repoPath": cwd,
            "toolName": tool_name,
            "rawCommand": raw_cmd,
            "diffPreview": diff_preview
        });

        let Ok(resp) = client
            .post(format!("http://127.0.0.1:{DEFAULT_PORT}/v1/approvals"))
            .header("Authorization", format!("Bearer {token}"))
            .json(&req_body)
            .send()
        else {
            return 0; // Earshot not running — fail open
        };

        if let Ok(dec) = resp.json::<Value>() {
            let resolution = dec.get("resolution").and_then(|v| v.as_str()).unwrap_or("passthrough");
            let steer = dec.get("steerMessage").and_then(|v| v.as_str());
            match resolution {
                "allow" => {
                    println!(
                        "{}",
                        json!({
                            "hookSpecificOutput": {
                                "hookEventName": "PreToolUse",
                                "permissionDecision": "allow",
                                "permissionDecisionReason": "Approved via Earshot"
                            }
                        })
                    );
                }
                "deny" => {
                    let reason = steer.unwrap_or("Denied via Earshot");
                    println!(
                        "{}",
                        json!({
                            "hookSpecificOutput": {
                                "hookEventName": "PreToolUse",
                                "permissionDecision": "deny",
                                "permissionDecisionReason": reason
                            }
                        })
                    );
                }
                _ => {} // passthrough: let Claude Code's normal prompt run
            }
        }
    } else {
        let ev_kind = if event.eq_ignore_ascii_case("Stop") { "completed" } else { "info" };
        let summary = payload
            .get("message")
            .or_else(|| payload.get("summary"))
            .and_then(|v| v.as_str())
            .unwrap_or("Agent finished")
            .to_string();
        let _ = client
            .post(format!("http://127.0.0.1:{DEFAULT_PORT}/v1/events"))
            .header("Authorization", format!("Bearer {token}"))
            .json(&json!({
                "sessionId": session_id,
                "agentName": harness,
                "repoName": repo_name,
                "event": ev_kind,
                "summary": summary
            }))
            .send();
    }
    0
}

fn run_notify(msg: &str) -> i32 {
    let Some(token) = load_local_token() else {
        eprintln!("Earshot is not running.");
        return 1;
    };
    let Ok(client) = reqwest::blocking::Client::builder()
        .timeout(std::time::Duration::from_secs(5))
        .build()
    else {
        return 1;
    };
    match client
        .post(format!("http://127.0.0.1:{DEFAULT_PORT}/v1/notify"))
        .header("Authorization", format!("Bearer {token}"))
        .json(&json!({ "text": msg, "level": "info" }))
        .send()
    {
        Ok(r) if r.status().is_success() => 0,
        _ => {
            eprintln!("Could not reach Earshot bridge on 127.0.0.1:{DEFAULT_PORT}");
            1
        }
    }
}

fn run_doctor() -> i32 {
    println!("Earshot Doctor v{VERSION} (Windows)");
    println!("────────────────────────────────────────");
    println!("Data dir:   {}", data_dir().display());
    println!("Tools:      {:?}", detect_installed_tools());

    let client = reqwest::blocking::Client::builder()
        .timeout(std::time::Duration::from_secs(2))
        .build();
    match client.and_then(|c| c.get(format!("http://127.0.0.1:{DEFAULT_PORT}/mobile/")).send()) {
        Ok(r) if r.status().is_success() => println!("Bridge:     RUNNING (http://127.0.0.1:{DEFAULT_PORT})"),
        _ => println!("Bridge:     STOPPED (start Earshot to activate)"),
    }
    0
}

fn run_uninstall() -> i32 {
    println!("Uninstalling Earshot hooks and startup entries...");
    // 1. Remove Launch at Login registry key
    let _ = crate::win_platform::set_launch_at_login(false);

    // 2. Clean Earshot entries from ~/.claude/settings.json (preserving all other user config)
    if let Some(home) = dirs::home_dir() {
        let settings_path = home.join(".claude").join("settings.json");
        if settings_path.exists() {
            if let Ok(raw) = std::fs::read_to_string(&settings_path) {
                let _ = std::fs::write(home.join(".claude").join("settings.json.earshot-backup"), &raw);
                if let Ok(mut root) = serde_json::from_str::<Value>(&raw) {
                    if let Some(hooks_obj) = root.get_mut("hooks").and_then(|h| h.as_object_mut()) {
                        for (_, arr_val) in hooks_obj.iter_mut() {
                            if let Some(arr) = arr_val.as_array_mut() {
                                arr.retain(|item| !item.to_string().contains("hook claude"));
                            }
                        }
                    }
                    if let Ok(pretty) = serde_json::to_string_pretty(&root) {
                        let _ = std::fs::write(&settings_path, pretty);
                    }
                }
            }
        }
    }

    // 3. Remove Start Menu shortcut if present
    if let Some(roaming) = dirs::config_dir() {
        let lnk = roaming
            .join("Microsoft")
            .join("Windows")
            .join("Start Menu")
            .join("Programs")
            .join("Earshot.lnk");
        let _ = std::fs::remove_file(lnk);
    }

    println!("Removed Earshot hooks (backup saved at ~/.claude/settings.json.earshot-backup), startup item, and Start Menu shortcut.");
    println!("To delete pairing keys & app files, remove %LOCALAPPDATA%\\Earshot and %LOCALAPPDATA%\\Programs\\Earshot.");
    0
}
