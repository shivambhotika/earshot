#!/usr/bin/env python3
"""Renders site/assets/og.png (1200x630) using Pillow and the Ear Prompt icon from brand/."""
import os
from PIL import Image, ImageDraw, ImageFont

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT_PATH = os.path.join(REPO_ROOT, "site", "assets", "og.png")
ICON_PATH = os.path.join(REPO_ROOT, "mobile", "icons", "icon-512.png")
DOTO_WOFF2 = os.path.join(REPO_ROOT, "site", "assets", "fonts", "doto-700.woff2")
MONO_WOFF2 = os.path.join(REPO_ROOT, "site", "assets", "fonts", "space-mono-700.woff2")

W, H = 1200, 630
img = Image.new("RGB", (W, H), (0, 0, 0))
draw = ImageDraw.Draw(img)

# Faint 16px dot-matrix background
for y in range(8, H, 16):
    for x in range(8, W, 16):
        draw.rectangle((x, y, x + 1, y + 1), fill=(26, 26, 26))

# Thin 1px outer frame inset
draw.rectangle((24, 24, W - 25, H - 25), outline=(34, 34, 34), width=1)

# Ear Prompt mark on the left at 280px (reused from brand/make-icons.py output)
if os.path.exists(ICON_PATH):
    icon = Image.open(ICON_PATH).convert("RGBA").resize((280, 280), Image.Resampling.LANCZOS)
    img.paste(icon, (88, (H - 280) // 2), icon)

# Load fonts (Pillow supports TTF/OTF; fall back to macOS Menlo/SF Mono if woff2 unsupported by Pillow build)
def load_font(candidates, size):
    for path in candidates:
        if path and os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except Exception:
                continue
    return ImageFont.load_default()

headline_font = load_font([
    DOTO_WOFF2,
    "/System/Library/Fonts/Supplemental/Courier New Bold.ttf",
    "/System/Library/Fonts/Menlo.ttc",
], 76)

label_font = load_font([
    MONO_WOFF2,
    "/System/Library/Fonts/Menlo.ttc",
    "/System/Library/Fonts/Supplemental/Courier New.ttf",
], 20)

sub_font = load_font([
    "/System/Library/Fonts/Helvetica.ttc",
    "/System/Library/Fonts/SFNS.ttf",
], 26)

# Right column typography
tx = 428
draw.text((tx, 148), "FREE · OPEN SOURCE · MACOS 14+", font=label_font, fill=(153, 153, 153))
draw.text((tx, 200), "YOUR AGENTS,\nIN YOUR EARS.", font=headline_font, fill=(255, 255, 255), spacing=10)
draw.text((tx, 398), "Approve safe steps from your Nothing buds.\nRisky commands always wait for your eyes.", font=sub_font, fill=(200, 200, 200), spacing=10)

# Bottom right brand mark + single red signal dot
draw.ellipse((W - 260, H - 72, W - 248, H - 60), fill=(215, 25, 33))
draw.text((W - 236, H - 78), "NOTHING PILOT", font=label_font, fill=(232, 232, 232))

img.save(OUT_PATH, "PNG", optimize=True)
print(f"✓ Generated {OUT_PATH} ({os.path.getsize(OUT_PATH)} bytes)")
