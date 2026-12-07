(function () {
  // Theme toggle (Nothing Dark OLED <-> Light Printed Manual)
  const htmlEl = document.documentElement;
  const themeBtn = document.getElementById("themeBtn");
  const savedTheme = localStorage.getItem("earshot_theme");
  if (savedTheme === "light" || savedTheme === "dark") {
    htmlEl.setAttribute("data-theme", savedTheme);
    if (themeBtn) themeBtn.textContent = savedTheme === "dark" ? "LIGHT" : "DARK";
  }
  if (themeBtn) {
    themeBtn.addEventListener("click", () => {
      const next = htmlEl.getAttribute("data-theme") === "dark" ? "light" : "dark";
      htmlEl.setAttribute("data-theme", next);
      localStorage.setItem("earshot_theme", next);
      themeBtn.textContent = next === "dark" ? "LIGHT" : "DARK";
    });
  }

  // Platform toggle (macOS <-> Windows, auto-detects Windows)
  const OS_CONFIG = {
    mac: {
      cmd: "curl -fsSL https://tryearshot.vercel.app/install.sh | bash",
      scriptHref: "/install.sh",
      scriptLabel: "Read install.sh",
      note: "Terminal install avoids macOS Sequoia's Gatekeeper popup (Earshot is free & indie-signed without Apple's $99/yr tax)."
    },
    win: {
      cmd: "irm https://tryearshot.vercel.app/install.ps1 | iex",
      scriptHref: "/install.ps1",
      scriptLabel: "Read install.ps1",
      note: "Runs on Windows 10/11 (no admin required). If Windows SmartScreen prompts on first run, click More info -> Run anyway."
    }
  };
  let activeOs = /win/i.test(navigator.platform || navigator.userAgent || "") ? "win" : "mac";
  const heroCmdEl = document.getElementById("heroCmd");
  const scriptLinkEl = document.getElementById("installScriptLink");
  const gateNoteEl = document.getElementById("osGateNote");

  function setOs(os) {
    activeOs = os === "win" ? "win" : "mac";
    const cfg = OS_CONFIG[activeOs];
    if (heroCmdEl) heroCmdEl.textContent = cfg.cmd;
    if (scriptLinkEl) {
      scriptLinkEl.href = cfg.scriptHref;
      scriptLinkEl.textContent = cfg.scriptLabel;
    }
    if (gateNoteEl) gateNoteEl.textContent = cfg.note;
    document.querySelectorAll(".os-pill").forEach((b) => {
      b.classList.toggle("active", b.dataset.os === activeOs);
    });
  }
  document.querySelectorAll(".os-pill").forEach((b) => {
    b.addEventListener("click", () => setOs(b.dataset.os));
  });
  setOs(activeOs);

  // Copy install command
  const copyBtn = document.getElementById("copyInstallBtn");
  if (copyBtn) {
    copyBtn.addEventListener("click", () => {
      navigator.clipboard?.writeText(OS_CONFIG[activeOs].cmd).then(() => {
        copyBtn.textContent = "COPIED";
        setTimeout(() => { copyBtn.textContent = "COPY"; }, 1800);
      });
    });
  }

  // Live release metadata
  fetch("/release.json", { cache: "no-store" })
    .then((r) => (r.ok ? r.json() : null))
    .then((d) => {
      if (!d) return;
      const ver = document.getElementById("navVer");
      if (ver && d.version) ver.textContent = `v${d.version}`;
      const zip = document.getElementById("zipDownloadBtn");
      if (zip && d.macZipUrl) {
        zip.href = d.macZipUrl;
        zip.textContent = `Download .zip (v${d.version} · ${d.sizeMB || 3.6} MB)`;
      }
    })
    .catch(() => {});

  // Interactive Live Stageshow Device-Pair Simulator (MacBook Notch + Terminal + Satellite iPhone)
  const SCENARIOS = {
    safe: {
      agent: "CLAUDE CODE · AUTH-SERVICE",
      tier: "SAFE",
      tierClass: "tier-safe",
      critical: false,
      title: "Run test suite in auth-service",
      phoneTitle: "Run test suite",
      phoneSub: "Tap to approve on Wi-Fi",
      phoneBtn: "APPROVE",
      termWaiting: "> waiting for approval: pytest tests/auth_test.py -q",
      termApproved: "✓ 14 passed in 0.42s — continuing task",
      codeLines: [{ cls: "", text: "pytest tests/auth_test.py -q" }],
      voice: 'EARBUDS: "Claude wants to run pytest. Double-tap Next or nod to approve."',
      approveLabel: "APPROVE (SAFE)",
      holdRequired: false
    },
    edit: {
      agent: "CURSOR · PAYMENTS-API",
      tier: "MODERATE",
      tierClass: "tier-mod",
      critical: false,
      title: "Edit src/stripe_webhook.ts (Git checkpoint saved)",
      phoneTitle: "Edit stripe_webhook.ts",
      phoneSub: "Git checkpoint saved · 3s undo",
      phoneBtn: "APPROVE",
      termWaiting: "> waiting for approval: Edit src/stripe_webhook.ts",
      termApproved: "✓ applied patch (checkpoint 9f4c2a saved)",
      codeLines: [
        { cls: "diff-del", text: "- if (!sig) return res.status(200).end();" },
        { cls: "diff-add", text: '+ if (!sig) return res.status(401).json({ error: "missing signature" });' }
      ],
      voice: 'EARBUDS: "Cursor wants to edit stripe_webhook.ts. Double-tap Next (3s undo)."',
      approveLabel: "APPROVE (3S UNDO)",
      holdRequired: false
    },
    critical: {
      agent: "CODEX CLI · PROD-INFRA",
      tier: "CRITICAL",
      tierClass: "tier-crit",
      critical: true,
      title: "Delete build artifacts & force-push main",
      phoneTitle: "rm -rf ./dist && force-push",
      phoneSub: "Blocked on earbuds & web",
      phoneBtn: "MAC SCREEN ONLY",
      termWaiting: "> blocked (CRITICAL): rm -rf ./dist && git push --force",
      termApproved: "✓ approved on Mac screen — running command",
      codeLines: [{ cls: "", text: "rm -rf ./dist && git push origin main --force" }],
      voice: "EARBUDS & VOICE LOCKED — THIS ACTION REQUIRES YOUR MAC SCREEN.",
      approveLabel: "HOLD 1.2s ON MAC SCREEN",
      holdRequired: true
    }
  };

  const simNotch = document.getElementById("simNotch");
  const simAgent = document.getElementById("simAgent");
  const simTier = document.getElementById("simTier");
  const simTitle = document.getElementById("simTitle");
  const simCode = document.getElementById("simCode");
  const simVoice = document.getElementById("simVoice");
  const simActions = document.getElementById("simActions");
  const simBadge = document.getElementById("simMenuBadge");
  const simTermLine = document.getElementById("simTermLine");
  const simPhone = document.getElementById("simPhone");
  const simPhoneTier = document.getElementById("simPhoneTier");
  const simPhoneTitle = document.getElementById("simPhoneTitle");
  const simPhoneSub = document.getElementById("simPhoneSub");
  const simPhoneBtn = document.getElementById("simPhoneBtn");
  let holdTimer = null;

  function renderScenario(key) {
    const s = SCENARIOS[key];
    if (!s || !simNotch) return;
    document.querySelectorAll(".sim-pill").forEach((b) => {
      b.classList.toggle("active", b.dataset.scenario === key);
    });
    simNotch.classList.toggle("critical", s.critical);
    if (simPhone) simPhone.classList.toggle("critical", s.critical);
    simAgent.textContent = s.agent;
    simTier.textContent = s.tier;
    simTier.className = "tier-tag " + s.tierClass;
    simTitle.textContent = s.title;

    if (simTermLine) {
      simTermLine.textContent = s.termWaiting;
      simTermLine.className = "term-line";
    }
    if (simPhoneTier) {
      simPhoneTier.textContent = s.tier;
      simPhoneTier.className = "phone-tier " + s.tierClass;
    }
    if (simPhoneTitle) simPhoneTitle.textContent = s.phoneTitle;
    if (simPhoneSub) simPhoneSub.textContent = s.phoneSub;
    if (simPhoneBtn) {
      simPhoneBtn.textContent = s.phoneBtn;
      simPhoneBtn.className = s.holdRequired ? "phone-cta locked" : "phone-cta";
      simPhoneBtn.disabled = s.holdRequired;
    }

    simCode.textContent = "";
    s.codeLines.forEach((line, idx) => {
      const span = document.createElement("span");
      if (line.cls) span.className = line.cls;
      span.textContent = line.text + (idx < s.codeLines.length - 1 ? "\n" : "");
      simCode.appendChild(span);
    });

    simVoice.textContent = s.voice;
    simBadge.textContent = "EARSHOT · • 1";
    simActions.textContent = "";

    const approveBtn = document.createElement("button");
    approveBtn.type = "button";
    approveBtn.className = s.critical ? "notch-btn crit" : "notch-btn solid";
    approveBtn.textContent = s.approveLabel;

    const denyBtn = document.createElement("button");
    denyBtn.type = "button";
    denyBtn.className = "notch-btn";
    denyBtn.textContent = "DENY";

    const status = document.createElement("span");
    status.className = "notch-status";
    status.textContent = "WAITING";

    function resolve(text, cls, approved) {
      status.textContent = text;
      status.className = "notch-status " + cls;
      simBadge.textContent = "EARSHOT · QUIET";
      if (simTermLine) {
        simTermLine.textContent = approved ? s.termApproved : "× denied by user — agent paused";
        simTermLine.className = "term-line " + (approved ? "ok" : "err");
      }
      if (simPhoneSub) simPhoneSub.textContent = approved ? "Approved — synced" : "Denied — synced";
      if (simPhoneBtn) {
        simPhoneBtn.textContent = approved ? "ALL CLEAR" : "DENIED";
        simPhoneBtn.className = "phone-cta locked";
        simPhoneBtn.disabled = true;
      }
    }

    if (simPhoneBtn && !s.holdRequired) {
      simPhoneBtn.onclick = () => resolve("[APPROVED FROM PHONE]", "ok", true);
    }

    if (s.holdRequired) {
      const startHold = () => {
        status.textContent = "HOLDING…";
        status.className = "notch-status err";
        holdTimer = setTimeout(() => resolve("[APPROVED ON SCREEN]", "ok", true), 1200);
      };
      const cancelHold = () => {
        if (holdTimer) { clearTimeout(holdTimer); holdTimer = null; }
        if (status.textContent === "HOLDING…") {
          status.textContent = "HOLD FULL 1.2s";
          status.className = "notch-status warn";
        }
      };
      approveBtn.addEventListener("mousedown", startHold);
      approveBtn.addEventListener("touchstart", startHold, { passive: true });
      approveBtn.addEventListener("mouseup", cancelHold);
      approveBtn.addEventListener("mouseleave", cancelHold);
      approveBtn.addEventListener("touchend", cancelHold);
    } else {
      approveBtn.addEventListener("click", () => resolve("[APPROVED]", "ok", true));
    }

    denyBtn.addEventListener("click", () => resolve("[DENIED]", "err", false));

    simActions.appendChild(approveBtn);
    simActions.appendChild(denyBtn);
    simActions.appendChild(status);
  }

  document.querySelectorAll(".sim-pill").forEach((btn) => {
    btn.addEventListener("click", () => renderScenario(btn.dataset.scenario));
  });
  renderScenario("safe");
})();
