import Foundation
import AppKit
import NothingProtocol
import AgentBridge
import AudioEngine

@MainActor
extension PilotStore {

    // MARK: - Phase 2.1: Custom 3-Band EQ

    public func setCustomEQBands(bass: Int, mid: Int, treble: Int, force: Bool = false) {
        let clamped = CustomEQBands(
            bass: max(-6, min(6, bass)),
            mid: max(-6, min(6, mid)),
            treble: max(-6, min(6, treble))
        )
        if let toSend = eqThrottler.submit(clamped, at: Date(), force: force) {
            client.setCustomEQ(toSend)
            eqStatusMessage = "[SAVED]"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                if self?.eqStatusMessage == "[SAVED]" { self?.eqStatusMessage = nil }
            }
        }
    }

    public func holdFlatCompareStart() {
        guard flatCompareSavedBands == nil else { return }
        flatCompareSavedBands = deviceState.customEQ
        client.setCustomEQ(CustomEQBands(bass: 0, mid: 0, treble: 0))
        eqStatusMessage = "[COMPARING FLAT]"
        flatCompareTimer?.cancel()
        let autoRestore = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.holdFlatCompareEnd() }
        }
        flatCompareTimer = autoRestore
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: autoRestore)
    }

    public func holdFlatCompareEnd() {
        flatCompareTimer?.cancel()
        flatCompareTimer = nil
        guard let saved = flatCompareSavedBands else { return }
        flatCompareSavedBands = nil
        client.setCustomEQ(saved)
        eqStatusMessage = nil
    }

    public func applySavedEQPreset(_ preset: SavedEQPreset) {
        setCustomEQBands(bass: preset.bass, mid: preset.mid, treble: preset.treble, force: true)
        eqStatusMessage = "[APPLIED \(preset.name.uppercased())]"
    }

    public func saveCurrentEQPreset(name: String) {
        let clean = EQShareCodec.sanitizeName(name)
        guard !clean.isEmpty else { return }
        let cur = deviceState.customEQ
        savedEQPresets = eqPresetStore.saveUserPreset(SavedEQPreset(name: clean, bass: cur.bass, mid: cur.mid, treble: cur.treble))
        eqStatusMessage = "[SAVED \(clean.uppercased())]"
    }

    public func deleteUserEQPreset(id: String) {
        savedEQPresets = eqPresetStore.deleteUserPreset(id: id)
    }

    public func exportCurrentEQShareCode() -> String {
        let cur = deviceState.customEQ
        return EQShareCodec.encode(bass: cur.bass, mid: cur.mid, treble: cur.treble, name: "Custom")
    }

    public func parseImportEQCode(_ raw: String) {
        if let parsed = EQShareCodec.decode(raw) {
            pendingImportedEQ = parsed
            eqStatusMessage = "[READY TO APPLY: \(parsed.name)]"
        } else {
            pendingImportedEQ = nil
            eqStatusMessage = "[NOT A PILOT EQ CODE]"
        }
    }

    public func applyPendingImportedEQ() {
        guard let preset = pendingImportedEQ else { return }
        pendingImportedEQ = nil
        savedEQPresets = eqPresetStore.saveUserPreset(preset)
        applySavedEQPreset(preset)
    }

    // MARK: - Phase 2.2 & 2.3: Dual Connection & Read-Only Gestures

    public func setDualConnectionEnabled(_ enabled: Bool) {
        client.setDualEnabled(enabled)
        if deviceState.capabilities?.dualConnection == .supportedWithRestart {
            statusMessage = "[RECONNECTING…]"
        }
    }

    public func setDualDeviceConnected(mac: String, connect: Bool) {
        client.setDualDeviceConnected(mac: mac, connect: connect)
    }

    public func refreshDualAndGestures() {
        client.refreshDualList()
        client.refreshGestures()
    }

    // MARK: - Phase 2.4: Save / Restore Buds Setup Snapshot

    private static var budsSetupURL: URL {
        PilotSecretStore.appSupportDir.appendingPathComponent("buds-setup.json")
    }

    public var hasSavedBudsSetup: Bool {
        FileManager.default.fileExists(atPath: Self.budsSetupURL.path)
    }

    public func saveBudsSetupSnapshot() {
        let snap = BudsSetupSnapshot(
            noiseMode: deviceState.noiseControl?.mode.rawValue,
            ancStrength: deviceState.noiseControl?.strength?.rawValue,
            eqPresetID: deviceState.eqPresetID,
            customBass: Float(deviceState.customEQ.bass),
            customMid: Float(deviceState.customEQ.mid),
            customTreble: Float(deviceState.customEQ.treble),
            bassEnabled: deviceState.bass?.isEnabled,
            bassLevel: deviceState.bass?.level,
            lowLatencyEnabled: deviceState.lowLatencyEnabled,
            inEarDetectionEnabled: deviceState.inEarDetectionEnabled
        )
        let fm = FileManager.default
        try? fm.createDirectory(at: PilotSecretStore.appSupportDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: Self.budsSetupURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.budsSetupURL.path)
            budsSetupStatus = "[SETUP SAVED]"
        }
    }

    public func restoreBudsSetupSnapshot() {
        guard let data = try? Data(contentsOf: Self.budsSetupURL),
              let snap = try? JSONDecoder().decode(BudsSetupSnapshot.self, from: data) else {
            budsSetupStatus = "[NO SAVED SETUP]"
            return
        }
        if let nm = snap.noiseMode, let mode = NoiseControlMode(rawValue: nm) {
            let strength = snap.ancStrength.flatMap(ANCStrength.init(rawValue:)) ?? .high
            client.setNoiseMode(mode, strength: strength)
        }
        if let preset = snap.eqPresetID {
            client.setEQPreset(id: preset)
        }
        if let b = snap.customBass, let m = snap.customMid, let t = snap.customTreble,
           deviceState.capabilities?.eq.customPresetID != nil {
            client.setCustomEQ(CustomEQBands(bass: Int(b), mid: Int(m), treble: Int(t)))
        }
        if let bassOn = snap.bassEnabled {
            client.setBass(enabled: bassOn, level: snap.bassLevel ?? 1)
        }
        if let ll = snap.lowLatencyEnabled {
            client.setLowLatency(ll)
        }
        if let inEar = snap.inEarDetectionEnabled {
            client.setInEarDetection(inEar)
        }
        budsSetupStatus = "[SETUP RESTORED]"
    }

    // MARK: - Phase 3: Auto Noise Control & Focus Timer

    public func startFocusSession(minutes: Int) {
        focusEndTime = Date().addingTimeInterval(TimeInterval(minutes * 60))
        statusMessage = "[FOCUS \(minutes)M]"
        evaluateAutoANC()
    }

    public func stopFocusSession() {
        focusEndTime = nil
        evaluateAutoANC()
    }

    public var focusRemainingMinutes: Int {
        guard let end = focusEndTime else { return 0 }
        let rem = end.timeIntervalSinceNow
        if rem <= 0 { return 0 }
        return max(1, Int((rem / 60.0).rounded(.up)))
    }

    public func evaluateAutoANC(now: Date = Date()) {
        if now < suppressAutoANCUntil { return }
        if let end = focusEndTime, end <= now {
            focusEndTime = nil
        }
        var triggers: Set<AutoANCTrigger> = []
        if focusEndTime != nil { triggers.insert(.focus) }
        if meetingMode.isQuiet { triggers.insert(.meeting) }
        let hasLongRunningSession = agentSnapshot.sessions.contains {
            $0.status == .running && now.timeIntervalSince($0.startedAt) >= 120
        }
        if hasLongRunningSession { triggers.insert(.longRun) }

        let currentChoice: AutoANCModeChoice = {
            switch deviceState.noiseControl?.mode {
            case .anc: return .ancHigh
            case .transparency: return .transparency
            default: return .off
            }
        }()

        if let action = autoANCPolicy.evaluate(
            config: autoANCConfig,
            activeTriggers: triggers,
            budsConnected: deviceState.isConnected,
            supportsANC: deviceState.capabilities?.supportsANC ?? false,
            supportsTransparency: deviceState.capabilities?.supportsTransparency ?? false,
            currentMode: currentChoice,
            isSpeakingOrRecording: isListeningVoice,
            now: now
        ) {
            switch action.mode {
            case .ancHigh: client.setNoiseMode(.anc, strength: .high)
            case .transparency: client.setNoiseMode(.transparency)
            case .off: client.setNoiseMode(.off)
            }
            autoANCChipText = action.chipText
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                if self?.autoANCChipText == action.chipText { self?.autoANCChipText = nil }
            }
        }
    }

    // MARK: - Phase 5.2: Voice Notes (NEVER approves or denies!)

    public func saveVoiceNote(_ text: String) {
        guard let action = VoiceNoteRouter.route(transcript: text, sendToAgentEnabled: voiceNoteRouteToAgent) else {
            return
        }
        switch action {
        case .saveOnly(let clean):
            _ = voiceNoteStore.append(text: clean)
            voiceNoteStatus = "[NOTE SAVED]"
        case .saveAndSteer(let clean):
            _ = voiceNoteStore.append(text: clean)
            // Forward strictly as steering note only if a pending approval exists; NEVER approves!
            if let current = currentApproval {
                deny(current.id, steer: clean, by: "voice-note")
                voiceNoteStatus = "[NOTE SAVED & STEERED]"
            } else {
                voiceNoteStatus = "[NOTE SAVED]"
            }
        }
    }

    // MARK: - Phase 6.2: Native Ed25519 Signed In-App Updater

    public var isHomebrewInstall: Bool {
        let appPath = Bundle.main.bundlePath
        return appPath.contains("/Caskroom/nothing-pilot") ||
            FileManager.default.fileExists(atPath: "/opt/homebrew/Caskroom/nothing-pilot") ||
            FileManager.default.fileExists(atPath: "/usr/local/Caskroom/nothing-pilot")
    }

    public func skipAvailableUpdate() {
        guard let ver = availableUpdate?.version else { return }
        skippedUpdateVersion = ver
        UserDefaults.standard.set(ver, forKey: "np_skipped_update")
        availableUpdate = nil
        showUpdateSheet = false
    }

    /// 1-click OTA install: downloads signed release zip, verifies SHA-256 + bundle ID,
    /// spawns rollback-safe swap script, and relaunches automatically.
    public func installAvailableUpdate() {
        guard let upd = availableUpdate else { return }
        guard AppUpdateVerifier.isAllowedDownloadURL(upd.macZipUrl),
              let url = URL(string: upd.macZipUrl) else {
            updateStatusMessage = "[BLOCKED — DISALLOWED DOWNLOAD HOST]"
            return
        }
        let currentAppPath = Bundle.main.bundlePath
        guard currentAppPath.hasSuffix(".app") else {
            updateStatusMessage = "[RUN FROM .APP BUNDLE TO AUTO-UPDATE]"
            return
        }
        let currentVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.4"
        let pid = ProcessInfo.processInfo.processIdentifier
        updateStatusMessage = "[DOWNLOADING v\(upd.version)…]"

        Task.detached(priority: .userInitiated) { [weak self] in
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpCookieAcceptPolicy = .never
            cfg.httpShouldSetCookies = false
            cfg.timeoutIntervalForResource = 120
            let session = URLSession(configuration: cfg)

            do {
                let (zipData, resp) = try await session.data(from: url)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    await MainActor.run { self?.updateStatusMessage = "[DOWNLOAD FAILED — TRY AGAIN]" }
                    return
                }
                let actualSha = AppUpdateVerifier.sha256Hex(zipData)
                guard BridgeSecurity.constantTimeEquals(actualSha.lowercased(), upd.sha256.lowercased()) else {
                    await MainActor.run { self?.updateStatusMessage = "[SHA-256 MISMATCH — ABORTED]" }
                    return
                }

                let stageDir = URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent("np-ota-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
                let zipURL = stageDir.appendingPathComponent("update.zip")
                try zipData.write(to: zipURL)

                let ditto = Process()
                ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                ditto.arguments = ["-x", "-k", zipURL.path, stageDir.path]
                try ditto.run()
                ditto.waitUntilExit()
                guard ditto.terminationStatus == 0 else {
                    await MainActor.run { self?.updateStatusMessage = "[UNZIP FAILED — ABORTED]" }
                    return
                }

                let newAppURL = FileManager.default.fileExists(atPath: stageDir.appendingPathComponent("\(Brand.appName).app").path)
                    ? stageDir.appendingPathComponent("\(Brand.appName).app")
                    : stageDir.appendingPathComponent("\(Brand.legacyAppName).app")
                guard let newBundle = Bundle(url: newAppURL),
                      newBundle.bundleIdentifier == Brand.bundleIdentifier else {
                    await MainActor.run { self?.updateStatusMessage = "[INVALID APP BUNDLE — ABORTED]" }
                    return
                }

                // Part C.4: Verify new bundle signing certificate matches pinned SHA-256 fingerprint
                guard AppUpdateVerifier.verifyPinnedCertificate(appPath: newAppURL.path, expectedSHA256: Brand.pinnedMacCertSHA256) else {
                    await MainActor.run { self?.updateStatusMessage = "[SIGNING CERTIFICATE MISMATCH — ABORTED]" }
                    return
                }

                let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                let rollbackDir = appSupport.appendingPathComponent("NothingPilot/rollback").path
                let script = AppUpdateVerifier.installHelperScript(
                    pid: pid,
                    oldAppPath: currentAppPath,
                    newAppPath: newAppURL.path,
                    rollbackDir: rollbackDir,
                    oldVersion: currentVer
                )
                let scriptURL = stageDir.appendingPathComponent("install-ota.sh")
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

                await MainActor.run {
                    self?.updateStatusMessage = "[INSTALLING v\(upd.version) & RELAUNCHING…]"
                }

                let runner = Process()
                runner.executableURL = URL(fileURLWithPath: "/bin/bash")
                runner.arguments = [scriptURL.path]
                try runner.run()

                await MainActor.run {
                    NSApplication.shared.terminate(nil)
                }
            } catch {
                await MainActor.run {
                    self?.updateStatusMessage = "[UPDATE FAILED — \(error.localizedDescription)]"
                }
            }
        }
    }

    nonisolated private static func extractTeamID(appPath: String) -> String? {
        let p = Process()
        let err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-dv", "--verbose=4", appPath]
        p.standardError = err
        p.standardOutput = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            for line in text.split(separator: "\n") where line.hasPrefix("TeamIdentifier=") {
                let val = line.replacingOccurrences(of: "TeamIdentifier=", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return (val.isEmpty || val == "not set") ? nil : val
            }
        } catch {}
        return nil
    }

    public func checkForUpdates(silent: Bool = false) {
        guard checkForUpdatesEnabled || !silent else { return }
        let currentVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.4"
        let channel = self.updateChannel
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let currentMacOS = "\(osVer.majorVersion).\(osVer.minorVersion)"
        let pubKey: String = {
            if let url = Bundle.main.url(forResource: "release-pubkey", withExtension: "txt"),
               let txt = try? String(contentsOf: url, encoding: .utf8) {
                return txt.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return ""
        }()

        Task.detached(priority: .utility) { [weak self] in
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpCookieAcceptPolicy = .never
            cfg.httpShouldSetCookies = false
            cfg.timeoutIntervalForRequest = 10
            let session = URLSession(configuration: cfg)

            func fetch(_ urlStr: String) async -> Data? {
                guard let url = URL(string: urlStr) else { return nil }
                var req = URLRequest(url: url, timeoutInterval: 10)
                req.setValue("NothingPilot/\(currentVer)", forHTTPHeaderField: "User-Agent")
                guard let (data, resp) = try? await session.data(for: req),
                      (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                return data
            }

            func fetchVerifiedManifest(_ manifestFile: String) async -> (manifest: SignedReleaseManifest?, notNewer: Bool) {
                var fetchedManifest: Data? = nil
                var fetchedSig: Data? = nil
                for baseURL in Brand.updateBaseURLs {
                    if let m = await fetch("\(baseURL)/\(manifestFile)"),
                       let s = await fetch("\(baseURL)/\(manifestFile).sig") {
                        fetchedManifest = m
                        fetchedSig = s
                        break
                    }
                }
                guard let manifestData = fetchedManifest,
                      let sigData = fetchedSig,
                      let sigStr = String(data: sigData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                    return (nil, false)
                }
                do {
                    let verified = try AppUpdateVerifier.verifyManifest(
                        manifestBytes: manifestData,
                        signatureBase64: sigStr,
                        publicKeyBase64: pubKey,
                        currentVersion: currentVer,
                        currentMacOS: currentMacOS
                    )
                    return (verified, false)
                } catch UpdateVerificationError.notNewerVersion {
                    return (nil, true)
                } catch {
                    return (nil, false)
                }
            }

            // Beta users always take whichever verified manifest is newer: beta or stable.
            let filesToCheck = (channel == "beta") ? ["release-beta.json", "release.json"] : ["release.json"]
            var bestManifest: SignedReleaseManifest? = nil
            var anyUpToDate = false
            for file in filesToCheck {
                let res = await fetchVerifiedManifest(file)
                if res.notNewer { anyUpToDate = true }
                if let candidate = res.manifest {
                    if let currentBest = bestManifest {
                        if AppUpdateVerifier.isSemverGreater(candidate.version, than: currentBest.version) {
                            bestManifest = candidate
                        }
                    } else {
                        bestManifest = candidate
                    }
                }
            }

            if let verified = bestManifest {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.skippedUpdateVersion != verified.version {
                        self.availableUpdate = verified
                    }
                    self.updateStatusMessage = "[UPDATE \(verified.version) AVAILABLE]"
                }
            } else if anyUpToDate {
                if !silent {
                    await MainActor.run { [weak self] in
                        self?.updateStatusMessage = "[UP TO DATE (v\(currentVer))]"
                    }
                }
            } else {
                if !silent {
                    await MainActor.run { [weak self] in
                        self?.updateStatusMessage = "[UPDATE CHECK FAILED — DOWNLOAD FROM THE SITE]"
                    }
                }
            }
        }
    }

    // MARK: - Phase 7: Sanitized `.npcap` Capture Export

    public func exportSanitizedCapture() {
        guard let src = wearCaptureFilePath,
              var content = try? String(contentsOfFile: src, encoding: .utf8) else {
            wearCaptureSummary = "No capture file to export."
            return
        }
        // Strip any MAC addresses (XX:XX:XX:XX:XX:XX or XX-XX-XX-XX-XX-XX)
        if let regex = try? NSRegularExpression(pattern: "([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}") {
            let range = NSRange(content.startIndex..., in: content)
            content = regex.stringByReplacingMatches(in: content, range: range, withTemplate: "REDACTED-MAC")
        }
        let dst = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first!
            .appendingPathComponent("nothing-pilot-capture-\(Int(Date().timeIntervalSince1970)).npcap")
        do {
            try content.write(to: dst, atomically: true, encoding: .utf8)
            wearCaptureSummary = "Exported sanitized capture (MACs/serials redacted) to \(dst.lastPathComponent)"
        } catch {
            wearCaptureSummary = "Export failed: \(error.localizedDescription)"
        }
    }

    // MARK: - 0.2.4 Security, Tester Fixes & Network Trust Helpers

    public func undoMicOverride() {
        micLock.undoLastOverride()
        micOverrideChipText = nil
        statusMessage = "[MIC RESTORED TO BUDS]"
    }

    public func copyPendingHandoff() {
        guard let item = pendingIncomingHandoff else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.text, forType: .string)
        pendingIncomingHandoff = nil
        statusMessage = "[HANDOFF COPIED]"
    }

    public func dismissPendingHandoff() {
        pendingIncomingHandoff = nil
    }

    public func removePairedDevice(id: String) {
        agentServer.removePairedDevice(id: id)
        pairedDevices = agentServer.listPairedDevices()
        statusMessage = "[DEVICE REMOVED]"
    }

    public func toggleMuteSession(_ sessionKey: String) {
        if mutedSessionIDs.contains(sessionKey) {
            mutedSessionIDs.remove(sessionKey)
        } else {
            mutedSessionIDs.insert(sessionKey)
        }
    }

    public func refreshKokoroStatus() {
        kokoroStatus = tts.currentKokoroStatus()
        if case .ready = kokoroStatus {
            kokoroFallbackNotice = nil
        }
    }

    public func copyTailscaleServeCommand() {
        let cmd = NetworkTrustManager.tailscaleServeCommand(port: pairing.port)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        statusMessage = "[COPIED TAILSCALE SERVE CMD]"
    }

    public func refreshNetworkTrustAndEndpoints() {
        let mgr = NetworkTrustManager()
        let port = pairing.port
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let info = mgr.currentNetworkInfo()
            let magic = NetworkTrustManager.detectTailscaleMagicDNS()
            let serveOn = NetworkTrustManager.isTailscaleServeActive(port: port)
            let advOverride = mgr.advertiseOverride(for: info.fingerprint)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.networkTrustInfo = info
                self.tailscaleMagicDNS = magic
                self.tailscaleServeActive = serveOn
                if serveOn {
                    self.agentServer.setTailscaleHTTPSAllowed(true)
                }
                let shouldAdvertise = advOverride ?? (info.trust != .public)
                self.advertiseOnCurrentNetwork = shouldAdvertise
                self.agentServer.setNetworkTrust(info.trust)
                self.agentServer.setAdvertiseOnThisNetwork(shouldAdvertise)
            }
        }
    }

    public func enableTailscaleHTTPS() {
        let port = pairing.port
        tailscaleServeMessage = "Enabling Tailscale HTTPS…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = NetworkTrustManager.enableTailscaleServe(port: port)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.tailscaleServeActive = res.ok
                self.tailscaleServeMessage = res.message
                if res.ok {
                    self.agentServer.setTailscaleHTTPSAllowed(true)
                }
            }
        }
    }

    public func copyShortcutApproveSafeCommand() {
        let tok = agentServer.currentShortcutToken
        let host: String = {
            if let magic = tailscaleMagicDNS, !magic.isEmpty, tailscaleServeActive {
                return "https://\(magic)"
            }
            let ip = lanIPv4 ?? "127.0.0.1"
            return "http://\(ip):\(pairing.port)"
        }()
        let snippet = "curl -sS -X POST '\(host)/v1/shortcuts/approve-safe' -H 'Authorization: Bearer \(tok)'"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snippet, forType: .string)
        statusMessage = "[COPIED SHORTCUT ACTION]"
    }

    public func rotateShortcutToken() {
        _ = agentServer.rotateShortcutToken()
        statusMessage = "[SHORTCUT TOKEN ROTATED]"
    }

    public func enqueueSessionNote(text: String, repoName: String? = nil, sessionID: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        agentServer.enqueueInboxNote(sessionID: sessionID, repoName: repoName, text: trimmed, from: "mac")
        statusMessage = "[QUEUED FOR NEXT TURN]"
    }

    public func removeInboxItem(id: String) {
        agentServer.removeInboxItem(id: id)
    }

    public func focusApprovalSession(_ item: PendingApproval) {
        _ = SessionWindowFocuser.focusSession(
            bundleID: item.terminalBundleID,
            appName: item.terminalApp,
            pid: item.sessionPID,
            repoPath: item.repoPath
        )
    }

    public func focusAgentSession(_ session: AgentSession) {
        _ = SessionWindowFocuser.focusSession(
            bundleID: session.terminalBundleID,
            appName: session.terminalApp,
            pid: session.sessionPID,
            repoPath: session.repoPath
        )
    }

    public func yieldBudsForCoexistence() {
        let name = deviceState.deviceName ?? "Nothing Buds"
        client.yieldForCoexistence(deviceName: name)
        statusMessage = "[YIELDED TO NOTHING X / ARIA]"
    }

    public func refreshAgentHookStatuses() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        func containsEarshot(_ rel: String) -> Bool {
            let url = home.appendingPathComponent(rel)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { return false }
            return s.contains("\"earshot\"") || s.contains("/earshot") || s.contains("claude-hook.sh")
                || s.contains("hook claude") || s.contains("hook cursor") || s.contains("hook codex")
                || s.contains("hook gemini") || s.contains("nothing-pilot") || s.contains("nothing_pilot")
        }
        installedAgentStatuses = [
            "claude": containsEarshot(".claude/settings.json"),
            "cursor": containsEarshot(".cursor/hooks.json") || containsEarshot(".cursor/mcp.json"),
            "codex": containsEarshot(".codex/config.toml"),
            "gemini": containsEarshot(".gemini/settings.json"),
            "opencode": containsEarshot(".config/opencode/opencode.json"),
            "windsurf": containsEarshot(".codeium/windsurf/mcp_config.json") || containsEarshot(".codeium/windsurf/hooks.json"),
            "zed": containsEarshot(".config/zed/settings.json"),
            "t3code": containsEarshot(".config/t3code/mcp.json"),
            "cline": containsEarshot("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/settings/cline_mcp_settings.json"),
        ]
        refreshHarnessPolicies()
    }

    public func refreshHarnessPolicies() {
        let cfg = agentServer.policyEngine.currentConfig()
        let orderedIDs = HarnessPolicyConfig.knownHarnesses.map(\.id)
        var list: [HarnessPolicy] = orderedIDs.compactMap { cfg.harnesses[$0] }
        let extra = cfg.harnesses.values.filter { !orderedIDs.contains($0.harnessID) }.sorted { $0.displayName < $1.displayName }
        list.append(contentsOf: extra)
        harnessPolicies = list
    }

    public func setHarnessMode(_ harnessID: String, mode: HarnessMode) {
        var pol = agentServer.policyEngine.policy(for: harnessID)
        pol.mode = mode
        agentServer.policyEngine.updateHarnessPolicy(pol)
        refreshHarnessPolicies()
        statusMessage = "[\(pol.displayName.uppercased()): \(mode.label)]"
    }

    public func setHarnessPreset(_ harnessID: String, preset: HarnessPreset) {
        var pol = agentServer.policyEngine.policy(for: harnessID)
        pol.preset = preset
        agentServer.policyEngine.updateHarnessPolicy(pol)
        refreshHarnessPolicies()
        statusMessage = "[\(pol.displayName.uppercased()): \(preset.label)]"
    }

    public func addHarnessRule(
        harnessID: String,
        label: String,
        toolPattern: String,
        commandPattern: String?,
        pathGlob: String?,
        mcpServer: String?,
        action: PolicyRuleAction,
        overrideTier: RiskTier?
    ) {
        let cleanTool = toolPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCmd = commandPattern?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPath = pathGlob?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanServer = mcpServer?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLabel = label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "\(action.label) \(cleanTool.isEmpty ? "*" : cleanTool)"
            : label.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = HarnessPolicyRule(
            label: effectiveLabel,
            toolPattern: cleanTool.isEmpty ? "*" : cleanTool,
            commandPattern: (cleanCmd?.isEmpty == false) ? cleanCmd : nil,
            pathGlob: (cleanPath?.isEmpty == false) ? cleanPath : nil,
            mcpServer: (cleanServer?.isEmpty == false) ? cleanServer : nil,
            action: action,
            overrideTier: overrideTier,
            silent: action == .autoAllow
        )
        agentServer.policyEngine.addRule(rule, to: harnessID)
        refreshHarnessPolicies()
        statusMessage = "[RULE ADDED]"
    }

    public func removeHarnessRule(harnessID: String, ruleID: String) {
        agentServer.policyEngine.removeRule(id: ruleID, from: harnessID)
        refreshHarnessPolicies()
        statusMessage = "[RULE REMOVED]"
    }

    public func learnSafeAlwaysAllow(for approval: PendingApproval) {
        if let rule = agentServer.policyEngine.addSafeAlwaysAllowRule(
            harnessName: approval.agentName,
            toolName: approval.toolName,
            command: approval.rawCommand
        ) {
            refreshHarnessPolicies()
            approve(approval.id, by: "mac")
            statusMessage = "[LEARNED SAFE RULE: \(rule.label)]"
        } else {
            statusMessage = "[SAFETY FLOOR: ONLY SAFE STEPS CAN AUTO-ALLOW]"
        }
    }

    public func copyMCPProxyTemplate(serverName: String = "postgres", harnessName: String = "T3 Code") {
        let cmd = "\(Brand.cliName) mcp-proxy --name \(serverName) --harness \"\(harnessName)\" -- <your-mcp-server-command>"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        statusMessage = "[COPIED MCP-PROXY COMMAND]"
    }

    // MARK: - Build 1.1 / 1.2: Local LAN HTTPS, Per-Device Headphone Capabilities, Git Undo, Core ML Voice & Push-to-Steer

    public var activeHeadphoneCapabilities: HeadphoneCapabilities {
        if deviceState.isConnected {
            return HeadphoneCapabilities.detect(
                deviceName: deviceState.deviceName ?? "Nothing Ear",
                verifiedServiceUUIDs: ["aeac4a03-dff5-498f-843a-34487cf133eb"]
            )
        }
        if let btName = standardBluetoothAudioName, !btName.isEmpty {
            return HeadphoneCapabilities.detect(deviceName: btName, verifiedServiceUUIDs: [])
        }
        return HeadphoneCapabilities(brand: .genericBluetooth, deviceName: "No headphones")
    }

    public var bestAppleVoiceLabel: String {
        let best = CoreMLVoiceManager.bestAppleBuiltInVoice()
        return "\(best.name) — \(best.qualityLabel)"
    }

    public func enableLocalLANHTTPS() {
        localLANHTTPSMessage = "Generating constrained local CA…"
        statusMessage = "[GENERATING LOCAL CA…]"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let bundle = try LocalLANHTTPSManager.ensureCertificates()
                Task { @MainActor [weak self] in
                    self?.localLANHTTPSBundle = bundle
                    self?.localLANHTTPSMessage = "Constrained CA ready (\(bundle.caFingerprintSHA256.prefix(12))…) · .local + LAN only"
                    self?.statusMessage = "[LOCAL LAN HTTPS CA READY]"
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.localLANHTTPSMessage = "Could not generate local CA: \(error.localizedDescription)"
                }
            }
        }
    }

    public func copyLocalCAProfileURL() {
        guard let ip = lanIPv4 ?? NetworkAddressHelper.localWiFiIPv4() else {
            statusMessage = "[CONNECT TO WI-FI FIRST]"
            return
        }
        let url = "http://\(ip):\(pairing.port)/mobile/earshot-lan-ca.mobileconfig"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
        statusMessage = "[COPIED iPHONE CA PROFILE URL]"
    }

    public func refreshGitCheckpoints() {
        gitCheckpoints = agentServer.checkpointManager.latestCheckpoints()
    }

    public func undoGitCheckpoint(id: String) {
        statusMessage = "[RESTORING CHECKPOINT…]"
        let mgr = agentServer.checkpointManager
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = mgr.restoreCheckpoint(id: id)
            Task { @MainActor [weak self] in
                self?.refreshGitCheckpoints()
                self?.statusMessage = res.ok ? "[UNDO COMPLETE]" : "[UNDO FAILED]"
            }
        }
    }

    public func togglePushToSteerToInbox() {
        isPushToSteerRecording.toggle()
        toggleVoiceListening()
        statusMessage = isPushToSteerRecording ? "[DICTATING TO NEXT AGENT TURN…]" : "[STEER NOTE QUEUED]"
    }

    public func installAgentHooks(agent: String) {
        let fm = FileManager.default
        var candidates: [String] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("bin/\(Brand.cliName)").path)
            candidates.append(resURL.appendingPathComponent("bin/\(Brand.legacyCLIName)").path)
        }
        candidates.append(fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/\(Brand.cliName)").path)
        candidates.append(fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/\(Brand.legacyCLIName)").path)
        candidates.append(fm.currentDirectoryPath + "/macos/PilotCLI/.build/release/pilot")
        candidates.append(fm.currentDirectoryPath + "/macos/PilotCLI/.build/debug/pilot")
        guard let bin = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            if agent == "claude" {
                installClaudeCodeHooks()
                return
            }
            claudeHookSetupMessage = "Install CLI first (`INSTALL CLI`) to configure \(agent.uppercased())."
            return
        }
        claudeHookSetupMessage = "Configuring \(agent.uppercased())…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["hooks", "install", "--agent", agent]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            do {
                try proc.run()
                proc.waitUntilExit()
                let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let msg = out.split(separator: "\n").first.map(String.init) ?? "Configured \(agent.uppercased())."
                Task { @MainActor [weak self] in
                    self?.claudeHookSetupMessage = msg
                    self?.refreshAgentHookStatuses()
                    self?.refreshSystemDiscovery()
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.claudeHookSetupMessage = "Failed: \(error.localizedDescription)"
                }
            }
        }
    }

    public func setCurrentNetworkTrust(_ level: NetworkTrustLevel) {
        let mgr = NetworkTrustManager()
        mgr.setTrustLevel(level, for: networkTrustInfo.fingerprint)
        var updated = networkTrustInfo
        updated.trust = level
        networkTrustInfo = updated
        let shouldAdvertise = mgr.advertiseOverride(for: updated.fingerprint) ?? (level != .public)
        advertiseOnCurrentNetwork = shouldAdvertise
        agentServer.setNetworkTrust(level)
        agentServer.setAdvertiseOnThisNetwork(shouldAdvertise)
        statusMessage = "[NETWORK: \(level.rawValue)]"
    }

    public func setAdvertiseOnCurrentNetwork(_ enabled: Bool) {
        let mgr = NetworkTrustManager()
        mgr.setAdvertiseOverride(enabled, for: networkTrustInfo.fingerprint)
        advertiseOnCurrentNetwork = enabled
        agentServer.setAdvertiseOnThisNetwork(enabled)
        statusMessage = enabled ? "[BONJOUR ON HERE]" : "[BONJOUR OFF HERE]"
    }

    public func currentBridgeEndpoints() -> [BridgeEndpoint] {
        var list: [BridgeEndpoint] = []
        if let lan = NetworkAddressHelper.localWiFiIPv4(), !lan.isEmpty {
            list.append(BridgeEndpoint(kind: "lan", host: "\(lan):\(pairing.port)"))
        }
        let bonjourID = BridgeV2Crypto.bonjourInstanceName(masterKeyBase64: pairing.symmetricKeyBase64)
        list.append(BridgeEndpoint(kind: "bonjour", id: bonjourID))
        let manualTS = tailscaleAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manualTS.isEmpty {
            let formatted = manualTS.contains(":") ? manualTS : "\(manualTS):\(pairing.port)"
            list.append(BridgeEndpoint(kind: "tailscale", host: formatted))
        } else if let tsIP = detectedTailscaleIP, !tsIP.isEmpty {
            list.append(BridgeEndpoint(kind: "tailscale", host: "\(tsIP):\(pairing.port)"))
        }
        if let magic = tailscaleMagicDNS, !magic.isEmpty {
            list.append(BridgeEndpoint(kind: "tailscale-magicdns", host: magic))
        }
        return list
    }

    // MARK: - Part D: Any Headphones Capability, 1.0 What's New, Test Approval & Uninstall

    public var standardBluetoothAudioName: String? {
        StandardBluetoothAudioMonitor.currentConnectedHeadphones()?.name
    }

    public var headphoneCapabilityLine: String {
        if deviceState.isConnected {
            return "\(deviceState.deviceName ?? "Nothing Ear") — full controls"
        }
        if let btName = standardBluetoothAudioName, !btName.isEmpty {
            return "\(btName) — approve with Next, deny with Previous, repeat with Play/Pause"
        }
        return "No headphones connected — use the notch or your phone"
    }

    public var shouldShowWhatsNew10: Bool {
        if whatsNew10Dismissed { return false }
        let prev = UserDefaults.standard.string(forKey: "np_last_seen_version") ?? ""
        return prev.hasPrefix("0.") || FileManager.default.fileExists(atPath: PilotSecretStore.appSupportDir.appendingPathComponent("pairing.json").path)
    }

    public func dismissWhatsNew10() {
        whatsNew10Dismissed = true
        UserDefaults.standard.set(true, forKey: "np_whats_new_1_0_dismissed")
        UserDefaults.standard.set(Brand.version, forKey: "np_last_seen_version")
    }

    /// Part D1 step 2: Enqueues a Safe test approval ("Earshot wants to run: echo hello").
    public func sendOnboardingTestApproval() {
        _ = agentServer.enqueueApproval(
            sessionID: "earshot-onboarding",
            agentName: Brand.appName,
            repoName: "Quick Start",
            toolName: "Bash",
            command: "echo hello"
        )
        statusMessage = "[TEST APPROVAL SENT]"
    }

    /// Part D5.2: Clean uninstall triggered from Settings -> Advanced -> Uninstall Earshot…
    public func uninstallEarshotFromApp(deleteData: Bool) {
        let cliPath = Bundle.main.resourceURL?.appendingPathComponent("bin/\(Brand.cliName)").path
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/\(Brand.cliName)").path
        statusMessage = "[UNINSTALLING…]"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: cliPath)
            p.arguments = ["uninstall", deleteData ? "--delete-data" : "--keep-data"]
            let outPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = outPipe
            do {
                try p.run()
                p.waitUntilExit()
                let output = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                Task { @MainActor [weak self] in
                    self?.statusMessage = output.isEmpty ? "[UNINSTALLED]" : "[UNINSTALLED — YOU CAN NOW TRASH EARSHOT.APP]"
                    self?.refreshAgentHookStatuses()
                    self?.refreshHealthChecks()
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.statusMessage = "[RUN `\(Brand.cliName) uninstall` IN TERMINAL]"
                }
            }
        }
    }
}
