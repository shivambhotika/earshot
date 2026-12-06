package com.nothingpilot.mobile;

/**
 * Single source of truth for the Earshot brand on Android.
 * Changing the name or adding a custom update domain is a one-line edit here + strings.xml + rebuild.
 */
public final class Brand {
    private Brand() {}

    public static final String APP_NAME = "Earshot";
    public static final String APP_VERSION = "1.0.0";
    public static final int APP_VERSION_CODE = 9;

    /** Update base URLs tried in order. Prepend the new domain once live; keep legacy fallback >= 12 months. */
    public static final String[] UPDATE_BASE_URLS = new String[] {
        "https://nothing-pilot.vercel.app"
    };

    public static final String CHANNEL_WATCH_NAME = "Earshot Background Link";
    public static final String NON_AFFILIATION =
        "Earshot is an independent project and is not affiliated with Nothing Technology Ltd.";
}
