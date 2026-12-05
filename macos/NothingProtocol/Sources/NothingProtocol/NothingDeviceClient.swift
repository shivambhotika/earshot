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
    private var contentionRetryWorkItem: DispatchWorkItem?
    private var ignoreNextDisconnectForYield = false
    public var contentionRetryInterval: TimeInterval = 20.0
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
            self.contentionRetryWorkItem?.cancel()
            self.cancelAllPendingConfirmations()
            self.transport.stop()
            self.state = NothingDeviceState()
            self.notify()
        }
    }

    /// Part 5 Coexistence: politely yields RFCOMM channel to Nothing X / Aria and retries later.
    public func yieldForCoexistence(deviceName: String = "Nothing Buds") {
        queue.async {
            self.ancTapWorkItem?.cancel()
            self.cancelAllPendingConfirmations()
            self.ignoreNextDisconnectForYield = true
            self.transport.stop()
            self.state.connection = .contention(deviceName: deviceName, message: "Yielded to Nothing X / Aria")
            self.notify()
            self.scheduleContentionRetryLocked()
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
            if caps.dualListVerified {
                self.sendCommand(.getDualList, payload: NothingCodec.encodeDualListRequest(start: 0))
            }
            if caps.gestureReadVerified {
                self.sendCommand(.getGestures)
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
                // Tester Fix #5: Only restore ANC if the mode is STILL Transparency as we set it!
                guard self.state.noiseControl?.mode == .transparency else { return }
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

    /// Switches to the model's Custom preset first (per `nothing-x-mac/web/core/equalizer.js`),
    /// writes the 3-band EQ payload, and schedules a `getCustomEQ` read-back confirmation.
    public func setCustomEQ(_ bands: CustomEQBands) {
        queue.async {
            guard let caps = self.state.capabilities, let customID = caps.eq.customPresetID else { return }
            let previous = self.state.customEQ
            let presetCmd: NothingCommand = (caps.eq.style == .listeningMode) ? .setListeningMode : .setEQ
            if self.state.eqPresetID != customID {
                self.sendCommand(presetCmd, payload: NothingCodec.encodePreset(customID))
                self.state.eqPresetID = customID
            }
            let eqPayload = NothingCodec.encodeCustomEQ(bands, trebleHz: caps.eq.trebleHz)
            self.sendCommand(.setCustomEQ, payload: eqPayload)
            self.state.customEQ = bands
            self.notify()
            self.scheduleConfirmation(key: "customEQ", readBack: .getCustomEQ) {
                self.state.customEQ = previous
            }
        }
    }

    public func setDualEnabled(_ enabled: Bool) {
        queue.async {
            guard let caps = self.state.capabilities, caps.dualConnection != .none else { return }
            let previous = self.state.dualConnectionEnabled
            self.state.dualConnectionEnabled = enabled
            self.notify()
            self.sendCommand(.setDualEnable, payload: NothingCodec.encodeDualEnable(enabled))
            self.scheduleConfirmation(key: "dualEnable", readBack: .getDualEnable) {
                self.state.dualConnectionEnabled = previous
            }
        }
    }

    public func refreshDualList() {
        queue.async {
            guard self.state.capabilities?.dualListVerified == true else { return }
            self.sendCommand(.getDualList, payload: NothingCodec.encodeDualListRequest(start: 0))
        }
    }

    /// Connects or disconnects a non-self device in the dual-connection list.
    /// Strictly refuses to disconnect `isSelf == true` (this Mac).
    public func setDualDeviceConnected(mac: String, connect: Bool) {
        queue.async {
            guard self.state.capabilities?.dualConnectVerified == true else { return }
            if let existing = self.state.dualDevices.first(where: { $0.mac == mac }), existing.isSelf {
                return
            }
            guard let payload = NothingCodec.encodeDualConnect(mac: mac, connect: connect) else { return }
            self.sendCommand(.setDualConnect, payload: payload)
        }
    }

    public func refreshGestures() {
        queue.async {
            guard self.state.capabilities?.gestureReadVerified == true else { return }
            self.sendCommand(.getGestures)
        }
    }

    /// Writes a single gesture slot. Strictly gated on `DeviceCapabilities.gestureWriteVerified == true`.
    public func setGesture(device: UInt8, type: UInt8, action: UInt8, button: UInt8 = 0x01) {
        queue.async {
            guard self.state.capabilities?.gestureWriteVerified == true else { return }
            let payload = NothingCodec.encodeGesture(device: device, type: type, action: action, button: button)
            self.sendCommand(.setGesture, payload: payload)
            self.sendCommand(.getGestures)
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
            contentionRetryWorkItem?.cancel()
            contentionRetryWorkItem = nil
            parser.reset()
            state = NothingDeviceState()
            state.connection = .connected(deviceName: name, address: address)
            state.capabilities = DeviceCatalog.capabilities(forDeviceName: name)
            notify()
            refreshAll()

        case .disconnected:
            if ignoreNextDisconnectForYield {
                ignoreNextDisconnectForYield = false
                return
            }
            ancTapWorkItem?.cancel()
            contentionRetryWorkItem?.cancel()
            cancelAllPendingConfirmations()
            parser.reset()
            state.connection = .disconnected
            notify()

        case .contention(let name, let message):
            state.connection = .contention(deviceName: name, message: message)
            notify()
            scheduleContentionRetryLocked()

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

    private func scheduleContentionRetryLocked() {
        contentionRetryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if case .contention = self.state.connection {
                self.transport.reconnect()
            }
        }
        contentionRetryWorkItem = work
        queue.asyncAfter(deadline: .now() + contentionRetryInterval, execute: work)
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
            confirmSetting(key: "customEQ")
            state.customEQ = NothingCodec.decodeCustomEQ(frame.payload)
            return true
        }
        if NothingResponse.spatialAudio.contains(cmd) {
            state.spatialAudio = NothingCodec.decodeSpatialAudio(frame.payload)
            return true
        }
        if NothingResponse.dualEnable.contains(cmd) {
            confirmSetting(key: "dualEnable")
            state.dualConnectionEnabled = NothingCodec.decodeDualEnable(frame.payload)
            return true
        }
        if NothingResponse.dualList.contains(cmd) && state.capabilities?.dualListVerified == true {
            state.dualDevices = NothingCodec.decodeDualList(frame.payload)
            return true
        }
        if NothingResponse.dualDeviceEvent.contains(cmd) && state.capabilities?.dualListVerified == true {
            if let ev = NothingCodec.decodeDualDeviceEvent(frame.payload),
               let idx = state.dualDevices.firstIndex(where: { $0.mac == ev.mac }) {
                state.dualDevices[idx].isConnected = ev.isConnected
                return true
            }
        }
        if NothingResponse.gestures.contains(cmd) && state.capabilities?.gestureReadVerified == true {
            state.gestures = NothingCodec.decodeGestures(frame.payload)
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
