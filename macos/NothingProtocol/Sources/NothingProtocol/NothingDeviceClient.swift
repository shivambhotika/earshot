import Foundation

/// High-level controller managing Nothing / CMF Bluetooth state, commands, and Ambient ANC Tap (A2).
/// All mutable state is strictly serialized on `queue`.
public final class NothingDeviceClient: @unchecked Sendable {
    public private(set) var state = NothingDeviceState()
    public var onStateChange: ((NothingDeviceState) -> Void)?
    /// Fired when an optimistic setting change is not confirmed by the earbuds within `confirmationTimeout`.
    public var onSettingTimeout: ((String) -> Void)?
    public var confirmationTimeout: TimeInterval = 2.0
    /// Listen-only capture hook for Phase 6 wear-status discovery. Never sends any command.
    public var captureEnabled: Bool = false
    public var onInboundFrameCaptured: ((NothingFrame) -> Void)?

    private let transport: NothingTransport
    private let parser = FrameParser()
    private let queue = DispatchQueue(label: "com.nothingpilot.protocol.client")
    private var nextOpID: UInt8 = 1
    private var ancTapWorkItem: DispatchWorkItem?
    private var pendingConfirmations: [String: DispatchWorkItem] = [:]

    public init(transport: NothingTransport = IOBluetoothRFCOMMTransport()) {
        self.transport = transport
        self.transport.onEvent = { [weak self] event in
            self?.queue.async {
                self?.handle(event)
            }
        }
    }

    public func start() {
        queue.async {
            self.state.connection = .scanning
            self.notify()
            self.transport.start()
        }
    }

    public func stop() {
        queue.async {
            self.ancTapWorkItem?.cancel()
            self.cancelAllPendingConfirmations()
            self.transport.stop()
            self.state = NothingDeviceState()
            self.notify()
        }
    }

    public func reconnect() {
        queue.async {
            self.transport.reconnect()
        }
    }

    // MARK: - Commands

    public func refreshAll() {
        queue.async {
            guard let caps = self.state.capabilities else { return }
            self.sendCommand(.getBattery)
            self.sendCommand(.getFirmware)
            if caps.supportsANC || caps.supportsTransparency {
                self.sendCommand(.getNoiseMode)
            }
            if caps.bassSteps > 0 {
                self.sendCommand(.getBass)
            }
            if caps.supportsInEarDetection {
                self.sendCommand(.getInEar)
            }
            if caps.supportsLowLatency {
                self.sendCommand(.getLowLatency)
            }
            let eqGet: NothingCommand = (caps.eq.style == .listeningMode) ? .getListeningMode : .getEQ
            self.sendCommand(eqGet)
            if caps.eq.customPresetID != nil {
                self.sendCommand(.getCustomEQ)
            }
            if !caps.spatialModes.isEmpty {
                self.sendCommand(.getSpatialAudio)
            }
            if caps.dualConnection != .none {
                self.sendCommand(.getDualEnable)
            }
        }
    }

    public func setNoiseMode(_ mode: NoiseControlMode, strength: ANCStrength = .high) {
        queue.async {
            let previous = self.state.noiseControl
            let payload = NothingCodec.encodeNoiseMode(mode, strength: strength)
            self.state.noiseControl = NoiseControlState(mode: mode, strength: strength)
            self.notify()
            self.sendCommand(.setNoiseMode, payload: payload)
            self.scheduleConfirmation(key: "noiseMode", readBack: .getNoiseMode) {
                self.state.noiseControl = previous
            }
        }
    }

    /// Ambient A2 "Physical ANC Tap on the Shoulder":
    /// Briefly switches from ANC to Transparency for `duration` seconds, then restores the previous ANC state.
    public func triggerANCTap(duration: TimeInterval = 1.5) {
        queue.async {
            guard let caps = self.state.capabilities, caps.supportsTransparency else { return }
            guard let previous = self.state.noiseControl, previous.mode == .anc else { return }

            self.ancTapWorkItem?.cancel()
            self.sendCommand(.setNoiseMode, payload: NothingCodec.encodeNoiseMode(.transparency))
            self.state.noiseControl = NoiseControlState(mode: .transparency)
            self.notify()

            let restoreItem = DispatchWorkItem { [weak self] in
                guard let self, self.state.isConnected else { return }
                let restoreStrength = previous.strength ?? .high
                self.sendCommand(.setNoiseMode, payload: NothingCodec.encodeNoiseMode(.anc, strength: restoreStrength))
                self.state.noiseControl = previous
                self.notify()
            }
            self.ancTapWorkItem = restoreItem
            self.queue.asyncAfter(deadline: .now() + duration, execute: restoreItem)
        }
    }

    public func setBass(enabled: Bool, level: Int) {
        queue.async {
            let steps = self.state.capabilities?.bassSteps ?? 5
            guard steps > 0 else { return }
            let previous = self.state.bass
            let payload = NothingCodec.encodeBass(enabled: enabled, level: level, steps: steps)
            self.state.bass = NothingCodec.decodeBass(payload, steps: steps)
            self.notify()
            self.sendCommand(.setBass, payload: payload)
            self.scheduleConfirmation(key: "bass", readBack: .getBass) {
                self.state.bass = previous
            }
        }
    }

    public func setEQPreset(id: UInt8) {
        queue.async {
            guard let caps = self.state.capabilities else { return }
            let previous = self.state.eqPresetID
            let cmd: NothingCommand = (caps.eq.style == .listeningMode) ? .setListeningMode : .setEQ
            let readBack: NothingCommand = (caps.eq.style == .listeningMode) ? .getListeningMode : .getEQ
            self.state.eqPresetID = id
            self.notify()
            self.sendCommand(cmd, payload: NothingCodec.encodePreset(id))
            self.scheduleConfirmation(key: "eqPreset", readBack: readBack) {
                self.state.eqPresetID = previous
            }
        }
    }

    public func setCustomEQ(_ bands: CustomEQBands) {
        queue.async {
            guard let caps = self.state.capabilities, let customID = caps.eq.customPresetID else { return }
            let eqPayload = NothingCodec.encodeCustomEQ(bands, trebleHz: caps.eq.trebleHz)
            self.sendCommand(.setCustomEQ, payload: eqPayload)
            let presetCmd: NothingCommand = (caps.eq.style == .listeningMode) ? .setListeningMode : .setEQ
            self.sendCommand(presetCmd, payload: NothingCodec.encodePreset(customID))
            self.state.customEQ = bands
            self.state.eqPresetID = customID
            self.notify()
        }
    }

    public func setInEarDetection(_ enabled: Bool) {
        queue.async {
            let previous = self.state.inEarDetectionEnabled
            self.state.inEarDetectionEnabled = enabled
            self.notify()
            self.sendCommand(.setInEar, payload: NothingCodec.encodeInEar(enabled))
            self.scheduleConfirmation(key: "inEar", readBack: .getInEar) {
                self.state.inEarDetectionEnabled = previous
            }
        }
    }

    public func setLowLatency(_ enabled: Bool) {
        queue.async {
            let previous = self.state.lowLatencyEnabled
            self.state.lowLatencyEnabled = enabled
            self.notify()
            self.sendCommand(.setLowLatency, payload: NothingCodec.encodeLowLatency(enabled))
            self.scheduleConfirmation(key: "lowLatency", readBack: .getLowLatency) {
                self.state.lowLatencyEnabled = previous
            }
        }
    }

    public func ring(side: RingSide, on: Bool) {
        queue.async {
            let style = self.state.capabilities?.ringStyle ?? .buds
            if style == .buds && side == .both {
                self.sendCommand(.ring, payload: NothingCodec.encodeRing(style: .buds, side: .left, on: on))
                self.sendCommand(.ring, payload: NothingCodec.encodeRing(style: .buds, side: .right, on: on))
            } else {
                self.sendCommand(.ring, payload: NothingCodec.encodeRing(style: style, side: side, on: on))
            }
        }
    }

    // MARK: - Internal Event Handling

    private func sendCommand(_ command: NothingCommand, payload: [UInt8] = []) {
        let opID = nextOpID
        nextOpID = nextOpID &+ 1
        let frame = NothingFrame(command: command.rawValue, operationID: opID, payload: payload)
        try? transport.send(frame.encode())
    }

    private func handle(_ event: TransportEvent) {
        switch event {
        case .connected(let name, let address):
            parser.reset()
            state = NothingDeviceState()
            state.connection = .connected(deviceName: name, address: address)
            state.capabilities = DeviceCatalog.capabilities(forDeviceName: name)
            notify()
            refreshAll()

        case .disconnected:
            ancTapWorkItem?.cancel()
            cancelAllPendingConfirmations()
            parser.reset()
            state.connection = .disconnected
            notify()

        case .contention(let name, let message):
            state.connection = .contention(deviceName: name, message: message)
            notify()

        case .data(let bytes):
            let frames = parser.push(bytes)
            var mutated = false
            for frame in frames {
                if captureEnabled {
                    onInboundFrameCaptured?(frame)
                }
                if apply(frame) { mutated = true }
            }
            if mutated { notify() }

        case .log:
            break
        }
    }

    private func apply(_ frame: NothingFrame) -> Bool {
        let cmd = frame.command
        if NothingResponse.battery.contains(cmd) {
            state.battery = NothingCodec.decodeBattery(frame.payload)
            return true
        }
        if NothingResponse.noiseMode.contains(cmd) {
            if let decoded = NothingCodec.decodeNoiseMode(frame.payload) {
                confirmSetting(key: "noiseMode")
                state.noiseControl = decoded
                return true
            }
        }
        if NothingResponse.bass.contains(cmd) {
            let steps = state.capabilities?.bassSteps ?? 5
            confirmSetting(key: "bass")
            state.bass = NothingCodec.decodeBass(frame.payload, steps: steps)
            return true
        }
        if NothingResponse.inEar.contains(cmd) {
            confirmSetting(key: "inEar")
            state.inEarDetectionEnabled = NothingCodec.decodeInEar(frame.payload)
            return true
        }
        if NothingResponse.lowLatency.contains(cmd) {
            confirmSetting(key: "lowLatency")
            state.lowLatencyEnabled = NothingCodec.decodeLowLatency(frame.payload)
            return true
        }
        if NothingResponse.firmware.contains(cmd) {
            state.firmwareVersion = NothingCodec.decodeFirmware(frame.payload)
            return true
        }
        if NothingResponse.eqPreset.contains(cmd) {
            confirmSetting(key: "eqPreset")
            state.eqPresetID = NothingCodec.decodePreset(frame.payload)
            return true
        }
        if NothingResponse.customEQ.contains(cmd) {
            state.customEQ = NothingCodec.decodeCustomEQ(frame.payload)
            return true
        }
        if NothingResponse.spatialAudio.contains(cmd) {
            state.spatialAudio = NothingCodec.decodeSpatialAudio(frame.payload)
            return true
        }
        if NothingResponse.dualEnable.contains(cmd) {
            state.dualConnectionEnabled = NothingCodec.decodeDualEnable(frame.payload)
            return true
        }
        if state.capabilities?.wearStatusVerified == true && NothingResponse.wearStatus.contains(cmd) {
            if let decoded = NothingCodec.decodeWearStatus(frame.payload) {
                state.wearing = decoded
                return true
            }
        }
        return false
    }

    private func scheduleConfirmation(key: String, readBack: NothingCommand, revert: @escaping () -> Void) {
        pendingConfirmations[key]?.cancel()
        let timeout = confirmationTimeout
        // Schedule a read-back query in case hardware does not echo a set response frame.
        let readDelay = min(0.35, timeout * 0.4)
        queue.asyncAfter(deadline: .now() + readDelay) { [weak self] in
            guard let self, self.pendingConfirmations[key] != nil, self.state.isConnected else { return }
            self.sendCommand(readBack)
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingConfirmations.removeValue(forKey: key)
            revert()
            self.notify()
            self.onSettingTimeout?(key)
        }
        pendingConfirmations[key] = item
        queue.asyncAfter(deadline: .now() + timeout, execute: item)
    }

    private func confirmSetting(key: String) {
        pendingConfirmations.removeValue(forKey: key)?.cancel()
    }

    private func cancelAllPendingConfirmations() {
        for item in pendingConfirmations.values { item.cancel() }
        pendingConfirmations.removeAll()
    }

    private func notify() {
        let snapshot = state
        onStateChange?(snapshot)
    }
}
