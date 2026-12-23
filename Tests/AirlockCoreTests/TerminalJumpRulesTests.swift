import XCTest
@testable import AirlockCore

/// Where a session lives, and how a jump finds it: tmux, the editors that
/// pass for VS Code, Warp, and windows told apart by title.
final class TerminalJumpRulesTests: XCTestCase {

    // MARK: - Detecting the terminal (the hook)

    /// tmux started from iTerm keeps iTerm's session id; the pane is the place.
    func testInsideTmuxThePaneIsRecordedNotTheOuterTerminal() {
        let info = TerminalDetection.detect(environment: [
            "TERM_PROGRAM": "tmux",
            "ITERM_SESSION_ID": "w0t0p0:ABC",
            "TMUX": "/private/tmp/tmux-501/default,4321,0",
            "TMUX_PANE": "%3",
        ], tty: "/dev/ttys009", hostApp: nil)
        XCTAssertEqual(info.app, "tmux")
        XCTAssertEqual(info.sessionID, "%3")
        XCTAssertEqual(info.tmuxSocket, "/private/tmp/tmux-501/default")
        XCTAssertEqual(info.tty, "/dev/ttys009")
    }

    /// tmux before 3.2 leaves `TERM_PROGRAM` as the outer terminal's.
    func testOldTmuxIsFoundByTMUXAlone() {
        let info = TerminalDetection.detect(environment: [
            "TERM_PROGRAM": "iTerm.app", "ITERM_SESSION_ID": "x",
            "TMUX": "/tmp/tmux-501/work,1,0", "TMUX_PANE": "%12",
        ], tty: nil, hostApp: "iTerm")
        XCTAssertEqual(info.app, "tmux")
        XCTAssertEqual(info.sessionID, "%12")
        XCTAssertEqual(TerminalJumpPlanner.plan(for: session(info)),
                       .tmux(pane: "%12", socket: "/tmp/tmux-501/work"))
    }

    func testITermAndTerminalKeepTheirOwnNames() {
        let iterm = TerminalDetection.detect(environment: ["TERM_PROGRAM": "iTerm.app", "ITERM_SESSION_ID": "s1"],
                                             tty: "/dev/ttys001", hostApp: "iTerm")
        XCTAssertEqual(iterm.app, "iTerm.app")
        XCTAssertEqual(iterm.sessionID, "s1")
        let terminal = TerminalDetection.detect(environment: ["TERM_PROGRAM": "Apple_Terminal"],
                                                tty: "/dev/ttys002", hostApp: "Terminal")
        XCTAssertEqual(terminal.app, "Apple_Terminal")
    }

    /// Cursor and Windsurf say `vscode`; the app above the agent says which.
    func testCursorIsNotTakenForVSCode() {
        let cursor = TerminalDetection.detect(environment: ["TERM_PROGRAM": "vscode"], tty: nil, hostApp: "Cursor")
        XCTAssertEqual(cursor.app, "Cursor")
        XCTAssertEqual(TerminalName.pretty(cursor.app), "Cursor")
        let windsurf = TerminalDetection.detect(environment: ["TERM_PROGRAM": "vscode"], tty: nil, hostApp: "Windsurf")
        XCTAssertEqual(windsurf.app, "Windsurf")
        let code = TerminalDetection.detect(environment: ["TERM_PROGRAM": "vscode"], tty: nil,
                                            hostApp: "Visual Studio Code")
        XCTAssertEqual(TerminalName.pretty(code.app), "VS Code")
    }

    /// Warp says `WarpTerminal`, which is no app's name.
    func testWarpIsNamedAsTheApp() {
        XCTAssertEqual(TerminalDetection.detect(environment: ["TERM_PROGRAM": "WarpTerminal"],
                                                tty: nil, hostApp: "Warp").app, "Warp")
        // Even when the process tree had nothing to say.
        XCTAssertEqual(TerminalDetection.detect(environment: ["TERM_PROGRAM": "WarpTerminal"],
                                                tty: nil, hostApp: nil).app, "Warp")
        XCTAssertEqual(TerminalName.pretty("WarpTerminal"), "Warp")
    }

    func testNothingKnownIsTheUnknownHost() {
        XCTAssertEqual(TerminalDetection.detect(environment: [:], tty: nil, hostApp: nil).app, HostApp.unknown)
        XCTAssertEqual(TerminalDetection.detect(environment: ["TERM_PROGRAM": ""], tty: nil, hostApp: "Orca").app,
                       "Orca")
    }

    // MARK: - tmux

    func testSocketComesFromTMUX() {
        XCTAssertEqual(TmuxJump.socket(fromTMUX: "/tmp/tmux-501/default,99,0"), "/tmp/tmux-501/default")
        XCTAssertNil(TmuxJump.socket(fromTMUX: nil))
        XCTAssertNil(TmuxJump.socket(fromTMUX: "garbage"))
        XCTAssertEqual(TmuxJump.serverArguments(socket: "/tmp/tmux-501/work"), ["-S", "/tmp/tmux-501/work"])
        XCTAssertEqual(TmuxJump.serverArguments(socket: nil), [])
    }

    /// Only a real pane id is ever handed to tmux.
    func testOnlyAPaneIdIsAPane() {
        XCTAssertTrue(TmuxJump.isPane("%0"))
        XCTAssertTrue(TmuxJump.isPane("%123"))
        XCTAssertFalse(TmuxJump.isPane("%"))
        XCTAssertFalse(TmuxJump.isPane("w0t0p0:ABC"))
        XCTAssertFalse(TmuxJump.isPane("%1; kill-server"))
        XCTAssertFalse(TmuxJump.isPane("-t%1"))
    }

    func testTheWindowAlreadyShowingTheSessionIsChosen() throws {
        let clients = TmuxJump.clients(from: """
        501\t/dev/ttys004\twork\t1700000100
        502\t/dev/ttys007\tblog\t1700000300
        503\t/dev/ttys008\twork\t1700000200

        """)
        XCTAssertEqual(clients.count, 3)
        let pick = try XCTUnwrap(TmuxJump.pickClient(clients, forSession: "work"))
        XCTAssertEqual(pick.client.tty, "/dev/ttys008", "the latest used of the two showing it")
        XCTAssertFalse(pick.switches)
    }

    func testWithNoWindowOnTheSessionTheLatestIsSwitchedToIt() throws {
        let clients = TmuxJump.clients(from: "501\t/dev/ttys004\tblog\t10\n502\t/dev/ttys007\tnotes\t20\n")
        let pick = try XCTUnwrap(TmuxJump.pickClient(clients, forSession: "work"))
        XCTAssertEqual(pick.client.pid, 502)
        XCTAssertTrue(pick.switches)
    }

    func testNoWindowAtAllIsNothingToBringForward() {
        XCTAssertNil(TmuxJump.pickClient(TmuxJump.clients(from: ""), forSession: "work"))
        XCTAssertEqual(TmuxJump.clients(from: "not\ta client\n"), [])
    }

    // MARK: - Windows by title

    func testTheConversationsWindowIsPickedFirst() {
        let titles = ["✳ Fix the checkout total", "✳ Write the blog post", "storefront — zsh"]
        XCTAssertEqual(WindowPick.pick(titles: titles, folder: "storefront", conversation: "Fix the checkout total"), 0)
    }

    func testAnEditorsWindowIsPickedByItsFolder() {
        let titles = ["Cart.swift — storefront", "index.md — blog"]
        XCTAssertEqual(WindowPick.pick(titles: titles, folder: "blog", conversation: nil), 1)
    }

    /// Two windows that could both be it: no guess.
    func testTwoCandidatesAreNoAnswer() {
        let titles = ["storefront — zsh", "storefront — claude"]
        XCTAssertNil(WindowPick.pick(titles: titles, folder: "storefront", conversation: nil))
        XCTAssertNil(WindowPick.pick(titles: titles, folder: "elsewhere", conversation: nil))
        // Too short to mean anything.
        XCTAssertNil(WindowPick.pick(titles: ["a — x", "b — y"], folder: "x", conversation: nil))
    }

    // MARK: - What a failed jump says

    func testAJumpThatFoundNoTabSaysSo() {
        XCTAssertEqual(TerminalTrouble(jumpScriptCode: TerminalTrouble.noSuchObjectCode, app: "iTerm"),
                       .windowNotFound(app: "iTerm"))
        XCTAssertEqual(TerminalTrouble(jumpScriptCode: TerminalTrouble.notPermittedCode, app: "iTerm"),
                       .notAllowed(app: "iTerm"))
        XCTAssertEqual(TerminalTrouble.windowNotFound(app: "Ghostty").sentence,
                       "Couldn't find that window in Ghostty. It may have been closed.")
        XCTAssertTrue(TerminalTrouble.pickWindow(app: "Ghostty").sentence.hasPrefix("Brought Ghostty forward"))
        XCTAssertTrue(TerminalTrouble.tmuxNotAttached.sentence.hasPrefix("Couldn't find that window"))
        XCTAssertFalse(TerminalTrouble.windowNotFound(app: "tmux").opensAutomationSettings)
    }

    private func session(_ terminal: TerminalInfo) -> AgentSession {
        AgentSession(id: "s", agent: .claudeCode, projectName: "p", terminal: terminal, lastActivity: Date())
    }
}
