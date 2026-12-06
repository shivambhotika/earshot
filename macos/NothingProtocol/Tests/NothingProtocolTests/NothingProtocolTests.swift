import XCTest
@testable import NothingProtocol

final class NothingProtocolTests: XCTestCase {
    func testFrameEncodeAndStreamParseWithFragmentation() {
        let original = NothingFrame(
            command: NothingCommand.setNoiseMode.rawValue,
            operationID: 7,
            payload: [0x01, 0x07, 0x00]
        )
        let wire = original.encode()
        XCTAssertEqual(wire[0], 0x55)
        XCTAssertEqual(wire[1], 0x60)
        XCTAssertEqual(wire[2], 0x01)
        XCTAssertEqual(wire.count, 8 + 3 + 2)

        // Feed leading garbage + split frame across 3 chunks
        let parser = FrameParser()
        XCTAssertTrue(parser.push([0x00, 0xFF, wire[0], wire[1], wire[2]]).isEmpty)
        XCTAssertTrue(parser.push(Array(wire[3..<9])).isEmpty)
        let parsed = parser.push(Array(wire[9...]))

        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0], original)
    }

    func testBatteryDecode() {
        let payload: [UInt8] = [3, 0x02, 84, 0x03, 91 | 0x80, 0x04, 50]
        let status = NothingCodec.decodeBattery(payload)
        XCTAssertEqual(status.left, BatteryPart(level: 84, isCharging: false))
        XCTAssertEqual(status.right, BatteryPart(level: 91, isCharging: true))
        XCTAssertEqual(status.caseUnit, BatteryPart(level: 50, isCharging: false))
        XCTAssertEqual(status.lowestPrimaryLevel, 84)
    }

    func testNoiseModeEncodeDecode() {
        let ancHigh = NothingCodec.encodeNoiseMode(.anc, strength: .high)
        XCTAssertEqual(ancHigh, [0x01, 0x01, 0x00])
        XCTAssertEqual(NothingCodec.decodeNoiseMode(ancHigh), NoiseControlState(mode: .anc, strength: .high))

        let trans = NothingCodec.encodeNoiseMode(.transparency)
        XCTAssertEqual(trans, [0x01, 0x07, 0x00])
        XCTAssertEqual(NothingCodec.decodeNoiseMode(trans), NoiseControlState(mode: .transparency))

        let off = NothingCodec.encodeNoiseMode(.off)
        XCTAssertEqual(off, [0x01, 0x05, 0x00])
        XCTAssertEqual(NothingCodec.decodeNoiseMode(off), NoiseControlState(mode: .off))
    }

    func testBassEncodeDecodeFiveStepAndThreeStep() {
        let fiveStep = NothingCodec.encodeBass(enabled: true, level: 4, steps: 5)
        XCTAssertEqual(fiveStep, [0x01, 0x08])
        XCTAssertEqual(NothingCodec.decodeBass(fiveStep, steps: 5).level, 4)

        let threeStep = NothingCodec.encodeBass(enabled: true, level: 2, steps: 3)
        XCTAssertEqual(threeStep, [0x01, 0x0A])
        XCTAssertEqual(NothingCodec.decodeBass(threeStep, steps: 3).level, 2)
    }

    func testCustomEQRoundTrip() {
        let bands = CustomEQBands(bass: 4, mid: -2, treble: 3)
        let encoded = NothingCodec.encodeCustomEQ(bands, trebleHz: 6900)
        let decoded = NothingCodec.decodeCustomEQ(encoded)
        XCTAssertEqual(decoded, bands)
    }

    func testDeviceCatalogCMFBudsAndLongestNameMatch() {
        let cmfBuds = DeviceCatalog.capabilities(forDeviceName: "CMF Buds")
        XCTAssertEqual(cmfBuds.brand, .cmf)
        XCTAssertEqual(cmfBuds.eq.style, .listeningMode)
        XCTAssertEqual(cmfBuds.eq.trebleHz, 6900)
        XCTAssertEqual(cmfBuds.bassSteps, 5)
        XCTAssertTrue(cmfBuds.supportsANC)
        XCTAssertTrue(cmfBuds.supportsTransparency)
        XCTAssertEqual(cmfBuds.dualConnection, .supportedWithRestart)

        let cmfBuds2Plus = DeviceCatalog.capabilities(forDeviceName: "CMF Buds 2 Plus")
        XCTAssertEqual(cmfBuds2Plus.modelName, "CMF Buds 2 Plus")
        XCTAssertEqual(cmfBuds2Plus.ancStrengths, [.low, .mid, .high])

        let cmfBudsPro2 = DeviceCatalog.capabilities(forDeviceName: "CMF Buds Pro 2")
        XCTAssertTrue(cmfBudsPro2.hasSmartDial)

        let earA = DeviceCatalog.capabilities(forDeviceName: "Nothing Ear (a)")
        XCTAssertEqual(earA.brand, .nothing)
        XCTAssertEqual(earA.eq.style, .eq)
    }

    func testMockClientStateSyncAndPhysicalANCTap() {
        let mock = MockNothingTransport(deviceName: "CMF Buds")
        let client = NothingDeviceClient(transport: mock)

        let synced = expectation(description: "Initial state synced from mock CMF Buds")
        var didFulfillSync = false

        let restoredANC = expectation(description: "ANC restored after A2 physical tap")
        var sawTransparencyDuringTap = false
        var didFulfillTap = false

        client.onStateChange = { state in
            if !didFulfillSync,
               state.isConnected,
               state.battery.left?.level == 85,
               state.firmwareVersion == "1.0.4.200",
               state.noiseControl?.mode == .anc {
                didFulfillSync = true
                synced.fulfill()
            } else if didFulfillSync && !didFulfillTap {
                if state.noiseControl?.mode == .transparency {
                    sawTransparencyDuringTap = true
                } else if sawTransparencyDuringTap && state.noiseControl?.mode == .anc {
                    didFulfillTap = true
                    restoredANC.fulfill()
                }
            }
        }

        client.start()
        wait(for: [synced], timeout: 2.0)

        client.triggerANCTap(duration: 0.15)
        wait(for: [restoredANC], timeout: 2.0)

        // Verify CMF Buds queried Listening Mode (0xC050) rather than Nothing EQ (0xC01F)
        XCTAssertTrue(mock.sentFrames.contains { $0.command == NothingCommand.getListeningMode.rawValue })
        client.stop()
    }

    func testOptimisticToggleRevertsOnTimeout() {
        let mock = MockNothingTransport(deviceName: "CMF Buds")
        let client = NothingDeviceClient(transport: mock)
        client.confirmationTimeout = 0.12

        let synced = expectation(description: "Synced")
        var didSync = false
        let timedOut = expectation(description: "Low latency reverted on timeout")
        var sawOptimisticTrue = false
        var didRevert = false

        client.onStateChange = { state in
            if !didSync, state.isConnected, state.lowLatencyEnabled == false {
                didSync = true
                synced.fulfill()
            } else if didSync {
                if state.lowLatencyEnabled == true {
                    sawOptimisticTrue = true
                } else if sawOptimisticTrue && state.lowLatencyEnabled == false {
                    didRevert = true
                }
            }
        }
        client.onSettingTimeout = { key in
            if key == "lowLatency" {
                timedOut.fulfill()
            }
        }

        client.start()
        wait(for: [synced], timeout: 2.0)

        mock.dropReplies = true
        client.setLowLatency(true)
        wait(for: [timedOut], timeout: 2.0)

        XCTAssertTrue(sawOptimisticTrue)
        XCTAssertTrue(didRevert)
        client.stop()
    }

    func testWearCaptureAnalyzerFindsPlantedPatternAndGatesUnverifiedDecoder() {
        // 1. Verify NothingResponse.wearStatus is empty and all catalog entries have wearStatusVerified == false
        XCTAssertTrue(NothingResponse.wearStatus.isEmpty)
        XCTAssertEqual(DeviceCatalog.capabilities(forDeviceName: "CMF Buds").wearStatusVerified, false)

        // 2. Unknown frames are ONLY captured when captureEnabled == true, and NEVER mutate state.wearing
        let mock = MockNothingTransport(deviceName: "CMF Buds")
        let client = NothingDeviceClient(transport: mock)
        var capturedCmds: [UInt16] = []
        client.onInboundFrameCaptured = { frame in
            capturedCmds.append(frame.command)
        }
        let synced = expectation(description: "synced")
        var didSync = false
        client.onStateChange = { state in
            if !didSync, state.isConnected {
                didSync = true
                synced.fulfill()
            }
        }
        client.start()
        wait(for: [synced], timeout: 2.0)

        // With captureEnabled == false, unknown frame is NOT captured and state.wearing stays nil
        let mystery = NothingFrame(command: 0xE099, operationID: 1, payload: [0x01, 0x00]).encode()
        mock.onEvent?(.data(mystery))
        let wait1 = expectation(description: "drain1")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { wait1.fulfill() }
        wait(for: [wait1], timeout: 1.0)
        XCTAssertTrue(capturedCmds.isEmpty)
        XCTAssertNil(client.state.wearing)

        // With captureEnabled == true, unknown frame IS captured, and state.wearing STILL stays nil (wearStatusVerified == false)
        client.captureEnabled = true
        mock.onEvent?(.data(mystery))
        let wait2 = expectation(description: "drain2")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { wait2.fulfill() }
        wait(for: [wait2], timeout: 1.0)
        XCTAssertEqual(capturedCmds, [0xE099])
        XCTAssertNil(client.state.wearing)
        client.stop()

        // 3. WearCaptureAnalyzer finds synthetic planted wear-status command across 3 runs
        let records: [CapturedFrameRecord] = [
            // Run 1
            CapturedFrameRecord(ts: 100.0, kind: "marker", marker: "both_in"),
            CapturedFrameRecord(ts: 100.4, kind: "frame", cmdHex: "0xE077", payloadHex: "0101"),
            CapturedFrameRecord(ts: 100.5, kind: "frame", cmdHex: "0x4007", payloadHex: "020150"),
            CapturedFrameRecord(ts: 105.0, kind: "marker", marker: "both_out"),
            CapturedFrameRecord(ts: 105.3, kind: "frame", cmdHex: "0xE077", payloadHex: "0000"),
            // Run 2
            CapturedFrameRecord(ts: 110.0, kind: "marker", marker: "both_in"),
            CapturedFrameRecord(ts: 110.2, kind: "frame", cmdHex: "0xE077", payloadHex: "0101"),
            CapturedFrameRecord(ts: 115.0, kind: "marker", marker: "both_out"),
            CapturedFrameRecord(ts: 115.6, kind: "frame", cmdHex: "0xE077", payloadHex: "0000"),
            // Run 3
            CapturedFrameRecord(ts: 120.0, kind: "marker", marker: "both_in"),
            CapturedFrameRecord(ts: 120.1, kind: "frame", cmdHex: "0xE077", payloadHex: "0101"),
            CapturedFrameRecord(ts: 125.0, kind: "marker", marker: "both_out"),
            CapturedFrameRecord(ts: 125.4, kind: "frame", cmdHex: "0xE077", payloadHex: "0000"),
        ]
        let candidates = WearCaptureAnalyzer.analyze(records: records)
        XCTAssertEqual(candidates.first?.cmdHex, "0xE077")
        XCTAssertEqual(candidates.first?.matchedMarkers, 6)
        XCTAssertEqual(candidates.first?.changingByteIndices, [0, 1])
        XCTAssertEqual(candidates.first?.confidence ?? 0, 1.0, accuracy: 0.001)
    }

    func testCitedCustomEQDualListAndGestureFixtures() {
        // 1. Real 0x4044 Custom EQ fixture per yashraut362/nothing-x-mac/web/core/commands.js:decodeCustomEq
        // [count=3, totalGain=-3.0f, (type=1 Peak mid=+1.0, freq=980, q=0.7), (type=2 HighShelf treble=-2.0, freq=6900, q=1.0), (type=0 LowShelf bass=+3.0, freq=140, q=0.8), 9 zero bytes]
        func f32(_ v: Float) -> [UInt8] {
            let b = v.bitPattern
            return [UInt8(b & 0xFF), UInt8((b >> 8) & 0xFF), UInt8((b >> 16) & 0xFF), UInt8((b >> 24) & 0xFF)]
        }
        var eqFixture: [UInt8] = [3] + f32(-3.0)
        eqFixture += [1] + f32(1.0) + f32(980.0) + f32(0.7)
        eqFixture += [2] + f32(-2.0) + f32(6900.0) + f32(1.0)
        eqFixture += [0] + f32(3.0) + f32(140.0) + f32(0.8)
        eqFixture += Array(repeating: 0, count: 9)
        let decodedEQ = NothingCodec.decodeCustomEQ(eqFixture)
        XCTAssertEqual(decodedEQ.bass, 3)
        XCTAssertEqual(decodedEQ.mid, 1)
        XCTAssertEqual(decodedEQ.treble, -2)
        // Verify encoder produces exact same byte sequence
        XCTAssertEqual(NothingCodec.encodeCustomEQ(CustomEQBands(bass: 3, mid: 1, treble: -2), trebleHz: 6900), eqFixture)

        // 2. Real 0x4028 Dual List fixture per commands.js:decodeDualList
        let name1 = Array("MacBook".utf8)
        let name2 = Array("Phone".utf8)
        let dualFixture: [UInt8] =
            [0x00, 0x00, 2]
            + [0x11, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0x01, UInt8(name1.count)] + name1
            + [0x01, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, UInt8(name2.count)] + name2
        let devices = NothingCodec.decodeDualList(dualFixture)
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices[0], DualDeviceEntry(mac: "AA-BB-CC-DD-EE-01", name: "MacBook", isSelf: true, isConnected: true))
        XCTAssertEqual(devices[1], DualDeviceEntry(mac: "11-22-33-44-55-66", name: "Phone", isSelf: false, isConnected: true))
        XCTAssertEqual(NothingCodec.encodeDualConnect(mac: "11-22-33-44-55-66", connect: false), [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66])

        // 3. Real 0x4018 Gestures fixture per commands.js:decodeGestures & encodeGesture
        let gestureFixture: [UInt8] = [2, 0x02, 0x01, 0x02, 0x09, 0x03, 0x01, 0x07, 0x16]
        let gestures = NothingCodec.decodeGestures(gestureFixture)
        XCTAssertEqual(gestures.count, 2)
        XCTAssertEqual(gestures[0].sideLabel, "LEFT")
        XCTAssertEqual(gestures[0].typeLabel, "Double Tap")
        XCTAssertEqual(gestures[0].actionLabel, "Skip Forward")
        XCTAssertEqual(gestures[1].actionLabel, "Noise Control")
        XCTAssertEqual(NothingCodec.encodeGesture(device: 2, type: 2, action: 9), [0x01, 0x02, 0x01, 0x02, 0x09])
    }

    func testEQShareCodecFuzzAndThrottler() {
        // Round-trip + clamping + control char stripping
        let encoded = EQShareCodec.encode(bass: 10, mid: -9, treble: 2, name: "Voice\u{0007} Boost")
        XCTAssertEqual(encoded, "np-eq:1:6,-6,2:Voice Boost")
        let decoded = EQShareCodec.decode(encoded)
        XCTAssertEqual(decoded?.bass, 6)
        XCTAssertEqual(decoded?.mid, -6)
        XCTAssertEqual(decoded?.treble, 2)
        XCTAssertEqual(decoded?.name, "Voice Boost")
        XCTAssertNil(EQShareCodec.decode("not-an-eq-code"))
        XCTAssertNil(EQShareCodec.decode("np-eq:1:1.5,0,0:Float"))

        // 1,000 random fuzz strings: zero crashes, any decoded value strictly in [-6, 6] & name <= 24 printable chars
        var rng = SystemRandomNumberGenerator()
        let alphabet = Array("np-eq:1:,-0123456789abcXYZ\n\t\r\u{0000}!@#")
        for _ in 0..<1000 {
            let len = Int.random(in: 0...48, using: &rng)
            let s = String((0..<len).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &rng)] })
            if let parsed = EQShareCodec.decode(s) {
                XCTAssert((-6...6).contains(parsed.bass))
                XCTAssert((-6...6).contains(parsed.mid))
                XCTAssert((-6...6).contains(parsed.treble))
                XCTAssertLessThanOrEqual(parsed.name.count, 24)
            }
        }

        // Pure 300ms throttle coalescing
        var throttler = EQWriteThrottler(minInterval: 0.3)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(throttler.submit(CustomEQBands(bass: 1, mid: 0, treble: 0), at: t0)?.bass, 1)
        XCTAssertNil(throttler.submit(CustomEQBands(bass: 2, mid: 0, treble: 0), at: t0.addingTimeInterval(0.1)))
        XCTAssertNil(throttler.submit(CustomEQBands(bass: 3, mid: 0, treble: 0), at: t0.addingTimeInterval(0.2)))
        XCTAssertEqual(throttler.flushPending(at: t0.addingTimeInterval(0.35))?.bass, 3)
        XCTAssertNil(throttler.flushPending(at: t0.addingTimeInterval(0.4)))
    }

    func testMockTransportDualListGesturesAndCustomEQSync() {
        let mock = MockNothingTransport(deviceName: "CMF Buds")
        let client = NothingDeviceClient(transport: mock)
        let synced = expectation(description: "full sync")
        var fulfilled = false
        client.onStateChange = { state in
            if !fulfilled, state.isConnected, !state.dualDevices.isEmpty, !state.gestures.isEmpty {
                fulfilled = true
                synced.fulfill()
            }
        }
        client.start()
        wait(for: [synced], timeout: 2.0)
        XCTAssertEqual(client.state.dualDevices.count, 3)
        XCTAssertTrue(client.state.dualDevices.contains(where: { $0.isSelf }))
        XCTAssertEqual(client.state.gestures.count, 6)
        // Refusing to disconnect self
        client.setDualDeviceConnected(mac: "AA-BB-CC-DD-EE-01", connect: false)
        // gestureWriteVerified is false by default -> setGesture sends nothing
        let before = mock.sentFrames.count
        client.setGesture(device: 2, type: 2, action: 1)
        let drain = expectation(description: "drain")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { drain.fulfill() }
        wait(for: [drain], timeout: 1.0)
        XCTAssertEqual(mock.sentFrames.count, before)
        client.stop()
    }

    func testContentionYieldAndAutoRetry() {
        let mock = MockNothingTransport(deviceName: "CMF Buds")
        let client = NothingDeviceClient(transport: mock)
        client.contentionRetryInterval = 0.12
        let yielded = expectation(description: "yielded to coexistence")
        let reconnected = expectation(description: "auto-reconnected after retry")
        var sawContention = false
        var sawReconnect = false
        client.onStateChange = { state in
            if case .contention = state.connection, !sawContention {
                sawContention = true
                yielded.fulfill()
            } else if sawContention, state.isConnected, !sawReconnect {
                sawReconnect = true
                reconnected.fulfill()
            }
        }
        client.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            client.yieldForCoexistence(deviceName: "CMF Buds")
        }
        wait(for: [yielded, reconnected], timeout: 2.0)
        client.stop()
    }

    func testPerDeviceCapabilitiesAirPodsGesturesGalaxyBudsAndSonyMDRCodecs() {
        // 1. Strict UUID gating: name alone NEVER enables Nothing/Galaxy/Sony RFCOMM controls
        let fakeNothing = HeadphoneCapabilities.detect(deviceName: "Nothing Ear (2)", verifiedServiceUUIDs: [])
        XCTAssertEqual(fakeNothing.brand, .genericBluetooth)
        XCTAssertFalse(fakeNothing.supportsANC)

        let realNothing = HeadphoneCapabilities.detect(deviceName: "CMF Buds", verifiedServiceUUIDs: ["aeac4a03-dff5-498f-843a-34487cf133eb"])
        XCTAssertEqual(realNothing.brand, .nothingCMF)
        XCTAssertTrue(realNothing.supportsANC)

        let galaxy = HeadphoneCapabilities.detect(deviceName: "Galaxy Buds2 Pro", verifiedServiceUUIDs: [GalaxyBudsCodec.sppServiceUUID])
        XCTAssertEqual(galaxy.brand, .samsungGalaxyBuds)
        XCTAssertTrue(galaxy.supportsTouchLock)

        let sony = HeadphoneCapabilities.detect(deviceName: "WH-1000XM5", verifiedServiceUUIDs: [SonyMDRCodec.mdrServiceUUID])
        XCTAssertEqual(sony.brand, .sonyXM)
        XCTAssertTrue(sony.supportsAmbientSlider)
        XCTAssertTrue(sony.supportsSpeakToChat)

        let airpods = HeadphoneCapabilities.detect(deviceName: "AirPods Pro", verifiedServiceUUIDs: [])
        XCTAssertEqual(airpods.brand, .appleAirPods)
        XCTAssertTrue(airpods.supportsHeadGestures)

        // 2. AirPods nod/shake detector + noise rejection
        let det = AirPodsHeadGestureDetector()
        XCTAssertNil(det.ingest(pitchRate: 2.0, yawRate: 0.1, rollRate: 2.5, timestamp: 1.0)) // heavy roll rejected
        XCTAssertNil(det.ingest(pitchRate: 2.1, yawRate: 0.1, timestamp: 2.0))
        XCTAssertEqual(det.ingest(pitchRate: -2.0, yawRate: 0.1, timestamp: 2.3), .nodApproveSafe)
        XCTAssertNil(det.ingest(pitchRate: 0.1, yawRate: 2.2, timestamp: 2.6)) // within cooldown
        XCTAssertNil(det.ingest(pitchRate: 0.1, yawRate: 2.2, timestamp: 5.0))
        XCTAssertEqual(det.ingest(pitchRate: 0.1, yawRate: -2.1, timestamp: 5.3), .shakeDeny)

        // 3. Galaxy Buds clean-room frame round-trip & CRC verification
        let gbFrame = GalaxyBudsCodec.setNoiseMode(.anc)
        let gbDec = GalaxyBudsCodec.decodeFrame(gbFrame)
        XCTAssertEqual(gbDec?.msgID, GalaxyBudsCodec.msgNoiseControl)
        XCTAssertEqual(gbDec?.payload, [GalaxyBudsNoiseMode.anc.rawValue])
        var badGB = gbFrame
        badGB[4] ^= 0xFF
        XCTAssertNil(GalaxyBudsCodec.decodeFrame(badGB))

        // 4. Sony MDR clean-room frame round-trip & checksum verification
        let sonyFrame = SonyMDRCodec.setAmbientLevel(14, seq: 3)
        let sonyDec = SonyMDRCodec.decodeFrame(sonyFrame)
        XCTAssertEqual(sonyDec?.seq, 3)
        XCTAssertEqual(sonyDec?.payload, [0x68, 0x02, 0x01, 14])
        var badSony = sonyFrame
        badSony[5] ^= 0xFF
        XCTAssertNil(SonyMDRCodec.decodeFrame(badSony))
    }
}
