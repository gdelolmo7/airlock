import AirlockTestSupport
import XCTest
@testable import AirlockCore

/// Airlock's own end of the link to the agents failing to open.
final class AgentLinkTests: XCTestCase {
    private let scratch = TestScratch("an-link")

    override func tearDownWithError() throws { scratch.remove() }

    func testAFewQuietTriesBeforeAnythingIsSaid() {
        XCTAssertEqual(AgentLink.retryDelays.count, 3)
        XCTAssertEqual(AgentLink.retryDelays, AgentLink.retryDelays.sorted(), "backing off")
        XCTAssertLessThanOrEqual(AgentLink.retryDelays.reduce(0, +), 15, "said within a quarter of a minute")
    }

    func testTheSentenceSaysWhatHappensAndWhatToDo() {
        XCTAssertEqual(AgentLink.downSentence,
                       "Airlock can't hear from your coding agents right now, so they ask in their terminals. Try again, or quit Airlock and open it again.")
    }

    /// A bridge that could not start can be started again, and still hears
    /// things once, in order: the second try must not add a second reader.
    func testABridgeThatFailedToStartCanBeTriedAgain() async throws {
        // A file where the socket's folder should be: nothing can be made there.
        let blocker = scratch.file("blocked")
        try Data("x".utf8).write(to: blocker)
        let path = blocker.appendingPathComponent("airlock.sock").path
        let policy = scratch.file("policy.yaml")
        let bridge = BridgeServer(registry: .shared, path: path,
                                  policy: PolicyEngine(store: PolicyStore(globalFileURL: policy)))

        do {
            try await bridge.start()
            XCTFail("nothing can listen under a file")
        } catch {}
        do {
            try await bridge.start()
            XCTFail("still nothing")
        } catch {}

        try FileManager.default.removeItem(at: blocker)
        try await bridge.start()
        let (recorder, drain) = GateSocket.record(bridge)

        let hook = GateSocket.hook(GateSocket.payload(tool: "Bash", input: #"{"command":"npm test"}"#), path: path)
        await GateSocket.waitFor { await recorder.requests().count == 1 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let requests = await recorder.requests()
        XCTAssertEqual(requests.count, 1, "heard once, not once per try")
        let delivered = await bridge.resolve(sessionID: "q", requestID: try XCTUnwrap(requests.first).id,
                                             decision: .allowOnce)
        XCTAssertTrue(delivered)
        let reply = await hook.value
        XCTAssertEqual(reply?.action, .allow)

        await bridge.stop()
        drain.cancel()
    }

    // MARK: - Settings › General's health rows and the support report

    private func report(agentLinkDown: Bool) -> DiagnosticsReport {
        DiagnosticsReport(version: "1.4.0", macOS: "26.0", hardware: "Mac16,7",
                          hasNotch: true, displayCount: 1, permissions: [],
                          hooks: [.init("Claude Code", .installed)],
                          updater: .notBundled, license: .free, widgets: [], secureInput: .off,
                          agentLinkDown: agentLinkDown)
    }

    func testALinkThatIsDownIsAFaultOverTheConnectedRows() throws {
        let health = DiagnosticsHealth.from(report(agentLinkDown: true))
        let first = try XCTUnwrap(health.rows.first)
        XCTAssertEqual(first.title, "Link to your coding agents")
        XCTAssertEqual(first.detail, "not working — quit Airlock and open it again")
        XCTAssertEqual(first.severity, .fault)
        XCTAssertEqual(first.remedy, .agentsSettings)
        XCTAssertFalse(health.isHealthy, "'connected' under it is not the whole truth")
        XCTAssertTrue(DiagnosticsFormatter.text(report(agentLinkDown: true)).contains("Agent link"))
    }

    func testAWorkingLinkAddsNothing() {
        let health = DiagnosticsHealth.from(report(agentLinkDown: false))
        XCTAssertFalse(health.rows.contains { $0.title == "Link to your coding agents" })
        XCTAssertTrue(health.isHealthy)
        XCTAssertFalse(DiagnosticsFormatter.text(report(agentLinkDown: false)).contains("Agent link"))
    }
}
