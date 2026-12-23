import Foundation

/// The Mac notification for a request that has just taken its card.
///
/// **Why it exists.** The island opening and the Needs you sound both assume
/// somebody is in front of the screen the island is on. Away from the Mac, on
/// another display, or with the sound off, a request sat unseen until its
/// `ask_timeout` handed it back to a terminal nobody could see either. A
/// notification is the one channel that survives that.
///
/// **When.** Not at once: the card and the sound get `grace` seconds first, so
/// somebody at the Mac answers on the card and never sees a notification. Then
/// only if the card is not being looked at (`Watch`). The rest of the rules
/// are here so they can be tested; the app only gathers the facts.
public enum GateNotice {
    /// How long the card has on its own before a notification is considered.
    /// Long enough to read a command and press a button, short enough that an
    /// agent is not left waiting for nothing.
    public static let grace: TimeInterval = 8

    /// What the app can see about whether somebody is reading the card.
    public struct Watch: Sendable, Equatable {
        /// The panel is open on the Agents tab, where the card is.
        public var panelShowsCard: Bool
        /// The pointer is on the display the panel is on.
        public var pointerOnPanelDisplay: Bool
        /// Seconds since the last key press, click or pointer move anywhere.
        public var secondsSinceInput: TimeInterval
        /// The screen is locked (or the screen saver asked for a password).
        public var screenLocked: Bool
        /// The person closed the panel by hand while this card was waiting:
        /// they saw it and chose to leave it for now.
        public var closedByHand: Bool

        public init(panelShowsCard: Bool, pointerOnPanelDisplay: Bool,
                    secondsSinceInput: TimeInterval, screenLocked: Bool,
                    closedByHand: Bool = false) {
            self.panelShowsCard = panelShowsCard
            self.pointerOnPanelDisplay = pointerOnPanelDisplay
            self.secondsSinceInput = secondsSinceInput
            self.screenLocked = screenLocked
            self.closedByHand = closedByHand
        }
    }

    /// Whether somebody is (or was just now) looking at the card.
    ///
    /// The panel shows on every Space, so a Space is never the question; a
    /// display is. Looking means: the card is on screen, the pointer is on that
    /// display, and the Mac was used within the grace, unlocked. A person who
    /// closed the panel on the card has seen it and is not told again.
    public static func isSeen(_ watch: Watch) -> Bool {
        if watch.screenLocked { return false }
        if watch.closedByHand { return true }
        return watch.panelShowsCard && watch.pointerOnPanelDisplay
            && watch.secondsSinceInput < grace
    }

    /// The decision, once the grace is over.
    public static func shouldPost(enabled: Bool, stillWaiting: Bool, watch: Watch) -> Bool {
        enabled && stillWaiting && !isSeen(watch)
    }

    // MARK: - What it offers

    /// A button on the notification.
    public enum Button: String, Sendable, CaseIterable {
        case approve, deny, open
    }

    /// The longest text the notification shows whole. Past this, or over more
    /// than one line, the notification cannot show everything the card does,
    /// and nothing is approved unread.
    public static let wholeTextLimit = 120

    /// Which buttons this request gets.
    ///
    /// - A question: only Open. Its answers are choices and words, and they
    ///   belong on the card.
    /// - A request the risk floor marks: Deny and Open, never Approve. The
    ///   floor is "a person always sees this", and a banner a few words wide
    ///   in a corner is not seeing it. Deny is offered because saying no is
    ///   always safe.
    /// - A file edit, or a command too long to show whole: Deny and Open, for
    ///   the same reason — Approve only for what the notification shows in
    ///   full.
    /// - Anything else: Approve, Deny and Open.
    public static func buttons(for request: PermissionRequest) -> [Button] {
        if request.question != nil { return [.open] }
        if RiskAssessor.assess(request) != nil { return [.deny, .open] }
        guard showsWhole(request) else { return [.deny, .open] }
        return [.approve, .deny, .open]
    }

    /// Whether `text(of:)` is the whole of what the card would show.
    public static func showsWhole(_ request: PermissionRequest) -> Bool {
        if request.diff != nil, request.command == nil { return false }
        let full = (request.command ?? request.summary).trimmingCharacters(in: .whitespacesAndNewlines)
        return !full.isEmpty && !full.contains("\n") && full.count <= wholeTextLimit
    }

    // MARK: - Words

    /// "Claude needs you in “storefront”". `agent` and `name` as the row says
    /// them.
    public static func title(agent: String, name: String) -> String {
        String(localized: "\(agent) needs you in “\(name)”")
    }

    /// What is asked: the question, the command, or the request's one line,
    /// shortened to what a notification can hold. Then, when Approve is not
    /// offered, why.
    public static func body(for request: PermissionRequest) -> String {
        let ask = shortened(text(of: request))
        if request.question != nil {
            return ask + "\n" + String(localized: "Open Airlock to answer.")
        }
        if let risk = RiskAssessor.assess(request) {
            return ask + "\n" + String(localized: "Risky (\(risk.reason)): open the card to approve it.")
        }
        if !showsWhole(request) {
            return ask + "\n" + String(localized: "Open the card to read all of it before approving.")
        }
        return ask
    }

    static func text(of request: PermissionRequest) -> String {
        if let question = request.question { return question.question }
        return request.command ?? request.summary
    }

    /// The first line, at most `wholeTextLimit` characters, with an ellipsis
    /// when anything was cut.
    static func shortened(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? trimmed
        let cut = firstLine.count > wholeTextLimit || firstLine != trimmed
        let head = firstLine.count > wholeTextLimit ? String(firstLine.prefix(wholeTextLimit - 1)) : firstLine
        return cut ? head + "…" : head
    }

    // MARK: - Taking it back

    /// The sessions whose notification is about a request that is no longer
    /// on their card: answered on the card, handed back, ended. `posted` is
    /// request id by session id, as posted; `cards` the request on each
    /// session's card now.
    ///
    /// A notification outliving its request would offer Approve on nothing,
    /// and would leave the command in the notification list.
    public static func ended(posted: [String: String], cards: [String: String]) -> [String] {
        posted.compactMap { session, request in cards[session] == request ? nil : session }.sorted()
    }
}

extension GateCountdown {
    /// When the last minute of a request starts, or nil when there is none
    /// worth marking: the request was shown with a minute or less to go (its
    /// arrival is the news then), or the deadline is unknown.
    public static func lastMinuteStarts(deadline: Date?, shownAt: Date) -> Date? {
        guard let deadline else { return nil }
        let start = deadline.addingTimeInterval(-showsWithin)
        return start > shownAt ? start : nil
    }

    /// What VoiceOver says once, when the last minute starts.
    public static var lastMinuteAnnouncement: String {
        String(localized: "One minute left to answer")
    }
}
