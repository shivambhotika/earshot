import Foundation

/// Single source of truth for the Earshot brand on macOS & CLI.
/// Changing the product name or adding a custom domain is a one-line edit here + rebuild.
public enum Brand {
    public static let appName = "Earshot"
    public static let cliName = "earshot"
    public static let legacyAppName = "Nothing Pilot"
    public static let legacyCLIName = "pilot"
    public static let version = "1.0.0"

    /// Kept unchanged in 1.0 so existing macOS permissions, Keychain items, and OTA updates keep working.
    public static let bundleIdentifier = "com.nothingpilot.app"
    public static let keychainService = "com.nothingpilot.app.pairing"
    public static let mcpServerKey = "earshot"
    public static let legacyMCPServerKeys = ["nothing_pilot", "nothing-pilot"]

    /// Update manifest base URLs tried in order. Add the new custom domain first once purchased;
    /// keep `nothing-pilot.vercel.app` as fallback for at least 12 months.
    public static let updateBaseURLs: [String] = [
        "https://nothing-pilot.vercel.app"
    ]

    public static let oneLiner = "Walk away from your desk. Your AI agents keep working."
    public static let shortDescription =
        "Earshot tells you in your earbuds when Claude Code, Codex, Cursor or Gemini needs you. " +
        "Approve safe steps with a tap; dangerous steps always need your screen."
    public static let nonAffiliationNotice =
        "Earshot is an independent project and is not affiliated with Nothing Technology Ltd."
}
