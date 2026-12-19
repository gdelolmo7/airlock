import Foundation

/// What a waiting request's clock did, told by the bridge to whoever draws
/// the card.
///
/// Apart from the event stream on purpose. A request that ran out of time
/// ends with the same event as every other hand-back (the card's ×, its hook
/// going away, the session ending), and the reducer treats them alike. But
/// only this one happened because nobody was looking, so only this one has to
/// be said somewhere else than the row.
public enum GateClock: Sendable, Equatable {
    /// A request took its session's card, and goes back to the agent's own
    /// prompt at `deadline` unless it is answered first.
    case started(sessionID: String, requestID: String, deadline: Date)
    /// It waited `waited` seconds on the card (or, never shown, behind
    /// others) and went back unanswered.
    case ranOut(sessionID: String, requestID: String, agent: AgentKind, waited: TimeInterval)
}

/// The last minute of a waiting request, said on its card.
public enum GateCountdown {
    /// Only this close to the end. Five minutes of a number counting down
    /// beside a command is a hurry nobody asked for; the last minute is news.
    public static let showsWithin: TimeInterval = 60

    /// Whole seconds left, or nil while there is nothing to say: no deadline
    /// known, more than a minute to go, or already over.
    public static func secondsLeft(until deadline: Date?, now: Date) -> Int? {
        guard let deadline else { return nil }
        let left = deadline.timeIntervalSince(now)
        guard left > 0, left <= showsWithin else { return nil }
        return max(1, Int(left.rounded(.up)))
    }

    public static func line(secondsLeft: Int) -> String {
        secondsLeft == 1
            ? String(localized: "Goes back to its terminal in 1 second")
            : String(localized: "Goes back to its terminal in \(secondsLeft) seconds")
    }
}

/// The Mac notification for a request nobody answered in time.
///
/// Never the command: a notification stays on the lock screen and in the
/// list, and what an agent wanted to run is not for either.
public enum GateTimeoutNotice {
    public static var title: String { String(localized: "A request wasn't answered in time") }

    /// `agent` is the agent's name and `name` the session's, as its row says
    /// them.
    public static func body(agent: String, name: String, waited: TimeInterval) -> String {
        let seconds = max(1, Int(waited.rounded()))
        if seconds < 60 {
            return String(localized: "\(agent) waited \(seconds) seconds for an answer in “\(name)”. It is now asking in its terminal.")
        }
        let minutes = Int((Double(seconds) / 60).rounded())
        return minutes == 1
            ? String(localized: "\(agent) waited 1 minute for an answer in “\(name)”. It is now asking in its terminal.")
            : String(localized: "\(agent) waited \(minutes) minutes for an answer in “\(name)”. It is now asking in its terminal.")
    }
}
