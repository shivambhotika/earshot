import Foundation

/// Single source of truth for the Earshot brand on macOS & CLI.
/// Changing the product name or adding a custom domain is a one-line edit here + rebuild.
public enum Brand {
    public static let appName = "Earshot"
    public static let cliName = "earshot"
    public static let legacyAppName = "Nothing Pilot"
    public static let legacyCLIName = "pilot"
    public static let version = "1.1.0"

    /// Kept unchanged in 1.0 so existing macOS permissions, Keychain items, and OTA updates keep working.
    public static let bundleIdentifier = "com.nothingpilot.app"
    public static let keychainService = "com.nothingpilot.app.pairing"
    /// Pinned SHA-256 fingerprint of the official macOS release signing certificate (`scripts/release-pins.txt`).
    public static let pinnedMacCertSHA256 = "4da8c01d8f0eb78a4248c09bf732f9a8a3813d6a4c45b4ad980cf5350951070b"
    public static let mcpServerKey = "earshot"
    public static let legacyMCPServerKeys = ["nothing_pilot", "nothing-pilot"]

    /// Update manifest base URLs tried in order. Add the new custom domain first once purchased;
    /// keep `nothing-pilot.vercel.app` as fallback for at least 12 months.
    public static let updateBaseURLs: [String] = [
        "https://tryearshot.vercel.app",
        "https://nothing-pilot.vercel.app"
    ]

    public static let oneLiner = "Walk away from your desk. Your AI agents keep working."
    public static let shortDescription =
        "Earshot tells you in your earbuds when Claude Code, Codex, Cursor or Gemini needs you. " +
        "Approve safe steps with a tap; dangerous steps always need your screen."
    public static let nonAffiliationNotice =
        "Earshot is an independent project and is not affiliated with Nothing Technology Ltd."
}
