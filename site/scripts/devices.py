#!/usr/bin/env python3
"""Parses macos/NothingProtocol/Sources/NothingProtocol/DeviceCatalog.swift
and writes site/assets/devices.json so the website's Supported Devices table
never drifts from the Swift source of truth.
"""
import json, os, re

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
CATALOG_PATH = os.path.join(
    REPO_ROOT, "macos", "NothingProtocol", "Sources", "NothingProtocol", "DeviceCatalog.swift"
)
OUT_PATH = os.path.join(REPO_ROOT, "site", "assets", "devices.json")

with open(CATALOG_PATH, "r", encoding="utf-8") as f:
    src = f.read()

start = src.index("public static let allModels: [DeviceCapabilities] = [")
end = src.index("].sorted {", start)
block = src[start:end]

entries = re.findall(r"DeviceCapabilities\((.*?)\n\s*\)", block, re.S)
devices = []
for raw in entries:
    def field(name, default=None):
        m = re.search(rf"\b{name}\s*:\s*([^,\n]+)", raw)
        return m.group(1).strip() if m else default

    model = field("modelName", "").strip('"')
    brand = field("brand", ".nothing").lstrip(".")
    anc = field("supportsANC") == "true"
    in_ear = field("supportsInEarDetection") == "true"
    ring_style = field("ringStyle", ".buds").lstrip(".")
    has_dial = field("hasSmartDial", "false") == "true"
    explicit_ctrl = field("controlStyle")
    eq_profile = field("eq", ".nothingStandard").lstrip(".")

    dual_list = field("dualListVerified", "false") == "true"
    dual_connect = field("dualConnectVerified", "false") == "true"
    gesture_read = field("gestureReadVerified", "false") == "true"
    gesture_write = field("gestureWriteVerified", "false") == "true"

    # Custom 3-band EQ exists only for profiles with a customPresetID
    has_custom_eq = eq_profile not in ("nothingNoCustom", "cmfNoDirac")
    custom_eq_label = "✓" if has_custom_eq else "—"

    if dual_list and dual_connect:
        dual_label = "✓"
    elif dual_list:
        dual_label = "VIEW ONLY"
    else:
        dual_label = "—"

    if gesture_read and gesture_write:
        gestures_label = "✓"
    elif gesture_read:
        gestures_label = "VIEW ONLY"
    else:
        gestures_label = "—"

    if explicit_ctrl:
        gesture = explicit_ctrl.lstrip(".")
    elif ring_style == "headphone":
        gesture = "tapAndDial" if has_dial else "button"
    elif has_dial:
        gesture = "tapAndDial"
    elif brand == "cmf":
        gesture = "tap"
    else:
        gesture = "pinch"

    gesture_label = {
        "pinch": "Pinch",
        "tap": "Tap",
        "tapAndDial": "Tap / Dial",
        "button": "Button",
    }.get(gesture, "Pinch")

    devices.append({
        "model": model,
        "brand": brand.upper(),
        "gesture": gesture_label,
        "anc": anc,
        "eq": True,
        "customEq": custom_eq_label,
        "dual": dual_label,
        "gestures": gestures_label,
        "ring": ring_style != "none",
        "inEar": in_ear,
    })

# Group NOTHING first, then CMF, preserving catalog order within each group
ordered = [d for d in devices if d["brand"] == "NOTHING"] + [d for d in devices if d["brand"] == "CMF"]

with open(OUT_PATH, "w", encoding="utf-8") as f:
    json.dump({"count": len(ordered), "models": ordered}, f, indent=2)
    f.write("\n")

print(f"✓ Generated {OUT_PATH} ({len(ordered)} models: "
      f"{sum(1 for d in ordered if d['brand']=='NOTHING')} Nothing, "
      f"{sum(1 for d in ordered if d['brand']=='CMF')} CMF)")
