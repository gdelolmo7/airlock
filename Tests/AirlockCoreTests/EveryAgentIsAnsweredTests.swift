import AirlockTestSupport
import XCTest
@testable import AirlockCore

/// The notch answers every agent, on every plan. Free used to answer one at
/// a time: the first to ask kept the notch and every other agent was sent to
/// its own terminal with no card and no sound, which read as Airlock missing
/// the request (the owner's call to end it, 2026-12-18).
final class EveryAgentIsAnsweredTests: XCTestCase {
    private static let command = #"{"command":"npm test"}"#

    private func gate(_ session: String, _ input: String = EveryAgentIsAnsweredTests.command,
                      in rig: GateSocket.Rig, at: Date = Date()) -> Task<HookDirective?, Never> {
        GateSocket.hook(GateSocket.payload(session: session, tool: "Bash", input: input, at: at), path: rig.path)
    }

    private func end(_ session: String, in rig: GateSocket.Rig) async {
        await GateSocket.dyingHook(
            GateSocket.payload(session: session, tool: "Bash", input: "{}",
                               at: Date().addingTimeInterval(2), event: "SessionEnd"),
            path: rig.path)
    }

    private static func requests(of session: String, _ recorder: GateSocket.Recorder) async -> [PermissionRequest] {
        await recorder.all.compactMap { event in
            guard event.sessionID == session, case let .permissionRequested(request) = event.kind else { return nil }
            return request
        }
    }

    private static func handedBack(_ session: String, _ recorder: GateSocket.Recorder) async -> Bool {
        await recorder.all.contains { event in
            guard event.sessionID == session, case let .activity(summary) = event.kind else { return false }
            return summary == SessionCardText.handedBack
        }
    }

    /// Answers the session's first card from the notch.
    private func answer(_ session: String, in rig: GateSocket.Rig, _ recorder: GateSocket.Recorder) async throws {
        let requests = await Self.requests(of: session, recorder)
        let request = try XCTUnwrap(requests.first)
        let delivered = await rig.bridge.resolve(sessionID: session, requestID: request.id, decision: .allowOnce)
        XCTAssertTrue(delivered)
    }

    func testTwoAgentsAskingAtOnceBothGetACard() async throws {
        let rig = try GateSocket.rig()
        try await rig.bridge.start()
        let (recorder, recording) = GateSocket.record(rig.bridge)

        let a = gate("a", in: rig)
        let b = gate("b", in: rig)
        await GateSocket.waitFor { await recorder.requests().count == 2 }
        try await answer("a", in: rig, recorder)
        try await answer("b", in: rig, recorder)
        let aReply = await a.value
        let bReply = await b.value
        XCTAssertEqual(aReply?.action, .allow)
        XCTAssertEqual(bReply?.action, .allow)

        await rig.bridge.stop()
        recording.cancel()
    }

    /// The report this came from: one chat had been answered from the notch,
    /// and a request from another chat never showed.
    func testAnAgentAskingAfterAnotherWasAnsweredStillGetsItsCard() async throws {
        let rig = try GateSocket.rig()
        try await rig.bridge.start()
        let (recorder, recording) = GateSocket.record(rig.bridge)

        let a = gate("a", in: rig)
        await GateSocket.waitFor { await Self.requests(of: "a", recorder).count == 1 }
        try await answer("a", in: rig, recorder)
        _ = await a.value

        let b = gate("b", in: rig)
        await GateSocket.waitFor { await Self.requests(of: "b", recorder).count == 1 }
        let handedBack = await Self.handedBack("b", recorder)
        XCTAssertFalse(handedBack, "never sent to its terminal for another agent's sake")
        try await answer("b", in: rig, recorder)
        let bReply = await b.value
        XCTAssertEqual(bReply?.action, .allow)

        await rig.bridge.stop()
        recording.cancel()
    }
}
