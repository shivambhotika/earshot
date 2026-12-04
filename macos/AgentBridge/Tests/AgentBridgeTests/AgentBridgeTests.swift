import XCTest
@testable import AgentBridge

final class AgentBridgeTests: XCTestCase {
    func testRiskClassifierGuardrails() {
        // Safe commands allow pinch
        let safe = RiskClassifier.classify(toolName: "Bash", command: "swift test")
        XCTAssertEqual(safe.tier, .safe)
        XCTAssertTrue(safe.tier.allowsPinchApproval)

        // Critical commands NEVER allow pinch or voice, even if whitelisted
        let rmrf = RiskClassifier.classify(toolName: "Bash", command: "rm -rf /tmp/build", repoWhitelistedPrefixes: ["rm"])
        XCTAssertEqual(rmrf.tier, .critical)
        XCTAssertFalse(rmrf.tier.allowsPinchApproval)
        XCTAssertFalse(rmrf.tier.allowsVoiceApproval)

        let forcePush = RiskClassifier.classify(toolName: "Bash", command: "git push origin main --force")
        XCTAssertEqual(forcePush.tier, .critical)
        XCTAssertFalse(forcePush.tier.allowsPinchApproval)

        // Elevated commands NEVER allow pinch or voice
        let gitPush = RiskClassifier.classify(toolName: "Bash", command: "git push origin feature")
        XCTAssertEqual(gitPush.tier, .elevated)
        XCTAssertFalse(gitPush.tier.allowsPinchApproval)

        // Standard commands
        let npmInstall = RiskClassifier.classify(toolName: "Bash", command: "npm install zod")
        XCTAssertEqual(npmInstall.tier, .standard)
        XCTAssertFalse(npmInstall.tier.allowsPinchApproval)
        XCTAssertTrue(npmInstall.tier.allowsVoiceApproval)

        // Shell metacharacters & newly hardened Critical rules MUST NEVER be Safe!
        XCTAssertNotEqual(RiskClassifier.classify(toolName: "Bash", command: "ls | xargs rm foo").tier, .safe)
        XCTAssertEqual(RiskClassifier.classify(toolName: "Bash", command: "ls | xargs rm foo").tier, .critical)
        XCTAssertEqual(RiskClassifier.classify(toolName: "Bash", command: "echo x > ~/.zshrc").tier, .critical)
        XCTAssertEqual(RiskClassifier.classify(toolName: "Bash", command: "find . -delete").tier, .critical)
        XCTAssertEqual(RiskClassifier.classify(toolName: "Bash", command: "find . -exec rm {} \\;").tier, .critical)
        XCTAssertEqual(RiskClassifier.classify(toolName: "Bash", command: "git clean -fdx").tier, .critical)
        XCTAssertEqual(RiskClassifier.classify(toolName: "Bash", command: "git push origin +main").tier, .critical)
        XCTAssertEqual(RiskClassifier.classify(toolName: "Bash", command: "rm --recursive ./build").tier, .critical)
        XCTAssertNotEqual(RiskClassifier.classify(toolName: "Bash", command: "echo hi > file.txt").tier, .safe)
        XCTAssertNotEqual(RiskClassifier.classify(toolName: "Bash", command: "echo $(whoami)").tier, .safe)
    }

    func testCommandHumanizer() {
        let spokenSafe = CommandHumanizer.humanize(
            agentName: "Claude",
            repoName: "payments-api",
            toolName: "Bash",
            command: "pytest tests/auth.py -v",
            risk: .safe
        )
        XCTAssertTrue(spokenSafe.contains("Claude"))
        XCTAssertTrue(spokenSafe.contains("run tests"))
        XCTAssertTrue(spokenSafe.contains("Double-tap"))

        let spokenCritical = CommandHumanizer.humanize(
            agentName: "Claude",
            repoName: "payments-api",
            toolName: "Bash",
            command: "rm -rf ./prod",
            risk: .critical
        )
        XCTAssertTrue(spokenCritical.contains("Review on screen"))
        XCTAssertFalse(spokenCritical.contains("pinch"))
    }

    func testPairingE2EEncryptionRoundTrip() throws {
        let creds = PairingCredentials(localHost: "macbook.local", port: 47321)
        XCTAssertTrue(creds.pairingURI.hasPrefix("nothingpilot://pair?"))
        let secret = Data("Approve swift test in nothing-pilot".utf8)
        let encrypted = try creds.encrypt(secret)
        XCTAssertNotEqual(encrypted, secret)
        let decrypted = try creds.decrypt(encrypted)
        XCTAssertEqual(decrypted, secret)
    }

    func testApprovalQueueAndApproveAllSafe() {
        let server = AgentBridgeServer(port: 0)
        let safe1 = server.enqueueApproval(command: "swift test")
        let crit1 = server.enqueueApproval(command: "rm -rf ./dist")

        XCTAssertEqual(server.currentSnapshot().pendingApprovals.count, 2)
        let approvedCount = server.approveAllSafe(decidedBy: "voice")
        XCTAssertEqual(approvedCount, 1)

        // Safe approval resolved; critical remains strictly pending!
        let remaining = server.currentSnapshot().pendingApprovals
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[0].id, crit1.id)
        XCTAssertNotEqual(remaining[0].id, safe1.id)
    }

    func testMobileAssetAllowlist() {
        // The web companion and its icons are public…
        XCTAssertTrue(AgentBridgeServer.isPublicMobileAsset("index.html"))
        XCTAssertTrue(AgentBridgeServer.isPublicMobileAsset("manifest.json"))
        XCTAssertTrue(AgentBridgeServer.isPublicMobileAsset("icons/apple-touch-icon.png"))
        XCTAssertTrue(AgentBridgeServer.isPublicMobileAsset("icons/favicon.svg"))
        XCTAssertTrue(AgentBridgeServer.isPublicMobileAsset("android/dist/NothingPilot.apk"))
        // …but native sources, build output and anything nested are not
        XCTAssertFalse(AgentBridgeServer.isPublicMobileAsset("android/src/com/nothingpilot/mobile/MainActivity.java"))
        XCTAssertFalse(AgentBridgeServer.isPublicMobileAsset("ios/NothingPilotMobileApp.swift"))
        XCTAssertFalse(AgentBridgeServer.isPublicMobileAsset("icons/../app.js"))
        XCTAssertFalse(AgentBridgeServer.isPublicMobileAsset("icons/sub/x.png"))
        XCTAssertEqual(AgentBridgeServer.mimeType(for: "icons/icon-192.png"), "image/png")
        XCTAssertEqual(AgentBridgeServer.mimeType(for: "manifest.json"), "application/manifest+json; charset=utf-8")
    }
}
