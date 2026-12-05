import Foundation
import IOBluetooth
import CoreBluetooth
import os.log

/// Events emitted by a Bluetooth transport (real RFCOMM or mock).
public enum TransportEvent: Sendable {
    case connected(name: String, address: String)
    case data([UInt8])
    case disconnected
    case contention(name: String, message: String)
    case log(String)
}

/// Abstract transport so protocol logic & UI can run against either live IOBluetooth RFCOMM or a simulator.
public protocol NothingTransport: AnyObject {
    var onEvent: (@Sendable (TransportEvent) -> Void)? { get set }
    func start()
    func stop()
    func reconnect()
    func send(_ bytes: [UInt8]) throws
}

public enum TransportError: Error, LocalizedError {
    case notConnected
    case writeFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .notConnected: return "No Nothing/CMF device connected."
        case .writeFailed(let code): return "RFCOMM write failed (IOReturn \(code))."
        }
    }
}

// MARK: - Live macOS IOBluetooth RFCOMM Transport

/// Native macOS Bluetooth Classic SPP / RFCOMM transport for Nothing & CMF audio devices.
public final class IOBluetoothRFCOMMTransport: NSObject, NothingTransport, IOBluetoothRFCOMMChannelDelegate {
    /// Standard Nothing / CMF RFCOMM control Service Class UUID: `aeac4a03-dff5-498f-843a-34487cf133eb`.
    public static let serviceUUIDBytes: [UInt8] = [
        0xAE, 0xAC, 0x4A, 0x03, 0xDF, 0xF5, 0x49, 0x8F,
        0x84, 0x3A, 0x34, 0x48, 0x7C, 0xF1, 0x33, 0xEB
    ]

    public var onEvent: (@Sendable (TransportEvent) -> Void)?

    private let serviceUUID: IOBluetoothSDPUUID
    private let btQueue = DispatchQueue(label: "com.nothingpilot.bluetooth.rfcomm", qos: .utility)
    private let logger = Logger(subsystem: "com.nothingpilot.app", category: "bluetooth")
    private var scanWorkItem: DispatchWorkItem?
    private var channel: IOBluetoothRFCOMMChannel?
    private var device: IOBluetoothDevice?
    private var lastSdpRequestedAt: [String: Date] = [:]
    private var openFailures: [String: Int] = [:]
    private var isRunning = false
    private let backoffSteps: [TimeInterval] = [2.0, 5.0, 15.0]

    public init(scanInterval: TimeInterval = 3.0) {
        self.serviceUUID = IOBluetoothSDPUUID(bytes: Self.serviceUUIDBytes, length: Self.serviceUUIDBytes.count)
        super.init()
    }

    public func start() {
        btQueue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true
            self.scanAndScheduleNext()
        }
    }

    public func stop() {
        btQueue.async { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.scanWorkItem?.cancel()
            self.scanWorkItem = nil
            self.closeActiveChannel()
        }
    }

    public func reconnect() {
        btQueue.async { [weak self] in
            guard let self else { return }
            self.scanWorkItem?.cancel()
            self.openFailures.removeAll()
            self.lastSdpRequestedAt.removeAll()
            self.closeActiveChannel()
            if self.isRunning {
                self.scanAndScheduleNext()
            }
        }
    }

    private func scheduleNextScan(delay: TimeInterval) {
        guard isRunning else { return }
        scanWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.scanAndScheduleNext()
        }
        scanWorkItem = item
        btQueue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func scanAndScheduleNext() {
        guard isRunning, channel == nil else {
            scheduleNextScan(delay: 5.0)
            return
        }
        let nextDelay = scanOnce()
        scheduleNextScan(delay: nextDelay)
    }

    public func send(_ bytes: [UInt8]) throws {
        guard let channel else { throw TransportError.notConnected }
        var copy = bytes
        let status = copy.withUnsafeMutableBytes { buf in
            channel.writeSync(buf.baseAddress, length: UInt16(buf.count))
        }
        if status != kIOReturnSuccess {
            throw TransportError.writeFailed(status)
        }
    }

    private func closeActiveChannel() {
        if let channel {
            self.channel = nil
            self.device = nil
            channel.setDelegate(nil)
            channel.close()
        }
    }

    private func scanOnce() -> TimeInterval {
        guard isRunning, channel == nil else { return 5.0 }
        let auth = CBManager.authorization
        if auth == .denied || auth == .restricted {
            let msg = "Bluetooth permission denied in System Settings → Privacy & Security → Bluetooth"
            logger.error("\(msg, privacy: .public)")
            onEvent?(.log(msg))
            return 5.0
        }

        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        let connected = paired.filter { $0.isConnected() }
        if connected.isEmpty {
            let msg = "BT scan: auth=\(auth.rawValue), paired=\(paired.count), connected=0"
            logger.notice("\(msg, privacy: .public)")
            onEvent?(.log(msg))
            return 3.0
        }

        var maxFailureCount = 0
        for candidate in connected {
            let address = candidate.addressString ?? ""
            let candName = candidate.name ?? candidate.nameOrAddress ?? address
            let svcCount = (candidate.services as? [IOBluetoothSDPServiceRecord])?.count ?? 0
            guard let record = candidate.getServiceRecord(for: serviceUUID) else {
                let lastReq = lastSdpRequestedAt[address] ?? .distantPast
                if Date().timeIntervalSince(lastReq) > 12.0 {
                    lastSdpRequestedAt[address] = Date()
                    // IOBluetooth performSDPQuery requires an active RunLoop (MainRunLoop) to execute reliably on macOS.
                    DispatchQueue.main.async {
                        _ = candidate.performSDPQuery(nil)
                    }
                    let msg = "BT scan: auth=\(auth.rawValue) cand=\(candName) (\(address)) services=\(svcCount) — queried SDP on main runloop"
                    logger.notice("\(msg, privacy: .public)")
                    onEvent?(.log(msg))
                }
                continue
            }

            var channelID: BluetoothRFCOMMChannelID = 0
            guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess else {
                onEvent?(.log("BT scan: SDP record found for \(candName) but no RFCOMM channel ID"))
                continue
            }

            var opened: IOBluetoothRFCOMMChannel?
            let status = candidate.openRFCOMMChannelSync(&opened, withChannelID: channelID, delegate: self)
            guard status == kIOReturnSuccess, let opened else {
                let attempts = (openFailures[address] ?? 0) + 1
                openFailures[address] = attempts
                maxFailureCount = max(maxFailureCount, attempts)
                let name = candidate.name ?? candidate.nameOrAddress ?? "Nothing/CMF Audio"
                if attempts == 1 {
                    DispatchQueue.main.async {
                        _ = candidate.performSDPQuery(nil)
                    }
                }
                let msg = "BT scan: openRFCOMMChannelSync(ch=\(channelID)) failed for \(name) status=\(status)"
                logger.warning("\(msg, privacy: .public)")
                onEvent?(.log(msg))
                onEvent?(.contention(
                    name: name,
                    message: "RFCOMM busy (possibly held by Nothing X on phone) — retry \(attempts)"
                ))
                continue
            }

            openFailures[address] = 0
            self.channel = opened
            self.device = candidate
            let name = candidate.name ?? candidate.nameOrAddress ?? "Nothing / CMF Audio"
            logger.info("BT connected: \(name, privacy: .public) ch=\(channelID)")
            onEvent?(.connected(name: name, address: address))
            return 5.0
        }

        if maxFailureCount > 0 {
            let idx = min(maxFailureCount - 1, backoffSteps.count - 1)
            return backoffSteps[idx]
        }
        return 3.0
    }

    // MARK: - IOBluetoothRFCOMMChannelDelegate

    public func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        data dataPointer: UnsafeMutableRawPointer!,
        length dataLength: Int
    ) {
        let buffer = UnsafeBufferPointer(
            start: dataPointer.assumingMemoryBound(to: UInt8.self),
            count: dataLength
        )
        onEvent?(.data(Array(buffer)))
    }

    public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        guard rfcommChannel === channel else { return }
        channel = nil
        device = nil
        onEvent?(.disconnected)
    }
}

// MARK: - Deterministic Mock Transport (for Tests & Hardware-Free UI Dev)

/// Simulates a Nothing or CMF device responding to standard `0x55` protocol frames.
public final class MockNothingTransport: NothingTransport {
    public var onEvent: (@Sendable (TransportEvent) -> Void)?

    public let deviceName: String
    public let address: String
    public private(set) var sentFrames: [NothingFrame] = []
    /// Test hook: when true, incoming frames are recorded but no device replies are emitted.
    public var dropReplies: Bool = false

    private let parser = FrameParser()
    private var currentNoise: NoiseControlState = NoiseControlState(mode: .anc, strength: .high)
    private var currentBass: (enabled: Bool, level: Int) = (true, 3)
    private var currentInEar = true
    private var currentLowLatency = false
    private var currentPreset: UInt8 = 0
    private var currentCustomEQ = CustomEQBands(bass: 1, mid: 0, treble: 2)
    private var currentDual = true
    private var currentDualDevices: [DualDeviceEntry] = [
        DualDeviceEntry(mac: "AA-BB-CC-DD-EE-01", name: "MacBook Pro", isSelf: true, isConnected: true),
        DualDeviceEntry(mac: "AA-BB-CC-DD-EE-02", name: "Nothing Phone (2a)", isSelf: false, isConnected: true),
        DualDeviceEntry(mac: "AA-BB-CC-DD-EE-03", name: "iPad Air", isSelf: false, isConnected: false),
    ]
    private var currentGestures: [GestureRecord] = [
        GestureRecord(device: 2, button: 1, type: 2, action: 9),
        GestureRecord(device: 2, button: 1, type: 3, action: 8),
        GestureRecord(device: 2, button: 1, type: 7, action: 22),
        GestureRecord(device: 3, button: 1, type: 2, action: 2),
        GestureRecord(device: 3, button: 1, type: 3, action: 8),
        GestureRecord(device: 3, button: 1, type: 7, action: 22),
    ]

    public init(deviceName: String = "CMF Buds", address: String = "AA-BB-CC-DD-EE-FF") {
        self.deviceName = deviceName
        self.address = address
    }

    public func start() {
        onEvent?(.connected(name: deviceName, address: address))
    }

    public func stop() {
        onEvent?(.disconnected)
    }

    public func reconnect() {
        onEvent?(.disconnected)
        onEvent?(.connected(name: deviceName, address: address))
    }

    public func send(_ bytes: [UInt8]) throws {
        let frames = parser.push(bytes)
        for frame in frames {
            sentFrames.append(frame)
            handle(frame)
        }
    }

    private func reply(command: UInt16, payload: [UInt8], opID: UInt8) {
        guard !dropReplies else { return }
        let frame = NothingFrame(command: command, operationID: opID, payload: payload)
        onEvent?(.data(frame.encode()))
    }

    private func handle(_ frame: NothingFrame) {
        guard let cmd = NothingCommand(rawValue: frame.command) else { return }
        switch cmd {
        case .getBattery:
            // Left 85%, Right 90%, Case 62% charging
            reply(command: 0x4007, payload: [3, 0x02, 85, 0x03, 90, 0x04, 62 | 0x80], opID: frame.operationID)
        case .getFirmware:
            reply(command: 0x4042, payload: Array("1.0.4.200".utf8), opID: frame.operationID)
        case .getNoiseMode:
            reply(command: 0x401E, payload: NothingCodec.encodeNoiseMode(currentNoise.mode, strength: currentNoise.strength ?? .high), opID: frame.operationID)
        case .setNoiseMode:
            if let decoded = NothingCodec.decodeNoiseMode(frame.payload) {
                currentNoise = decoded
                reply(command: 0x401E, payload: frame.payload, opID: frame.operationID)
            }
        case .getBass:
            reply(command: 0x404E, payload: NothingCodec.encodeBass(enabled: currentBass.enabled, level: currentBass.level, steps: 5), opID: frame.operationID)
        case .setBass:
            let decoded = NothingCodec.decodeBass(frame.payload, steps: 5)
            currentBass = (decoded.isEnabled, decoded.level ?? currentBass.level)
            reply(command: 0x404E, payload: frame.payload, opID: frame.operationID)
        case .getInEar:
            reply(command: 0x400E, payload: NothingCodec.encodeInEar(currentInEar), opID: frame.operationID)
        case .setInEar:
            currentInEar = NothingCodec.decodeInEar(frame.payload)
            reply(command: 0x400E, payload: frame.payload, opID: frame.operationID)
        case .getLowLatency:
            reply(command: 0x4041, payload: NothingCodec.encodeLowLatency(currentLowLatency), opID: frame.operationID)
        case .setLowLatency:
            currentLowLatency = NothingCodec.decodeLowLatency(frame.payload)
            reply(command: 0x4041, payload: frame.payload, opID: frame.operationID)
        case .getEQ, .getListeningMode:
            let respCmd: UInt16 = (cmd == .getListeningMode) ? 0x4050 : 0x401F
            reply(command: respCmd, payload: [currentPreset, 0x00], opID: frame.operationID)
        case .setEQ, .setListeningMode:
            if let preset = frame.payload.first { currentPreset = preset }
            let respCmd: UInt16 = (cmd == .setListeningMode) ? 0x4050 : 0x401F
            reply(command: respCmd, payload: [currentPreset, 0x00], opID: frame.operationID)
        case .getDualEnable:
            reply(command: 0x4027, payload: NothingCodec.encodeDualEnable(currentDual), opID: frame.operationID)
        case .setDualEnable:
            currentDual = NothingCodec.decodeDualEnable(frame.payload)
            reply(command: 0x4027, payload: frame.payload, opID: frame.operationID)
        case .getCustomEQ:
            reply(command: 0x4044, payload: NothingCodec.encodeCustomEQ(currentCustomEQ, trebleHz: 6900), opID: frame.operationID)
        case .setCustomEQ:
            currentCustomEQ = NothingCodec.decodeCustomEQ(frame.payload)
            reply(command: 0x4044, payload: NothingCodec.encodeCustomEQ(currentCustomEQ, trebleHz: 6900), opID: frame.operationID)
        case .getDualList:
            var payload: [UInt8] = [0x00, 0x00, UInt8(currentDualDevices.count)]
            for dev in currentDualDevices {
                let flags: UInt8 = (dev.isSelf ? 0x10 : 0x00) | (dev.isConnected ? 0x01 : 0x00)
                payload.append(flags)
                let macBytes = dev.mac.split(separator: "-").compactMap { UInt8($0, radix: 16) }
                payload.append(contentsOf: macBytes.count == 6 ? macBytes : [0, 0, 0, 0, 0, 0])
                let nameBytes = Array(dev.name.utf8)
                payload.append(UInt8(nameBytes.count & 0x7F))
                payload.append(contentsOf: nameBytes)
            }
            reply(command: 0x4028, payload: payload, opID: frame.operationID)
        case .setDualConnect:
            if let ev = NothingCodec.decodeDualDeviceEvent(frame.payload),
               let idx = currentDualDevices.firstIndex(where: { $0.mac == ev.mac && !$0.isSelf }) {
                currentDualDevices[idx].isConnected = ev.isConnected
                reply(command: 0xE00E, payload: frame.payload, opID: frame.operationID)
            }
        case .getGestures:
            var payload: [UInt8] = [UInt8(currentGestures.count)]
            for g in currentGestures {
                payload.append(contentsOf: [g.device, g.button, g.type, g.action])
            }
            reply(command: 0x4018, payload: payload, opID: frame.operationID)
        case .setGesture:
            if frame.payload.count >= 5 {
                let updated = GestureRecord(device: frame.payload[1], button: frame.payload[2], type: frame.payload[3], action: frame.payload[4])
                if let idx = currentGestures.firstIndex(where: { $0.device == updated.device && $0.type == updated.type }) {
                    currentGestures[idx] = updated
                } else {
                    currentGestures.append(updated)
                }
                var payload: [UInt8] = [UInt8(currentGestures.count)]
                for g in currentGestures {
                    payload.append(contentsOf: [g.device, g.button, g.type, g.action])
                }
                reply(command: 0x4018, payload: payload, opID: frame.operationID)
            }
        default:
            break
        }
    }
}
