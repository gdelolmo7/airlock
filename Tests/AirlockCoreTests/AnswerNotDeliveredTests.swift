import XCTest
@testable import AirlockCore

/// An answer clicked a moment after its request had gone back to the agent's
/// own prompt. The click is applied here first, so the row showed the call
/// running while the agent sat at its terminal asking.
final class AnswerNotDeliveredTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private let command = PermissionRequest(id: "p", toolName: "Bash", summary: "Run shell command",
                                            activity: "Running: npm test", command: "npm test",
                                            createdAt: Date(timeIntervalSince1970: 1_800_000_000))
    private let question = PermissionRequest(id: "q", toolName: "AskUserQuestion", summary: "Which?",
                                             question: QuestionPrompt(question: "Which?", options: []),
                                             createdAt: Date(timeIntervalSince1970: 1_800_000_000))

    /// The card, then the click applied on this side.
    private func clicked(_ request: PermissionRequest, _ decision: PermissionDecision) -> SessionState {
        var state = SessionState()
        state.apply(AgentEvent(sessionID: "s1", agent: .claudeCode, sequence: 1, timestamp: t0,
                               kind: .permissionRequested(request)))
        state.resolveGate(sessionID: "s1", requestID: request.id, decision: decision, at: t0)
        return state
    }

    func testAnApprovalThatReachedNobodySaysItIsAskingInItsTerminal() throws {
        var state = clicked(command, .allowOnce)
        XCTAssertEqual(state.sessions["s1"]?.lastSummary, "Running: npm test", "what the click left")

        XCTAssertTrue(state.answerNotDelivered(sessionID: "s1", request: command, decision: .allowOnce, at: t0))
        let session = try XCTUnwrap(state.sessions["s1"])
        XCTAssertEqual(session.lastSummary, SessionCardText.handedBack)
        XCTAssertTrue(SessionCardText.asksInItsTerminal(session))
        XCTAssertEqual(SessionCardText.pillStatus(of: session), .needsAttention)
        XCTAssertEqual(session.status, .running, "nothing waits on the notch")
        XCTAssertNil(session.answeredAt, "nobody was answered")
    }

    func testADenyThatReachedNobodySaysSoToo() {
        var state = clicked(command, .deny)
        XCTAssertTrue(state.answerNotDelivered(sessionID: "s1", request: command, decision: .deny, at: t0))
        XCTAssertEqual(state.sessions["s1"]?.lastSummary, SessionCardText.handedBack)
    }

    func testAQuestionLeavesTheSameAccountAsOneNobodyAnswered() {
        var state = clicked(question, .allowOnce)
        XCTAssertTrue(state.answerNotDelivered(sessionID: "s1", request: question, decision: .allowOnce, at: t0))
        XCTAssertEqual(state.sessions["s1"]?.lastSummary, SessionCardText.handedBack)
        XCTAssertEqual(state.sessions["s1"]?.questionReceipt?.reason, .ignored)
        XCTAssertEqual(state.sessions["s1"]?.questionReceipt?.question, "Which?")
    }

    /// A rule settled it with an allow, the call ran, and the agent has said
    /// something since: that is the truth and it stays.
    func testALineTheAgentHasMovedOnFromIsLeftAlone() {
        var state = clicked(command, .allowOnce)
        state.apply(AgentEvent(sessionID: "s1", agent: .claudeCode, sequence: 2, timestamp: t0,
                               kind: .activity(summary: "Reading notes.md")))
        XCTAssertFalse(state.answerNotDelivered(sessionID: "s1", request: command, decision: .allowOnce, at: t0))
        XCTAssertEqual(state.sessions["s1"]?.lastSummary, "Reading notes.md")
    }

    func testTheNextCardWaitingIsLeftAlone() {
        var state = SessionState()
        let next = PermissionRequest(id: "p2", toolName: "Bash", summary: "Run shell command",
                                     command: "ls", createdAt: t0)
        for (seq, request) in [(UInt64(1), command), (2, next)] {
            state.apply(AgentEvent(sessionID: "s1", agent: .claudeCode, sequence: seq, timestamp: t0,
                                   kind: .permissionRequested(request)))
        }
        state.resolveGate(sessionID: "s1", requestID: "p", decision: .allowOnce, at: t0)
        let before = state
        XCTAssertFalse(state.answerNotDelivered(sessionID: "s1", request: command, decision: .allowOnce, at: t0))
        XCTAssertEqual(state, before)
        XCTAssertEqual(state.sessions["s1"]?.pendingPermission?.id, "p2")
    }

    func testAFinishedTurnAndAnUnknownSessionAreLeftAlone() {
        var state = clicked(command, .allowOnce)
        state.apply(AgentEvent(sessionID: "s1", agent: .claudeCode, sequence: 2, timestamp: t0,
                               kind: .turnEnded(assistantMessage: "Done")))
        let before = state
        XCTAssertFalse(state.answerNotDelivered(sessionID: "s1", request: command, decision: .allowOnce, at: t0))
        XCTAssertFalse(state.answerNotDelivered(sessionID: "nobody", request: command, decision: .allowOnce, at: t0))
        XCTAssertEqual(state, before)
    }

    /// The × hands it back already, so there is nothing to correct.
    func testHandingBackIsNotAnAnswer() {
        var state = clicked(command, .deferred)
        let before = state
        XCTAssertFalse(state.answerNotDelivered(sessionID: "s1", request: command, decision: .deferred, at: t0))
        XCTAssertEqual(state, before)
    }
}
