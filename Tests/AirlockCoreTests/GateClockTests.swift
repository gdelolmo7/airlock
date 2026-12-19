import XCTest
@testable import AirlockCore

/// A request that ran out of time is told apart from every other hand-back,
/// and the card can say how long is left.
final class GateClockTests: XCTestCase {

    actor Heard {
        private(set) var all: [GateClock] = []
        func append(_ clock: GateClock) { all.append(clock) }
        func ranOut() -> [GateClock] {
            all.filter { if case .ranOut = $0 { return true }; return false }
        }
    }

    private func listen(_ bridge: BridgeServer) async -> Heard {
        let heard = Heard()
        await bridge.setGateClockHandler { clock in Task { await heard.append(clock) } }
        return heard
    }

    func testARequestThatRunsOutOfTimeSaysSoWithHowLongItWaited() async throws {
        let rig = try GateSocket.rig(policyYAML: "ask_timeout: 1")
        let heard = await listen(rig.bridge)
        try await rig.bridge.start()
        let (recorder, drain) = GateSocket.record(rig.bridge)
        let asked = Date()

        let hook = GateSocket.hook(GateSocket.payload(tool: "Bash", input: #"{"command":"npm test"}"#), path: rig.path)
        await GateSocket.waitFor { await recorder.requests().count == 1 }
        let requests = await recorder.requests()
        let card = try XCTUnwrap(requests.first)

        // On the card: the app is told when it will go back.
        await GateSocket.waitFor { await !heard.all.isEmpty }
        let first = await heard.all.first
        guard case let .started(sessionID, requestID, deadline)? = first else {
            return XCTFail("the clock starting comes first, not \(String(describing: first))")
        }
        XCTAssertEqual(sessionID, "q")
        XCTAssertEqual(requestID, card.id)
        XCTAssertEqual(deadline.timeIntervalSince(asked), 1, accuracy: 0.5)

        let reply = await hook.value
        XCTAssertEqual(reply?.action, .deferToAgent)
        await GateSocket.waitFor { await heard.ranOut().count == 1 }
        let ranOut = await heard.ranOut()
        guard case let .ranOut(endedSession, endedRequest, agent, waited)? = ranOut.first else {
            return XCTFail("running out of time is said")
        }
        XCTAssertEqual(endedSession, "q")
        XCTAssertEqual(endedRequest, card.id)
        XCTAssertEqual(agent, .claudeCode)
        XCTAssertEqual(waited, 1, accuracy: 0.5)

        await rig.bridge.stop()
        drain.cancel()
    }

    /// The ×, an answer and a hook going away end a request too, and none of
    /// them is "nobody answered in time".
    func testOtherEndingsAreNotRunningOutOfTime() async throws {
        let rig = try GateSocket.rig(policyYAML: "ask_timeout: 0")
        let heard = await listen(rig.bridge)
        try await rig.bridge.start()
        let (recorder, drain) = GateSocket.record(rig.bridge)

        let answeredHook = GateSocket.hook(GateSocket.payload(session: "a", tool: "Bash", input: #"{"command":"npm test"}"#), path: rig.path)
        let handedBackHook = GateSocket.hook(GateSocket.payload(session: "b", tool: "Bash", input: #"{"command":"npm run build"}"#), path: rig.path)
        await GateSocket.dyingHook(GateSocket.payload(session: "c", tool: "Bash", input: #"{"command":"ls"}"#), path: rig.path)
        await GateSocket.waitFor { await recorder.requests().count == 3 }
        let events = await recorder.all
        func card(_ session: String) throws -> String {
            try XCTUnwrap(events.compactMap { event -> String? in
                if event.sessionID == session, case let .permissionRequested(request) = event.kind { return request.id }
                return nil
            }.first)
        }
        let delivered = await rig.bridge.resolve(sessionID: "a", requestID: try card("a"), decision: .allowOnce)
        XCTAssertTrue(delivered)
        await rig.bridge.releaseSession("b")
        _ = await answeredHook.value
        _ = await handedBackHook.value
        await GateSocket.waitFor { await recorder.resolutions().count >= 2 }
        try await Task.sleep(nanoseconds: 100_000_000)

        let ranOut = await heard.ranOut()
        XCTAssertTrue(ranOut.isEmpty, "\(ranOut)")

        await rig.bridge.stop()
        drain.cancel()
    }

    // MARK: - The last minute, on the card

    func testTheCardCountsOnlyTheLastMinute() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(GateCountdown.secondsLeft(until: nil, now: now), "no deadline known")
        XCTAssertNil(GateCountdown.secondsLeft(until: now.addingTimeInterval(300), now: now))
        XCTAssertNil(GateCountdown.secondsLeft(until: now.addingTimeInterval(60.5), now: now))
        XCTAssertEqual(GateCountdown.secondsLeft(until: now.addingTimeInterval(60), now: now), 60)
        XCTAssertEqual(GateCountdown.secondsLeft(until: now.addingTimeInterval(44.2), now: now), 45)
        XCTAssertEqual(GateCountdown.secondsLeft(until: now.addingTimeInterval(0.3), now: now), 1)
        XCTAssertNil(GateCountdown.secondsLeft(until: now, now: now), "over")
        XCTAssertNil(GateCountdown.secondsLeft(until: now.addingTimeInterval(-5), now: now))
    }

    func testTheCountdownInWords() {
        XCTAssertEqual(GateCountdown.line(secondsLeft: 45), "Goes back to its terminal in 45 seconds")
        XCTAssertEqual(GateCountdown.line(secondsLeft: 1), "Goes back to its terminal in 1 second")
    }

    // MARK: - The notification

    func testTheNotificationSaysHowLongAndWhereItWentAndNeverTheCommand() {
        XCTAssertEqual(GateTimeoutNotice.title, "A request wasn't answered in time")
        XCTAssertEqual(GateTimeoutNotice.body(agent: "Claude Code", name: "storefront", waited: 300.2),
                       "Claude Code waited 5 minutes for an answer in “storefront”. It is now asking in its terminal.")
        XCTAssertEqual(GateTimeoutNotice.body(agent: "Claude Code", name: "storefront", waited: 60),
                       "Claude Code waited 1 minute for an answer in “storefront”. It is now asking in its terminal.")
        XCTAssertEqual(GateTimeoutNotice.body(agent: "Codex", name: "api", waited: 30),
                       "Codex waited 30 seconds for an answer in “api”. It is now asking in its terminal.")
    }
}
