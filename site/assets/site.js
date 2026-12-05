// Nothing Pilot — Public Website Client (zero dependencies, zero cookies, strict CSP safe)
const SITE = {
  name: "Nothing Pilot",
  shortName: "Pilot",
  domain: "nothing-pilot.vercel.app",
  owner: "shivambhotika",
  repo: "nothing-pilot",
  useVideo: false,
};

const GITHUB_URL = `https://github.com/${SITE.owner}/${SITE.repo}`;

// ---------- Theme (follows prefers-color-scheme by default) ----------
const themeMedia = window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;
const themeButtons = document.querySelectorAll("[data-theme-toggle]");

function getResolvedTheme() {
  try {
    const saved = localStorage.getItem("np_site_theme");
    if (saved === "dark" || saved === "light") return saved;
  } catch {}
  return themeMedia && !themeMedia.matches ? "light" : "dark";
}

function applyTheme(theme) {
  document.documentElement.setAttribute("data-theme", theme);
  const label = theme === "dark" ? "[ DARK ]" : "[ LIGHT ]";
  themeButtons.forEach((btn) => { btn.textContent = label; });
  const meta = document.querySelector('meta[name="theme-color"]');
  if (meta) meta.setAttribute("content", theme === "dark" ? "#000000" : "#F5F5F5");
}

themeButtons.forEach((btn) => {
  btn.addEventListener("click", () => {
    const next = document.documentElement.getAttribute("data-theme") === "dark" ? "light" : "dark";
    try { localStorage.setItem("np_site_theme", next); } catch {}
    applyTheme(next);
  });
});

if (themeMedia && typeof themeMedia.addEventListener === "function") {
  themeMedia.addEventListener("change", () => {
    try { if (localStorage.getItem("np_site_theme")) return; } catch {}
    applyTheme(getResolvedTheme());
  });
}
applyTheme(getResolvedTheme());

// ---------- Sticky Nav Border on Scroll ----------
const navEl = document.querySelector(".site-nav");
if (navEl) {
  const onScroll = () => navEl.classList.toggle("scrolled", window.scrollY > 8);
  window.addEventListener("scroll", onScroll, { passive: true });
  onScroll();
}

// ---------- Mobile Menu Overlay (with focus trap & Esc) ----------
const menuBtn = document.getElementById("mobileMenuBtn");
const menuOverlay = document.getElementById("mobileOverlay");
const menuClose = document.getElementById("mobileCloseBtn");

function closeMobileMenu() {
  if (!menuOverlay || menuOverlay.hidden) return;
  menuOverlay.hidden = true;
  if (menuBtn) {
    menuBtn.setAttribute("aria-expanded", "false");
    menuBtn.focus();
  }
}

if (menuBtn && menuOverlay && menuClose) {
  menuBtn.addEventListener("click", () => {
    menuOverlay.hidden = false;
    menuBtn.setAttribute("aria-expanded", "true");
    menuClose.focus();
  });
  menuClose.addEventListener("click", closeMobileMenu);
  menuOverlay.querySelectorAll("a").forEach((a) => a.addEventListener("click", closeMobileMenu));
  document.addEventListener("keydown", (e) => {
    if (menuOverlay.hidden) return;
    if (e.key === "Escape") {
      closeMobileMenu();
      return;
    }
    if (e.key === "Tab") {
      const focusable = Array.from(menuOverlay.querySelectorAll("button, a[href]"));
      if (focusable.length === 0) return;
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    }
  });
}

// ---------- Copy Buttons + aria-live ----------
const liveRegion = document.getElementById("copyLive");
function announce(msg) {
  if (liveRegion) liveRegion.textContent = msg;
}

document.querySelectorAll("[data-copy-target]").forEach((btn) => {
  btn.addEventListener("click", async () => {
    const id = btn.getAttribute("data-copy-target");
    const target = id ? document.getElementById(id) : null;
    const text = target ? target.textContent.replace(/^\$\s*/, "").trim() : "";
    if (!text) return;
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const ta = document.createElement("textarea");
      ta.value = text;
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      ta.remove();
    }
    const prev = btn.textContent;
    btn.textContent = "[COPIED]";
    announce("Copied to clipboard");
    setTimeout(() => { btn.textContent = prev; }, 1600);
  });
});

// ---------- Visitor-Aware Hero CTA ----------
function detectVisitorOS() {
  const ua = navigator.userAgent || "";
  if (/iPhone|iPad|iPod|Android/i.test(ua)) return "mobile";
  if (/Mac/i.test(ua)) return "mac";
  if (/Win|Linux/i.test(ua)) return "other-desktop";
  return "mac";
}

const heroPrimaryCta = document.getElementById("heroPrimaryCta");
const heroSecondaryCta = document.getElementById("heroSecondaryCta");
const heroVisitorNote = document.getElementById("heroVisitorNote");
const visitorOS = detectVisitorOS();

if (heroPrimaryCta) {
  if (visitorOS === "mobile") {
    heroPrimaryCta.textContent = "SEND TO MY MAC";
    heroPrimaryCta.removeAttribute("href");
    heroPrimaryCta.addEventListener("click", async (e) => {
      e.preventDefault();
      const url = window.location.href;
      if (navigator.share) {
        try { await navigator.share({ title: SITE.name, url }); return; } catch {}
      }
      try { await navigator.clipboard.writeText(url); } catch {}
      heroPrimaryCta.textContent = "[LINK COPIED]";
      announce("Link copied");
      setTimeout(() => { heroPrimaryCta.textContent = "SEND TO MY MAC"; }, 1600);
    });
    if (heroVisitorNote) {
      heroVisitorNote.textContent = "Pilot runs on your Mac. Your phone pairs with it later.";
      heroVisitorNote.hidden = false;
    }
  } else if (visitorOS === "other-desktop") {
    if (heroVisitorNote) {
      heroVisitorNote.textContent = "Mac only for now.";
      heroVisitorNote.hidden = false;
    }
    if (heroSecondaryCta) {
      heroSecondaryCta.href = GITHUB_URL;
      heroSecondaryCta.hidden = false;
    }
  }
}

// ---------- GitHub Star Count (cached in sessionStorage, hidden on error/private) ----------
const ghStarsEl = document.getElementById("ghStars");
async function loadGitHubStars() {
  if (!ghStarsEl) return;
  try {
    const cached = sessionStorage.getItem("np_gh_stars");
    if (cached !== null) {
      if (cached) ghStarsEl.textContent = ` ★ ${cached}`;
      return;
    }
    const res = await fetch(`https://api.github.com/repos/${SITE.owner}/${SITE.repo}`);
    if (!res.ok) {
      sessionStorage.setItem("np_gh_stars", "");
      return;
    }
    const data = await res.json();
    if (typeof data.stargazers_count === "number") {
      const count = data.stargazers_count >= 1000
        ? `${(data.stargazers_count / 1000).toFixed(1)}K`
        : String(data.stargazers_count);
      sessionStorage.setItem("np_gh_stars", count);
      ghStarsEl.textContent = ` ★ ${count}`;
    }
  } catch {}
}
loadGitHubStars();

// ---------- Live 4-State Notch Demo ----------
const demoStage = document.getElementById("notchDemo");
const demoNotch = document.getElementById("demoNotch");
const demoRedDot = document.getElementById("demoRedDot");
const demoCard = document.getElementById("demoCard");
const demoAgent = document.getElementById("demoAgent");
const demoChip = document.getElementById("demoChip");
const demoMsg = document.getElementById("demoMsg");
const demoBudRing = document.getElementById("demoBudRing");
const demoBudText = document.getElementById("demoBudText");
const demoStatusText = document.getElementById("demoStatusText");
const demoStepBtns = document.querySelectorAll("[data-demo-step]");

const DEMO_STATES = [
  { expanded: false, redDot: false },
  {
    expanded: true, redDot: true,
    agent: "CLAUDE CODE · nothing-pilot",
    chip: "SAFE", chipCritical: false,
    msg: "Wants to run the tests.",
    budClass: "pulse", budText: "HEARD IN YOUR BUDS",
    status: "2× PINCH / TAP",
  },
  {
    expanded: true, redDot: false,
    agent: "CLAUDE CODE · nothing-pilot",
    chip: "SAFE", chipCritical: false,
    msg: "Wants to run the tests.",
    budClass: "double-pulse", budText: "2× PINCH / TAP",
    status: "[APPROVED · PINCH]",
  },
  {
    expanded: true, redDot: true,
    agent: "CLAUDE CODE · nothing-pilot",
    chip: "CRITICAL", chipCritical: true,
    msg: "Wants to run rm -rf ./dist",
    budClass: "disabled", budText: "PINCH DISABLED",
    status: "REVIEW ON SCREEN",
  },
];

let demoIdx = 0;
let demoPaused = false;
let demoTimer = null;
const reducedMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

function renderDemoState(idx) {
  if (!demoNotch) return;
  demoIdx = idx;
  const st = DEMO_STATES[idx];
  demoNotch.classList.toggle("expanded", st.expanded);
  if (demoRedDot) demoRedDot.hidden = !st.redDot;
  if (demoCard) demoCard.hidden = !st.expanded;
  if (st.expanded) {
    demoAgent.textContent = st.agent;
    demoChip.textContent = st.chip;
    demoChip.classList.toggle("critical", st.chipCritical);
    demoMsg.textContent = st.msg;
    demoBudRing.className = `demo-bud-ring ${st.budClass}`;
    demoBudText.textContent = st.budText;
    demoStatusText.textContent = st.status;
  }
  demoStepBtns.forEach((b, i) => {
    b.setAttribute("aria-pressed", i === idx ? "true" : "false");
  });
}

if (demoStage && demoNotch) {
  if (SITE.useVideo) {
    demoStage.innerHTML = `<video class="demo-video" muted playsinline loop autoplay preload="none" poster="/assets/demo/demo-poster.png"><source src="/assets/demo/demo.webm" type="video/webm" /><source src="/assets/demo/demo.mp4" type="video/mp4" /></video>`;
  } else {
    renderDemoState(1);
    demoStepBtns.forEach((btn) => {
      btn.addEventListener("click", () => {
        const step = Number(btn.getAttribute("data-demo-step") || 0);
        renderDemoState(step);
      });
    });
    demoStage.addEventListener("mouseenter", () => { demoPaused = true; });
    demoStage.addEventListener("mouseleave", () => { demoPaused = false; });
    demoStage.addEventListener("focusin", () => { demoPaused = true; });
    demoStage.addEventListener("focusout", () => { demoPaused = false; });

    if (!reducedMotion) {
      demoTimer = setInterval(() => {
        if (!demoPaused) renderDemoState((demoIdx + 1) % DEMO_STATES.length);
      }, 2400);
    }
  }
}

// ---------- Devices Table (loaded from assets/devices.json, generated from DeviceCatalog.swift) ----------
const deviceTableBody = document.getElementById("deviceTableBody");
const deviceCountBadges = document.querySelectorAll("[data-device-count]");
const CHECK_SVG = `<svg width="14" height="14" viewBox="0 0 14 14" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-label="Yes"><path d="M2.5 7.5L5.5 10.5L11.5 3.5"/></svg>`;
const DASH_SVG = `<svg width="12" height="14" viewBox="0 0 12 14" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" aria-label="No"><path d="M2.5 7H9.5"/></svg>`;

async function loadDevices() {
  if (!deviceTableBody) return;
  try {
    const res = await fetch("/assets/devices.json");
    if (!res.ok) return;
    const data = await res.json();
    const models = data.models || [];
    deviceCountBadges.forEach((el) => { el.textContent = String(models.length); });

    let html = "";
    let lastBrand = "";
    for (const m of models) {
      if (m.brand !== lastBrand) {
        lastBrand = m.brand;
        html += `<tr class="device-group-row"><td colspan="6">${m.brand}</td></tr>`;
      }
      const capCell = (val) => {
        if (val === "✓" || val === true) return CHECK_SVG;
        if (val === "VIEW ONLY") return `<span class="mono-label">VIEW ONLY</span>`;
        return DASH_SVG;
      };
      html += `
        <tr>
          <td>${m.model}</td>
          <td>${m.gesture}</td>
          <td>${m.anc ? CHECK_SVG : DASH_SVG}</td>
          <td>${capCell(m.customEq)}</td>
          <td>${capCell(m.dual)}</td>
          <td>${capCell(m.gestures)}</td>
        </tr>
      `;
    }
    deviceTableBody.innerHTML = html;
  } catch {}
}
loadDevices();

// ---------- Accessible Install Tabs (role="tablist") ----------
const tabButtons = Array.from(document.querySelectorAll('[role="tab"]'));
const tabPanels = Array.from(document.querySelectorAll('[role="tabpanel"]'));

function activateTab(idx) {
  tabButtons.forEach((btn, i) => {
    const active = i === idx;
    btn.setAttribute("aria-selected", active ? "true" : "false");
    btn.tabIndex = active ? 0 : -1;
    if (tabPanels[i]) tabPanels[i].hidden = !active;
  });
}

tabButtons.forEach((btn, i) => {
  btn.addEventListener("click", () => activateTab(i));
  btn.addEventListener("keydown", (e) => {
    let next = i;
    if (e.key === "ArrowRight") next = (i + 1) % tabButtons.length;
    else if (e.key === "ArrowLeft") next = (i - 1 + tabButtons.length) % tabButtons.length;
    else if (e.key === "Home") next = 0;
    else if (e.key === "End") next = tabButtons.length - 1;
    else return;
    e.preventDefault();
    activateTab(next);
    tabButtons[next].focus();
  });
});

// ---------- Release Metadata Loader (handles public: true and public: false) ----------
async function loadRelease() {
  try {
    const res = await fetch("/release.json", { cache: "no-store" });
    if (!res.ok) return;
    const rel = await res.json();

    const footerVer = document.getElementById("footerVersion");
    if (footerVer && rel.version) footerVer.textContent = `v${rel.version}`;

    // Hero "NEW IN X.Y →" chip driven by release.json
    const whatsNewChip = document.getElementById("heroWhatsNewChip");
    if (whatsNewChip && rel.version && rel.public !== false) {
      const parts = String(rel.version).split(".");
      const shortVer = parts.length >= 2 ? `${parts[0]}.${parts[1]}` : rel.version;
      whatsNewChip.textContent = `NEW IN ${shortVer} →`;
      whatsNewChip.href = rel.changelogUrl || `/changelog#v${String(rel.version).replace(/\./g, "-")}`;
      whatsNewChip.hidden = false;
    }

    // Returning-visitor update banner (hidden for first-time visitors)
    const banner = document.getElementById("returningVisitorBanner");
    const bannerText = document.getElementById("returningBannerText");
    const bannerLink = document.getElementById("returningBannerLink");
    const dismissBtn = document.getElementById("dismissBannerBtn");
    if (banner && rel.version && rel.public !== false) {
      try {
        const seen = localStorage.getItem("np_seen_version");
        if (!seen) {
          localStorage.setItem("np_seen_version", rel.version);
        } else if (seen !== rel.version) {
          if (bannerText) bannerText.textContent = `NOTHING PILOT v${rel.version} IS OUT`;
          if (bannerLink) bannerLink.href = rel.changelogUrl || `/changelog#v${String(rel.version).replace(/\./g, "-")}`;
          banner.hidden = false;
          if (dismissBtn) {
            dismissBtn.addEventListener("click", () => {
              banner.hidden = true;
              try { localStorage.setItem("np_seen_version", rel.version); } catch {}
            });
          }
        }
      } catch {}
    }

    const heroCmdWrap = document.getElementById("heroCmdWrap");
    const tabOneLineWrap = document.getElementById("tabOneLineWrap");
    const privateNotice = document.getElementById("privateReleaseNotice");
    const dlBtn = document.getElementById("downloadZipBtn");
    const dlSha = document.getElementById("downloadSha");
    const dlShaWrap = document.getElementById("downloadShaWrap");
    const brewCmdWrap = document.getElementById("brewCmdWrap");
    const brewSoon = document.getElementById("brewSoon");
    const sourceCmdWrap = document.getElementById("sourceCmdWrap");
    const sourceSoon = document.getElementById("sourceSoon");
    const apkLink = document.getElementById("releaseApkLink");

    if (rel.public === false) {
      // Private repo / pre-release state: intentional, clean fallback
      if (heroCmdWrap) heroCmdWrap.hidden = true;
      if (tabOneLineWrap) tabOneLineWrap.hidden = true;
      if (privateNotice) privateNotice.hidden = false;
      if (dlBtn) {
        dlBtn.textContent = "RELEASES OPEN SOON";
        dlBtn.removeAttribute("href");
      }
      if (dlShaWrap) dlShaWrap.hidden = true;
      if (brewCmdWrap) brewCmdWrap.hidden = true;
      if (brewSoon) brewSoon.hidden = false;
      if (sourceCmdWrap) sourceCmdWrap.hidden = true;
      if (sourceSoon) sourceSoon.hidden = false;
      if (heroPrimaryCta && visitorOS !== "mobile") {
        heroPrimaryCta.textContent = "GET NOTIFIED ON GITHUB";
        heroPrimaryCta.href = `${GITHUB_URL}/releases`;
      }
    } else {
      if (heroPrimaryCta && visitorOS === "mac" && rel.macZipUrl) {
        heroPrimaryCta.href = rel.macZipUrl;
      }
      if (dlBtn && rel.macZipUrl) {
        const sizeLabel = rel.sizeMB ? ` · ${rel.sizeMB} MB` : "";
        dlBtn.textContent = `DOWNLOAD .ZIP · v${rel.version}${sizeLabel}`;
        dlBtn.href = rel.macZipUrl;
      }
      if (dlSha && rel.sha256) {
        dlSha.textContent = rel.sha256;
        if (dlShaWrap) dlShaWrap.hidden = false;
      }
      if (rel.homebrewTap) {
        if (brewCmdWrap) brewCmdWrap.hidden = false;
        if (brewSoon) brewSoon.hidden = true;
      }
      if (apkLink && rel.apkUrl) {
        apkLink.href = rel.apkUrl;
        apkLink.hidden = false;
      }
    }
  } catch {}
}
loadRelease();

// ---------- Section Fade-In Once (IntersectionObserver) ----------
const reveals = document.querySelectorAll(".reveal");
if (!reducedMotion && "IntersectionObserver" in window && !window.location.hash) {
  const io = new IntersectionObserver((entries) => {
    for (const entry of entries) {
      if (entry.isIntersecting) {
        entry.target.classList.remove("pending-reveal");
        entry.target.classList.add("visible");
        io.unobserve(entry.target);
      }
    }
  }, { threshold: 0.02 });
  reveals.forEach((el) => {
    const rect = el.getBoundingClientRect();
    if (rect.top > window.innerHeight) {
      el.classList.add("pending-reveal");
      io.observe(el);
    } else {
      el.classList.add("visible");
    }
  });
  window.addEventListener("hashchange", () => {
    reveals.forEach((el) => { el.classList.remove("pending-reveal"); el.classList.add("visible"); });
  });
} else {
  reveals.forEach((el) => el.classList.add("visible"));
}
