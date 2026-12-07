//! Single source of truth for Earshot branding & pinned release constants on Windows.

pub const APP_NAME: &str = "Earshot";
pub const CLI_NAME: &str = "earshot";
pub const VERSION: &str = "1.2.0";
pub const DEFAULT_PORT: u16 = 47321;
pub const BUNDLE_IDENTIFIER: &str = "com.nothingpilot.app";

/// Pinned Ed25519 public key used to verify `release.json.sig` and `release-beta.json.sig`.
pub const PINNED_UPDATE_PUBKEY_B64: &str = "aNEDBLc56nP6Gd828G1SWNGi8EZ1Eo1OMvhSQfU8Lts=";

/// Update manifest base URLs tried in order (primary + 12-month legacy fallback).
pub const UPDATE_BASE_URLS: &[&str] = &[
    "https://tryearshot.vercel.app",
    "https://nothing-pilot.vercel.app",
];

/// Allowed download hosts for OTA updates (hard-pinned to GitHub Releases).
pub const ALLOWED_DOWNLOAD_HOSTS: &[&str] = &[
    "github.com",
    "objects.githubusercontent.com",
];

pub const ONE_LINER: &str = "Walk away from your desk. Your AI agents keep working.";
pub const NON_AFFILIATION_NOTICE: &str =
    "Earshot is an independent project and is not affiliated with Nothing Technology Ltd.";
