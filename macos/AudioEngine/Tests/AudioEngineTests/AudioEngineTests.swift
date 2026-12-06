import XCTest
@testable import AudioEngine

final class AudioEngineTests: XCTestCase {
    func testBatchedCompletionFormatting() {
        XCTAssertEqual(LocalTTSEngine.formatBatchedCompletions([]), "")
        XCTAssertEqual(LocalTTSEngine.formatBatchedCompletions(["Claude in api"]), "Claude in api finished.")
        XCTAssertEqual(LocalTTSEngine.formatBatchedCompletions(["Claude in api", "Codex in web", "MCP in tests"]), "3 agents finished.")
    }

    func testVoiceIntentParser() {
        XCTAssertEqual(VoiceIntentParser.parse("status"), .status)
        XCTAssertEqual(VoiceIntentParser.parse("Approve"), .approve)
        XCTAssertEqual(VoiceIntentParser.parse("Deny"), .deny)
        XCTAssertEqual(VoiceIntentParser.parse("approve all safe"), .approveAllSafe)
        XCTAssertEqual(
            VoiceIntentParser.parse("Tell Claude to use Postgres instead of SQLite"),
            .steer(agentHint: "Claude", instruction: "use Postgres instead of SQLite")
        )
    }

    func testPinchWindowTimeoutReleasesCleanly() {
        let controller = PinchApprovalController()
        let exp = expectation(description: "Pinch window timed out")
        controller.onAction = { action in
            if case .timedOut(let id) = action, id == "req-42" {
                exp.fulfill()
            }
        }
        controller.beginWindow(for: "req-42", duration: 0.12)
        wait(for: [exp], timeout: 1.5)
        XCTAssertNil(controller.activeApprovalID)
    }

    func testMusicPlayingBlocksEarbudApprovalWindow() {
        XCTAssertFalse(PinchApprovalController.shouldOpenWindow(
            isMediaPlaying: true,
            allowsGesture: true,
            audioModeAllows: true,
            canPlayAudio: true
        ))
        XCTAssertTrue(PinchApprovalController.shouldOpenWindow(
            isMediaPlaying: false,
            allowsGesture: true,
            audioModeAllows: true,
            canPlayAudio: true
        ))
    }

    func testSingleTapDoesNotApproveAndDoubleTapWithUndoWorks() {
        let controller = PinchApprovalController()
        controller.doubleConfirmWindow = 0.5
        controller.undoWindow = 0.15

        let firstTapExp = expectation(description: "First tap requires confirmation")
        let pendingUndoExp = expectation(description: "Second tap enters undo window")
        let undoneExp = expectation(description: "Deny inside undo cancels approval")
        var didApprove = false

        controller.onAction = { action in
            switch action {
            case .approveFirstTap: firstTapExp.fulfill()
            case .approvePendingUndo: pendingUndoExp.fulfill()
            case .approveUndone: undoneExp.fulfill()
            case .approve: didApprove = true
            default: break
            }
        }

        controller.beginWindow(for: "req-99", duration: 5.0)
        controller.simulateAVRCP(.nextTrack)
        wait(for: [firstTapExp], timeout: 1.0)
        XCTAssertFalse(didApprove)

        // Second approve tap enters undo window; immediate deny cancels it!
        controller.simulateAVRCP(.nextTrack)
        wait(for: [pendingUndoExp], timeout: 1.0)
        controller.simulateAVRCP(.previousTrack)
        wait(for: [undoneExp], timeout: 1.0)
        XCTAssertFalse(didApprove)
        controller.cancelWindow()
    }

    func testCallDetectorIgnoresDictationApps() {
        // Wispr Flow / dictation running with mic active -> NOT a call
        XCTAssertFalse(CallDetector.evaluateIsInCall(
            micRunning: true,
            runningBundleIDs: ["com.electron.wispr-flow", "com.apple.Terminal"],
            runningAppNames: ["Wispr Flow", "Terminal"],
            isBluetoothInputActive: false
        ))

        // Zoom running with mic active -> IS a call
        XCTAssertTrue(CallDetector.evaluateIsInCall(
            micRunning: true,
            runningBundleIDs: ["us.zoom.xos"],
            runningAppNames: ["zoom.us"],
            isBluetoothInputActive: false
        ))

        // Bluetooth HFP active -> IS a call
        XCTAssertTrue(CallDetector.evaluateIsInCall(
            micRunning: true,
            runningBundleIDs: [],
            runningAppNames: [],
            isBluetoothInputActive: true
        ))
    }

    func testPickNowPlayingPriority() {
        let spPaused = MediaSourceSnapshot(source: "Spotify", title: "Track A", isPlaying: false)
        let spPlaying = MediaSourceSnapshot(source: "Spotify", title: "Track A", isPlaying: true)
        let amPlaying = MediaSourceSnapshot(source: "Music", title: "Track B", isPlaying: true)
        let ytPaused = MediaSourceSnapshot(source: "Chrome", title: "Video", isPlaying: false)
        let ytPlaying = MediaSourceSnapshot(source: "Chrome", title: "Video", isPlaying: true)

        // Playing browser beats paused Spotify
        XCTAssertEqual(
            pickNowPlaying(spotify: spPaused, music: nil, browsers: [ytPlaying], isPlaying: \.isPlaying),
            ytPlaying
        )
        // Playing Spotify beats playing Apple Music and browser
        XCTAssertEqual(
            pickNowPlaying(spotify: spPlaying, music: amPlaying, browsers: [ytPlaying], isPlaying: \.isPlaying),
            spPlaying
        )
        // Paused Spotify beats paused browser
        XCTAssertEqual(
            pickNowPlaying(spotify: spPaused, music: nil, browsers: [ytPaused], isPlaying: \.isPlaying),
            spPaused
        )
        // Paused browser returned when nothing else exists
        XCTAssertEqual(
            pickNowPlaying(spotify: nil, music: nil, browsers: [ytPaused], isPlaying: \.isPlaying),
            ytPaused
        )
        // Nil when nothing exists
        XCTAssertNil(
            pickNowPlaying(spotify: nil as MediaSourceSnapshot?, music: nil, browsers: [], isPlaying: \.isPlaying)
        )
    }

    func testBatteryAlertTrackerThresholdAndRearm() {
        var tracker = BatteryAlertTracker()
        // Charging at 10% -> no warning
        XCTAssertTrue(tracker.evaluate(
            left: .init(level: 10, isCharging: true),
            right: .init(level: 80, isCharging: false),
            caseUnit: nil
        ).isEmpty)

        // Not charging at 12% -> warns once
        let first = tracker.evaluate(
            left: .init(level: 12, isCharging: false),
            right: .init(level: 80, isCharging: false),
            caseUnit: nil
        )
        XCTAssertEqual(first, ["Left bud at 12 percent."])

        // Still low (11%) -> does not spam
        XCTAssertTrue(tracker.evaluate(
            left: .init(level: 11, isCharging: false),
            right: .init(level: 80, isCharging: false),
            caseUnit: nil
        ).isEmpty)

        // Charges to 25% (<= 30%) -> still armed=false
        _ = tracker.evaluate(left: .init(level: 25, isCharging: true), right: nil, caseUnit: nil)
        XCTAssertTrue(tracker.evaluate(left: .init(level: 14, isCharging: false), right: nil, caseUnit: nil).isEmpty)

        // Charges above 30% -> re-arms!
        _ = tracker.evaluate(left: .init(level: 35, isCharging: true), right: nil, caseUnit: nil)
        let second = tracker.evaluate(left: .init(level: 15, isCharging: false), right: nil, caseUnit: nil)
        XCTAssertEqual(second, ["Left bud at 15 percent."])
    }

    func testDurationFormatterNaturalAndThreshold() {
        XCTAssertNil(DurationFormatter.formatNatural(45))
        XCTAssertNil(DurationFormatter.formatCompletionSpeech(agentName: "Claude", repoName: "nothing-pilot", durationSeconds: 59))
        XCTAssertEqual(DurationFormatter.formatNatural(65), "about a minute")
        XCTAssertEqual(DurationFormatter.formatNatural(240), "4 minutes")
        XCTAssertEqual(DurationFormatter.formatNatural(4200), "1 hour 10 minutes")
        XCTAssertEqual(
            DurationFormatter.formatCompletionSpeech(agentName: "Claude", repoName: "nothing-pilot", durationSeconds: 240),
            "Claude finished in nothing-pilot after 4 minutes."
        )
    }

    func testMeetingPolicyRulesAndEdgeCases() {
        let base = Date(timeIntervalSince1970: 1_765_000_000)
        let cfg = MeetingPolicyConfig(enabled: true, ignoreAllDay: true, ignoreDeclined: true, treatFreeAsNotMeeting: true)

        // 1. Call with no calendar event -> inMeeting("Active call")
        XCTAssertEqual(
            MeetingPolicy.evaluate(now: base, events: [], isInCall: true, hasRunningAgents: true, pendingCount: 0, completedDuringMeeting: 0, config: cfg),
            .inMeeting(title: "Active call")
        )

        // 2. All-day, declined, and free events are ignored
        let ignoredEvents = [
            CalendarEventSnapshot(id: "allday", title: "Holiday", startDate: base.addingTimeInterval(-3600), endDate: base.addingTimeInterval(3600), isAllDay: true),
            CalendarEventSnapshot(id: "declined", title: "Skipped", startDate: base.addingTimeInterval(-600), endDate: base.addingTimeInterval(600), isDeclined: true),
            CalendarEventSnapshot(id: "free", title: "Focus Block", startDate: base.addingTimeInterval(-600), endDate: base.addingTimeInterval(600), isFree: true),
        ]
        XCTAssertEqual(
            MeetingPolicy.evaluate(now: base, events: ignoredEvents, isInCall: false, hasRunningAgents: true, pendingCount: 0, completedDuringMeeting: 0, config: cfg),
            .free
        )

        // 3. Pre-meeting warning (<= 5 min, agents running)
        let upcoming = CalendarEventSnapshot(id: "standup", title: "Standup", startDate: base.addingTimeInterval(240), endDate: base.addingTimeInterval(1800))
        XCTAssertEqual(
            MeetingPolicy.evaluate(now: base, events: [upcoming], isInCall: false, hasRunningAgents: true, pendingCount: 0, completedDuringMeeting: 0, config: cfg),
            .preMeetingWarning(title: "Standup", minutesUntil: 4)
        )

        // 4. Overlapping / back-to-back events
        let m1 = CalendarEventSnapshot(id: "m1", title: "Design", startDate: base.addingTimeInterval(-600), endDate: base.addingTimeInterval(600))
        let m2 = CalendarEventSnapshot(id: "m2", title: "Eng Sync", startDate: base.addingTimeInterval(660), endDate: base.addingTimeInterval(2400))
        XCTAssertEqual(
            MeetingPolicy.evaluate(now: base, events: [m1, m2], isInCall: false, hasRunningAgents: true, pendingCount: 0, completedDuringMeeting: 0, config: cfg),
            .backToBack(currentTitle: "Design", nextTitle: "Eng Sync")
        )

        // 5. Post-meeting recap (ended 60s ago with completed work)
        let ended = CalendarEventSnapshot(id: "ended", title: "Retro", startDate: base.addingTimeInterval(-3660), endDate: base.addingTimeInterval(-60))
        XCTAssertEqual(
            MeetingPolicy.evaluate(now: base, events: [ended], isInCall: false, hasRunningAgents: false, pendingCount: 1, completedDuringMeeting: 2, config: cfg),
            .postMeetingRecap(completedCount: 2, pendingCount: 1)
        )

        // 6. Midnight rollover event (23:45 -> 00:30 next day)
        let midnightEv = CalendarEventSnapshot(id: "late", title: "Late Deploy", startDate: base.addingTimeInterval(-900), endDate: base.addingTimeInterval(1800))
        XCTAssertEqual(
            MeetingPolicy.evaluate(now: base, events: [midnightEv], isInCall: false, hasRunningAgents: false, pendingCount: 0, completedDuringMeeting: 0, config: cfg),
            .inMeeting(title: "Late Deploy")
        )
    }

    func testAutoANCPolicyPriorityOverrideRateLimitAndRestore() {
        var policy = AutoANCPolicy(minWriteInterval: 30)
        let cfg = AutoANCConfig(enabled: true, focusMode: .ancHigh, longRunMode: .ancHigh, meetingMode: .transparency)
        let t0 = Date(timeIntervalSince1970: 2000)

        // 1. Disabled config -> nil
        var offCfg = cfg; offCfg.enabled = false
        XCTAssertNil(policy.evaluate(config: offCfg, activeTriggers: [.focus], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .off, isSpeakingOrRecording: false, now: t0))

        // 2. Focus starts (from OFF) -> ANC HIGH
        policy = AutoANCPolicy(minWriteInterval: 30)
        let a1 = policy.evaluate(config: cfg, activeTriggers: [.focus], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .off, isSpeakingOrRecording: false, now: t0)
        XCTAssertEqual(a1, AutoANCAction(mode: .ancHigh, chipText: "ANC HIGH · FOCUS", isRestore: false))

        // 3. Meeting overlaps 10s later -> rate-limited & deferred until 30s passes
        XCTAssertNil(policy.evaluate(config: cfg, activeTriggers: [.focus, .meeting], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .ancHigh, isSpeakingOrRecording: false, now: t0.addingTimeInterval(10)))
        // At 31s, deferred meeting (higher priority than focus) fires TRANSPARENCY
        let a2 = policy.evaluate(config: cfg, activeTriggers: [.focus, .meeting], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .ancHigh, isSpeakingOrRecording: false, now: t0.addingTimeInterval(31))
        XCTAssertEqual(a2, AutoANCAction(mode: .transparency, chipText: "TRANSPARENCY · MEETING", isRestore: false))

        // 4. All triggers end at t0+70 -> restores exact original mode (.off)
        let a3 = policy.evaluate(config: cfg, activeTriggers: [], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .transparency, isSpeakingOrRecording: false, now: t0.addingTimeInterval(70))
        XCTAssertEqual(a3, AutoANCAction(mode: .off, chipText: "OFF · RESTORED", isRestore: true))

        // 5. User override mid-trigger -> auto stops for that trigger and does NOT override user
        let t1 = t0.addingTimeInterval(120)
        _ = policy.evaluate(config: cfg, activeTriggers: [.focus], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .off, isSpeakingOrRecording: false, now: t1)
        policy.noteExternalUserChange()
        XCTAssertNil(policy.evaluate(config: cfg, activeTriggers: [.focus], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .transparency, isSpeakingOrRecording: false, now: t1.addingTimeInterval(40)))

        // 6. Defer while TTS is speaking
        var p2 = AutoANCPolicy(minWriteInterval: 30)
        XCTAssertNil(p2.evaluate(config: cfg, activeTriggers: [.longRun], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .off, isSpeakingOrRecording: true, now: t0))
        let afterTTS = p2.evaluate(config: cfg, activeTriggers: [.longRun], budsConnected: true, supportsANC: true, supportsTransparency: true, currentMode: .off, isSpeakingOrRecording: false, now: t0.addingTimeInterval(5))
        XCTAssertEqual(afterTTS?.mode, .ancHigh)
    }

    func testVoiceNoteRouterNeverApprovesAndStorePersists0600() {
        // Even if the note literally says "approve", "yes", or "go ahead", it is NEVER an approval!
        for phrase in ["approve", "yes", "go ahead"] {
            XCTAssertEqual(VoiceNoteRouter.route(transcript: phrase, sendToAgentEnabled: false), .saveOnly(phrase))
            XCTAssertEqual(VoiceNoteRouter.route(transcript: phrase, sendToAgentEnabled: true), .saveAndSteer(phrase))
        }
        XCTAssertNil(VoiceNoteRouter.route(transcript: "   ", sendToAgentEnabled: true))

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("np-notes-\(UUID().uuidString)")
        let store = VoiceNoteStore(notesDirectory: tmp)
        let url = store.append(text: "Check retry backoff in Bridge")
        XCTAssertNotNil(url)
        let content = store.readToday()
        XCTAssertTrue(content.contains("Check retry backoff in Bridge"))
        try? FileManager.default.removeItem(at: tmp)
    }

    func testTesterFixesMicLockDoneSoundShoulderTapAndKokoroDiscovery() {
        // Tester #1: MicLockPolicy
        let budsMAC = "AA:BB:CC:DD:EE:FF"
        XCTAssertTrue(MicLockPolicy.shouldSwitchToMacMic(
            isEnabled: true, connectedNothingBudsAddress: budsMAC, currentInputAddress: "aa-bb-cc-dd-ee-ff",
            secondsSinceBudsConnected: 2.0, budsInputRunningSomewhere: false, isCallActive: false, userUndidThisConnection: false
        ))
        XCTAssertFalse(MicLockPolicy.shouldSwitchToMacMic(
            isEnabled: false, connectedNothingBudsAddress: budsMAC, currentInputAddress: budsMAC,
            secondsSinceBudsConnected: 1.0, budsInputRunningSomewhere: false, isCallActive: false, userUndidThisConnection: false
        ))
        XCTAssertFalse(MicLockPolicy.shouldSwitchToMacMic(
            isEnabled: true, connectedNothingBudsAddress: budsMAC, currentInputAddress: budsMAC,
            secondsSinceBudsConnected: 30.0, budsInputRunningSomewhere: false, isCallActive: false, userUndidThisConnection: false
        ))
        XCTAssertFalse(MicLockPolicy.shouldSwitchToMacMic(
            isEnabled: true, connectedNothingBudsAddress: budsMAC, currentInputAddress: budsMAC,
            secondsSinceBudsConnected: 1.0, budsInputRunningSomewhere: true, isCallActive: false, userUndidThisConnection: false
        ))
        XCTAssertFalse(MicLockPolicy.shouldSwitchToMacMic(
            isEnabled: true, connectedNothingBudsAddress: budsMAC, currentInputAddress: budsMAC,
            secondsSinceBudsConnected: 1.0, budsInputRunningSomewhere: false, isCallActive: true, userUndidThisConnection: false
        ))
        XCTAssertFalse(MicLockPolicy.shouldSwitchToMacMic(
            isEnabled: true, connectedNothingBudsAddress: budsMAC, currentInputAddress: "11:22:33:44:55:66",
            secondsSinceBudsConnected: 1.0, budsInputRunningSomewhere: false, isCallActive: false, userUndidThisConnection: false
        ))
        XCTAssertFalse(MicLockPolicy.shouldSwitchToMacMic(
            isEnabled: true, connectedNothingBudsAddress: budsMAC, currentInputAddress: budsMAC,
            secondsSinceBudsConnected: 1.0, budsInputRunningSomewhere: false, isCallActive: false, userUndidThisConnection: true
        ))

        // Tester #4: DoneSoundPolicy
        let donePolicy = DoneSoundPolicy()
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(donePolicy.evaluate(mode: .longTasksOnly, sessionID: "s1", turnDurationSeconds: 12, frontmostAppOwnsSession: false, now: t0).shouldPlaySound)
        XCTAssertTrue(donePolicy.evaluate(mode: .longTasksOnly, sessionID: "s1", turnDurationSeconds: 75, frontmostAppOwnsSession: false, now: t0).shouldPlaySound)
        let c2 = donePolicy.evaluate(mode: .everyTurn, sessionID: "s2", turnDurationSeconds: 5, frontmostAppOwnsSession: false, now: t0.addingTimeInterval(10))
        XCTAssertFalse(c2.shouldPlaySound)
        XCTAssertEqual(c2.coalescedCount, 2)
        donePolicy.toggleMute(sessionID: "s3")
        XCTAssertFalse(donePolicy.evaluate(mode: .everyTurn, sessionID: "s3", turnDurationSeconds: 120, frontmostAppOwnsSession: false, now: t0.addingTimeInterval(60)).shouldPlaySound)
        XCTAssertFalse(donePolicy.evaluate(mode: .everyTurn, sessionID: "s1", turnDurationSeconds: 120, frontmostAppOwnsSession: true, now: t0.addingTimeInterval(60)).shouldPlaySound)

        // Tester #5: ShoulderTapPolicy
        XCTAssertFalse(ShoulderTapPolicy.shouldPulse(isEnabled: false, isHighRisk: true, isCallActive: false, isMeetingQuiet: false, currentModeIsANC: true, lastPulseAt: nil, now: t0))
        XCTAssertFalse(ShoulderTapPolicy.shouldPulse(isEnabled: true, isHighRisk: false, isCallActive: false, isMeetingQuiet: false, currentModeIsANC: true, lastPulseAt: nil, now: t0))
        XCTAssertFalse(ShoulderTapPolicy.shouldPulse(isEnabled: true, isHighRisk: true, isCallActive: false, isMeetingQuiet: false, currentModeIsANC: false, lastPulseAt: nil, now: t0))
        XCTAssertTrue(ShoulderTapPolicy.shouldPulse(isEnabled: true, isHighRisk: true, isCallActive: false, isMeetingQuiet: false, currentModeIsANC: true, lastPulseAt: nil, now: t0))
        XCTAssertFalse(ShoulderTapPolicy.shouldPulse(isEnabled: true, isHighRisk: true, isCallActive: false, isMeetingQuiet: false, currentModeIsANC: true, lastPulseAt: t0, now: t0.addingTimeInterval(60)))
        XCTAssertTrue(ShoulderTapPolicy.shouldPulse(isEnabled: true, isHighRisk: true, isCallActive: false, isMeetingQuiet: false, currentModeIsANC: true, lastPulseAt: t0, now: t0.addingTimeInterval(125)))

        // Tester #6: KokoroDiscovery
        let uvFound = KokoroDiscovery.findUV(homeDir: "/Users/test", fileExists: { $0 == "/Users/test/.local/bin/uv" })
        XCTAssertEqual(uvFound, "/Users/test/.local/bin/uv")
        XCTAssertEqual(KokoroDiscovery.evaluateStatus(uvPath: nil, venvPythonExists: false, modelDir: "/m", modelFilesExist: false), .uvNotFound)
        XCTAssertEqual(KokoroDiscovery.evaluateStatus(uvPath: "/uv", venvPythonExists: false, modelDir: "/m", modelFilesExist: false), .modelMissing("/m"))
        XCTAssertEqual(KokoroDiscovery.evaluateStatus(uvPath: "/uv", venvPythonExists: false, modelDir: "/m", modelFilesExist: true), .runtimeNotSetUp)
        XCTAssertEqual(KokoroDiscovery.evaluateStatus(uvPath: nil, venvPythonExists: true, modelDir: "/m", modelFilesExist: true), .ready)
    }

    func testCoreMLVoiceManagerSHA256AndAppleBuiltInVoice() throws {
        let builtIn = CoreMLVoiceManager.bestAppleBuiltInVoice()
        XCTAssertFalse(builtIn.name.isEmpty)
        XCTAssertTrue(builtIn.qualityLabel.contains("0 MB"))

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-voice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        XCTAssertEqual(CoreMLVoiceManager.status(packID: "test-pack", in: tmp), .coreMLNotInstalled)
        let sample = tmp.appendingPathComponent("pack.bin")
        try Data("earshot-coreml-voice".utf8).write(to: sample)
        XCTAssertFalse(CoreMLVoiceManager.verifyVoicePack(at: sample, expectedSHA256: "0000"))

        let modelDir = tmp.appendingPathComponent("test-pack.mlmodelc")
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        if case .coreMLReady(let id, _) = CoreMLVoiceManager.status(packID: "test-pack", in: tmp) {
            XCTAssertEqual(id, "test-pack")
        } else {
            XCTFail("Expected .coreMLReady")
        }
        CoreMLVoiceManager.removeInstalledPack(packID: "test-pack", in: tmp)
        XCTAssertEqual(CoreMLVoiceManager.status(packID: "test-pack", in: tmp), .coreMLNotInstalled)
    }
}
