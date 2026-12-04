// Nothing Pilot — AFK Mobile Companion Client
// Connects directly to Mac AgentBridge over LAN/Tailscale, supports free native phone TTS into CMF/Nothing buds.

const API_BASE = window.location.origin;
let ttsEnabled = true;
const spokenIDs = new Set();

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

function speakIfNew(approval) {
  if (!ttsEnabled || spokenIDs.has(approval.id)) return;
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
  const input = document.getElementById(`steer-${id}`);
  const steerMessage = input && input.value.trim() ? input.value.trim() : null;
  await fetch(`${API_BASE}/v1/approvals/${encodeURIComponent(id)}/decide`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ resolution, steerMessage, decidedBy: "phone" }),
  });
  await poll();
}

function escapeHTML(str) {
  return String(str).replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  }[c]));
}

function render(snapshot) {
  const approvals = snapshot.pendingApprovals || [];
  const sessions = snapshot.sessions || [];

  pendingCountEl.textContent = String(approvals.length).padStart(2, "0");
  pendingCountEl.classList.toggle("urgent", approvals.length > 0);
  connDotEl.className = `signal-dot ${approvals.length > 0 ? "urgent" : "live"}`;
  connStatusEl.textContent = "MAC LINKED";
  agentCountEl.textContent = String(sessions.length);
  lastSyncEl.textContent = `[SYNC ${new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" })}]`;

  if (approvals.length === 0) {
    approvalsListEl.innerHTML = `<div class="empty-state">[NO PENDING APPROVALS — AGENTS RUNNING CLEAR]</div>`;
  } else {
    approvalsListEl.innerHTML = approvals.map((a) => {
      speakIfNew(a);
      const isHighRisk = a.riskTier === "elevated" || a.riskTier === "critical";
      const approveLabel = isHighRisk ? "CONFIRM HIGH-RISK" : "APPROVE";
      return `
        <article class="card ${a.riskTier}">
          <div class="card-meta">
            <span class="label">${escapeHTML(a.agentName)} // ${escapeHTML(a.repoName)}</span>
            <span class="risk-tag ${a.riskTier}">${escapeHTML(a.riskTier.toUpperCase())}</span>
          </div>
          <div class="card-summary">${escapeHTML(a.humanizedSummary)}</div>
          <pre class="cmd-box">${escapeHTML(a.rawCommand)}</pre>
          <input class="steer-input" id="steer-${escapeHTML(a.id)}" placeholder="Optional steering note..." />
          <div class="btn-row">
            <button class="btn danger" onclick="window.__pilotDecide('${escapeHTML(a.id)}', 'deny')">DENY</button>
            <button class="btn primary" onclick="window.__pilotDecide('${escapeHTML(a.id)}', 'allow')">${approveLabel}</button>
          </div>
        </article>
      `;
    }).join("");
  }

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

window.__pilotDecide = decide;

async function poll() {
  try {
    const res = await fetch(`${API_BASE}/v1/state`);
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
