import AirlockTestSupport
import XCTest
import AirlockCore
@testable import AirlockApp

/// A waiting request's Mac notification, as the model drives it: posted after
/// the grace only when nobody is looking, taken back when the request leaves
/// its card, and its buttons answering exactly that request like the card.
@MainActor
final class RequestNotificationTests: XCTestCase {
    private var sandbox: TestScratch!

    override func setUp() {
        super.setUp()
        sandbox = TestScratch("airlock-request-notice")
        setenv("AIRLOCK_STATE_HOME", sandbox.root.path, 1)
        setenv("AIRLOCK_POLICY_HOME", sandbox.root.path, 1)
    }

    override func tearDown() {
        unsetenv("AIRLOCK_STATE_HOME")
        unsetenv("AIRLOCK_POLICY_HOME")
        sandbox.remove()
        super.tearDown()
    }

    private struct Posted: Equatable {
        let session: String
        let request: String
        let buttons: [GateNotice.Button]
    }

    private let away = GateNotice.Watch(panelShowsCard: false, pointerOnPanelDisplay: false,
                                        secondsSinceInput: 600, screenLocked: false)
    private let looking = GateNotice.Watch(panelShowsCard: true, pointerOnPanelDisplay: true,
                                           secondsSinceInput: 1, screenLocked: false)

    /// A model with one real (not demo) session waiting on `command`, and
    /// every notification caught instead of posted.
    private func model(command: String, watch: GateNotice.Watch,
                       posted: @escaping (Posted) -> Void,
                       withdrawn: @escaping (String) -> Void = { _ in }) -> AppModel {
        let model = AppModel()
        var state = SessionState()
        let now = Date()
        state.apply(AgentEvent(sessionID: "s", agent: .claudeCode, sequence: 1, timestamp: now,
                               kind: .sessionStarted(project: "storefront", cwd: sandbox.root.path,
                                                     terminal: TerminalInfo(app: "iTerm.app"))))
        state.apply(AgentEvent(sessionID: "s", agent: .claudeCode, sequence: 2, timestamp: now,
                               kind: .permissionRequested(PermissionRequest(
                                   id: "r", toolName: "Bash", summary: "Run shell command",
                                   command: command, createdAt: now))))
        model.preview(state)
        model.noticeGrace = 0
        model.requestNoticesOn = { true }
        model.cardWatch = { watch }
        model.postNotice = { _, _, session, request, buttons in
            posted(Posted(session: session, request: request, buttons: buttons))
        }
        model.withdrawNotice = withdrawn
        return model
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    func testARequestNobodyIsLookingAtIsNotified() async {
        var posted: [Posted] = []
        let model = model(command: "npm test", watch: away) { posted.append($0) }
        model.heard(.started(sessionID: "s", requestID: "r", deadline: Date().addingTimeInterval(300)))
        await settle()
        XCTAssertEqual(posted, [Posted(session: "s", request: "r", buttons: [.approve, .deny, .open])])
    }

    func testACardSomebodyIsReadingIsNotNotified() async {
        var posted: [Posted] = []
        let model = model(command: "npm test", watch: looking) { posted.append($0) }
        model.heard(.started(sessionID: "s", requestID: "r", deadline: Date().addingTimeInterval(300)))
        await settle()
        XCTAssertEqual(posted, [])
    }

    func testTurnedOffMeansNothingIsPosted() async {
        var posted: [Posted] = []
        let model = model(command: "npm test", watch: away) { posted.append($0) }
        model.requestNoticesOn = { false }
        model.heard(.started(sessionID: "s", requestID: "r", deadline: Date().addingTimeInterval(300)))
        await settle()
        XCTAssertEqual(posted, [])
    }

    func testARiskyRequestsNotificationHasNoApprove() async {
        var posted: [Posted] = []
        let model = model(command: "rm -rf ./dist", watch: away) { posted.append($0) }
        model.heard(.started(sessionID: "s", requestID: "r", deadline: Date().addingTimeInterval(300)))
        await settle()
        XCTAssertEqual(posted.first?.buttons, [.deny, .open])
    }

    /// Approve from the notification answers the card, and the notification
    /// is taken back with it.
    func testApproveAnswersTheRequestAndTakesTheNotificationBack() async {
        var withdrawn: [String] = []
        let model = model(command: "npm test", watch: away, posted: { _ in },
                          withdrawn: { withdrawn.append($0) })
        model.heard(.started(sessionID: "s", requestID: "r", deadline: Date().addingTimeInterval(300)))
        await settle()
        XCTAssertEqual(model.postedNotices, ["s": "r"])

        XCTAssertTrue(model.answerFromNotification(sessionID: "s", requestID: "r", decision: .allowOnce))
        XCTAssertNil(model.state.sessions["s"]?.pendingPermission)
        XCTAssertEqual(withdrawn, ["s"])
        XCTAssertEqual(model.postedNotices, [:])
    }

    /// The risk floor holds even if a notification somehow offered Approve.
    func testARiskyRequestIsNeverApprovedFromOutsideItsCard() {
        let model = model(command: "rm -rf ./dist", watch: away, posted: { _ in })
        XCTAssertFalse(model.answerFromNotification(sessionID: "s", requestID: "r", decision: .allowOnce))
        XCTAssertEqual(model.state.sessions["s"]?.pendingPermission?.id, "r", "still waiting on its card")
        XCTAssertTrue(model.answerFromNotification(sessionID: "s", requestID: "r", decision: .deny))
        XCTAssertNil(model.state.sessions["s"]?.pendingPermission)
    }

    /// A notification about a request that has since left its card answers
    /// nothing, and Always is never answered from one.
    func testAnOldNotificationAnswersNothing() {
        let model = model(command: "npm test", watch: away, posted: { _ in })
        XCTAssertFalse(model.answerFromNotification(sessionID: "s", requestID: "older", decision: .allowOnce))
        XCTAssertFalse(model.answerFromNotification(sessionID: "s", requestID: "r", decision: .alwaysAllow))
        XCTAssertEqual(model.state.sessions["s"]?.pendingPermission?.id, "r")
    }

    /// The last minute is marked once, and only for the request still waiting.
    func testTheLastMinuteIsMarkedWhileTheRequestWaits() async {
        let model = model(command: "npm test", watch: looking, posted: { _ in })
        var heard: [String] = []
        model.onLastMinute = { heard.append($0) }
        // Shown with just over a minute left: the last minute starts almost at once.
        model.heard(.started(sessionID: "s", requestID: "r", deadline: Date().addingTimeInterval(60.05)))
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(heard, ["s"])
    }
}
