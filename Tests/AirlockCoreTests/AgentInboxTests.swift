import XCTest
@testable import AirlockCore

final class AgentInboxTests: XCTestCase {
    private func session(_ id: String, _ status: SessionStatus, summary: String = "",
                         prompt: String? = nil, response: String? = nil,
                         gate: PermissionRequest? = nil) -> AgentSession {
        AgentSession(id: id, agent: .claudeCode, projectName: "p", status: status,
                     lastSummary: summary, lastPrompt: prompt, lastResponse: response,
                     lastActivity: Date(), pendingPermission: gate)
    }

    private let gate = PermissionRequest(id: "r", toolName: "Bash", summary: "Run shell command",
                                         command: "npm test", createdAt: Date())

    func testAGateOrAQuestionNeedsYou() {
        XCTAssertEqual(AgentInbox.group(of: session("a", .needsAttention, gate: gate)), .needsYou)
        XCTAssertEqual(AgentInbox.group(of: session("b", .waitingQuestion)), .needsYou)
        // Asking at its own prompt, while the status still says running.
        XCTAssertEqual(AgentInbox.group(of: session("c", .running, summary: SessionCardText.handedBack)), .needsYou)
    }

    func testWorkingAndFinished() {
        XCTAssertEqual(AgentInbox.group(of: session("a", .running, summary: "Editing 3 files")), .working)
        XCTAssertEqual(AgentInbox.group(of: session("b", .starting)), .working)
        XCTAssertEqual(AgentInbox.group(of: session("c", .idle)), .finished)
        XCTAssertEqual(AgentInbox.group(of: session("d", .done)), .finished)
    }

    func testGroupsKeepTheOrderTheyCameIn() {
        let all = [session("a", .running), session("b", .idle), session("c", .running)]
        XCTAssertEqual(AgentInbox.grouped(all)[.working]?.map(\.id), ["a", "c"])
    }

    func testTheLineSaysWhatItWantsDoesOrSaid() {
        XCTAssertEqual(AgentInbox.line(of: session("a", .needsAttention, gate: gate)), "npm test")
        XCTAssertEqual(AgentInbox.line(of: session("b", .running, summary: "Editing 3 files", prompt: "fix it")),
                       "Editing 3 files")
        XCTAssertEqual(AgentInbox.line(of: session("c", .idle, prompt: "fix it", response: "Done.")), "Done.")
        XCTAssertEqual(AgentInbox.line(of: session("d", .idle, prompt: "fix it")), "fix it")
        XCTAssertNil(AgentInbox.line(of: session("e", .idle)))
    }

    func testHeadings() {
        XCTAssertEqual(AgentInbox.heading(.needsYou, count: 1), "1 needs you")
        XCTAssertEqual(AgentInbox.heading(.needsYou, count: 3), "3 need you")
        XCTAssertEqual(AgentInbox.heading(.working, count: 5), "5 working")
        XCTAssertEqual(AgentInbox.heading(.finished, count: 4), "4 finished")
    }
}
