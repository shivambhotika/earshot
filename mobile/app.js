// Nothing Pilot — Authenticated AFK Mobile Companion Client
// Fixes:
// 1. Authenticates every API request with the QR pairing key (`#key=...` stored in localStorage).
// 2. Preserves steer input & avoids full DOM redraws unless approval/session IDs actually change.
// 3. Hold-to-confirm (1.5s) required for Elevated/Critical approvals (no accidental single-tap).
// 4. Only speaks TTS when Mac reports `presence === "AFK → PHONE"` (never double-notifies at desk).
// 5. Steering notes are sent as `deny` + reason so Claude Code actually reads & acts on them.

const API_BASE = window.location.origin;
let ttsEnabled = true;
const spokenIDs = new Set();
const steerDrafts = new Map();
let lastApprovalsSignature = "";
let lastSessionsSignature = "";

function extractPairingKey() {
  const hash = window.location.hash || "";
  const match = hash.match(/key=([^&]+)/);
  if (match && match[1]) {
    const decoded = decodeURIComponent(match[1]);
    localStorage.setItem("np_pairing_key", decoded);
    // Clean key out of address bar history
    history.replaceState(null, "", window.location.pathname);
    return decoded;
  }
  return localStorage.getItem("np_pairing_key") || "";
}

let PAIRING_KEY = extractPairingKey();

const pendingCountEl = document.getElementById("pendingCount");
const agentCountEl = document.getElementById("agentCount");
const connStatusEl = document.getElementById("connStatus");
const presenceModeEl = document.getElementById("presenceMode");
const connDotEl = document.getElementById("connDot");
const lastSyncEl = document.getElementById("lastSync");
const approvalsListEl = document.getElementById("approvalsList");
const sessionsListEl = document.getElementById("sessionsList");
const ttsToggleEl = document.getElementById("ttsToggle");
const themeToggleEl = document.getElementById("themeToggle");
let currentPendingCount = 0;

ttsToggleEl.addEventListener("click", () => {
  ttsEnabled = !ttsEnabled;
  ttsToggleEl.textContent = ttsEnabled ? "VOICE ON" : "VOICE OFF";
});

themeToggleEl.addEventListener("click", () => {
  const html = document.documentElement;
  const next = html.getAttribute("data-theme") === "dark" ? "light" : "dark";
  html.setAttribute("data-theme", next);
  themeToggleEl.textContent = next === "dark" ? "DARK" : "LIGHT";
});

// Pure-JS SHA-256 + HMAC-SHA256 (works on plain http://192.168.x.x where crypto.subtle is unavailable)
function sha256Bytes(bytes) {
  const K = [
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
  ];
  let h0=0x6a09e667,h1=0xbb67ae85,h2=0x3c6ef372,h3=0xa54ff53a,h4=0x510e527f,h5=0x9b05688c,h6=0x1f83d9ab,h7=0x5be0cd19;
  const bitLen = bytes.length * 8;
  const padLen = ((bytes.length + 9 + 63) & ~63);
  const buf = new Uint8Array(padLen);
  buf.set(bytes);
  buf[bytes.length] = 0x80;
  const dv = new DataView(buf.buffer);
  dv.setUint32(padLen - 8, Math.floor(bitLen / 0x100000000), false);
  dv.setUint32(padLen - 4, bitLen >>> 0, false);
  const w = new Uint32Array(64);
  for (let off = 0; off < padLen; off += 64) {
    for (let i = 0; i < 16; i++) w[i] = dv.getUint32(off + i * 4, false);
    for (let i = 16; i < 64; i++) {
      const s0 = ((w[i-15]>>>7)|(w[i-15]<<25)) ^ ((w[i-15]>>>18)|(w[i-15]<<14)) ^ (w[i-15]>>>3);
      const s1 = ((w[i-2]>>>17)|(w[i-2]<<15)) ^ ((w[i-2]>>>19)|(w[i-2]<<13)) ^ (w[i-2]>>>10);
      w[i] = (w[i-16] + s0 + w[i-7] + s1) >>> 0;
    }
    let a=h0,b=h1,c=h2,d=h3,e=h4,f=h5,g=h6,h=h7;
    for (let i = 0; i < 64; i++) {
      const S1 = ((e>>>6)|(e<<26)) ^ ((e>>>11)|(e<<21)) ^ ((e>>>25)|(e<<7));
      const ch = (e & f) ^ (~e & g);
      const t1 = (h + S1 + ch + K[i] + w[i]) >>> 0;
      const S0 = ((a>>>2)|(a<<30)) ^ ((a>>>13)|(a<<19)) ^ ((a>>>22)|(a<<10));
      const maj = (a & b) ^ (a & c) ^ (b & c);
      const t2 = (S0 + maj) >>> 0;
      h=g; g=f; f=e; e=(d+t1)>>>0; d=c; c=b; b=a; a=(t1+t2)>>>0;
    }
    h0=(h0+a)>>>0; h1=(h1+b)>>>0; h2=(h2+c)>>>0; h3=(h3+d)>>>0;
    h4=(h4+e)>>>0; h5=(h5+f)>>>0; h6=(h6+g)>>>0; h7=(h7+h)>>>0;
  }
  const out = new Uint8Array(32);
  const odv = new DataView(out.buffer);
  [h0,h1,h2,h3,h4,h5,h6,h7].forEach((v, i) => odv.setUint32(i * 4, v, false));
  return out;
}

function hmacSha256Hex(keyStr, msgStr) {
  const enc = new TextEncoder();
  let key = enc.encode(keyStr);
  if (key.length > 64) key = sha256Bytes(key);
  const ipad = new Uint8Array(64), opad = new Uint8Array(64);
  ipad.fill(0x36); opad.fill(0x5c);
  for (let i = 0; i < key.length; i++) { ipad[i] ^= key[i]; opad[i] ^= key[i]; }
  const msg = enc.encode(msgStr);
  const inner = new Uint8Array(64 + msg.length);
  inner.set(ipad); inner.set(msg, 64);
  const innerHash = sha256Bytes(inner);
  const outer = new Uint8Array(64 + 32);
  outer.set(opad); outer.set(innerHash, 64);
  return Array.from(sha256Bytes(outer)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

let lastHmacTs = 0;
function signedHeaders(method, path, bodyStr = "") {
  const h = {};
  if (bodyStr) h["Content-Type"] = "application/json";
  if (PAIRING_KEY) {
    // Ensure strictly monotonic timestamp so rapid consecutive calls never collide in replay cache
    let ts = Math.floor(Date.now() / 1000);
    if (ts <= lastHmacTs) ts = lastHmacTs + 1;
    lastHmacTs = ts;
    const tsStr = String(ts);
    h["X-Pilot-Ts"] = tsStr;
    h["X-Pilot-Sig"] = hmacSha256Hex(PAIRING_KEY, `${method.toUpperCase()}${path}${tsStr}${bodyStr}`);
  }
  return h;
}

function speakIfNew(approval, presence) {
  // Never double-speak when the developer is sitting at their Mac!
  if (!ttsEnabled || presence !== "AFK → PHONE" || spokenIDs.has(approval.id)) return;
  spokenIDs.add(approval.id);
  if (window.AndroidPilot && typeof window.AndroidPilot.speak === "function") {
    window.AndroidPilot.speak(approval.humanizedSummary);
    return;
  }
  if ("speechSynthesis" in window) {
    const utter = new SpeechSynthesisUtterance(approval.humanizedSummary);
    utter.rate = 1.02;
    window.speechSynthesis.speak(utter);
  }
}

async function decide(id, resolution) {
  const note = (steerDrafts.get(id) || "").trim();
  const steerMessage = note.length > 0 ? note : null;
  // Steering notes must send `deny` so Claude Code reads permissionDecisionReason
  const effectiveResolution = steerMessage ? "deny" : resolution;
  steerDrafts.delete(id);

  const path = `/v1/approvals/${encodeURIComponent(id)}/decide`;
  const bodyStr = JSON.stringify({ resolution: effectiveResolution, steerMessage, decidedBy: "phone" });
  await fetch(`${API_BASE}${path}`, {
    method: "POST",
    headers: signedHeaders("POST", path, bodyStr),
    body: bodyStr,
  });
  lastApprovalsSignature = ""; // force immediate refresh
  await poll();
}

// Hold-to-confirm (1.5s) for Elevated & Critical commands
const holdTimers = new Map();
function startHoldApprove(btn, id) {
  cancelHoldApprove(btn, id);
  const start = Date.now();
  btn.textContent = "HOLDING...";
  const timer = setTimeout(() => {
    holdTimers.delete(id);
    decide(id, "allow");
  }, 1500);
  holdTimers.set(id, { timer, start });
}

function cancelHoldApprove(btn, id) {
  const entry = holdTimers.get(id);
  if (entry) {
    clearTimeout(entry.timer);
    holdTimers.delete(id);
    btn.textContent = "HOLD 1.5S TO APPROVE";
  }
}

function escapeHTML(str) {
  return String(str).replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  }[c]));
}

function render(snapshot) {
  const approvals = snapshot.pendingApprovals || [];
  const sessions = snapshot.sessions || [];
  const presence = snapshot.presence || "AT DESK";
  currentPendingCount = approvals.length;

  pendingCountEl.textContent = String(approvals.length).padStart(2, "0");
  pendingCountEl.classList.toggle("urgent", approvals.length > 0);
  connDotEl.className = `signal-dot ${approvals.length > 0 ? "urgent" : "live"}`;
  connStatusEl.textContent = "LINKED";
  if (presenceModeEl) {
    presenceModeEl.textContent = presence === "AFK → PHONE" ? "AWAY" : "AT DESK";
  }
  agentCountEl.textContent = String(sessions.length);
  lastSyncEl.textContent = `[SYNC ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" })}]`;

  // Hide install card whenever approvals are pending so it never pushes an approval below the fold
  if (approvals.length > 0) {
    installCardEl.hidden = true;
  } else {
    renderInstallCard();
  }

  for (const a of approvals) {
    speakIfNew(a, presence);
  }

  // Only re-render approvals DOM when the queue actually changes (prevents wiping user's steer input!)
  const approvalSig = approvals.map((a) => a.id).join(",");
  if (approvalSig !== lastApprovalsSignature) {
    lastApprovalsSignature = approvalSig;
    if (approvals.length === 0) {
      approvalsListEl.innerHTML = `<div class="empty-state">[ALL CLEAR]</div>`;
    } else {
      approvalsListEl.innerHTML = approvals.map((a) => {
        const isHighRisk = a.riskTier === "elevated" || a.riskTier === "critical";
        const draft = escapeHTML(steerDrafts.get(a.id) || "");
        const safeID = escapeHTML(a.id);
        const approveBtn = isHighRisk
          ? `<button class="btn primary"
               onpointerdown="window.__pilotHoldStart(this, '${safeID}')"
               onpointerup="window.__pilotHoldCancel(this, '${safeID}')"
               onpointerleave="window.__pilotHoldCancel(this, '${safeID}')"
               onpointercancel="window.__pilotHoldCancel(this, '${safeID}')">HOLD 1.5S TO APPROVE</button>`
          : `<button class="btn primary" onclick="window.__pilotDecide('${safeID}', 'allow')">APPROVE</button>`;

        return `
          <article class="card ${a.riskTier}">
            <div class="card-meta">
              <span class="label">${escapeHTML(a.agentName)} // ${escapeHTML(a.repoName)}</span>
              <span class="risk-tag ${a.riskTier}">${escapeHTML(a.riskTier.toUpperCase())}</span>
            </div>
            <div class="card-summary">${escapeHTML(a.humanizedSummary)}</div>
            <pre class="cmd-box">${escapeHTML(a.rawCommand)}</pre>
            <textarea rows="2" class="steer-input"
              oninput="window.__pilotDraft('${safeID}', this.value)"
              placeholder="Tell the agent what to do instead">${draft}</textarea>
            <div class="btn-row">
              <button class="btn danger" onclick="window.__pilotDecide('${safeID}', 'deny')">DENY</button>
              ${approveBtn}
            </div>
          </article>
        `;
      }).join("");
    }
  }

  const sessionSig = sessions.map((s) => `${s.id}:${s.status}:${s.lastSummary}`).join("|");
  if (sessionSig !== lastSessionsSignature) {
    lastSessionsSignature = sessionSig;
    if (sessions.length === 0) {
      sessionsListEl.innerHTML = `<div class="empty-state">[NO AGENTS RUNNING]</div>`;
    } else {
      sessionsListEl.innerHTML = sessions.map((s) => `
        <div class="session-row">
          <div>
            <div class="session-title">${escapeHTML(s.agentName)} · ${escapeHTML(s.repoName)}</div>
            <div class="label">${escapeHTML(s.lastSummary || s.status)}</div>
          </div>
          <span class="label">${escapeHTML(statusLabel(s.status))}</span>
        </div>
      `).join("");
    }
  }
}

// Session states arrive as enum names ("waitingApproval"); show them as words
const STATUS_LABELS = {
  running: "RUNNING",
  waitingApproval: "NEEDS YOU",
  waitingInput: "WAITING",
  completed: "DONE",
  errored: "ERROR",
  idle: "IDLE",
};
function statusLabel(status) {
  return STATUS_LABELS[status] || String(status || "").replace(/([a-z])([A-Z])/g, "$1 $2").toUpperCase();
}

window.__pilotDecide = decide;
window.__pilotHoldStart = startHoldApprove;
window.__pilotHoldCancel = cancelHoldApprove;
window.__pilotDraft = (id, val) => steerDrafts.set(id, val);

async function poll() {
  if (!PAIRING_KEY) {
    connDotEl.className = "signal-dot";
    connStatusEl.textContent = "NOT PAIRED";
    lastSyncEl.textContent = "[SCAN THE QR ON YOUR MAC]";
    showPairCard("");
    return;
  }
  try {
    const res = await fetch(`${API_BASE}/v1/state`, { headers: signedHeaders("GET", "/v1/state") });
    if (res.status === 401) {
      connDotEl.className = "signal-dot";
      connStatusEl.textContent = "KEY MISMATCH";
      lastSyncEl.textContent = "[RESCAN QR FROM NOTCH]";
      showPairCard("This phone's key doesn't match your Mac. Scan the QR code again.");
      return;
    }
    hidePairCard();
    if (!res.ok) throw new Error("HTTP " + res.status);
    const data = await res.json();
    render(data);
  } catch {
    connDotEl.className = "signal-dot";
    connStatusEl.textContent = "OFFLINE";
    lastSyncEl.textContent = "[RECONNECTING...]";
  }
}

// ---------- Pairing fallback ----------
// A home-screen app on iOS has its own storage, separate from Safari. If it opens without
// the key, the user can paste the phone link instead of being stuck on "NOT PAIRED".

const pairCardEl = document.getElementById("pairCard");
const pairInputEl = document.getElementById("pairInput");
const pairErrorEl = document.getElementById("pairError");

function showPairCard(message) {
  pairCardEl.hidden = false;
  pairErrorEl.hidden = !message;
  pairErrorEl.textContent = message || "";
}

function hidePairCard() {
  pairCardEl.hidden = true;
}

document.getElementById("pairButton").addEventListener("click", () => {
  const raw = pairInputEl.value.trim();
  if (!raw) {
    showPairCard("Paste the phone link from your Mac first.");
    return;
  }
  let key = raw;
  const match = raw.match(/#key=([^&]+)/);
  if (match) {
    try {
      const url = new URL(raw);
      if (url.origin !== window.location.origin) {
        // The link points at the Mac's current address: go there, it carries the key
        window.location.href = raw;
        return;
      }
    } catch { /* not a full URL: fall through and use the key */ }
    key = decodeURIComponent(match[1]);
  }
  try { localStorage.setItem("np_pairing_key", key); } catch { /* storage blocked */ }
  PAIRING_KEY = key;
  pairInputEl.value = "";
  hidePairCard();
  poll().then(renderInstallCard);
});

// ---------- Add to home screen ----------

const INSTALL_DISMISSED_AT = "np_install_dismissed_at";
const INSTALL_DISMISS_COUNT = "np_install_dismiss_count";
const INSTALL_SNOOZE_MS = 24 * 60 * 60 * 1000; // at most once a day
const INSTALL_MAX_DISMISSALS = 3;
const installCardEl = document.getElementById("installCard");
const installStepsEl = document.getElementById("installSteps");
const installActionsEl = document.getElementById("installActions");
let deferredInstallPrompt = null;

const SHARE_GLYPH = `<span class="glyph" aria-label="Share"><svg width="12" height="14" viewBox="0 0 12 14" fill="none" stroke="currentColor" stroke-width="1.4" aria-hidden="true"><path d="M6 1v8M3 4l3-3 3 3M2 6.5H1v6.5h10V6.5h-1"/></svg></span>`;
const MENU_GLYPH = `<span class="glyph" aria-label="Menu">⋮</span>`;
const PLUS_GLYPH = `<span class="glyph" aria-hidden="true">+</span>`;

function phonePlatform() {
  const ua = navigator.userAgent || "";
  if (/Android/.test(ua)) return "android";
  if (/iPhone|iPad|iPod/.test(ua)) return "ios";
  // iPadOS Safari reports itself as Macintosh with touch; desktop Chrome with touch emulation includes "Chrome"
  if (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1 && !/Chrome|Edg|Firefox/.test(ua)) return "ios";
  return "other";
}

function isInstalled() {
  return window.matchMedia("(display-mode: standalone)").matches
    || window.navigator.standalone === true
    || Boolean(window.AndroidPilot); // already inside the Android app
}

function installSnoozed() {
  try {
    const count = Number(localStorage.getItem(INSTALL_DISMISS_COUNT) || 0);
    if (count >= INSTALL_MAX_DISMISSALS) return true;
    const at = Number(localStorage.getItem(INSTALL_DISMISSED_AT) || 0);
    return at > 0 && Date.now() - at < INSTALL_SNOOZE_MS;
  } catch {
    return false;
  }
}

function appDeepLink() {
  const { hostname, port } = window.location;
  return `nothingpilot://pair?host=${encodeURIComponent(hostname)}&port=${encodeURIComponent(port || "80")}#key=${encodeURIComponent(PAIRING_KEY)}`;
}

function renderInstallCard() {
  const platform = phonePlatform();
  if (!PAIRING_KEY || currentPendingCount > 0 || isInstalled() || installSnoozed() || platform === "other") {
    installCardEl.hidden = true;
    return;
  }

  let steps = [];
  let actions = "";
  if (platform === "ios") {
    steps = [
      `Tap ${SHARE_GLYPH} Share in the browser toolbar.`,
      `Scroll down and tap ${PLUS_GLYPH} <strong>Add to Home Screen</strong>.`,
      `Tap <strong>Add</strong>. Pilot opens paired, no QR needed.`,
    ];
    // The home-screen app opens the URL it was added from, and iOS gives it fresh storage,
    // so keep the pairing key in the address while the user is adding it.
    history.replaceState(null, "", `${window.location.pathname}#key=${encodeURIComponent(PAIRING_KEY)}`);
  } else {
    if (deferredInstallPrompt) {
      actions += `<button class="btn primary" id="installNow" type="button">INSTALL</button>`;
      steps = [`Tap <strong>Install</strong>, then confirm.`];
    } else {
      steps = [
        `Tap ${MENU_GLYPH} in Chrome's top-right corner.`,
        `Tap <strong>Add to Home screen</strong>, then <strong>Add</strong>.`,
      ];
    }
    actions += `<a class="btn" href="/mobile/android/dist/NothingPilot.apk" download>GET ANDROID APP</a>`;
    actions += `<a class="btn" href="${escapeHTML(appDeepLink())}">OPEN IN APP</a>`;
  }

  installStepsEl.innerHTML = steps.map((step) => `<li>${step}</li>`).join("");
  installActionsEl.innerHTML = actions;
  installActionsEl.hidden = actions === "";
  installCardEl.hidden = false;

  const installNow = document.getElementById("installNow");
  if (installNow) {
    installNow.addEventListener("click", async () => {
      const promptEvent = deferredInstallPrompt;
      deferredInstallPrompt = null;
      if (!promptEvent) return;
      promptEvent.prompt();
      await promptEvent.userChoice.catch(() => null);
      renderInstallCard();
    });
  }
}

document.getElementById("installClose").addEventListener("click", () => {
  try {
    const prev = Number(localStorage.getItem(INSTALL_DISMISS_COUNT) || 0);
    localStorage.setItem(INSTALL_DISMISS_COUNT, String(prev + 1));
    localStorage.setItem(INSTALL_DISMISSED_AT, String(Date.now()));
  } catch { /* storage blocked */ }
  installCardEl.hidden = true;
  if (phonePlatform() === "ios") history.replaceState(null, "", window.location.pathname);
});

// Chrome only fires this on HTTPS; over the Mac's local http:// address the manual steps show instead
window.addEventListener("beforeinstallprompt", (event) => {
  event.preventDefault();
  deferredInstallPrompt = event;
  renderInstallCard();
});

window.addEventListener("appinstalled", () => {
  installCardEl.hidden = true;
});

renderInstallCard();
poll();
setInterval(poll, 2000);
