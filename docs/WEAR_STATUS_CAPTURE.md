# Discovering Wear Status (In-Ear vs Out-of-Ear) — Listen-Only Guide

Nothing Pilot **never invents or probes undocumented Bluetooth opcodes**. Existing verified opcodes (`0xC00E` / `0xF004`) read and toggle the *In-Ear Detection setting*, not the live *is-bud-currently-in-ear* sensor state.

To safely discover whether your Nothing or CMF earbuds emit an unsolicited RFCOMM notification when you put a bud in or take it out:

## 1. Run a Guided 3-Run Listen-Only Capture

Either:
- Open Nothing Pilot → **VOICE** tab → **DEVELOPER → WEAR DETECTION CAPTURE**, or
- Run `pilot buds capture` in Terminal.

Capture is **strictly listen-only** (writes `0600` JSONL to `~/Library/Application Support/NothingPilot/captures/<model>-<timestamp>.jsonl`, capped at 5 MB, auto-stops after 10 minutes).

During the capture, perform 3 clean runs (~5 seconds apart), clicking the marker button at each step:
1. **Run 1:** Put both buds in → mark `both_in` → take left out → mark `left_out` → put left in → mark `both_in` → take right out → mark `right_out` → take both out → mark `both_out`.
2. **Run 2:** Repeat.
3. **Run 3:** Repeat.

## 2. Analyze the Capture

Run:
```bash
pilot buds analyze ~/Library/Application\ Support/NothingPilot/captures/<file>.jsonl
```
Or run `WearCaptureAnalyzer.analyze(records:)` on the JSONL file. It ranks every command ID that appeared within 2 seconds of your markers and reports which payload byte indices changed across runs.

## 3. Cross-Check with Android Bluetooth HCI Snoop Log (Optional)

If your buds do not emit an unsolicited frame on macOS RFCOMM, you can cross-check against the official Nothing X Android app:
1. On your Android phone: **Settings → Developer options → Enable Bluetooth HCI snoop log**.
2. Toggle Bluetooth off/on, connect your buds, open Nothing X, and repeat the in/out sequence.
3. Pull the bug report (`adb bugreport`) and open `FS/data/misc/bluetooth/logs/btsnoop_hci.log` in Wireshark (filter `btrfcomm`).

## 4. Prior Art References
- `ear-web` (Nothing / CMF WebBluetooth protocol reference)
- `nothing-x-mac` (macOS RFCOMM protocol reference)
- Gadgetbridge (`NothingEar` / `CMFBuds` device handlers)

## 5. Enabling Once Verified

Only after a command ID and byte layout are confirmed across 3 clean runs on real hardware:
1. Add the verified command ID to `NothingResponse.wearStatus` in `macos/NothingProtocol/Sources/NothingProtocol/Commands.swift`.
2. Set `wearStatusVerified: true` on that specific model in `DeviceCatalog.swift`.
3. Add a regression test in `NothingProtocolTests.swift` with the real captured payload bytes.
