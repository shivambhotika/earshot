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
const connDotEl = document.getElementById("connDot");
const lastSyncEl = document.getElementById("lastSync");
const approvalsListEl = document.getElementById("approvalsList");
const sessionsListEl = document.getElementById("sessionsList");
const ttsToggleEl = document.getElementById("ttsToggle");
const themeToggleEl = document.getElementById("themeToggle");

ttsToggleEl.addEventListener("click", () => {
  ttsEnabled = !ttsEnabled;
  ttsToggleEl.textContent = ttsEnabled ? "TTS: ON" : "TTS: OFF";
});

themeToggleEl.addEventListener("click", () => {
  const html = document.documentElement;
  const next = html.getAttribute("data-theme") === "dark" ? "light" : "dark";
  html.setAttribute("data-theme", next);
  themeToggleEl.textContent = next === "dark" ? "LIGHT" : "DARK";
});

function authHeaders(isJSON = false) {
  const h = {};
  if (PAIRING_KEY) h["Authorization"] = `Bearer ${PAIRING_KEY}`;
  if (isJSON) h["Content-Type"] = "application/json";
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

  await fetch(`${API_BASE}/v1/approvals/${encodeURIComponent(id)}/decide`, {
    method: "POST",
    headers: authHeaders(true),
    body: JSON.stringify({ resolution: effectiveResolution, steerMessage, decidedBy: "phone" }),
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

  pendingCountEl.textContent = String(approvals.length).padStart(2, "0");
  pendingCountEl.classList.toggle("urgent", approvals.length > 0);
  connDotEl.className = `signal-dot ${approvals.length > 0 ? "urgent" : "live"}`;
  connStatusEl.textContent = presence;
  agentCountEl.textContent = String(sessions.length);
  lastSyncEl.textContent = `[SYNC ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" })}]`;

  for (const a of approvals) {
    speakIfNew(a, presence);
  }

  // Only re-render approvals DOM when the queue actually changes (prevents wiping user's steer input!)
  const approvalSig = approvals.map((a) => a.id).join(",");
  if (approvalSig !== lastApprovalsSignature) {
    lastApprovalsSignature = approvalSig;
    if (approvals.length === 0) {
      approvalsListEl.innerHTML = `<div class="empty-state">[NO PENDING APPROVALS — AGENTS RUNNING CLEAR]</div>`;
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
            <input class="steer-input" value="${draft}"
              oninput="window.__pilotDraft('${safeID}', this.value)"
              placeholder="Optional steering note (sends as feedback)..." />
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
      sessionsListEl.innerHTML = `<div class="empty-state">[NO ACTIVE SESSIONS]</div>`;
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
    const res = await fetch(`${API_BASE}/v1/state`, { headers: authHeaders(false) });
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
const INSTALL_SNOOZE_MS = 14 * 24 * 60 * 60 * 1000;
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
  // iPadOS reports itself as a Mac; a touch screen gives it away
  if (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) return "ios";
  return "other";
}

function isInstalled() {
  return window.matchMedia("(display-mode: standalone)").matches
    || window.navigator.standalone === true
    || Boolean(window.AndroidPilot); // already inside the Android app
}

function installSnoozed() {
  try {
    const at = Number(localStorage.getItem(INSTALL_DISMISSED_AT) || 0);
    return at > 0 && Date.now() - at < INSTALL_SNOOZE_MS;
  } catch {
    return false;
  }
}

function appDeepLink() {
  const { hostname, port } = window.location;
  return `nothingpilot://pair?host=${encodeURIComponent(hostname)}&port=${encodeURIComponent(port || "80")}&key=${encodeURIComponent(PAIRING_KEY)}`;
}

function renderInstallCard() {
  const platform = phonePlatform();
  if (!PAIRING_KEY || isInstalled() || installSnoozed() || platform === "other") {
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
  try { localStorage.setItem(INSTALL_DISMISSED_AT, String(Date.now())); } catch { /* storage blocked */ }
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
