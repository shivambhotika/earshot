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

  // Copy install command
  const INSTALL_CMD = "curl -fsSL https://tryearshot.vercel.app/install.sh | bash";
  const copyBtn = document.getElementById("copyInstallBtn");
  if (copyBtn) {
    copyBtn.addEventListener("click", () => {
      navigator.clipboard?.writeText(INSTALL_CMD).then(() => {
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

  // Interactive Live Notch Simulator
  const SCENARIOS = {
    safe: {
      agent: "CLAUDE CODE · AUTH-SERVICE",
      tier: "SAFE",
      tierClass: "tier-safe",
      critical: false,
      title: "Run test suite in auth-service",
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
  let holdTimer = null;

  function renderScenario(key) {
    const s = SCENARIOS[key];
    if (!s || !simNotch) return;
    document.querySelectorAll(".sim-pill").forEach((b) => {
      b.classList.toggle("active", b.dataset.scenario === key);
    });
    simNotch.classList.toggle("critical", s.critical);
    simAgent.textContent = s.agent;
    simTier.textContent = s.tier;
    simTier.className = "tier-tag " + s.tierClass;
    simTitle.textContent = s.title;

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

    function resolve(text, cls) {
      status.textContent = text;
      status.className = "notch-status " + cls;
      simBadge.textContent = "EARSHOT · QUIET";
    }

    if (s.holdRequired) {
      const startHold = () => {
        status.textContent = "HOLDING…";
        status.className = "notch-status err";
        holdTimer = setTimeout(() => resolve("[APPROVED ON SCREEN]", "ok"), 1200);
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
      approveBtn.addEventListener("click", () => resolve("[APPROVED]", "ok"));
    }

    denyBtn.addEventListener("click", () => resolve("[DENIED]", "err"));

    simActions.appendChild(approveBtn);
    simActions.appendChild(denyBtn);
    simActions.appendChild(status);
  }

  document.querySelectorAll(".sim-pill").forEach((btn) => {
    btn.addEventListener("click", () => renderScenario(btn.dataset.scenario));
  });
  renderScenario("safe");
})();
