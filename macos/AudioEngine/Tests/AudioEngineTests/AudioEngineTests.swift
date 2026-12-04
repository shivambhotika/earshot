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
}
