import XCTest
@testable import AirlockCore

/// The Mac notification for a waiting request: when it is posted, what it
/// offers, and when it is taken back.
final class GateNoticeTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func request(command: String? = nil, diff: String? = nil,
                         summary: String = "Run shell command",
                         question: QuestionPrompt? = nil) -> PermissionRequest {
        PermissionRequest(id: "r", toolName: question == nil ? "Bash" : "AskUserQuestion",
                          summary: summary, command: command, diff: diff,
                          question: question, createdAt: t0)
    }

    private func watch(panel: Bool = true, pointer: Bool = true, idle: TimeInterval = 1,
                       locked: Bool = false, closed: Bool = false) -> GateNotice.Watch {
        GateNotice.Watch(panelShowsCard: panel, pointerOnPanelDisplay: pointer,
                         secondsSinceInput: idle, screenLocked: locked, closedByHand: closed)
    }

    // MARK: - When

    /// Somebody at the Mac, with the card in front of them, answers on the
    /// card: no notification.
    func testACardInFrontOfSomeoneUsingTheMacIsSeen() {
        XCTAssertTrue(GateNotice.isSeen(watch()))
        XCTAssertFalse(GateNotice.shouldPost(enabled: true, stillWaiting: true, watch: watch()))
    }

    func testEveryWayOfNotLookingGetsTheNotification() {
        // The panel is closed (full-screen app, or it never opened).
        XCTAssertTrue(GateNotice.shouldPost(enabled: true, stillWaiting: true, watch: watch(panel: false)))
        // Working on the other display.
        XCTAssertTrue(GateNotice.shouldPost(enabled: true, stillWaiting: true, watch: watch(pointer: false)))
        // Away from the Mac for the whole grace.
        XCTAssertTrue(GateNotice.shouldPost(enabled: true, stillWaiting: true,
                                            watch: watch(idle: GateNotice.grace)))
        // Locked, whatever else is true.
        XCTAssertTrue(GateNotice.shouldPost(enabled: true, stillWaiting: true,
                                            watch: watch(locked: true, closed: true)))
    }

    /// Closing the panel on the card is a choice made by somebody who saw it.
    func testClosingThePanelOnTheCardIsNotToldAgain() {
        XCTAssertFalse(GateNotice.shouldPost(enabled: true, stillWaiting: true,
                                             watch: watch(panel: false, closed: true)))
    }

    func testTheSettingAndTheGateItselfCanEachStopIt() {
        let away = watch(panel: false, pointer: false, idle: 600)
        XCTAssertFalse(GateNotice.shouldPost(enabled: false, stillWaiting: true, watch: away))
        XCTAssertFalse(GateNotice.shouldPost(enabled: true, stillWaiting: false, watch: away))
    }

    // MARK: - What it offers

    func testAnOrdinaryShortCommandCanBeApprovedFromTheNotification() {
        XCTAssertEqual(GateNotice.buttons(for: request(command: "npm test")), [.approve, .deny, .open])
        XCTAssertEqual(GateNotice.body(for: request(command: "npm test")), "npm test")
    }

    /// The risk floor is "a person always sees this". A banner is not that.
    func testARiskyRequestIsNeverApprovedFromTheNotification() {
        let risky = request(command: "rm -rf ./dist")
        XCTAssertNotNil(RiskAssessor.assess(risky))
        XCTAssertEqual(GateNotice.buttons(for: risky), [.deny, .open])
        XCTAssertFalse(GateNotice.buttons(for: risky).contains(.approve))
        XCTAssertTrue(GateNotice.body(for: risky).hasPrefix("rm -rf ./dist\n"))
    }

    /// Nothing is approved unread: a command the notification cannot show
    /// whole, or a file edit, is answered on the card.
    func testWhatTheNotificationCannotShowWholeIsNotApprovedFromIt() {
        let long = request(command: String(repeating: "a", count: GateNotice.wholeTextLimit + 1))
        XCTAssertEqual(GateNotice.buttons(for: long), [.deny, .open])
        XCTAssertTrue(GateNotice.body(for: long).contains("…"))

        let twoLines = request(command: "echo one\necho two")
        XCTAssertEqual(GateNotice.buttons(for: twoLines), [.deny, .open])
        XCTAssertTrue(GateNotice.body(for: twoLines).hasPrefix("echo one…\n"))

        let edit = request(diff: "+let x = 1", summary: "Edit main.swift")
        XCTAssertEqual(GateNotice.buttons(for: edit), [.deny, .open])
        XCTAssertTrue(GateNotice.body(for: edit).hasPrefix("Edit main.swift\n"))
    }

    func testAQuestionOnlyOpensTheCard() {
        let question = QuestionPrompt(question: "Which database?", options: [])
        XCTAssertEqual(GateNotice.buttons(for: request(question: question)), [.open])
        XCTAssertTrue(GateNotice.body(for: request(question: question)).hasPrefix("Which database?\n"))
    }

    func testTheTitleNamesTheAgentAndTheConversation() {
        XCTAssertEqual(GateNotice.title(agent: "Claude", name: "storefront"), "Claude needs you in “storefront”")
    }

    // MARK: - Taking it back

    func testANotificationWhoseRequestLeftTheCardIsTakenBack() {
        let posted = ["a": "r1", "b": "r2", "c": "r3"]
        // a: still on its card. b: a newer request took the card. c: gone.
        let cards = ["a": "r1", "b": "r9"]
        XCTAssertEqual(GateNotice.ended(posted: posted, cards: cards), ["b", "c"])
    }

    // MARK: - The last minute

    func testTheLastMinuteIsMarkedOnlyWhenThereWasMoreThanAMinute() {
        let deadline = t0.addingTimeInterval(300)
        XCTAssertEqual(GateCountdown.lastMinuteStarts(deadline: deadline, shownAt: t0),
                       t0.addingTimeInterval(240))
        // Shown with a minute or less to go: its arrival was the news.
        XCTAssertNil(GateCountdown.lastMinuteStarts(deadline: t0.addingTimeInterval(60), shownAt: t0))
        XCTAssertNil(GateCountdown.lastMinuteStarts(deadline: t0.addingTimeInterval(30), shownAt: t0))
        XCTAssertNil(GateCountdown.lastMinuteStarts(deadline: nil, shownAt: t0))
    }

    func testTheLastMinuteHasASoundButNoTick() {
        XCTAssertEqual(Moment.gateLastMinute.sound, .needsYou)
        XCTAssertNil(Moment.gateLastMinute.tick)
    }

    // MARK: - A request that went back (AGT-09)

    private func event(_ seq: UInt64, _ kind: AgentEvent.Kind) -> AgentEvent {
        AgentEvent(sessionID: "s", agent: .claudeCode, sequence: seq, timestamp: t0, kind: kind)
    }

    func testARequestThatWentBackSaysWhatItAskedAndWhere() throws {
        var state = SessionState()
        state.apply(event(1, .sessionStarted(project: "storefront", cwd: "/x",
                                             terminal: TerminalInfo(app: "iTerm.app"))))
        state.apply(event(2, .permissionRequested(request(command: "npm run deploy"))))
        state.apply(event(3, .permissionResolved(requestID: "r", decision: .deferred)))

        let session = try XCTUnwrap(state.sessions["s"])
        XCTAssertEqual(AgentInbox.group(of: session), .needsYou)
        let ask = try XCTUnwrap(SessionCardText.handedBackAsk(of: session))
        XCTAssertEqual(ask.heading, "Claude Code is now asking in iTerm")
        XCTAssertEqual(ask.subject, "npm run deploy")
    }

    /// Once the agent moves on, the account goes with it.
    func testTheAccountEndsWhenTheAgentSaysAnythingElse() throws {
        var state = SessionState()
        state.apply(event(1, .sessionStarted(project: "storefront", cwd: "/x",
                                             terminal: TerminalInfo(app: "iTerm.app"))))
        state.apply(event(2, .permissionRequested(request(command: "npm run deploy"))))
        state.apply(event(3, .permissionResolved(requestID: "r", decision: .deferred)))
        state.apply(event(4, .activity(summary: "Running npm run deploy")))

        let session = try XCTUnwrap(state.sessions["s"])
        XCTAssertNil(session.handedBackAsk)
        XCTAssertNil(SessionCardText.handedBackAsk(of: session))
    }

    /// An answered or denied request leaves no such account.
    func testAnAnsweredRequestLeavesNone() throws {
        var state = SessionState()
        state.apply(event(1, .sessionStarted(project: "p", cwd: "/x", terminal: nil)))
        state.apply(event(2, .permissionRequested(request(command: "npm test"))))
        state.apply(event(3, .permissionResolved(requestID: "r", decision: .deny)))
        XCTAssertNil(try XCTUnwrap(state.sessions["s"]).handedBackAsk)
    }

    /// A question that went back keeps its own receipt instead.
    func testAQuestionThatWentBackKeepsItsReceiptInstead() throws {
        var state = SessionState()
        state.apply(event(1, .sessionStarted(project: "p", cwd: "/x", terminal: nil)))
        state.apply(event(2, .permissionRequested(request(question: QuestionPrompt(question: "Which?", options: [])))))
        state.apply(event(3, .permissionResolved(requestID: "r", decision: .deferred)))
        let session = try XCTUnwrap(state.sessions["s"])
        XCTAssertNotNil(session.questionReceipt)
        XCTAssertNil(SessionCardText.handedBackAsk(of: session))
    }
}
