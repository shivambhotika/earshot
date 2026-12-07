(() => {
  "use strict";

  const invoke = window.__TAURI__.core.invoke;
  const listen = window.__TAURI__.event.listen;
  const page = document.body.dataset.page;

  let currentState = null;

  function esc(str) {
    return String(str || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  // ---- SETUP PAGE ----
  if (page === "setup") {
    let step = 1;
    const btnBack = document.getElementById("btn-back");
    const btnNext = document.getElementById("btn-next");
    const btnSkip = document.getElementById("btn-skip");

    function showStep(n) {
      step = n;
      [1, 2, 3].forEach((i) => {
        document.getElementById(`step-${i}`).classList.toggle("hidden", i !== step);
        document.querySelector(`[data-dot="${i}"]`).classList.toggle("active", i <= step);
      });
      btnBack.classList.toggle("hidden", step === 1);
      btnNext.textContent = step === 3 ? "FINISH" : "NEXT";
      if (step === 2) loadQr();
    }

    async function loadQr() {
      try {
        const res = await invoke("generate_pairing_qr");
        document.getElementById("qr-box").innerHTML = res.svg;
        document.getElementById("qr-url").value = res.url;
      } catch (e) {
        document.getElementById("qr-box").textContent = "QR error";
      }
    }

    document.getElementById("btn-install-hooks").addEventListener("click", async () => {
      try {
        const tools = await invoke("install_agent_hooks");
        document.getElementById("hook-status").textContent = `CONNECTED: ${tools.join(", ")}`;
      } catch (e) {
        document.getElementById("hook-status").textContent = String(e);
      }
    });

    document.getElementById("btn-refresh-qr").addEventListener("click", loadQr);
    document.getElementById("btn-copy-qr").addEventListener("click", () => {
      const inp = document.getElementById("qr-url");
      inp.select();
      document.execCommand("copy");
    });

    document.getElementById("btn-test-voice").addEventListener("click", () => {
      invoke("test_voice_announcement");
    });

    btnBack.addEventListener("click", () => showStep(Math.max(1, step - 1)));
    btnSkip.addEventListener("click", finishSetup);
    btnNext.addEventListener("click", () => {
      if (step < 3) showStep(step + 1);
      else finishSetup();
    });

    async function finishSetup() {
      if (currentState) {
        const voice = document.getElementById("setup-voice").checked;
        const login = document.getElementById("setup-login").checked;
        await invoke("update_settings", {
          settings: {
            ...currentState.settings,
            onboardingCompleted: true,
            voiceAnnouncements: voice,
            launchAtLogin: login,
          },
        }).catch(() => {});
      }
      invoke("hide_window", { label: "setup" });
    }

    function renderSetup(st) {
      currentState = st;
      const tools = st.connectedTools || [];
      document.getElementById("setup-tools").innerHTML =
        tools.length > 0
          ? tools.map((t) => `<span class="badge badge-safe">${esc(t)}</span>`).join("")
          : `<span class="badge badge-standard">NO TOOLS DETECTED YET</span>`;
    }

    listen("earshot-state", (ev) => renderSetup(ev.payload));
    invoke("get_ui_state").then(renderSetup).catch(() => {});
  }

  // ---- SETTINGS PAGE ----
  if (page === "settings") {
    document.querySelectorAll("[data-mode]").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll("[data-mode]").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        document.getElementById("advanced-section").classList.toggle("hidden", btn.dataset.mode !== "advanced");
      });
    });

    const bindToggle = (id, key) => {
      document.getElementById(id).addEventListener("change", (e) => {
        if (!currentState) return;
        invoke("update_settings", { settings: { ...currentState.settings, [key]: e.target.checked } });
      });
    };

    bindToggle("set-voice", "voiceAnnouncements");
    bindToggle("set-call", "callAutoSilence");
    bindToggle("set-awake", "autoKeepAwake");
    bindToggle("set-login", "launchAtLogin");

    document.getElementById("btn-pair-new").addEventListener("click", () => {
      invoke("open_window", { label: "setup" });
    });

    document.getElementById("btn-reinstall-hooks").addEventListener("click", async () => {
      const msg = document.getElementById("update-status");
      try {
        const tools = await invoke("install_agent_hooks");
        msg.textContent = `HOOKS UPDATED (${tools.join(", ")})`;
      } catch (e) {
        msg.textContent = String(e);
      }
    });

    document.querySelectorAll("#channel-seg .seg-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        if (!currentState) return;
        invoke("update_settings", { settings: { ...currentState.settings, updateChannel: btn.dataset.channel } });
      });
    });

    document.getElementById("btn-check-updates").addEventListener("click", async () => {
      const msg = document.getElementById("update-status");
      msg.textContent = "CHECKING SIGNED MANIFEST…";
      try {
        const upd = await invoke("check_updates_now");
        msg.textContent = upd ? `UPDATE AVAILABLE: v${upd.version}` : "YOU ARE UP TO DATE";
      } catch (e) {
        msg.textContent = "UPDATE CHECK FAILED";
      }
    });

    function renderSettings(st) {
      currentState = st;
      document.getElementById("set-voice").checked = !!st.settings.voiceAnnouncements;
      document.getElementById("set-call").checked = !!st.settings.callAutoSilence;
      document.getElementById("set-awake").checked = !!st.settings.autoKeepAwake;
      document.getElementById("set-login").checked = !!st.settings.launchAtLogin;
      document.getElementById("version-label").textContent = `Earshot v${st.version} · ${st.lanIp}:${st.port}`;

      document.querySelectorAll("#channel-seg .seg-btn").forEach((b) => {
        b.classList.toggle("active", b.dataset.channel === st.settings.updateChannel);
      });

      const list = document.getElementById("paired-devices-list");
      const devs = st.pairedDevices || [];
      if (devs.length === 0) {
        list.innerHTML = `<div class="row-sub">No phones paired yet. Click Pair Phone to scan a one-time QR code.</div>`;
      } else {
        list.innerHTML = devs
          .map(
            (d) => `
          <div class="device-row">
            <div>
              <div class="row-title">${esc(d.name)}</div>
              <div class="row-sub mono">${esc(d.platform)}</div>
            </div>
            <button class="btn btn-ghost" data-revoke="${esc(d.id)}">REVOKE</button>
          </div>`
          )
          .join("");
        list.querySelectorAll("[data-revoke]").forEach((b) =>
          b.addEventListener("click", () => invoke("revoke_device", { deviceId: b.dataset.revoke }))
        );
      }
    }

    listen("earshot-state", (ev) => renderSettings(ev.payload));
    invoke("get_ui_state").then(renderSettings).catch(() => {});
  }
})();
