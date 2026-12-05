package com.nothingpilot.mobile;

/**
 * Pure update comparison policy.
 * Always compares monotonic integer `versionCode`, NEVER `versionName` strings,
 * so transitioning from 1.0.1 (versionCode 2) to 0.2.0 (versionCode 3) counts as newer.
 */
public final class UpdateVersionPolicy {
    public static boolean isUpdateAvailable(int installedVersionCode, int latestVersionCode) {
        return latestVersionCode > installedVersionCode;
    }
}
