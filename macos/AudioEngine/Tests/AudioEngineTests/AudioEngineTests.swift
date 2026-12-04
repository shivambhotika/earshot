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
}
