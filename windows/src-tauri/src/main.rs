// Prevents additional console window on Windows in release GUI mode.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    let args: Vec<String> = std::env::args().collect();
    // Fast headless CLI path (`earshot.exe hook claude PreToolUse`, `doctor`, `notify`, `install-hooks`, `--version`)
    // Runs in ~3ms without ever launching WebView2.
    if let Some(code) = earshot_lib::hooks::maybe_run_cli(&args) {
        std::process::exit(code);
    }
    earshot_lib::run_gui();
}
