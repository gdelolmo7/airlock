import XCTest
@testable import AirlockCore

final class ConversationTests: XCTestCase {
    private func tail(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }

    private let you = #"{"type":"user","message":{"role":"user","content":"fix the footer"}}"#
    private func tool(_ name: String, file: String? = nil) -> String {
        let input = file.map { #"{"file_path":"\#($0)"}"# } ?? "{}"
        return #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"\#(name)","input":\#(input)}]}}"#
    }
    private let result = #"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#
    private let done = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Done. **Footer** fixed."}]}}"#

    func testMessagesWithTheBusyWorkFoldedBetweenThem() {
        let items = Conversation.items(fromTail: tail([
            you, tool("Read", file: "/a"), result, tool("Edit", file: "/a"), result,
            tool("Edit", file: "/a"), result, tool("Write", file: "/b"), result, done,
        ]))
        XCTAssertEqual(items.map(\.kind), [
            .you("fix the footer"),
            .steps(count: 4, filesChanged: 2, last: "Write"),
            .agent("Done. **Footer** fixed."),
        ])
    }

    func testStepsStillRunningCloseTheList() {
        let items = Conversation.items(fromTail: tail([you, tool("Bash")]))
        XCTAssertEqual(items.last?.kind, .steps(count: 1, filesChanged: 0, last: "Bash"))
    }

    func testWhatWasNeverSaidIsLeftOut() {
        let items = Conversation.items(fromTail: tail([
            #"{"type":"user","message":{"content":"<command-name>/clear</command-name>"}}"#,
            #"{"type":"user","isMeta":true,"message":{"content":"Caveat: generated"}}"#,
            #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"helper talk"}]}}"#,
            #"{"type":"summary","summary":"Footer"}"#,
            "not json at all",
            you,
        ]))
        // A command you ran is yours, shown as you typed it.
        XCTAssertEqual(items.map(\.kind), [.you("/clear"), .you("fix the footer")])
    }

    func testOnlyTheLastFewAreKeptAndKeepTheirPlace() {
        let items = Conversation.items(fromTail: tail(Array(repeating: you, count: 5)), limit: 2)
        XCTAssertEqual(items.map(\.id), [3, 4])
    }

    func testTheTailStartsAtAWholeLine() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try tail([you, done]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try XCTUnwrap(Conversation.tail(atPath: file.path, bytes: done.utf8.count + 10))
        XCTAssertEqual(Conversation.items(fromTail: data).map(\.kind), [.agent("Done. **Footer** fixed.")])
        XCTAssertNil(Conversation.tail(atPath: file.path + "-gone"))
    }

    func testTheWordsForFoldedWork() {
        XCTAssertEqual(Conversation.words(steps: 14, filesChanged: 3, last: "Edit"), "14 steps · changed 3 files")
        XCTAssertEqual(Conversation.words(steps: 1, filesChanged: 0, last: "Bash"), "1 step · Bash")
    }

    // MARK: - Where a reply can go

    private func session(_ terminal: TerminalInfo?, jumpTarget: JumpTarget? = nil) -> AgentSession {
        AgentSession(id: "s", agent: .claudeCode, projectName: "p",
                     terminal: terminal, lastActivity: Date(), jumpTarget: jumpTarget)
    }

    func testAReplyGoesOnlyWhereOneExactPlaceTakesText() {
        XCTAssertEqual(ReplyRoute.route(for: session(TerminalInfo(app: "iTerm.app", tty: "/dev/ttys002"))),
                       .iterm(tty: "/dev/ttys002"))
        XCTAssertEqual(ReplyRoute.route(for: session(TerminalInfo(app: "Apple_Terminal", tty: "/dev/ttys003"))),
                       .terminalApp(tty: "/dev/ttys003"))
        XCTAssertEqual(ReplyRoute.route(for: session(TerminalInfo(app: "ghostty", tty: "/dev/ttys004"),
                                                     jumpTarget: JumpTarget(tmuxPane: "%4"))),
                       .tmux(pane: "%4"))
        // No tab to aim at, or an app that takes no text: no box.
        XCTAssertNil(ReplyRoute.route(for: session(TerminalInfo(app: "iTerm.app", tty: nil))))
        XCTAssertNil(ReplyRoute.route(for: session(TerminalInfo(app: "Orca", tty: "/dev/ttys005"))))
        XCTAssertNil(ReplyRoute.route(for: session(nil)))
    }

    /// No box used to mean no explanation either.
    func testWhereNoBoxShowsItSaysWhereRepliesAreTyped() {
        XCTAssertEqual(ReplyRoute.whyNoBox(for: session(TerminalInfo(app: "ghostty", tty: "/dev/ttys004"))),
                       "Replies to this agent are typed in Ghostty.")
        XCTAssertEqual(ReplyRoute.whyNoBox(for: session(TerminalInfo(app: "vscode", tty: nil))),
                       "Replies to this agent are typed in VS Code.")
        XCTAssertEqual(ReplyRoute.whyNoBox(for: session(nil)),
                       "Replies to this agent are typed in its terminal.")
        // The box is there, so there is nothing to explain.
        XCTAssertNil(ReplyRoute.whyNoBox(for: session(TerminalInfo(app: "iTerm.app", tty: "/dev/ttys002"))))
        // An ended session takes no reply anywhere.
        var ended = session(TerminalInfo(app: "ghostty", tty: "/dev/ttys004"))
        ended.status = .done
        XCTAssertNil(ReplyRoute.whyNoBox(for: ended))
    }

    func testAReplyIsOneLine() {
        XCTAssertEqual(ReplyRoute.oneLine("  yes,\ngo ahead \n"), "yes, go ahead")
        // A pasted Escape would be a keystroke in the agent's terminal.
        XCTAssertEqual(ReplyRoute.oneLine("stop\u{1B}now"), "stop now")
    }

    func testNoReplyIntoASessionThatEnded() {
        var ended = session(TerminalInfo(app: "iTerm.app", tty: "/dev/ttys002"))
        ended.status = .done
        XCTAssertNil(ReplyRoute.route(for: ended))
    }

    func testAMessageThatOpensWithABracketIsStillYours() {
        let typed = #"{"type":"user","message":{"content":"<div> is misaligned"}}"#
        XCTAssertEqual(Conversation.items(fromTail: tail([typed])).map(\.kind), [.you("<div> is misaligned")])
    }
}
