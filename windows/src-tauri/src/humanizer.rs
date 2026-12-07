//! Turns raw agent tool calls into crisp, scannable plain-English summaries and inline diff previews.

pub fn humanize(tool_name: &str, raw_command: &str, repo_name: &str) -> String {
    let tool = tool_name.trim();
    let cmd = raw_command.trim();
    let lower_tool = tool.to_lowercase();

    if cmd.is_empty() {
        return format!("{tool} in {repo_name}");
    }

    match lower_tool.as_str() {
        "bash" | "shell" | "powershell" | "cmd" | "terminal" => {
            let one_line = cmd.lines().next().unwrap_or(cmd).trim();
            let shortened = truncate_str(one_line, 72);
            format!("Run `{shortened}`")
        }
        "edit" | "write" | "write_file" | "edit_file" | "multiedit" => {
            let target = cmd.lines().next().unwrap_or(cmd).trim();
            let base = target
                .rsplit(|c| c == '/' || c == '\\')
                .next()
                .unwrap_or(target);
            format!("Edit {}", truncate_str(base, 48))
        }
        "read" | "read_file" | "view_file" => {
            let target = cmd.lines().next().unwrap_or(cmd).trim();
            let base = target
                .rsplit(|c| c == '/' || c == '\\')
                .next()
                .unwrap_or(target);
            format!("Read {}", truncate_str(base, 48))
        }
        _ => format!("{tool}: {}", truncate_str(cmd.lines().next().unwrap_or(cmd), 60)),
    }
}

/// Builds a compact 4-line inline diff preview from old/new strings when available.
pub fn build_diff_preview(old_str: Option<&str>, new_str: Option<&str>) -> Option<String> {
    let mut lines = Vec::new();
    if let Some(old) = old_str {
        for l in old.lines().take(2) {
            lines.push(format!("- {}", truncate_str(l.trim_end(), 88)));
        }
    }
    if let Some(new) = new_str {
        for l in new.lines().take(2) {
            lines.push(format!("+ {}", truncate_str(l.trim_end(), 88)));
        }
    }
    if lines.is_empty() {
        None
    } else {
        Some(lines.join("\n"))
    }
}

fn truncate_str(s: &str, max_chars: usize) -> String {
    let mut out: String = s.chars().take(max_chars).collect();
    if s.chars().count() > max_chars {
        out.push('…');
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn humanizes_windows_paths() {
        assert_eq!(humanize("Edit", r"C:\Users\dev\app\src\main.rs", "app"), "Edit main.rs");
        assert_eq!(humanize("PowerShell", "cargo test --all", "app"), "Run `cargo test --all`");
    }

    #[test]
    fn builds_four_line_diff() {
        let diff = build_diff_preview(Some("let x = 1;\nlet y = 2;\nlet z = 3;"), Some("let x = 42;")).unwrap();
        assert_eq!(diff.lines().count(), 3);
        assert!(diff.contains("- let x = 1;"));
        assert!(diff.contains("+ let x = 42;"));
    }
}
