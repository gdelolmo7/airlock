import Foundation

/// One of the gentle reminders Free gets in the notch now and then.
///
/// **Each names one real thing Pro would have done, about something that
/// happened on this Mac**, never a bare "Upgrade". A reminder that could be
/// shown to anybody is an advert; one that says "3 calls had notes stop at 60
/// minutes" is news about their own month.
///
/// Free's only limits are on call notes (the owner's call, 2026-12-18), so
/// the clipboard's and the agents' cards are gone with the limits they named.
///
/// When one is due is `UpgradeReminders.due`, never the view's choice.
public enum UpgradeReminder: Equatable, Sendable {
    /// What last month on Free let go. At most once a month.
    case monthlyRecap(FreeMonth)
    /// A week on Free without meeting a limit: what Pro would add to the
    /// parts of Airlock this Mac uses. Once, ever, and only to somebody who
    /// has had no other reminder, since those already said it about
    /// something that happened.
    case firstWeek(uses: Set<Use>)

    /// What "Not now" quiets, and what "at most once a week" counts.
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case recap, week
    }

    /// A part of Airlock that Pro does more of, for the week's card.
    public enum Use: String, CaseIterable, Sendable {
        case callNotes

        /// What Pro would change about it, as the end of "On Pro, …".
        var onPro: String {
            switch self {
            case .callNotes: String(localized: "call notes would cover whole calls, with notes and to-dos written for you")
            }
        }
    }

    public var kind: Kind {
        switch self {
        case .monthlyRecap: .recap
        case .firstWeek: .week
        }
    }

    public var title: String {
        switch self {
        case let .monthlyRecap(month):
            month.title
        case .firstWeek:
            String(localized: "A week with Airlock")
        }
    }

    /// The sentence under the title; nil for the recap, which is its lines.
    public var message: String? {
        switch self {
        case .monthlyRecap:
            nil
        case let .firstWeek(uses):
            String(localized: "On Pro, \(Self.list(Use.allCases.filter(uses.contains).map(\.onPro))).")
        }
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ parts: [String]) -> String {
        guard let last = parts.last else { return "" }
        let rest = parts.dropLast()
        return rest.isEmpty ? last : String(localized: "\(rest.joined(separator: ", ")) and \(last)")
    }

    /// Beside the buttons, where "Not now" means something: the week's card
    /// never comes back anyway.
    public var notNowHint: String? {
        kind == .week ? nil : String(localized: "“Not now” hides this for \(UpgradeReminders.notNowDays) days")
    }
}

/// What one month on Free let go, for the recap at the start of the next.
///
/// One figure, a thing Pro would have kept, counted when it happened. Months
/// saved before 2026-12-18 also counted clipboard copies and agents asking in
/// their terminal; those figures are left unread.
public struct FreeMonth: Codable, Equatable, Sendable {
    /// The first moment of the month, in the calendar it was counted in.
    public let month: Date
    /// Calls whose notes stopped at Free's limit.
    public var callsStopped: Int
    /// For each of those calls whose rest was kept sealed on the Mac
    /// (`CallLock`), the day it goes. Nil in months counted before it.
    public var keptUntil: [Date]?

    public init(month: Date, callsStopped: Int = 0, keptUntil: [Date]? = nil) {
        self.month = month
        self.callsStopped = callsStopped
        self.keptUntil = keptUntil
    }

    /// Whether there is anything to say. A month that let nothing go gets no
    /// recap: "0 calls stopped" is an argument for staying on Free.
    public var isWorthShowing: Bool { callsStopped > 0 }

    /// Under the recap's lines (review PLAN-15). The recap shows in the
    /// month after, and a kept rest lasts a week from the call's start, so
    /// most of what it counts is gone by then: it says which, if any, Pro
    /// can still open, and otherwise only what Pro does next time.
    public func closing(now: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let open = (keptUntil ?? []).filter { $0 > now }.sorted()
        guard let first = open.first else { return String(localized: "Next time, Pro keeps the whole call.") }
        var style = Date.FormatStyle(locale: locale, timeZone: timeZone)
        style = style.weekday(.wide).day().month(.wide)
        let day = first.formatted(style)
        if open.count > 1 {
            return String(localized: "Pro can still open the rest of \(open.count) of them. The first goes on \(day).")
        }
        return callsStopped == 1
            ? String(localized: "Pro can still open the rest of it, until \(day).")
            : String(localized: "Pro can still open the rest of one of them, until \(day).")
    }

    /// "Your October on Free". The month in the Mac's language, like the
    /// sentence around it.
    public var title: String { title(timeZone: .current) }

    public func title(timeZone: TimeZone, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(locale: locale, timeZone: timeZone)
        style = style.month(.wide)
        return String(localized: "Your \(month.formatted(style)) on Free")
    }

    /// The recap's rows, skipping any that never happened.
    public var lines: [(count: Int, label: String)] {
        var lines: [(Int, String)] = []
        let minutes = PlanLimits.freeNotesListenMinutes
        if callsStopped > 0 {
            lines.append((callsStopped, callsStopped == 1
                          ? String(localized: "call went past Free's \(minutes) minutes")
                          : String(localized: "calls went past Free's \(minutes) minutes")))
        }
        return lines
    }
}

/// When Free's reminders show, kept in the preferences.
///
/// **At most one a day, counting every kind together** (and the "You're on
/// Free now" card), **and never in the way**: not during a call, not while an
/// agent is asking, never with a sound, never instead of the widgets. "Not
/// now" quiets that kind for `notNowDays`.
///
/// **One shown stays until it is answered**: it comes back at every open,
/// on any day, until "Not now" or "See Pro". It is still the same one, so
/// the day's limit does not hold it back; a glance, or the notch closing as
/// the pointer moves away, does not use it up.
///
/// Pure, like `CloudNotesAllowance.noticeDue`: the app says what happened as
/// it happens, asks `due` when the panel opens, says `shown` once it is on
/// screen, and `notNow` or `answered` when a button is pressed. Every date
/// comes in, so the tests own the clock.
public struct UpgradeReminders: Codable, Equatable, Sendable {
    /// How long "Not now" quiets a kind.
    public static let notNowDays = 14
    /// How long after the first open on Free the week's card may show.
    public static let firstWeekDays = 7

    /// The last reminder of any kind, or the "You're on Free now" card.
    public private(set) var lastShown: Date?
    /// The last time each kind showed, by `Kind.rawValue`.
    public private(set) var shownAt: [String: Date] = [:]
    /// Until when "Not now" quiets each kind, by `Kind.rawValue`.
    public private(set) var quietUntil: [String: Date] = [:]
    /// The month being counted, and the one before it.
    public private(set) var thisMonth: FreeMonth?
    public private(set) var lastMonth: FreeMonth?
    /// The first time the panel opened on Free, which starts the week's card.
    /// Nil in preferences from before it, so a copy already on Free starts
    /// its week the first time it opens after updating.
    public private(set) var firstOpenOnFree: Date?
    /// The kind shown and not yet answered with "Not now" or "See Pro".
    public private(set) var unanswered: UpgradeReminder.Kind?

    public init() {}

    /// Read by hand for one reason: a card left unanswered by an older
    /// version may be of a kind that no longer exists (the clipboard's, the
    /// agents'), and that must clear the card, never throw the rest away.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        lastShown = try box.decodeIfPresent(Date.self, forKey: .lastShown)
        shownAt = try box.decodeIfPresent([String: Date].self, forKey: .shownAt) ?? [:]
        quietUntil = try box.decodeIfPresent([String: Date].self, forKey: .quietUntil) ?? [:]
        thisMonth = try box.decodeIfPresent(FreeMonth.self, forKey: .thisMonth)
        lastMonth = try box.decodeIfPresent(FreeMonth.self, forKey: .lastMonth)
        firstOpenOnFree = try box.decodeIfPresent(Date.self, forKey: .firstOpenOnFree)
        unanswered = try box.decodeIfPresent(String.self, forKey: .unanswered)
            .flatMap(UpgradeReminder.Kind.init(rawValue:))
    }

    // MARK: - What happened

    /// A call's notes stopped at Free's limit. `keptUntil` is when its rest,
    /// kept sealed on the Mac, goes; nil when nothing was kept.
    public mutating func notesStopped(now: Date, keptUntil: Date? = nil, calendar: Calendar = .current) {
        tally(now, calendar) { month in
            month.callsStopped += 1
            if let keptUntil { month.keptUntil = (month.keptUntil ?? []) + [keptUntil] }
        }
    }

    /// The panel opened on Free. Only the first time counts.
    public mutating func openedOnFree(now: Date) {
        if firstOpenOnFree == nil { firstOpenOnFree = now }
    }

    private mutating func tally(_ now: Date, _ calendar: Calendar, _ add: (inout FreeMonth) -> Void) {
        let start = calendar.dateInterval(of: .month, for: now)?.start ?? now
        if let current = thisMonth, !calendar.isDate(current.month, equalTo: start, toGranularity: .month) {
            lastMonth = current
            thisMonth = nil
        }
        var month = thisMonth ?? FreeMonth(month: start)
        add(&month)
        thisMonth = month
    }

    // MARK: - Showing

    /// The reminder to show now, if any. `onFree` is the plan now; `callOn`
    /// any call or notes in the room; `agentAsking` a card or question
    /// waiting on the notch; `uses` the parts of Airlock this Mac uses now
    /// that Pro does more of, for the week's card.
    public func due(onFree: Bool, callOn: Bool, agentAsking: Bool, uses: Set<UpgradeReminder.Use> = [],
                    now: Date, calendar: Calendar = .current) -> UpgradeReminder? {
        guard onFree, !callOn, !agentAsking else { return nil }
        if let kind = unanswered, let again = again(kind, uses: uses, now: now, calendar: calendar) {
            return again
        }
        if let lastShown, calendar.isDate(lastShown, inSameDayAs: now) { return nil }

        if let month = recapMonth(now: now, calendar: calendar), month.isWorthShowing,
           !isQuiet(.recap, now: now),
           !(shownAt[UpgradeReminder.Kind.recap.rawValue].map {
               calendar.isDate($0, equalTo: now, toGranularity: .month)
           } ?? false) {
            return .monthlyRecap(month)
        }
        // Last, and only to somebody nothing has said Pro to yet: no
        // reminder and no "You're on Free now" card, ever. With nothing in
        // use there is nothing true to say, so it waits for something.
        if lastShown == nil, !uses.isEmpty, let first = firstOpenOnFree,
           let weekOn = calendar.date(byAdding: .day, value: Self.firstWeekDays, to: first), now >= weekOn {
            return .firstWeek(uses: uses)
        }
        return nil
    }

    /// The unanswered card as it reads now: last month's figures, what is in
    /// use today. Nil when there is nothing true left
    /// to say with it, and then the usual rules pick.
    private func again(_ kind: UpgradeReminder.Kind, uses: Set<UpgradeReminder.Use>,
                       now: Date, calendar: Calendar) -> UpgradeReminder? {
        switch kind {
        case .recap:
            recapMonth(now: now, calendar: calendar).flatMap { $0.isWorthShowing ? .monthlyRecap($0) : nil }
        case .week:
            uses.isEmpty ? nil : .firstWeek(uses: uses)
        }
    }

    /// The month just before `now`'s, if it was counted.
    func recapMonth(now: Date, calendar: Calendar) -> FreeMonth? {
        guard let before = calendar.date(byAdding: .month, value: -1, to: now) else { return nil }
        return [thisMonth, lastMonth].compactMap { $0 }
            .first { calendar.isDate($0.month, equalTo: before, toGranularity: .month) }
    }

    /// It is on screen: nothing else today, this kind starts its count, and
    /// it comes back at every open until it is answered.
    public mutating func shown(_ reminder: UpgradeReminder, now: Date) {
        lastShown = now
        shownAt[reminder.kind.rawValue] = now
        unanswered = reminder.kind
    }

    /// "See Pro": answered. Its kind's own rule says when it may come again.
    public mutating func answered() {
        unanswered = nil
    }

    /// The Mac is on Pro now: a card waiting for an answer goes.
    public mutating func leftFree() {
        unanswered = nil
    }

    /// Another card about the plan showed ("You're on Free now"): it is the
    /// day's one.
    public mutating func anotherCardShown(now: Date) {
        lastShown = now
    }

    /// "Not now": answered, and this kind is quiet for `notNowDays`.
    public mutating func notNow(_ kind: UpgradeReminder.Kind, now: Date, calendar: Calendar = .current) {
        quietUntil[kind.rawValue] = calendar.date(byAdding: .day, value: Self.notNowDays, to: now)
        if unanswered == kind { unanswered = nil }
    }

    public func isQuiet(_ kind: UpgradeReminder.Kind, now: Date) -> Bool {
        quietUntil[kind.rawValue].map { now < $0 } ?? false
    }
}
