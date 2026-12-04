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
}
