import XCTest
@testable import PilotCLILib

final class PilotCLITests: XCTestCase {
    func testArgumentParsingAllCommands() {
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "status"]), .status)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "mute"]), .mute(true))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "unmute"]), .mute(false))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "snooze"]), .snooze(minutes: 30))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "snooze", "15"]), .snooze(minutes: 15))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "approve-safe"]), .approveSafe)
        XCTAssertEqual(
            PilotCLIParser.parse(["pilot", "run", "--name", "tests", "--notify-after", "10", "--", "swift", "test"]),
            .run(name: "tests", notifyAfterSec: 10, command: ["swift", "test"])
        )
        XCTAssertEqual(
            PilotCLIParser.parse(["pilot", "ask", "Deploy now?", "Yes", "No", "--timeout", "12"]),
            .ask(question: "Deploy now?", options: ["Yes", "No"], timeoutSec: 12)
        )
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "anc", "transparency"]), .budsANC(mode: "transparency"))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "ring", "left"]), .budsRing(side: "left"))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "eq"]), .budsEQShow)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "eq", "set", "2", "0", "-1"]), .budsEQSet(bass: 2, mid: 0, treble: -1))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "eq", "preset", "voice"]), .budsEQPreset(name: "VOICE"))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "eq", "export"]), .budsEQExport)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "gestures"]), .budsGestures)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "notes"]), .notes(open: false))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "notes", "open"]), .notes(open: true))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "--version"]), .version)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "shell-init", "zsh"]), .shellInit(shell: "zsh"))
    }

    func testRunPreservesExactSubprocessExitCode() {
        let deadClient = PilotBridgeHTTPClient(baseURL: "http://127.0.0.1:1", token: "test")
        XCTAssertEqual(PilotCLIRunner.run(args: ["pilot", "run", "--notify-after", "999", "--", "true"], client: deadClient), 0)
        XCTAssertEqual(PilotCLIRunner.run(args: ["pilot", "run", "--notify-after", "999", "--", "false"], client: deadClient), 1)
    }

    func testShellInitZshContainsHooksAndThreshold() {
        let script = ShellInitGenerator.zshScript()
        XCTAssertTrue(script.contains("add-zsh-hook preexec __pilot_preexec"))
        XCTAssertTrue(script.contains("add-zsh-hook precmd __pilot_precmd"))
        XCTAssertTrue(script.contains("PILOT_NOTIFY_MIN_SEC"))
    }

    func testTerminalQRRendererProducesHalfBlockOutput() {
        let qr = TerminalQRRenderer.render(text: "http://192.168.1.10:47321/mobile#key=test")
        XCTAssertNotNil(qr)
        XCTAssertTrue(qr!.contains("▀") || qr!.contains("▄") || qr!.contains("█"))
    }
}
