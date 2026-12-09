// Earshot — Authenticated AFK Mobile Companion Client
// 1. Pairs via one-time QR token (#t=...&v=3 -> POST /v1/pair/claim with ephemeral X25519 key).
// 2. Rejects legacy #key= links while keeping already-paired phones working.
// 3. Hold-to-confirm (1.5s) required for Elevated/Critical approvals (no accidental single-tap).
// 4. Only speaks TTS when Mac reports `presence === "AFK → PHONE"` (never double-notifies at desk).
// 5. Steering notes are sent as `deny` + reason so the agent reads & acts on them.

const API_BASE = window.location.origin;
const BRAND_NAME = (window.EARSHOT_BRAND && window.EARSHOT_BRAND.appName) || "Earshot";
const LEGACY_LINK_ERROR = (window.EarshotPairV3 && window.EarshotPairV3.LEGACY_LINK_ERROR)
  || "This pairing link is from an older version. Scan the new code on your Mac.";

let ttsEnabled = true;
const spokenIDs = new Set();
const steerDrafts = new Map();
let lastApprovalsSignature = "";
let lastSessionsSignature = "";

let openedWithPairToken = false;
let pendingPairToken = "";
let legacyLinkError = "";

function loadInitialPairingState() {
  const hash = window.location.hash || "";
  if (hash) {
    try { history.replaceState(null, "", window.location.pathname); } catch {}
    if (window.EarshotPairV3 && window.EarshotPairV3.isLegacyKeyLink(hash)) {
      legacyLinkError = LEGACY_LINK_ERROR;
    } else if (window.EarshotPairV3) {
      const parsed = window.EarshotPairV3.parsePairingInput(hash);
      if (parsed && !parsed.legacy && parsed.token) {
        openedWithPairToken = true;
        pendingPairToken = parsed.token;
      }
    }
  }
  let storedKey = "";
  let storedDeviceId = "";
  if (window.AndroidPilot && typeof window.AndroidPilot.getStoredPairingKey === "function") {
    try { storedKey = window.AndroidPilot.getStoredPairingKey() || ""; } catch {}
  }
  if (window.AndroidPilot && typeof window.AndroidPilot.getStoredDeviceId === "function") {
    try { storedDeviceId = window.AndroidPilot.getStoredDeviceId() || ""; } catch {}
  }
  if (!storedKey) {
    try { storedKey = localStorage.getItem("np_pairing_key") || ""; } catch {}
  }
  if (!storedDeviceId) {
    try { storedDeviceId = localStorage.getItem("np_device_id") || ""; } catch {}
  }
  return { key: storedKey, deviceId: storedDeviceId };
}

const initialPairing = loadInitialPairingState();
let PAIRING_KEY = initialPairing.key;
let DEVICE_ID = initialPairing.deviceId;
let apkDownloadPath = "/mobile/android/dist/Earshot.apk";
let welcomeVerified = false;
let activeView = "dashboard"; // "welcome" | "pair" | "dashboard"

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
const headerFeedbackEl = document.getElementById("headerFeedback");
const offlineBannerEl = document.getElementById("offlineBanner");
const liveAnnouncerEl = document.getElementById("liveAnnouncer");
const thumbBarEl = document.getElementById("thumbBar");
const pushToggleEl = document.getElementById("pushToggle");
const macSwitcherEl = document.getElementById("macSwitcher");
const pairAnotherMacBtnEl = document.getElementById("pairAnotherMacBtn");
const inboxInputEl = document.getElementById("inboxInput");
const inboxSendBtnEl = document.getElementById("inboxSendBtn");
const inboxListEl = document.getElementById("inboxList");
let currentPendingCount = 0;
let lastSyncAt = 0;
let consecutiveFailures = 0;
let feedbackTimer = null;
const announcedIDs = new Set();
const expandedCmds = new Set();
const openSteers = new Set();

ttsToggleEl.addEventListener("click", () => {
  ttsEnabled = !ttsEnabled;
  ttsToggleEl.textContent = ttsEnabled ? "VOICE ON" : "VOICE OFF";
});

// Theme mode: AUTO (follows prefers-color-scheme) -> DARK -> LIGHT -> AUTO
const themeMedia = window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;
let themeMode = "auto";
try {
  const saved = localStorage.getItem("np_theme_mode");
  if (saved === "auto" || saved === "dark" || saved === "light") themeMode = saved;
} catch {}

function applyTheme() {
  const resolved = themeMode === "auto"
    ? (themeMedia && !themeMedia.matches ? "light" : "dark")
    : themeMode;
  document.documentElement.setAttribute("data-theme", resolved);
  themeToggleEl.textContent = themeMode.toUpperCase();
  const metaTheme = document.querySelector('meta[name="theme-color"]');
  if (metaTheme) metaTheme.setAttribute("content", resolved === "dark" ? "#000000" : "#F5F5F5");
}

if (themeMedia && typeof themeMedia.addEventListener === "function") {
  themeMedia.addEventListener("change", () => {
    if (themeMode === "auto") applyTheme();
  });
}

themeToggleEl.addEventListener("click", () => {
  themeMode = themeMode === "auto" ? "dark" : (themeMode === "dark" ? "light" : "auto");
  try { localStorage.setItem("np_theme_mode", themeMode); } catch {}
  applyTheme();
});
applyTheme();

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

function sha256HexStr(str) {
  const bytes = new TextEncoder().encode(str);
  return Array.from(sha256Bytes(bytes)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

function computeShownDigest(a) {
  if (!a) return undefined;
  const base = `${a.riskTier || ""}|${a.humanizedSummary || ""}|${a.rawCommand || ""}`;
  if (a.diffPreview && a.diffPreview.length > 0) {
    return sha256HexStr(`${base}|${a.diffPreview}`);
  }
  return sha256HexStr(base);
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
function signedHeaders(method, path, bodyStr = "", channel = "") {
  const h = {};
  if (bodyStr) h["Content-Type"] = "application/json";
  if (channel) h["X-Pilot-Channel"] = channel;
  if (window.AndroidPilot && typeof window.AndroidPilot.getAppVersion === "function") {
    try {
      const ver = window.AndroidPilot.getAppVersion();
      if (ver) h["X-Pilot-Client"] = `android/${ver}`;
    } catch {}
  }
  if (DEVICE_ID) h["X-Pilot-Device"] = DEVICE_ID;
  if (PAIRING_KEY) {
    // Ensure strictly monotonic timestamp so rapid consecutive calls never collide in replay cache
    let ts = Math.floor(Date.now() / 1000);
    if (ts <= lastHmacTs) ts = lastHmacTs + 1;
    lastHmacTs = ts;
    const tsStr = String(ts);
    h["X-Pilot-Ts"] = tsStr;
    h["X-Pilot-Sig"] = hmacSha256Hex(PAIRING_KEY, `${method.toUpperCase()}${path}${tsStr}${channel}${bodyStr}`);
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

function flashHeaderFeedback(text) {
  if (!headerFeedbackEl) return;
  headerFeedbackEl.textContent = text;
  headerFeedbackEl.hidden = false;
  if (feedbackTimer) clearTimeout(feedbackTimer);
  feedbackTimer = setTimeout(() => {
    headerFeedbackEl.hidden = true;
  }, 1500);
}

function updateAppBadge(count) {
  try {
    if (count > 0 && typeof navigator.setAppBadge === "function") {
      navigator.setAppBadge(count).catch(() => {});
    } else if (count === 0 && typeof navigator.clearAppBadge === "function") {
      navigator.clearAppBadge().catch(() => {});
    }
  } catch {}
}

function formatRelativeSync() {
  if (!lastSyncAt) return "SYNCING";
  const sec = Math.max(0, Math.floor((Date.now() - lastSyncAt) / 1000));
  if (sec < 3) return "now";
  if (sec < 60) return `${sec}s ago`;
  const min = Math.floor(sec / 60);
  return `${min}m ago`;
}

setInterval(() => {
  if (lastSyncAt && lastSyncEl) {
    lastSyncEl.textContent = formatRelativeSync();
  }
}, 1000);

window.__pilotLearnSafe = async (id) => {
  try {
    const bodyStr = JSON.stringify({ approvalID: id });
    const res = await fetch(`${API_BASE}/v1/policies/allow-safe`, {
      method: "POST",
      headers: signedHeaders("POST", "/v1/policies/allow-safe", bodyStr, "app"),
      body: bodyStr,
    });
    if (res.ok) {
      flashHeaderFeedback("[SAVED SAFE RULE & APPROVED]");
      lastApprovalsSignature = "";
      poll();
    } else {
      flashHeaderFeedback("[ONLY SAFE STEPS CAN AUTO-ALLOW]");
    }
  } catch {
    flashHeaderFeedback("[COULD NOT SAVE RULE]");
  }
};

async function decide(id, resolution) {
  const note = (steerDrafts.get(id) || "").trim();
  const steerMessage = note.length > 0 ? note : null;
  // Steering notes must send `deny` so Claude Code reads permissionDecisionReason
  const effectiveResolution = steerMessage ? "deny" : resolution;
  steerDrafts.delete(id);
  openSteers.delete(id);

  // Haptic feedback on Android
  if (phonePlatform() === "android" && typeof navigator.vibrate === "function") {
    try { navigator.vibrate(10); } catch {}
  }

  // 160ms fade-out collapse on the card
  const cardEl = document.querySelector(`article[data-approval-id="${CSS.escape(id)}"]`);
  if (cardEl) cardEl.classList.add("dismissing");
  flashHeaderFeedback(effectiveResolution === "allow" ? "[APPROVED]" : "[DENIED]");

  const isNativeAndroidWebView = !!(window.AndroidPilot && typeof window.AndroidPilot.getAppVersion === "function");
  const isSecureWeb = window.location.protocol === "https:";
  const effectiveChannel = isNativeAndroidWebView ? "app" : (isSecureWeb ? "app" : "web");

  const path = `/v1/approvals/${encodeURIComponent(id)}/decide`;
  const targetApproval = (lastRenderedSnapshot && Array.isArray(lastRenderedSnapshot.pendingApprovals))
    ? lastRenderedSnapshot.pendingApprovals.find((item) => item.id === id)
    : null;
  const shown = computeShownDigest(targetApproval);
  const bodyObj = { resolution: effectiveResolution, steerMessage, decidedBy: effectiveChannel === "web" ? "web" : "phone" };
  if (shown) bodyObj.shown = shown;
  const bodyStr = JSON.stringify(bodyObj);
  const reqHeaders = signedHeaders("POST", path, bodyStr, effectiveChannel);
  const [res] = await Promise.all([
    fetch(`${API_BASE}${path}`, {
      method: "POST",
      headers: reqHeaders,
      body: bodyStr,
    }),
    new Promise((r) => setTimeout(r, 160)),
  ]);
  if (res && res.status === 403) {
    flashHeaderFeedback("APPROVE ON YOUR MAC OR ANDROID APP");
  } else if (res && res.status === 409) {
    flashHeaderFeedback("[APPROVAL CHANGED — REFRESHING]");
  }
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

function toggleCommand(id) {
  if (expandedCmds.has(id)) expandedCmds.delete(id);
  else expandedCmds.add(id);
  lastApprovalsSignature = "";
  if (lastRenderedSnapshot) render(lastRenderedSnapshot);
}

function toggleSteer(id) {
  if (openSteers.has(id)) openSteers.delete(id);
  else openSteers.add(id);
  lastApprovalsSignature = "";
  if (lastRenderedSnapshot) render(lastRenderedSnapshot);
  if (openSteers.has(id)) {
    const ta = document.querySelector(`textarea[data-steer-id="${CSS.escape(id)}"]`);
    if (ta) ta.focus();
  }
}

let lastRenderedSnapshot = null;

function renderThumbBar(approvals) {
  if (!thumbBarEl) return;
  if (activeView !== "dashboard" || approvals.length === 0) {
    thumbBarEl.hidden = true;
    document.body.classList.remove("has-thumb-bar");
    return;
  }
  const oldest = approvals[0];
  const isHighRisk = oldest.riskTier === "elevated" || oldest.riskTier === "critical";
  const safeID = escapeHTML(oldest.id);
  const approveBtn = isHighRisk
    ? `<button class="btn primary" type="button" aria-label="Hold 1.5 seconds to approve oldest request"
         onpointerdown="window.__pilotHoldStart(this, '${safeID}')"
         onpointerup="window.__pilotHoldCancel(this, '${safeID}')"
         onpointerleave="window.__pilotHoldCancel(this, '${safeID}')"
         onpointercancel="window.__pilotHoldCancel(this, '${safeID}')">HOLD 1.5S TO APPROVE</button>`
    : `<button class="btn primary" type="button" aria-label="Approve oldest request" onclick="window.__pilotDecide('${safeID}', 'allow')">APPROVE</button>`;

  thumbBarEl.innerHTML = `
    <div class="thumb-bar-inner">
      <div class="thumb-bar-meta">${escapeHTML(oldest.agentName.toUpperCase())} // ${escapeHTML(oldest.repoName.toUpperCase())} · ${escapeHTML(oldest.riskTier.toUpperCase())}</div>
      <div class="btn-row">
        ${approveBtn}
        <button class="btn danger" type="button" aria-label="Deny oldest request" onclick="window.__pilotDecide('${safeID}', 'deny')">DENY</button>
      </div>
    </div>
  `;
  thumbBarEl.hidden = false;
  document.body.classList.add("has-thumb-bar");
}

function renderUsageCard(usage) {
  const card = document.getElementById("usageCard");
  const pre = document.getElementById("usageLines");
  if (!card || !pre) return;
  if (!usage || (!usage.claude && !usage.codex && !usage.codexFormatUnavailable)) {
    card.hidden = true;
    return;
  }
  const bar = (pct) => {
    const f = pct >= 87.5 ? 4 : pct >= 62.5 ? 3 : pct >= 37.5 ? 2 : pct >= 12.5 ? 1 : 0;
    return "▮".repeat(f) + "▯".repeat(4 - f);
  };
  const fmt = (prov, win, w) => {
    const p = Math.round(Math.max(0, Math.min(100, w.usedPercentage || 0)));
    return `${prov.padEnd(6)} ${win}  ${bar(p)} ${String(p).padStart(3)}%`;
  };
  const lines = [];
  if (usage.claude) {
    if (usage.claude.fiveHour) lines.push(fmt("CLAUDE", "5H", usage.claude.fiveHour));
    if (usage.claude.sevenDay) lines.push(fmt("", "WK", usage.claude.sevenDay));
  }
  if (usage.codexFormatUnavailable) {
    lines.push("CODEX  unavailable (format changed)");
  } else if (usage.codex) {
    if (usage.codex.fiveHour) lines.push(fmt("CODEX", "5H", usage.codex.fiveHour));
    if (usage.codex.sevenDay) lines.push(fmt("", "WK", usage.codex.sevenDay));
  }
  if (!lines.length) {
    card.hidden = true;
    return;
  }
  pre.textContent = lines.join("\n");
  card.hidden = false;
}

let lastMacEventsFetchAt = 0;
async function refreshMacEvents() {
  const now = Date.now();
  if (now - lastMacEventsFetchAt < 10000) return;
  lastMacEventsFetchAt = now;
  const strip = document.getElementById("macAlertStrip");
  const dot = document.getElementById("macAlertDot");
  const line = document.getElementById("macAlertLine");
  const detail = document.getElementById("macAlertDetail");
  if (!strip || !line || !detail) return;
  try {
    const res = await fetch(`${API_BASE}/v1/mac-events`, {
      headers: signedHeaders("GET", "/v1/mac-events", "")
    });
    if (!res.ok) return;
    const data = await res.json();
    const events = Array.isArray(data.events) ? data.events : [];
    if (!events.length) {
      strip.hidden = true;
      return;
    }
    const ev = events[0];
    if (dot) dot.style.background = ev.priority === "urgent" ? "#d71921" : "#d4a843";
    line.textContent = ev.line || "";
    detail.textContent = ev.isRestartRecovery ? "Resume on your Mac" : (ev.detail || "");
    strip.hidden = false;
  } catch {}
}

document.getElementById("macAlertStrip")?.addEventListener("click", () => {
  const detail = document.getElementById("macAlertDetail");
  if (detail && detail.textContent) detail.hidden = !detail.hidden;
});

function render(snapshot) {
  renderUsageCard(snapshot?.usage);
  refreshMacEvents();
  lastRenderedSnapshot = snapshot;
  if (snapshot.macName) {
    recordPairedMac(window.location.origin, PAIRING_KEY, snapshot.macName);
  }
  refreshMacSwitcherUI(snapshot.macName);
  const approvals = snapshot.pendingApprovals || [];
  const sessions = snapshot.sessions || [];
  const presence = snapshot.presence || "AT DESK";
  currentPendingCount = approvals.length;
  lastSyncAt = Date.now();

  if (approvals.length === 0) {
    pendingCountEl.textContent = "ALL CLEAR";
    pendingCountEl.classList.add("clear");
    pendingCountEl.classList.remove("urgent");
  } else {
    pendingCountEl.textContent = String(approvals.length).padStart(2, "0");
    pendingCountEl.classList.remove("clear");
    pendingCountEl.classList.add("urgent");
  }

  connDotEl.className = `signal-dot ${approvals.length > 0 ? "urgent" : "live"}`;
  if (connStatusEl) connStatusEl.textContent = "LINKED";
  if (presenceModeEl) {
    presenceModeEl.textContent = presence === "AFK → PHONE" ? "AWAY" : "AT DESK";
  }
  agentCountEl.textContent = String(sessions.length);
  lastSyncEl.textContent = formatRelativeSync();
  updateAppBadge(approvals.length);

  for (const a of approvals) {
    speakIfNew(a, presence);
    if (!announcedIDs.has(a.id)) {
      announcedIDs.add(a.id);
      if (liveAnnouncerEl) {
        liveAnnouncerEl.textContent = `New ${a.riskTier} approval: ${a.humanizedSummary}`;
      }
    }
  }

  renderThumbBar(approvals);

  // Only re-render approvals DOM when the queue actually changes (prevents wiping user's steer input!)
  const approvalSig = approvals.map((a) => `${a.id}:${expandedCmds.has(a.id)}:${openSteers.has(a.id)}`).join(",");
  if (approvalSig !== lastApprovalsSignature) {
    lastApprovalsSignature = approvalSig;
    if (approvals.length === 0) {
      approvalsListEl.innerHTML = `<div class="empty-state">[ALL CLEAR]</div>`;
    } else {
      approvalsListEl.innerHTML = approvals.map((a) => {
        const isHighRisk = a.riskTier === "elevated" || a.riskTier === "critical";
        const cmdExpanded = a.riskTier === "critical" || expandedCmds.has(a.id);
        const steerOpen = openSteers.has(a.id) || (steerDrafts.get(a.id) || "").length > 0;
        const draft = escapeHTML(steerDrafts.get(a.id) || "");
        const safeID = escapeHTML(a.id);
        const approveBtn = isHighRisk
          ? `<button class="btn primary" type="button" aria-label="Hold 1.5 seconds to approve"
               onpointerdown="window.__pilotHoldStart(this, '${safeID}')"
               onpointerup="window.__pilotHoldCancel(this, '${safeID}')"
               onpointerleave="window.__pilotHoldCancel(this, '${safeID}')"
               onpointercancel="window.__pilotHoldCancel(this, '${safeID}')">HOLD 1.5S TO APPROVE</button>`
          : `<button class="btn primary" type="button" aria-label="Approve" onclick="window.__pilotDecide('${safeID}', 'allow')">APPROVE</button>`;

        const mcpBadge = a.mcpServer
          ? `<span class="risk-tag safe">MCP:${escapeHTML(a.mcpServer.toUpperCase())}</span>`
          : "";
        const ruleChip = a.matchedRule
          ? `<div class="card-agent-line" style="margin-top:4px;opacity:.75;">RULE: ${escapeHTML(a.matchedRule)}</div>`
          : "";
        const alwaysAllowBtn = a.riskTier === "safe"
          ? `<button class="btn" type="button" onclick="window.__pilotLearnSafe('${safeID}')">ALWAYS ALLOW (SAFE)</button>`
          : "";

        const rawTier = String(a.riskTier || "").toLowerCase();
        const safeTierClass = ["safe", "standard", "moderate", "elevated", "critical"].includes(rawTier) ? rawTier : "critical";
        return `
          <article class="card ${safeTierClass}" data-approval-id="${safeID}">
            <div class="card-meta">
              <span class="risk-tag ${a.riskTier}">${escapeHTML(a.riskTier.toUpperCase())}</span>
              ${mcpBadge}
              <span class="card-agent-line">${escapeHTML(a.agentName)} // ${escapeHTML(a.repoName)}</span>
            </div>
            <div class="card-summary">${escapeHTML(a.humanizedSummary)}</div>
            ${ruleChip}
            <button class="cmd-toggle" type="button" aria-expanded="${cmdExpanded}" onclick="window.__pilotToggleCmd('${safeID}')">
              ${cmdExpanded ? "HIDE COMMAND [-]" : "SHOW COMMAND [+]"}
            </button>
            <pre class="cmd-box" ${cmdExpanded ? "" : "hidden"}>${escapeHTML(a.rawCommand)}</pre>
            ${renderDiffBox(a.diffPreview)}
            <div class="btn-row">
              ${approveBtn}
              ${alwaysAllowBtn}
              <button class="btn danger" type="button" aria-label="Deny" onclick="window.__pilotDecide('${safeID}', 'deny')">DENY</button>
            </div>
            <button class="steer-toggle" type="button" aria-expanded="${steerOpen}" onclick="window.__pilotToggleSteer('${safeID}')">
              ${steerOpen ? "HIDE STEER" : "STEER"}
            </button>
            <div class="steer-wrap" ${steerOpen ? "" : "hidden"}>
              <textarea rows="2" class="steer-input" data-steer-id="${safeID}"
                aria-label="Steering instruction"
                oninput="window.__pilotDraft('${safeID}', this.value)"
                placeholder="Tell the agent what to do instead">${draft}</textarea>
              <button class="btn" type="button" onclick="window.__pilotDecide('${safeID}', 'deny')">SEND STEER</button>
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
      sessionsListEl.innerHTML = `<div class="empty-state">[READY — LISTENING FOR AGENTS]</div>`;
    } else {
      sessionsListEl.innerHTML = sessions.map((s) => `
        <div class="session-row">
          <div class="session-info">
            <div class="session-title">${escapeHTML(s.agentName)} · ${escapeHTML(s.repoName)}</div>
            <div class="session-summary">${escapeHTML(s.lastSummary || statusLabel(s.status))}</div>
          </div>
          <span class="label session-status">${escapeHTML(statusLabel(s.status))}</span>
        </div>
      `).join("");
    }
  }

  if (inboxListEl) {
    const inboxItems = snapshot.inboxItems || [];
    inboxListEl.innerHTML = inboxItems.map((item) => `
      <div class="session-row">
        <div class="session-info">
          <div class="session-summary">[${escapeHTML(String(item.from || "phone").toUpperCase())}] ${escapeHTML(item.text || "")}</div>
        </div>
      </div>
    `).join("");
  }
}

function renderDiffBox(diffText) {
  if (!diffText || typeof diffText !== "string") return "";
  const lines = diffText.split("\n").slice(0, 14).map((line) => {
    const cls = line.startsWith("+") ? "diff-add" : (line.startsWith("-") ? "diff-del" : "diff-ctx");
    return `<div class="diff-line ${cls}">${escapeHTML(line)}</div>`;
  }).join("");
  return `<div class="diff-box">${lines}</div>`;
}

// Multi-Mac Registry (Web / PWA + Android JS bridge)
function loadSavedMacs() {
  try {
    const raw = localStorage.getItem("np_paired_macs");
    const parsed = raw ? JSON.parse(raw) : [];
    return Array.isArray(parsed) ? parsed : [];
  } catch { return []; }
}

function recordPairedMac(origin, key, macName) {
  if (!origin || !key) return;
  try {
    const list = loadSavedMacs().filter((m) => m && m.origin !== origin);
    list.unshift({ origin, key, name: macName || origin.replace(/^https?:\/\//, "") });
    localStorage.setItem("np_paired_macs", JSON.stringify(list.slice(0, 6)));
  } catch {}
}

function refreshMacSwitcherUI(activeName) {
  const stripEl = document.getElementById("multiMacStrip");
  const list = loadSavedMacs();
  if (stripEl) {
    if (list.length >= 2) {
      stripEl.hidden = false;
      stripEl.innerHTML = list.map((m) => {
        const isCurrent = m.origin === window.location.origin;
        const label = escapeHTML((m.name || m.origin).slice(0, 16).toUpperCase());
        return `<button class="pill-btn" type="button" style="${isCurrent ? "border-color:#FFF;color:#FFF;" : ""}" onclick="window.location.href='${escapeHTML(m.origin)}/mobile'">${isCurrent ? "● " : "○ "}${label}</button>`;
      }).join("");
    } else {
      stripEl.hidden = true;
    }
  }
  if (!macSwitcherEl) return;
  if (window.AndroidPilot && typeof window.AndroidPilot.getPairedMacCount === "function") {
    try {
      const n = Number(window.AndroidPilot.getPairedMacCount());
      if (n >= 2) {
        macSwitcherEl.textContent = `${(activeName || "MAC").toUpperCase().slice(0, 12)} ▾`;
        macSwitcherEl.hidden = false;
        return;
      }
    } catch {}
  }
  if (list.length >= 2) {
    macSwitcherEl.textContent = `${(activeName || list[0].name || "MAC").toUpperCase().slice(0, 12)} ▾`;
    macSwitcherEl.hidden = false;
  } else {
    macSwitcherEl.hidden = true;
  }
}

if (macSwitcherEl) {
  macSwitcherEl.addEventListener("click", () => {
    if (window.AndroidPilot && typeof window.AndroidPilot.switchNextMac === "function") {
      try { window.AndroidPilot.switchNextMac(); return; } catch {}
    }
    const list = loadSavedMacs();
    if (list.length < 2) return;
    const idx = list.findIndex((m) => m.origin === window.location.origin);
    const next = list[(idx + 1) % list.length];
    if (next && next.origin) {
      window.location.href = `${next.origin}/mobile`;
    }
  });
}

if (pairAnotherMacBtnEl) {
  pairAnotherMacBtnEl.addEventListener("click", () => {
    if (window.AndroidPilot && typeof window.AndroidPilot.openPairAnotherMac === "function") {
      try { window.AndroidPilot.openPairAnotherMac(); return; } catch {}
    }
    showPairScreen();
  });
}

// Next-Turn Session Inbox
async function sendInboxNote() {
  if (!inboxInputEl) return;
  const text = inboxInputEl.value.trim();
  if (!text) return;
  inboxInputEl.value = "";
  const path = "/v1/inbox";
  const bodyStr = JSON.stringify({ text, from: "phone" });
  try {
    const res = await fetch(`${API_BASE}${path}`, {
      method: "POST",
      headers: signedHeaders("POST", path, bodyStr, "app"),
      body: bodyStr,
    });
    if (res.ok) {
      flashHeaderFeedback("[QUEUED FOR NEXT TURN]");
      await poll();
    }
  } catch {
    flashHeaderFeedback("[OFFLINE]");
  }
}

const inboxMicBtnEl = document.getElementById("inboxMicBtn");
if (inboxMicBtnEl && inboxInputEl) {
  const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (!SpeechRec) {
    inboxMicBtnEl.hidden = true;
  } else {
    inboxMicBtnEl.addEventListener("click", () => {
      try {
        const rec = new SpeechRec();
        rec.lang = "en-US";
        rec.interimResults = false;
        rec.maxAlternatives = 1;
        inboxMicBtnEl.textContent = "● LISTENING…";
        rec.onresult = (ev) => {
          const text = ev.results?.[0]?.[0]?.transcript?.trim() || "";
          if (text) {
            inboxInputEl.value = inboxInputEl.value ? `${inboxInputEl.value} ${text}` : text;
            flashHeaderFeedback("[VOICE NOTE READY]");
          }
          inboxMicBtnEl.textContent = "🎙 DICTATE";
        };
        rec.onerror = () => { inboxMicBtnEl.textContent = "🎙 DICTATE"; };
        rec.onend = () => { inboxMicBtnEl.textContent = "🎙 DICTATE"; };
        rec.start();
      } catch {
        inboxMicBtnEl.textContent = "🎙 DICTATE";
      }
    });
  }
}
document.getElementById("meetingEndedBtn")?.addEventListener("click", async () => {
  const btn = document.getElementById("meetingEndedBtn");
  if (!btn) return;
  const prev = btn.textContent;
  btn.textContent = "CHECKING…";
  try {
    const bodyStr = "{}";
    const res = await fetch(`${API_BASE}/v1/meeting/ended`, {
      method: "POST",
      headers: signedHeaders("POST", "/v1/meeting/ended", bodyStr),
      body: bodyStr
    });
    btn.textContent = res.ok ? "CHECKING GRANOLA ✓" : "ENABLE ON MAC";
  } catch {
    btn.textContent = "OFFLINE";
  }
  setTimeout(() => { btn.textContent = prev; }, 2500);
});

if (inboxSendBtnEl) inboxSendBtnEl.addEventListener("click", sendInboxNote);
if (inboxInputEl) {
  inboxInputEl.addEventListener("keydown", (e) => {
    if (e.key === "Enter") { e.preventDefault(); sendInboxNote(); }
  });
}

// Web Push (iPhone Home-Screen PWA over Tailscale HTTPS & Browsers)
function urlBase64ToUint8Array(base64String) {
  const padding = "=".repeat((4 - (base64String.length % 4)) % 4);
  const base64 = (base64String + padding).replace(/-/g, "+").replace(/_/g, "/");
  const raw = atob(base64);
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; ++i) out[i] = raw.charCodeAt(i);
  return out;
}

async function initWebPushUI() {
  if (!pushToggleEl) return;
  const isAndroidWV = !!(window.AndroidPilot && typeof window.AndroidPilot.getAppVersion === "function");
  if (isAndroidWV || !("serviceWorker" in navigator) || !("PushManager" in window)) return;
  if (window.location.protocol !== "https:" && window.location.hostname !== "localhost" && window.location.hostname !== "127.0.0.1") return;
  try {
    const reg = await navigator.serviceWorker.register("/mobile/sw.js", { scope: "/" });
    const existing = await reg.pushManager.getSubscription();
    pushToggleEl.textContent = existing ? "PUSH ON" : "PUSH OFF";
    pushToggleEl.hidden = false;
    pushToggleEl.onclick = async () => {
      try {
        const cur = await reg.pushManager.getSubscription();
        if (cur) {
          const endpoint = cur.endpoint;
          await cur.unsubscribe();
          const bodyStr = JSON.stringify({ endpoint });
          await fetch(`${API_BASE}/v1/push/subscribe`, {
            method: "DELETE",
            headers: signedHeaders("DELETE", "/v1/push/subscribe", bodyStr, "app"),
            body: bodyStr,
          });
          pushToggleEl.textContent = "PUSH OFF";
          flashHeaderFeedback("[PUSH OFF]");
        } else {
          const perm = await Notification.requestPermission();
          if (perm !== "granted") {
            flashHeaderFeedback("[ALLOW NOTIFICATIONS FIRST]");
            return;
          }
          const keyRes = await fetch(`${API_BASE}/v1/push/vapid-key`, {
            headers: signedHeaders("GET", "/v1/push/vapid-key"),
          });
          if (!keyRes.ok) return;
          const { publicKey } = await keyRes.json();
          const sub = await reg.pushManager.subscribe({
            userVisibleOnly: true,
            applicationServerKey: urlBase64ToUint8Array(publicKey),
          });
          const subStr = JSON.stringify(sub.toJSON());
          const saveRes = await fetch(`${API_BASE}/v1/push/subscribe`, {
            method: "POST",
            headers: signedHeaders("POST", "/v1/push/subscribe", subStr, "app"),
            body: subStr,
          });
          if (saveRes.ok) {
            pushToggleEl.textContent = "PUSH ON";
            flashHeaderFeedback("[PUSH ENABLED ✓]");
          }
        }
      } catch {
        flashHeaderFeedback("[PUSH SETUP FAILED]");
      }
    };
  } catch {}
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
window.__pilotToggleCmd = toggleCommand;
window.__pilotToggleSteer = toggleSteer;

const welcomeEl = document.getElementById("welcome");
const welcomeTitleEl = document.getElementById("welcomeTitle");
const welcomeCheckEl = document.getElementById("welcomeCheck");
const welcomeBodyEl = document.getElementById("welcomeBody");
const useBrowserBtnEl = document.getElementById("useBrowserBtn");
const pairCardEl = document.getElementById("pairCard");
const pairTitleEl = document.getElementById("pairTitle");
const pairBodyEl = document.getElementById("pairBody");
const pairInputEl = document.getElementById("pairInput");
const pairErrorEl = document.getElementById("pairError");
const dashboardEl = document.getElementById("dashboard");
const updateBannerEl = document.getElementById("updateBanner");
const updateLinkEl = document.getElementById("updateLink");

const SHARE_GLYPH = `<span class="glyph" aria-label="Share"><svg width="12" height="14" viewBox="0 0 12 14" fill="none" stroke="currentColor" stroke-width="1.4" aria-hidden="true"><path d="M6 1v8M3 4l3-3 3 3M2 6.5H1v6.5h10V6.5h-1"/></svg></span>`;

function phonePlatform() {
  const ua = navigator.userAgent || "";
  if (/Android/.test(ua)) return "android";
  if (/iPhone|iPad|iPod/.test(ua)) return "ios";
  if (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1 && !/Chrome|Edg|Firefox/.test(ua)) return "ios";
  return "other";
}

function isIOSSafari() {
  const ua = navigator.userAgent || "";
  return /Safari/.test(ua) && !/CriOS|FxiOS|EdgiOS|OPiOS|DuckDuckGo|FBAN|FBAV|Instagram|Line/.test(ua);
}

function isInstalled() {
  return window.matchMedia("(display-mode: standalone)").matches
    || window.navigator.standalone === true
    || Boolean(window.AndroidPilot);
}

function shouldShowWelcome() {
  if (!openedWithPairToken || !PAIRING_KEY || isInstalled()) return false;
  try {
    if (localStorage.getItem("np_use_browser") === "1") return false;
  } catch {}
  return true;
}

function showScreen(view) {
  activeView = view;
  welcomeEl.hidden = view !== "welcome";
  pairCardEl.hidden = view !== "pair";
  dashboardEl.hidden = view !== "dashboard";
  if (view !== "dashboard" && thumbBarEl) {
    thumbBarEl.hidden = true;
    document.body.classList.remove("has-thumb-bar");
  }
  if (window.location.hash) {
    history.replaceState(null, "", window.location.pathname);
  }
}

function androidIntentURL() {
  const host = window.location.hostname;
  const port = window.location.port || "47321";
  const fallbackUrl = `${window.location.origin}${apkDownloadPath}`;
  let extras = `S.pilot_host=${encodeURIComponent(host)};`
    + `S.pilot_port=${encodeURIComponent(port)};`;
  if (pendingPairToken) {
    extras += `S.pilot_token=${encodeURIComponent(pendingPairToken)};`;
  }
  return `intent://pair#Intent;scheme=nothingpilot;package=com.nothingpilot.mobile;`
    + extras
    + `S.browser_fallback_url=${encodeURIComponent(fallbackUrl)};end`;
}

function defaultDeviceLabel() {
  const plat = phonePlatform();
  if (plat === "ios") return "iPhone";
  if (plat === "android") return "Android phone";
  return "Browser";
}

async function claimOneTimeToken(token, targetOrigin) {
  if (!window.EarshotPairV3) {
    showPairScreen({ error: "Pairing helper failed to load. Refresh and scan again." });
    return false;
  }
  const base = targetOrigin || API_BASE;
  showPairScreen({ error: "Waiting for you to tap Allow on your Mac…" });
  try {
    const kp = window.EarshotPairV3.generateKeyPair();
    const res = await fetch(`${base}/v1/pair/claim`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        token,
        deviceName: defaultDeviceLabel(),
        platform: phonePlatform(),
        ephemeralPubKeyBase64: window.EarshotPairV3.bytesToB64(kp.publicKey),
      }),
    });
    const body = await res.json().catch(() => ({}));
    if (!res.ok) {
      let msg = body.message || body.error || "Could not pair with your Mac.";
      if (res.status === 410 || body.error === "token_expired") {
        msg = "That code expired. Tap New code on your Mac.";
      } else if (res.status === 409 || body.error === "already_claimed") {
        msg = "That code was already used. Tap New code on your Mac.";
      } else if (res.status === 403 || body.error === "denied") {
        msg = "Pairing was denied on your Mac.";
      } else if (res.status === 408 || body.error === "timed_out") {
        msg = "No response on your Mac after 60 seconds. Tap New code and try again.";
      } else if (res.status === 429) {
        msg = "Too many attempts. Wait a minute and try again.";
      }
      showPairScreen({ error: msg });
      return false;
    }
    const payload = window.EarshotPairV3.decryptClaimPayload(
      kp.privateKey,
      body.macEphemeralPubKeyBase64 || body.macPublicKeyBase64,
      token,
      body.encryptedPayloadBase64
    );
    if (!payload || !payload.deviceKeyBase64) {
      showPairScreen({ error: "Could not decrypt pairing response. Try a new code." });
      return false;
    }
    PAIRING_KEY = payload.deviceKeyBase64;
    DEVICE_ID = payload.deviceID || "";
    pendingPairToken = "";
    try {
      localStorage.setItem("np_pairing_key", PAIRING_KEY);
      if (DEVICE_ID) localStorage.setItem("np_device_id", DEVICE_ID);
    } catch {}
    if (window.AndroidPilot && typeof window.AndroidPilot.savePairing === "function") {
      try { window.AndroidPilot.savePairing(window.location.host, PAIRING_KEY); } catch {}
    }
    return true;
  } catch (err) {
    showPairScreen({ error: "Could not reach your Mac. Check that both devices are on the same Wi-Fi." });
    return false;
  }
}

function renderWelcomeScreen() {
  const platform = phonePlatform();
  welcomeCheckEl.hidden = !welcomeVerified;

  if (platform === "android") {
    let downloaded = false;
    try { downloaded = Boolean(localStorage.getItem("np_apk_downloaded")); } catch {}
    welcomeTitleEl.textContent = "PILOT FOR ANDROID";
    const getBtnClass = downloaded ? "btn welcome-btn" : "btn primary welcome-btn";
    const openBtnClass = downloaded ? "btn primary welcome-btn" : "btn welcome-btn";
    const getBtnLabel = downloaded ? "DOWNLOAD AGAIN" : "GET THE APP";
    welcomeBodyEl.innerHTML = `
      <div class="welcome-step">
        <span class="welcome-step-num">1</span>
        <div class="welcome-step-content">
          <div>Get the app</div>
          <a class="${getBtnClass}" id="getAppBtn" href="${escapeHTML(apkDownloadPath)}" download>${getBtnLabel}</a>
        </div>
      </div>
      <div class="welcome-step">
        <span class="welcome-step-num">2</span>
        <div class="welcome-step-content">
          <div>Open the download and tap Install.<br/>If Android asks, allow Chrome to install apps.</div>
        </div>
      </div>
      <div class="welcome-step">
        <span class="welcome-step-num">3</span>
        <div class="welcome-step-content">
          <div>Come back here and open Pilot.</div>
          <a class="${openBtnClass}" id="openPilotBtn" href="${escapeHTML(androidIntentURL())}">OPEN PILOT</a>
        </div>
      </div>
    `;
    const getAppBtn = document.getElementById("getAppBtn");
    if (getAppBtn) {
      getAppBtn.addEventListener("click", () => {
        try { localStorage.setItem("np_apk_downloaded", String(Date.now())); } catch {}
        getAppBtn.textContent = "DOWNLOADING… CHECK YOUR NOTIFICATIONS";
        setTimeout(() => {
          if (activeView === "welcome") renderWelcomeScreen();
        }, 4000);
      });
    }
  } else if (platform === "ios") {
    welcomeTitleEl.textContent = "ADD PILOT TO YOUR HOME SCREEN";
    const step1 = isIOSSafari()
      ? `Tap the Share button ${SHARE_GLYPH} at the bottom of Safari.`
      : `Open this page in Safari first. Tap ⋯ then Open in Safari.`;
    welcomeBodyEl.innerHTML = `
      <div class="welcome-step">
        <span class="welcome-step-num">1</span>
        <div class="welcome-step-content"><div>${step1}</div></div>
      </div>
      <div class="welcome-step">
        <span class="welcome-step-num">2</span>
        <div class="welcome-step-content"><div>Scroll down and tap Add to Home Screen.</div></div>
      </div>
      <div class="welcome-step">
        <span class="welcome-step-num">3</span>
        <div class="welcome-step-content"><div>Tap Add. Open Pilot from your home screen.</div></div>
      </div>
    `;
  } else {
    welcomeTitleEl.textContent = "PILOT";
    welcomeBodyEl.innerHTML = `<p class="pair-copy">Open this link on your phone.</p>`;
  }

  showScreen("welcome");
}

function showPairScreen({ unpaired = false, error = "" } = {}) {
  pairTitleEl.textContent = unpaired ? "THIS PHONE WAS UNPAIRED" : "PAIR WITH YOUR MAC";
  pairBodyEl.textContent = unpaired
    ? "Your Mac made a new code. Scan it to reconnect."
    : "On your Mac, click the QR icon in the notch and scan the code.";
  pairErrorEl.hidden = !error;
  pairErrorEl.textContent = error || "";
  showScreen("pair");
}

useBrowserBtnEl.addEventListener("click", () => {
  try { localStorage.setItem("np_use_browser", "1"); } catch {}
  showScreen("dashboard");
  poll();
});

document.getElementById("pairButton").addEventListener("click", async () => {
  const raw = pairInputEl.value.trim();
  if (!raw) {
    showPairScreen({ error: "Scan the QR code on your Mac, or paste a one-time pairing link." });
    return;
  }
  const parsed = window.EarshotPairV3 ? window.EarshotPairV3.parsePairingInput(raw) : null;
  if (parsed && parsed.legacy) {
    showPairScreen({ error: LEGACY_LINK_ERROR });
    return;
  }
  if (!parsed || !parsed.token) {
    showPairScreen({ error: "That doesn't look like a valid Earshot pairing link. Scan the QR code on your Mac." });
    return;
  }
  if (parsed.origin && parsed.origin !== window.location.origin) {
    window.location.href = raw;
    return;
  }
  pairInputEl.value = "";
  const ok = await claimOneTimeToken(parsed.token, parsed.origin || API_BASE);
  if (ok) {
    showScreen("dashboard");
    startPolling();
    poll();
  }
});

async function fetchLatestApkMeta() {
  try {
    const res = await fetch(`${API_BASE}/mobile/android/dist/latest.json`, { cache: "no-store" });
    if (!res.ok) return null;
    const meta = await res.json();
    if (meta && meta.filename) {
      apkDownloadPath = `/mobile/android/dist/${meta.filename}`;
    }
    return meta;
  } catch {
    return null;
  }
}

async function maybeCheckAndroidUpdate() {
  if (!window.AndroidPilot || typeof window.AndroidPilot.getVersionCode !== "function") return;
  const LAST_CHECK = "np_apk_update_checked_at";
  try {
    const last = Number(localStorage.getItem(LAST_CHECK) || 0);
    if (last > 0 && Date.now() - last < 24 * 60 * 60 * 1000) return;
    localStorage.setItem(LAST_CHECK, String(Date.now()));
  } catch {}
  const meta = await fetchLatestApkMeta();
  if (!meta || typeof meta.versionCode !== "number") return;
  try {
    const ownCode = Number(window.AndroidPilot.getVersionCode());
    if (meta.versionCode > ownCode) {
      updateLinkEl.href = apkDownloadPath;
      updateBannerEl.hidden = false;
    }
  } catch {}
}

let waitLoopRunning = false;
let waitAbortController = null;
let rateLimitRetryTimer = null;
let lastRevision = 0;

function stopPolling() {
  waitLoopRunning = false;
  if (waitAbortController) {
    try { waitAbortController.abort(); } catch {}
    waitAbortController = null;
  }
  if (rateLimitRetryTimer !== null) {
    clearTimeout(rateLimitRetryTimer);
    rateLimitRetryTimer = null;
  }
}

function startPolling() {
  stopPolling();
  waitLoopRunning = true;
  runWaitLoop();
}

async function runWaitLoop() {
  let backoffIdx = 0;
  const backoffs = [2000, 5000, 15000];

  while (waitLoopRunning) {
    if (!PAIRING_KEY) {
      stopPolling();
      connDotEl.className = "signal-dot";
      if (connStatusEl) connStatusEl.textContent = "OFFLINE";
      showPairScreen();
      return;
    }
    try {
      waitAbortController = typeof AbortController !== "undefined" ? new AbortController() : null;
      const waitPath = "/v1/wait";
      const res = await fetch(`${API_BASE}${waitPath}?since=${lastRevision}`, {
        headers: signedHeaders("GET", waitPath),
        signal: waitAbortController ? waitAbortController.signal : undefined,
      });
      if (res.status === 401) {
        stopPolling();
        connDotEl.className = "signal-dot";
        if (connStatusEl) connStatusEl.textContent = "OFFLINE";
        if (offlineBannerEl) offlineBannerEl.hidden = true;
        welcomeVerified = false;
        showPairScreen({ unpaired: true });
        return;
      }
      if (res.status === 429) {
        stopPolling();
        connDotEl.className = "signal-dot";
        if (connStatusEl) connStatusEl.textContent = "OFFLINE";
        if (offlineBannerEl) offlineBannerEl.hidden = true;
        showPairScreen({ error: "[TOO MANY TRIES — WAIT A MINUTE]" });
        rateLimitRetryTimer = setTimeout(() => {
          rateLimitRetryTimer = null;
          startPolling();
        }, 60000);
        return;
      }
      if (res.status === 204) {
        consecutiveFailures = 0;
        backoffIdx = 0;
        if (offlineBannerEl) offlineBannerEl.hidden = true;
        continue;
      }
      if (!res.ok) throw new Error("HTTP " + res.status);
      const data = await res.json();
      if (typeof data.revision === "number") lastRevision = data.revision;
      consecutiveFailures = 0;
      backoffIdx = 0;
      if (offlineBannerEl) offlineBannerEl.hidden = true;
      welcomeVerified = true;
      if (activeView === "welcome") {
        welcomeCheckEl.hidden = false;
        continue;
      }
      if (activeView === "pair") {
        showScreen("dashboard");
      }
      render(data);
    } catch (err) {
      if (!waitLoopRunning) return;
      consecutiveFailures += 1;
      connDotEl.className = "signal-dot";
      if (connStatusEl) connStatusEl.textContent = "OFFLINE";
      if (consecutiveFailures >= 2 && offlineBannerEl) {
        offlineBannerEl.hidden = false;
      }
      const delay = backoffs[Math.min(backoffIdx, backoffs.length - 1)];
      backoffIdx += 1;
      await new Promise((r) => setTimeout(r, delay));
    }
  }
}

async function poll() {
  if (!PAIRING_KEY) {
    stopPolling();
    connDotEl.className = "signal-dot";
    if (connStatusEl) connStatusEl.textContent = "OFFLINE";
    showPairScreen();
    return;
  }
  try {
    const res = await fetch(`${API_BASE}/v1/state`, { headers: signedHeaders("GET", "/v1/state") });
    if (res.status === 401) {
      stopPolling();
      connDotEl.className = "signal-dot";
      if (connStatusEl) connStatusEl.textContent = "OFFLINE";
      if (offlineBannerEl) offlineBannerEl.hidden = true;
      welcomeVerified = false;
      showPairScreen({ unpaired: true });
      return;
    }
    if (res.status === 429) {
      stopPolling();
      connDotEl.className = "signal-dot";
      if (connStatusEl) connStatusEl.textContent = "OFFLINE";
      if (offlineBannerEl) offlineBannerEl.hidden = true;
      showPairScreen({ error: "[TOO MANY TRIES — WAIT A MINUTE]" });
      rateLimitRetryTimer = setTimeout(() => {
        rateLimitRetryTimer = null;
        startPolling();
      }, 60000);
      return;
    }
    if (!res.ok) throw new Error("HTTP " + res.status);
    const data = await res.json();
    if (typeof data.revision === "number") lastRevision = data.revision;
    consecutiveFailures = 0;
    if (offlineBannerEl) offlineBannerEl.hidden = true;
    welcomeVerified = true;
    if (activeView === "welcome") {
      welcomeCheckEl.hidden = false;
      return;
    }
    if (activeView === "pair") {
      showScreen("dashboard");
    }
    render(data);
  } catch {
    consecutiveFailures += 1;
    connDotEl.className = "signal-dot";
    if (connStatusEl) connStatusEl.textContent = "OFFLINE";
    if (consecutiveFailures >= 2 && offlineBannerEl) {
      offlineBannerEl.hidden = false;
    }
  }
}

async function mintSafariHandoffLink() {
  const path = "/v1/pair/handoff";
  const bodyStr = "{}";
  const res = await fetch(`${API_BASE}${path}`, {
    method: "POST",
    headers: signedHeaders("POST", path, bodyStr),
    body: bodyStr,
  });
  if (!res.ok) throw new Error("HTTP " + res.status);
  const resp = await res.json();
  if (!resp || !resp.token) {
    throw new Error("Could not create transfer link");
  }
  const httpUrl = `${location.origin}/mobile/#t=${encodeURIComponent(resp.token)}&v=3`;
  const scheme = location.protocol === "https:" ? "x-safari-https://" : "x-safari-http://";
  const safariUrl = `${scheme}${location.host}/mobile/#t=${encodeURIComponent(resp.token)}&v=3`;
  return { httpUrl, safariUrl };
}

function copyTextSyncFallback(text) {
  if (navigator.clipboard && window.isSecureContext) {
    navigator.clipboard.writeText(text).catch(() => {});
    return true;
  }
  const ta = document.createElement("textarea");
  ta.value = text;
  ta.setAttribute("readonly", "");
  ta.style.position = "fixed";
  ta.style.opacity = "0";
  document.body.appendChild(ta);
  ta.focus();
  ta.select();
  ta.setSelectionRange(0, text.length);
  let ok = false;
  try { ok = document.execCommand("copy"); } catch {}
  document.body.removeChild(ta);
  return ok;
}

function initIOSSafariInstallHint() {
  const banner = document.getElementById("iosSafariBanner");
  if (!banner) return;
  if (localStorage.getItem("earshot_ios_safari_hint_dismissed") === "1") return;
  const ua = navigator.userAgent || "";
  const isIOS = /iPhone|iPad|iPod/i.test(ua);
  const isStandalone = window.navigator.standalone === true || window.matchMedia?.("(display-mode: standalone)")?.matches;
  const isBrave = Boolean(navigator.brave && typeof navigator.brave.isBrave === "function");
  const isThirdPartyIOS = isIOS && (isBrave || /CriOS|FxiOS|EdgiOS|OPiOS|DuckDuckGo|Brave/i.test(ua));
  if (!isIOS || isStandalone || !isThirdPartyIOS) return;

  banner.hidden = false;
  const openBtn = document.getElementById("openInSafariBtn");
  const copyBtn = document.getElementById("copySafariUrlBtn");
  const linkBox = document.getElementById("safariLinkBox");
  const linkInput = document.getElementById("safariHandoffInput");
  const copyEl = document.getElementById("safariHandoffCopy");
  const dismissBtn = document.getElementById("dismissSafariBannerBtn");
  let latestHttpUrl = "";

  if (openBtn) {
    openBtn.addEventListener("click", async () => {
      openBtn.textContent = "CREATING…";
      try {
        const { httpUrl, safariUrl } = await mintSafariHandoffLink();
        latestHttpUrl = httpUrl;
        if (linkInput) linkInput.value = httpUrl;
        if (linkBox) linkBox.hidden = false;
        if (copyBtn) copyBtn.hidden = false;
        if (copyEl) copyEl.textContent = "Link ready (auto-pairs Safari in 1 step). Tap COPY LINK, then paste into Safari:";
        openBtn.textContent = "NEW LINK";
        if (location.protocol === "https:") {
          window.location.href = safariUrl;
        }
      } catch {
        openBtn.textContent = "RETRY";
        setTimeout(() => { openBtn.textContent = "GET SAFARI LINK"; }, 1800);
      }
    });
  }
  if (copyBtn) {
    copyBtn.addEventListener("click", () => {
      if (!latestHttpUrl) return;
      const ok = copyTextSyncFallback(latestHttpUrl);
      if (linkInput) {
        linkInput.focus();
        linkInput.select();
        linkInput.setSelectionRange(0, latestHttpUrl.length);
      }
      copyBtn.textContent = ok ? "COPIED — PASTE IN SAFARI" : "SELECTED — TAP COPY";
      setTimeout(() => { copyBtn.textContent = "COPY LINK"; }, 2500);
    });
  }
  if (dismissBtn) {
    dismissBtn.addEventListener("click", () => {
      banner.hidden = true;
      localStorage.setItem("earshot_ios_safari_hint_dismissed", "1");
    });
  }
}

(async function init() {
  initIOSSafariInstallHint();
  await fetchLatestApkMeta();
  if (legacyLinkError) {
    showPairScreen({ error: legacyLinkError });
    return;
  }
  if (pendingPairToken) {
    const claimed = await claimOneTimeToken(pendingPairToken, API_BASE);
    if (!claimed) return;
  }
  if (shouldShowWelcome()) {
    renderWelcomeScreen();
  } else if (!PAIRING_KEY) {
    showPairScreen();
  } else {
    showScreen("dashboard");
  }
  await poll();
  initWebPushUI();
  maybeCheckAndroidUpdate();
  if (PAIRING_KEY && activeView !== "pair") {
    startPolling();
  }
})();
