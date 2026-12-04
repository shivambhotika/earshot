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

const PAIRING_KEY = extractPairingKey();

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
          <span class="label">${escapeHTML(s.status.toUpperCase())}</span>
        </div>
      `).join("");
    }
  }
}

window.__pilotDecide = decide;
window.__pilotHoldStart = startHoldApprove;
window.__pilotHoldCancel = cancelHoldApprove;
window.__pilotDraft = (id, val) => steerDrafts.set(id, val);

async function poll() {
  if (!PAIRING_KEY) {
    connDotEl.className = "signal-dot";
    connStatusEl.textContent = "SCAN QR TO PAIR";
    lastSyncEl.textContent = "[PAIRING KEY REQUIRED]";
    return;
  }
  try {
    const res = await fetch(`${API_BASE}/v1/state`, { headers: authHeaders(false) });
    if (res.status === 401) {
      connDotEl.className = "signal-dot";
      connStatusEl.textContent = "KEY MISMATCH";
      lastSyncEl.textContent = "[RESCAN QR FROM NOTCH]";
      return;
    }
    if (!res.ok) throw new Error("HTTP " + res.status);
    const data = await res.json();
    render(data);
  } catch {
    connDotEl.className = "signal-dot";
    connStatusEl.textContent = "OFFLINE";
    lastSyncEl.textContent = "[RECONNECTING...]";
  }
}

poll();
setInterval(poll, 2000);
