#!/usr/bin/env python3
"""Generates every Nothing Pilot app icon from one source: the "Ear Prompt" mark.

The mark is a dotted ear with a ">" prompt where the ear canal sits and one red
dot: the agent in your ear. Run from the repo root:

    python3 brand/make-icons.py

Needs Pillow. On macOS it also builds AppIcon.icns with `iconutil`.
"""
import json, math, os, shutil, subprocess, tempfile
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BLACK, WHITE, RED = (0, 0, 0, 255), (245, 245, 245, 255), (215, 25, 33, 255)
OFF_WHITE, INK = (245, 245, 245, 255), (10, 10, 10, 255)


# ---------- geometry (1024 x 1024 design space) ----------

def _arc(cx, cy, r, a0, a1, n=160):
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def _sample(poly, gap):
    pts, acc = [poly[0]], 0.0
    for (x0, y0), (x1, y1) in zip(poly, poly[1:]):
        seg = math.hypot(x1 - x0, y1 - y0)
        d = gap - acc
        while d <= seg:
            t = d / seg
            pts.append((x0 + (x1 - x0) * t, y0 + (y1 - y0) * t))
            d += gap
        acc = seg - (d - gap)
    return pts


EAR = _arc(540, 420, 250, 165, 400) + [(700, 640), (650, 760), (560, 830), (460, 820)]
PROMPT = [(400, 410), (510, 500), (400, 590)]
CURSOR = (600, 590)


def mark(small=False):
    """Returns (white_dots, red_dots) as (x, y, r), centred on 512,512.

    The small variant has fewer, bigger dots so it stays readable at 16-48 px.
    """
    # "tiny" (<=20 px): dots overlap into a solid line, since single dots vanish at that size
    gap, r, red_r = {"tiny": (30, 40, 62), True: (92, 34, 50)}.get(small, (50, 19, 30))
    dots = [(x, y, r) for x, y in _sample(EAR, gap) + _sample(PROMPT, gap)]
    red = [(CURSOR[0], CURSOR[1], red_r)]
    xs = [x for x, _, _ in dots]; ys = [y for _, y, _ in dots]
    dx = 512 - (min(xs) + max(xs)) / 2
    dy = 512 - (min(ys) + max(ys)) / 2
    move = lambda pts: [(x + dx, y + dy, rr) for x, y, rr in pts]
    return move(dots), move(red)


# ---------- rendering ----------

def render(px, shape, theme="dark", small=None, content_scale=1.0, mono=None):
    """shape: 'square' (full bleed), 'rounded' (Nothing tile), 'macos' (Big Sur grid),
    'none' (transparent, mark only). mono: a single RGBA colour for every dot."""
    if small is None:
        small = "tiny" if px <= 20 else px <= 48
    ss = 4
    S = px * ss
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    bg, fg = (BLACK, WHITE) if theme == "dark" else (OFF_WHITE, INK)
    k = S / 1024

    if shape == "square":
        d.rectangle([0, 0, S, S], fill=bg)
    elif shape == "rounded":
        d.rounded_rectangle([0, 0, S - 1, S - 1], radius=228 * k, fill=bg)
    elif shape == "macos":
        # Apple's macOS icon grid: 824 px tile inside 1024, ~185 px corner radius
        inset = 100 * k
        d.rounded_rectangle([inset, inset, S - inset, S - inset], radius=185 * k, fill=bg)
        content_scale *= 824 / 1024

    dots, red = mark(small)
    for group, colour in ((dots, fg), (red, RED)):
        for x, y, r in group:
            x = 512 + (x - 512) * content_scale
            y = 512 + (y - 512) * content_scale
            r = r * content_scale
            c = mono or colour
            d.ellipse([(x - r) * k, (y - r) * k, (x + r) * k, (y + r) * k], fill=c)
    return img.resize((px, px), Image.LANCZOS)


def save(img, *parts):
    path = os.path.join(ROOT, *parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path)
    return path


def svg(shape, theme="dark", small=False):
    bg, fg = ("#000000", "#F5F5F5") if theme == "dark" else ("#F5F5F5", "#0A0A0A")
    out = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">']
    if shape == "rounded":
        out.append(f'<rect width="1024" height="1024" rx="228" fill="{bg}"/>')
    dots, red = mark(small)
    out += [f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r:.1f}" fill="{fg}"/>' for x, y, r in dots]
    out += [f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r:.1f}" fill="#D71921"/>' for x, y, r in red]
    out.append("</svg>")
    return "".join(out)


def write(text, *parts):
    path = os.path.join(ROOT, *parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def main():
    # Source artwork
    write(svg("rounded", "dark"), "brand", "icon", "ear-prompt-dark.svg")
    write(svg("rounded", "light"), "brand", "icon", "ear-prompt-light.svg")
    write(svg("rounded", "dark", small=True), "brand", "icon", "ear-prompt-small.svg")
    write(svg("none", "dark"), "brand", "icon", "ear-prompt-mark.svg")
    save(render(1024, "rounded"), "brand", "icon", "ear-prompt-1024.png")

    # macOS: AppIcon.icns + menu bar template image
    iconset = tempfile.mkdtemp(suffix=".iconset")
    for base in (16, 32, 128, 256, 512):
        render(base, "macos").save(os.path.join(iconset, f"icon_{base}x{base}.png"))
        render(base * 2, "macos", small=base <= 16).save(os.path.join(iconset, f"icon_{base}x{base}@2x.png"))
    icns = os.path.join(ROOT, "macos", "NothingPilotApp", "Resources", "AppIcon.icns")
    if shutil.which("iconutil"):
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", icns], check=True)
    shutil.rmtree(iconset, ignore_errors=True)
    black = (0, 0, 0, 255)
    save(render(18, "none", small="tiny", content_scale=1.25, mono=black), "macos", "NothingPilotApp", "Resources", "MenuBarIcon.png")
    save(render(36, "none", small=True, content_scale=1.25, mono=black), "macos", "NothingPilotApp", "Resources", "MenuBarIcon@2x.png")

    # Web app (PWA): favicon, apple-touch-icon, manifest icons
    write(svg("rounded", "dark", small=True), "mobile", "icons", "favicon.svg")
    save(render(32, "rounded"), "mobile", "icons", "favicon-32.png")
    save(render(180, "square"), "mobile", "icons", "apple-touch-icon.png")
    save(render(192, "rounded"), "mobile", "icons", "icon-192.png")
    save(render(512, "rounded"), "mobile", "icons", "icon-512.png")
    # Maskable: full bleed, mark kept inside the 80% safe circle
    save(render(512, "square", content_scale=0.82), "mobile", "icons", "maskable-512.png")
    save(render(96, "rounded"), "mobile", "icons", "install-badge.png")

    # iOS: single-size 1024 app icon (Xcode 15+), plus a dark-appearance variant
    ios = ("mobile", "ios", "Assets.xcassets", "AppIcon.appiconset")
    save(render(1024, "square", theme="light").convert("RGB"), *ios, "icon-1024-light.png")
    save(render(1024, "square", theme="dark").convert("RGB"), *ios, "icon-1024-dark.png")
    write(json.dumps({
        "images": [
            {"filename": "icon-1024-dark.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"},
            {"appearances": [{"appearance": "luminosity", "value": "dark"}],
             "filename": "icon-1024-dark.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"},
        ],
        "info": {"author": "xcode", "version": 1},
    }, indent=2), *ios, "Contents.json")
    write(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2),
          "mobile", "ios", "Assets.xcassets", "Contents.json")

    # Android: adaptive icon (black background + mark foreground + themed monochrome) and legacy PNGs
    res = ("mobile", "android", "res")
    densities = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
    for name, scale in densities.items():
        fg = int(108 * scale)
        legacy = int(48 * scale)
        # Adaptive layers are 108dp; the mark must sit inside the central 66dp safe zone
        save(render(fg, "none", content_scale=0.62), *res, f"mipmap-{name}", "ic_launcher_foreground.png")
        save(render(fg, "none", content_scale=0.62, mono=(255, 255, 255, 255)), *res, f"mipmap-{name}", "ic_launcher_monochrome.png")
        save(render(legacy, "rounded"), *res, f"mipmap-{name}", "ic_launcher.png")
    adaptive = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />\n'
        '</adaptive-icon>\n'
    )
    write(adaptive, *res, "mipmap-anydpi-v26", "ic_launcher.xml")
    write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
          '    <color name="ic_launcher_background">#000000</color>\n</resources>\n',
          *res, "values", "ic_launcher_background.xml")
    print("✓ Icons generated")


if __name__ == "__main__":
    main()
