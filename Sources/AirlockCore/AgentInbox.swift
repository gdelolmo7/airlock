import Foundation

/// The Agents tab as an inbox: sessions sorted by what they want from you.
///
/// Every session used to get a card the same size, so three of them filled the
/// panel and nothing said where to look first. Only a session waiting on you
/// is worth that room; the rest are a line each.
public enum AgentInbox {
    public enum Group: Sendable, Hashable {
        /// A gate, a question, or the account of one that ended unanswered.
        case needsYou
        case working
        /// Its turn is over, or the session is: nothing is happening in it.
        case finished
    }

    public static func group(of session: AgentSession) -> Group {
        if session.pendingPermission != nil || session.questionReceipt != nil
            || SessionCardText.pillStatus(of: session).wantsAttention { return .needsYou }
        switch session.status {
        case .starting, .running: return .working
        default: return .finished
        }
    }

    /// Every session under its group, in the order they came (which is
    /// already most urgent first).
    public static func grouped(_ sessions: [AgentSession]) -> [Group: [AgentSession]] {
        Dictionary(grouping: sessions, by: group(of:))
    }

    /// What a session's one line says after its name: what it wants, what it
    /// is doing, or the last thing said in it.
    public static func line(of session: AgentSession) -> String? {
        if let request = session.pendingPermission {
            return request.question?.question ?? request.command ?? request.summary
        }
        if let ask = SessionCardText.terminalAsk(of: session) { return ask.subject }
        return SessionCardText.activity(of: session) ?? session.lastResponse ?? session.lastPrompt
    }

    /// The headings: "3 need you", "1 working", "4 finished".
    public static func heading(_ group: Group, count: Int) -> String {
        switch group {
        case .needsYou: return DeskAgentsWords.needYou(count)
        case .working: return DeskAgentsWords.working(count)
        case .finished: return String(localized: "\(count) finished")
        }
    }
}
