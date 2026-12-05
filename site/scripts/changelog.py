#!/usr/bin/env python3
"""Converts root CHANGELOG.md into site/changelog.html with #vX-Y-Z version anchors."""
import html, os, re

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SRC = os.path.join(REPO_ROOT, "CHANGELOG.md")
DST = os.path.join(REPO_ROOT, "site", "changelog.html")

with open(SRC, "r", encoding="utf-8") as f:
    lines = f.read().splitlines()

def fmt_inline(text: str) -> str:
    esc = html.escape(text)
    esc = re.sub(r"`([^`]+)`", r"<code>\1</code>", esc)
    esc = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", esc)
    return esc

body_parts = []
in_list = False
for line in lines:
    if line.startswith("# "):
        continue
    elif line.startswith("## "):
        if in_list:
            body_parts.append("</ul>")
            in_list = False
        heading = line[3:].strip()
        m = re.search(r"v(\d+)\.(\d+)\.(\d+)", heading)
        anchor = f"v{m.group(1)}-{m.group(2)}-{m.group(3)}" if m else re.sub(r"[^a-z0-9]+", "-", heading.lower()).strip("-")
        body_parts.append(f'<section class="cl-release" id="{anchor}"><h2>{fmt_inline(heading)}</h2>')
    elif line.startswith("### "):
        if in_list:
            body_parts.append("</ul>")
            in_list = False
        body_parts.append(f"<h3>{fmt_inline(line[4:].strip())}</h3>")
    elif line.startswith("- "):
        if not in_list:
            body_parts.append("<ul>")
            in_list = True
        body_parts.append(f"<li>{fmt_inline(line[2:].strip())}</li>")
    elif line.strip() == "":
        if in_list:
            body_parts.append("</ul>")
            in_list = False
    else:
        if in_list:
            body_parts.append("</ul>")
            in_list = False
        body_parts.append(f"<p>{fmt_inline(line.strip())}</p>")

if in_list:
    body_parts.append("</ul>")

# Close any opened sections cleanly
joined = "\n".join(body_parts)
sections = joined.split('<section class="cl-release"')
rebuilt = sections[0]
for sec in sections[1:]:
    rebuilt += '<section class="cl-release"' + sec + "\n</section>\n"

page = f"""<!DOCTYPE html>
<html lang="en" data-theme="dark">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <meta name="theme-color" content="#000000" />
  <title>Changelog — Nothing Pilot</title>
  <meta name="description" content="Release history and safety notes for Nothing Pilot on macOS and Android." />
  <link rel="canonical" href="https://nothing-pilot.vercel.app/changelog" />
  <link rel="icon" type="image/svg+xml" href="/assets/icon.svg" />
  <link rel="icon" type="image/png" sizes="32x32" href="/assets/icon-32.png" />
  <link rel="stylesheet" href="/assets/site.css?v=0.2.0" />
</head>
<body>
  <a class="skip-link" href="#main">Skip to content</a>
  <header class="site-nav">
    <div class="container nav-inner">
      <a class="nav-brand" href="/">
        <img src="/assets/icon.svg" width="24" height="24" alt="" />
        <span class="nav-brand-name">NOTHING PILOT</span>
      </a>
      <nav class="nav-links" aria-label="Primary">
        <a class="nav-link" href="/">HOME</a>
        <a class="nav-link" href="/changelog" aria-current="page">CHANGELOG</a>
        <a class="nav-link" href="/privacy">PRIVACY</a>
        <button class="theme-btn" type="button" data-theme-toggle aria-label="Toggle color theme">[ DARK ]</button>
      </nav>
    </div>
  </header>
  <main id="main" class="container">
    <article class="prose-page">
      <span class="mono-label">RELEASE HISTORY</span>
      <h1>Changelog</h1>
      <p>Every release of Nothing Pilot for macOS and Android, including hardware safety notes.</p>
      {rebuilt}
      <p><a class="inline-link" href="/">← Back home</a></p>
    </article>
  </main>
  <footer class="site-footer">
    <div class="container">
      <div class="footer-bottom">
        <p class="footer-trademark">Not affiliated with Nothing Technology Ltd. Nothing and CMF are trademarks of their respective owners.</p>
      </div>
    </div>
  </footer>
  <script src="/assets/site.js?v=0.2.0" defer></script>
</body>
</html>
"""

with open(DST, "w", encoding="utf-8") as f:
    f.write(page)

print(f"✓ Generated {DST}")
