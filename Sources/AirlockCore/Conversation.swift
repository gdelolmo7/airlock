import Foundation

/// A session's conversation as a person would retell it: what you said, what
/// the agent said back, and its busy work folded into one line.
///
/// Read from the transcript file Claude Code keeps for every session, so it
/// works wherever the agent runs. Pure: lines in, items out.
public enum Conversation {
    public struct Item: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable {
            case you(String)
            case agent(String)
            /// Tool calls between two messages: how many, how many files they
            /// changed, and what the last one was ("Edit", "Bash").
            case steps(count: Int, filesChanged: Int, last: String)
        }

        public let id: Int
        public let kind: Kind

        public init(id: Int, kind: Kind) {
            self.id = id
            self.kind = kind
        }
    }

    /// How much of the end of a transcript is read. A long session's file runs
    /// to many megabytes, and the panel shows the last few messages.
    public static let tailBytes = 2_000_000
    public static let shown = 30
    /// Past this a message is cut: the panel is for catching up, and a row
    /// thousands of points tall draws black.
    public static let longest = 3000
    private static let userMark = Data(#""type":"user""#.utf8)
    private static let agentMark = Data(#""type":"assistant""#.utf8)

    /// The last `limit` items of a transcript, oldest first.
    public static func items(fromTail data: Data, limit: Int = shown) -> [Item] {
        var kinds: [Item.Kind] = []
        var steps = 0
        var changed: Set<String> = []
        var lastTool = ""

        func closeSteps() {
            guard steps > 0 else { return }
            kinds.append(.steps(count: steps, filesChanged: changed.count, last: lastTool))
            steps = 0
            changed = []
        }

        for line in data.split(separator: UInt8(ascii: "\n")) {
            // Most of a transcript is not conversation (requests, attachments)
            // and some of those lines are huge: skip them unparsed.
            guard line.range(of: userMark) != nil || line.range(of: agentMark) != nil,
                  let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true,
                  let type = entry["type"] as? String, type == "user" || type == "assistant",
                  let message = entry["message"] as? [String: Any] else { continue }

            var text: [String] = []
            if let whole = message["content"] as? String {
                text.append(whole)
            } else if let blocks = message["content"] as? [[String: Any]] {
                for block in blocks {
                    switch block["type"] as? String {
                    case "text":
                        if let words = block["text"] as? String { text.append(words) }
                    case "tool_use":
                        steps += 1
                        lastTool = block["name"] as? String ?? ""
                        if let input = block["input"] as? [String: Any],
                           let file = input["file_path"] as? String,
                           ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(lastTool) {
                            changed.insert(file)
                        }
                    default:
                        break
                    }
                }
            }

            let said = text.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !said.isEmpty else { continue }
            if type == "user" {
                // Only what was typed: a command's output or a reminder the
                // host wrote on the person's behalf is not their message.
                guard case .typed(let words) = SubmittedPrompt.classify(said), !words.isEmpty else { continue }
                closeSteps()
                kinds.append(.you(String(words.prefix(longest))))
            } else {
                closeSteps()
                kinds.append(.agent(String(said.prefix(longest))))
            }
        }
        closeSteps()

        let first = max(0, kinds.count - limit)
        return kinds[first...].enumerated().map { Item(id: first + $0.offset, kind: $0.element) }
    }

    /// The end of the file at `path`, from the first whole line.
    public static func tail(atPath path: String, bytes: Int = tailBytes) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil,
              var data = try? handle.readToEnd() else { return nil }
        if start > 0, let newline = data.firstIndex(of: UInt8(ascii: "\n")) {
            data = data[data.index(after: newline)...]
        }
        return data
    }

    /// "14 steps · changed 3 files", or "1 step · Bash" when nothing changed.
    public static func words(steps count: Int, filesChanged: Int, last: String) -> String {
        let steps = count == 1 ? String(localized: "1 step") : String(localized: "\(count) steps")
        if filesChanged == 1 { return String(localized: "\(steps) · changed 1 file") }
        if filesChanged > 1 { return String(localized: "\(steps) · changed \(filesChanged) files") }
        return last.isEmpty ? steps : "\(steps) · \(last)"
    }
}

/// Where a typed reply can really be delivered: only the terminals that take
/// text for one exact tab or pane. Everywhere else the panel offers "Open in
/// …" instead of a box that would not send.
public enum ReplyRoute: Equatable, Sendable {
    case iterm(tty: String)
    case terminalApp(tty: String)
    case tmux(pane: String, socket: String? = nil)

    public static func route(for session: AgentSession) -> ReplyRoute? {
        // An ended session's tab is a plain shell again, and a reply typed
        // there would run as a command.
        guard session.status != .done, session.status != .error else { return nil }
        switch TerminalJumpPlanner.plan(for: session) {
        case let .tmux(pane, socket): return .tmux(pane: pane, socket: socket)
        case let .iterm(tty?, _) where !tty.isEmpty: return .iterm(tty: tty)
        case let .terminalApp(tty?) where !tty.isEmpty: return .terminalApp(tty: tty)
        default: return nil
        }
    }

    /// Why there is no reply box, for a session that could be replied to but
    /// not from here: its terminal is not one a typed line can be sent to.
    /// Nil where the box shows, and for a session that has ended, which takes
    /// no reply anywhere.
    ///
    /// The box was simply absent, and the conversation looked like one that
    /// could only be read.
    public static func whyNoBox(for session: AgentSession) -> String? {
        guard session.status != .done, session.status != .error,
              route(for: session) == nil else { return nil }
        if let app = TerminalName.pretty(session.terminal?.app) {
            return String(localized: "Replies to this agent are typed in \(app).")
        }
        return String(localized: "Replies to this agent are typed in its terminal.")
    }

    /// One line, as it is typed: a reply is sent with Return, so a line break
    /// inside it would send the first half alone, and a pasted control
    /// character would be a keystroke in the agent's terminal.
    public static func oneLine(_ text: String) -> String {
        let typed = String(String.UnicodeScalarView(text.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0) ? " " : $0
        }))
        return typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
