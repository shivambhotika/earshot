# Optional Nothing Glyph Developer Kit (`glyph-sdk.jar`)

## License Status (Verified 2026-12-05)
The official Nothing repository (`Nothing-Developer-Programme/Glyph-Developer-Kit`) currently has **no open-source license file** (`license: null` on GitHub) and distributes `sdk/glyph-matrix-sdk-2.0.aar` without an explicit redistribution grant.

Because Nothing Pilot is MIT-licensed, we **do not vendor or redistribute** Nothing's binary SDK in this repository. Instead:
1. `GlyphController.java` invokes `com.nothing.ketchum.GlyphManager` via reflection so non-Nothing phones and standard builds run with zero crashes.
2. If you want full hardware Glyph support in a personal build:
   - Download the official AAR from `https://github.com/Nothing-Developer-Programme/Glyph-Developer-Kit` (`sdk/glyph-matrix-sdk-2.0.aar`).
   - Extract `classes.jar` from the AAR and copy it here as `mobile/android/libs/glyph-sdk.jar`.
   - Run `./mobile/android/build-apk.sh` — the build script automatically adds any `mobile/android/libs/*.jar` to both `javac` and `d8`.
   - On Android 14–15, enable Nothing's 48-hour debug flag: `adb shell settings put global nt_glyph_interface_debug_enable 1` (not needed on Android 16+).
