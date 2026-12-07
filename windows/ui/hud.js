(() => {
  "use strict";

  const invoke = window.__TAURI__.core.invoke;
  const listen = window.__TAURI__.event.listen;

  let expanded = false;
  let currentState = null;

  const shell = document.getElementById("hud-shell");
  const drawer = document.getElementById("hud-drawer");
  const pillTrigger = document.getElementById("pill-trigger");
  const statusDot = document.getElementById("status-dot");
  const pillLabel = document.getElementById("pill-label");
  const pendingPill = document.getElementById("pending-pill");
  const btnQuickMute = document.getElementById("btn-quick-mute");
  const btnOpenSettings = document.getElementById("btn-open-settings");
  const btnPairPhone = document.getElementById("btn-pair-phone");
  const btnApproveSafe = document.getElementById("btn-approve-safe");

  function setExpanded(next) {
    expanded = next;
    shell.classList.toggle("expanded", expanded);
    shell.classList.toggle("collapsed", !expanded);
    drawer.classList.toggle("hidden", !expanded);
    invoke("set_hud_expanded", { expanded }).catch(() => {});
  }

  pillTrigger.addEventListener("click", () => setExpanded(!expanded));
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && expanded) setExpanded(false);
  });

  // Tab switching
  document.querySelectorAll(".tab-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll(".tab-btn").forEach((b) => b.classList.remove("active"));
      document.querySelectorAll(".tab-panel").forEach((p) => p.classList.remove("active"));
      btn.classList.add("active");
      document.getElementById("tab-" + btn.dataset.tab).classList.add("active");
    });
  });

  btnOpenSettings.addEventListener("click", (e) => {
    e.stopPropagation();
    invoke("open_window", { label: "settings" });
  });

  document.getElementById("btn-update-open").addEventListener("click", () => {
    invoke("open_window", { label: "settings" });
  });

  btnPairPhone.addEventListener("click", () => {
    invoke("open_window", { label: "setup" });
  });

  btnApproveSafe.addEventListener("click", () => {
    invoke("approve_all_safe");
  });

  btnQuickMute.addEventListener("click", (e) => {
    e.stopPropagation();
    if (!currentState) return;
    const next = { ...currentState.settings, muted: !currentState.settings.muted };
    invoke("update_settings", { settings: next });
  });

  // Voice toggles
  document.getElementById("tog-voice").addEventListener("change", (e) => {
    if (!currentState) return;
    invoke("update_settings", { settings: { ...currentState.settings, voiceAnnouncements: e.target.checked } });
  });

  document.getElementById("tog-call").addEventListener("change", (e) => {
    if (!currentState) return;
    invoke("update_settings", { settings: { ...currentState.settings, callAutoSilence: e.target.checked } });
  });

  document.querySelectorAll("#guard-seg .seg-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (!currentState) return;
      invoke("update_settings", { settings: { ...currentState.settings, guardMode: btn.dataset.guard } });
    });
  });

  document.querySelectorAll("[data-snooze]").forEach((btn) => {
    btn.addEventListener("click", () => {
      invoke("set_snooze", { minutes: parseInt(btn.dataset.snooze, 10) });
    });
  });

  document.querySelectorAll("[data-media]").forEach((btn) => {
    btn.addEventListener("click", () => {
      invoke("control_media", { action: btn.dataset.media });
    });
  });

  document.querySelectorAll("#anc-seg .seg-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      invoke("set_buds_noise", { mode: btn.dataset.anc });
    });
  });

  document.querySelectorAll("#eq-seg .seg-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      invoke("set_buds_eq", { preset: btn.dataset.eq });
    });
  });

  function esc(str) {
    return String(str || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function render(st) {
    currentState = st;
    const approvals = st.snapshot.pendingApprovals || [];
    const claims = st.pendingClaims || [];
    const sessions = st.snapshot.sessions || [];
    const tools = st.connectedTools || [];
    const receipts = st.awayReceipts || [];

    // Auto-expand when a pairing claim or critical approval arrives
    if ((claims.length > 0 || approvals.length > 0) && !expanded) {
      setExpanded(true);
    }

    // Pill bar summary
    const totalPending = approvals.length + claims.length;
    statusDot.className = "status-dot" + (totalPending > 0 ? " pending" : st.settings.muted ? " muted" : "");
    btnQuickMute.classList.toggle("active", st.settings.muted);

    if (claims.length > 0) {
      pillLabel.textContent = `PAIR REQUEST · ${claims[0].deviceName.toUpperCase()}`;
    } else if (approvals.length > 0) {
      pillLabel.textContent = `${approvals.length} APPROVAL${approvals.length > 1 ? "S" : ""} WAITING`;
    } else if (sessions.some((s) => s.status === "running")) {
      const active = sessions.find((s) => s.status === "running");
      pillLabel.textContent = `RUNNING · ${active.agentName.toUpperCase()} (${active.repoName})`;
    } else if (st.media && st.media.active && st.media.playing) {
      pillLabel.textContent = `♪ ${st.media.title}`;
    } else {
      const n = tools.length;
      pillLabel.textContent = n > 0 ? `READY · WATCHING ${n} TOOL${n === 1 ? "" : "S"}` : "READY · CONNECT AI TOOLS";
    }

    pendingPill.textContent = String(totalPending);
    pendingPill.classList.toggle("hidden", totalPending === 0);

    // Pairing claims
    const claimsEl = document.getElementById("claims-container");
    claimsEl.innerHTML = claims
      .map(
        (c) => `
      <div class="approval-card critical">
        <div class="row">
          <span class="badge badge-critical">PAIRING REQUEST</span>
          <span class="caps">${esc(c.platform)}</span>
        </div>
        <div class="row-title">Allow "${esc(c.deviceName)}" to pair with this PC?</div>
        <div class="card-actions">
          <button class="btn" data-claim-deny="${esc(c.id)}">DENY</button>
          <button class="btn btn-primary" data-claim-allow="${esc(c.id)}">ALLOW</button>
        </div>
      </div>`
      )
      .join("");

    claimsEl.querySelectorAll("[data-claim-allow]").forEach((b) =>
      b.addEventListener("click", () => invoke("resolve_pairing_claim", { claimId: b.dataset.claimAllow, approve: true }))
    );
    claimsEl.querySelectorAll("[data-claim-deny]").forEach((b) =>
      b.addEventListener("click", () => invoke("resolve_pairing_claim", { claimId: b.dataset.claimDeny, approve: false }))
    );

    // Update banner
    const updBanner = document.getElementById("update-banner");
    if (st.availableUpdate && st.availableUpdate.version) {
      document.getElementById("update-banner-text").textContent = `UPDATE READY · v${st.availableUpdate.version}`;
      updBanner.classList.remove("hidden");
    } else {
      updBanner.classList.add("hidden");
    }

    // Approvals
    const approvalsEl = document.getElementById("approvals-container");
    approvalsEl.innerHTML = approvals
      .map(
        (a) => `
      <div class="approval-card ${a.riskTier === "critical" ? "critical" : ""}">
        <div class="row">
          <span class="badge badge-${esc(a.riskTier)}">${esc(a.riskTier)}</span>
          <span class="caps">${esc(a.agentName)} · ${esc(a.repoName)}</span>
        </div>
        <div class="row-title">${esc(a.humanizedSummary)}</div>
        <div class="row-sub">${esc(a.riskReason)}</div>
        ${a.diffPreview ? `<pre class="diff-box">${esc(a.diffPreview)}</pre>` : ""}
        <input class="steer-input" data-steer="${esc(a.id)}" type="text" placeholder="Optional note to steer agent on Deny…" />
        <div class="card-actions">
          <button class="btn" data-deny="${esc(a.id)}">DENY</button>
          <button class="btn btn-primary" data-allow="${esc(a.id)}">ALLOW</button>
        </div>
      </div>`
      )
      .join("");

    approvalsEl.querySelectorAll("[data-allow]").forEach((b) =>
      b.addEventListener("click", () => invoke("decide_approval", { approvalId: b.dataset.allow, resolution: "allow", steerMessage: null }))
    );
    approvalsEl.querySelectorAll("[data-deny]").forEach((b) =>
      b.addEventListener("click", () => {
        const inp = approvalsEl.querySelector(`[data-steer="${b.dataset.deny}"]`);
        const steer = inp && inp.value.trim() ? inp.value.trim() : null;
        invoke("decide_approval", { approvalId: b.dataset.deny, resolution: "deny", steerMessage: steer });
      })
    );

    const safeCount = approvals.filter((a) => a.riskTier === "safe").length;
    btnApproveSafe.classList.toggle("hidden", safeCount === 0);
    btnApproveSafe.textContent = `APPROVE SAFE (${safeCount})`;

    // Sessions / Ready state
    const sessEl = document.getElementById("sessions-container");
    if (sessions.length === 0 && approvals.length === 0 && claims.length === 0) {
      sessEl.innerHTML = `
        <div class="empty-card">
          <div class="caps">${tools.length > 0 ? `WATCHING ${tools.join(" · ").toUpperCase()}` : "READY"}</div>
          <div class="empty-title">${tools.length > 0 ? "Listening for agent prompts" : "No AI tools connected yet"}</div>
          <div class="empty-sub">${tools.length > 0 ? "Start a task in Claude Code, Cursor, or Codex and walk away — Earshot will alert you when it needs a decision." : "Open Setup to install the one-click Claude Code & Cursor hooks on Windows."}</div>
        </div>`;
    } else if (sessions.length > 0) {
      sessEl.innerHTML = `<div class="group-card"><div class="caps">ACTIVE SESSIONS</div>${sessions
        .slice(0, 4)
        .map(
          (s) => `
          <div class="row">
            <div>
              <div class="row-title">${esc(s.agentName)} · ${esc(s.repoName)}</div>
              <div class="row-sub">${esc(s.lastSummary || s.status)}</div>
            </div>
            <span class="badge badge-standard">${esc(s.status)}</span>
          </div>`
        )
        .join("")}</div>`;
    } else {
      sessEl.innerHTML = "";
    }

    // While You Were Away receipts
    const recEl = document.getElementById("receipts-container");
    if (receipts.length > 0 && approvals.length === 0) {
      recEl.innerHTML = `<div class="group-card"><div class="caps">RECENT DECISIONS</div>${receipts
        .slice(0, 3)
        .map(
          (r) => `<div class="receipt-item"><span>${esc(r.summary)}</span><span class="mono">${esc(r.resolution)}</span></div>`
        )
        .join("")}</div>`;
    } else {
      recEl.innerHTML = "";
    }

    // Media tab
    document.getElementById("media-source").textContent = (st.media.sourceApp || "SYSTEM MEDIA").toUpperCase();
    document.getElementById("media-title").textContent = st.media.active ? st.media.title : "Nothing playing right now";
    document.getElementById("media-artist").textContent = st.media.active
      ? st.media.artist || (st.media.playing ? "Playing" : "Paused")
      : "Play audio in Chrome, Edge, Spotify, or VLC";

    // Voice tab
    document.getElementById("tog-voice").checked = !!st.settings.voiceAnnouncements;
    document.getElementById("tog-call").checked = !!st.settings.callAutoSilence;
    document.getElementById("call-status-sub").textContent = st.inCall
      ? "Mic active — alerts auto-silenced"
      : "Mutes when mic is active";
    document.querySelectorAll("#guard-seg .seg-btn").forEach((b) => {
      b.classList.toggle("active", b.dataset.guard === st.settings.guardMode);
    });

    // Buds tab (truthful: never show active controls when disconnected)
    const buds = st.snapshot.buds || { connected: false };
    document.getElementById("buds-disconnected").classList.toggle("hidden", !!buds.connected);
    document.getElementById("buds-connected").classList.toggle("hidden", !buds.connected);
    if (buds.connected) {
      document.getElementById("buds-name").textContent = buds.deviceName || "Nothing / CMF Buds";
      document.getElementById("buds-battery").textContent = `L ${buds.leftBattery ?? "--"}% · R ${buds.rightBattery ?? "--"}% · CASE ${buds.caseBattery ?? "--"}%`;
      document.querySelectorAll("#anc-seg .seg-btn").forEach((b) => {
        b.classList.toggle("active", b.dataset.anc === (buds.noiseMode || "OFF"));
      });
      document.querySelectorAll("#eq-seg .seg-btn").forEach((b) => {
        b.classList.toggle("active", b.dataset.eq === (buds.eqPreset || "BALANCED"));
      });
    }
  }

  listen("earshot-state", (ev) => render(ev.payload));
  listen("earshot-toggle-hud", () => setExpanded(!expanded));
  invoke("get_ui_state").then(render).catch(() => {});
})();
