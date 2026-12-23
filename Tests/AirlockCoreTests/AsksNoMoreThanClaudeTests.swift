import AirlockTestSupport
import XCTest
@testable import AirlockCore

/// Over a real socket: the notch asks no more than Claude would. What Claude
/// runs without asking goes through with no card, what its own rules refuse
/// is left to it, and Airlock's own deny rules and the risk floor still win.
final class AsksNoMoreThanClaudeTests: XCTestCase {
    private func gate(_ rig: GateSocket.Rig, tool: String, input: String, mode: String? = "default",
                      event: String = "PreToolUse") -> Task<HookDirective?, Never> {
        GateSocket.hook(GateSocket.payload(tool: tool, input: input, cwd: rig.project.path, event: event, mode: mode),
                        path: rig.path)
    }

    private static func lines(_ recorder: GateSocket.Recorder) async -> [String] {
        await recorder.all.compactMap { if case let .activity(line) = $0.kind { return line }; return nil }
    }

    /// The reported problem: a file read in the project, with no rules
    /// anywhere, opened a card.
    func testAReadInTheProjectPassesWithNoCard() async throws {
        let rig = try GateSocket.rig(claudeSettings: "{}")
        try await rig.bridge.start()
        let (recorder, task) = GateSocket.record(rig.bridge)
        defer { task.cancel() }

        let file = rig.project.appendingPathComponent("README.md").path
        let directive = await gate(rig, tool: "Read", input: #"{"file_path":"\#(file)"}"#).value
        XCTAssertEqual(directive?.action, .deferToAgent, "no decision: Claude's own flow runs it")
        await GateSocket.waitFor { await !Self.lines(recorder).isEmpty }
        let requests = await recorder.requests()
        XCTAssertTrue(requests.isEmpty, "no card")
        let line = await Self.lines(recorder).last
        XCTAssertEqual(line, "Reading README.md")
        await rig.bridge.stop()
    }

    func testClaudesOwnAllowListPassesWithNoCard() async throws {
        let rig = try GateSocket.rig(claudeSettings: #"{"permissions":{"allow":["Bash(npm test *)"]}}"#)
        try await rig.bridge.start()
        let (recorder, task) = GateSocket.record(rig.bridge)
        defer { task.cancel() }

        let directive = await gate(rig, tool: "Bash", input: #"{"command":"npm test"}"#).value
        XCTAssertEqual(directive?.action, .deferToAgent)
        let requests = await recorder.requests()
        XCTAssertTrue(requests.isEmpty)
        await rig.bridge.stop()
    }

    /// Without the agent's settings (a demo, or a test that gives none) every
    /// call nothing settles is a card, as before.
    func testWithoutAgentSettingsEverythingStillAsks() async throws {
        let rig = try GateSocket.rig(policyYAML: "ask_timeout: 1")
        try await rig.bridge.start()
        let (recorder, task) = GateSocket.record(rig.bridge)
        defer { task.cancel() }

        let file = rig.project.appendingPathComponent("README.md").path
        let hook = gate(rig, tool: "Read", input: #"{"file_path":"\#(file)"}"#)
        await GateSocket.waitFor { await !recorder.requests().isEmpty }
        let requests = await recorder.requests()
        XCTAssertEqual(requests.count, 1)
        _ = await hook.value
        await rig.bridge.stop()
    }

    // MARK: - Safety first

    func testAirlocksDenyRuleBeatsClaudesAllow() async throws {
        let rig = try GateSocket.rig(policyYAML: "deny:\n  - Bash(npm test)",
                                     claudeSettings: #"{"permissions":{"allow":["Bash"]}}"#)
        try await rig.bridge.start()
        let directive = await gate(rig, tool: "Bash", input: #"{"command":"npm test"}"#).value
        XCTAssertEqual(directive?.action, .deny)
        await rig.bridge.stop()
    }

    /// The floor can never be auto-approved, by Airlock's rules or Claude's.
    func testTheRiskFloorStillAsksWhateverClaudeAllows() async throws {
        let rig = try GateSocket.rig(policyYAML: "ask_timeout: 1",
                                     claudeSettings: #"{"permissions":{"allow":["Bash"]}}"#)
        try await rig.bridge.start()
        let (recorder, task) = GateSocket.record(rig.bridge)
        defer { task.cancel() }

        let hook = gate(rig, tool: "Bash", input: #"{"command":"sudo rm -rf /usr/local/lib"}"#)
        await GateSocket.waitFor { await !recorder.requests().isEmpty }
        let requests = await recorder.requests()
        XCTAssertEqual(requests.first?.command, "sudo rm -rf /usr/local/lib", "a card, not a quiet pass")
        _ = await hook.value
        await rig.bridge.stop()
    }

    /// Claude's own deny holds whatever a hook answers, so a card would ask a
    /// question whose Allow changes nothing — even under an Airlock allow.
    func testClaudesDenyIsLeftToClaude() async throws {
        let rig = try GateSocket.rig(policyYAML: "allow:\n  - Bash(git push *)",
                                     claudeSettings: #"{"permissions":{"deny":["Bash(git push *)"]}}"#)
        try await rig.bridge.start()
        let (recorder, task) = GateSocket.record(rig.bridge)
        defer { task.cancel() }

        let directive = await gate(rig, tool: "Bash", input: #"{"command":"git push origin main"}"#).value
        XCTAssertEqual(directive?.action, .deferToAgent, "no Allow from Airlock; Claude refuses it")
        await GateSocket.waitFor { await !Self.lines(recorder).isEmpty }
        let requests = await recorder.requests()
        XCTAssertTrue(requests.isEmpty)
        let line = await Self.lines(recorder).last
        XCTAssertEqual(line, "Refused by Claude Code's own settings · git push origin main")
        await rig.bridge.stop()
    }

    /// Claude's ask rules mean Claude would ask, so the notch asks.
    func testClaudesAskRuleStillMakesACard() async throws {
        let rig = try GateSocket.rig(policyYAML: "ask_timeout: 1",
                                     claudeSettings: #"{"permissions":{"ask":["Read(./secrets/**)"]}}"#)
        try await rig.bridge.start()
        let (recorder, task) = GateSocket.record(rig.bridge)
        defer { task.cancel() }

        let file = rig.project.appendingPathComponent("secrets/key.pem").path
        let hook = gate(rig, tool: "Read", input: #"{"file_path":"\#(file)"}"#)
        await GateSocket.waitFor { await !recorder.requests().isEmpty }
        let requests = await recorder.requests()
        XCTAssertEqual(requests.count, 1)
        _ = await hook.value
        await rig.bridge.stop()
    }

    // MARK: - When Airlock misjudged

    /// A call let through because Claude would not ask — and Claude asks after
    /// all. The person gets a card, not a prompt in a terminal they may not be
    /// looking at, and the card's answer is Claude's answer.
    func testACallClaudeAsksAboutAfterAllBecomesACard() async throws {
        let rig = try GateSocket.rig(claudeSettings: "{}")
        try await rig.bridge.start()
        let (recorder, task) = GateSocket.record(rig.bridge)
        defer { task.cancel() }

        let input = #"{"file_path":"\#(rig.project.appendingPathComponent("README.md").path)"}"#
        let first = await gate(rig, tool: "Read", input: input).value
        XCTAssertEqual(first?.action, .deferToAgent)

        let again = gate(rig, tool: "Read", input: input, event: "PermissionRequest")
        await GateSocket.waitFor { await !recorder.requests().isEmpty }
        let card = try XCTUnwrapAsync(await recorder.requests().first)
        await rig.bridge.resolve(sessionID: "q", requestID: card.id, decision: .allowOnce)
        let answer = await again.value
        XCTAssertEqual(answer?.action, .allow)

        let requests = await recorder.requests()
        XCTAssertEqual(requests.count, 1)
        await rig.bridge.stop()
    }

    private func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        try XCTUnwrap(value, file: file, line: line)
    }
}
