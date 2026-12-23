import Foundation

/// "You're on Pro. Thank you." The notch card after paying: what just
/// unlocked, in the words of the plan's own card, how many recent Free calls
/// the new plan opened (`openedLine`), and one offer to write notes online
/// for every recent call that has none or only the Mac's (`redoCalls`).
///
/// **Only for a bigger plan, and never at launch.** It is raised when a key
/// goes in or a check finds one, and only when that key is a bigger plan than
/// the one before (`due(before:after:)`): the same key pasted twice, a yearly
/// renewal or a late payment going through says nothing. It stays until "Got
/// it", so a card raised while the notch was shut is still there when it
/// opens.
public struct WelcomeCard: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        /// An SF Symbol.
        public let symbol: String
        public let sentence: String
    }

    /// Pro or Lifetime.
    public let plan: AirlockPlan

    /// Nil for Free, which nobody is welcomed to.
    public init?(_ plan: AirlockPlan) {
        guard plan != .free else { return nil }
        self.plan = plan
    }

    /// The small line above the title.
    public var label: String { String(localized: "Welcome to \(plan.label)") }
    public var title: String { String(localized: "You're on \(plan.label). Thank you.") }

    /// What the plan adds over Free, and nothing else. Since
    /// 2026-12-18 Free has every part of Airlock, so a paid plan's rows are
    /// about call notes only: thanking somebody for the clipboard or for
    /// answering every agent would say those had been held back.
    public var rows: [Row] {
        switch plan {
        case .free:
            return []
        case .lifetime:
            // Nothing about notes online: Lifetime writes them on the Mac.
            return [wholeCall,
                    Row(symbol: "waveform", sentence: String(localized: "Notes and to-dos are written on this Mac."))]
        case .pro:
            return [wholeCall,
                    Row(symbol: "sparkles",
                        sentence: String(localized: "Notes and to-dos are written online by the best model we've tested.")),
                    redo, everyMac]
        }
    }

    private var wholeCall: Row {
        Row(symbol: "phone", sentence: String(localized: "Calls are taken whole, however long they run."))
    }

    private var redo: Row {
        Row(symbol: "arrow.clockwise", sentence: String(localized: "Past calls can have their notes written again."))
    }

    private var everyMac: Row {
        Row(symbol: "laptopcomputer", sentence: String(localized: "Works with or without Apple Intelligence."))
    }

    /// The question on the redo row, about one call: "Redo the notes of
    /// “Budget review” (today, 42 min) with the best model?" `when` is
    /// the call's day as the window writes it ("today", "15 October").
    public func redoQuestion(title: String, when: String, minutes: Int) -> String {
        String(localized: "Redo the notes of “\(title)” (\(when), \(minutes) min) with the best model?")
    }

    /// The question about `record`: its name, its day as the Calls tab says
    /// it ("today", "yesterday", "Tue 13 Oct") and how long it ran.
    public func redoQuestion(for record: MeetingRecord, now: Date = Date(),
                             calendar: Calendar = .current) -> String {
        let end = record.endedAt ?? record.startedAt
        let minutes = max(1, Int((end.timeIntervalSince(record.startedAt) / 60).rounded()))
        // Mid-sentence: "Today" becomes "today", a weekday keeps its capital.
        let day = Self.day(of: record, now: now, calendar: calendar)
        // A Free call the new plan just opened: the redo is for all of it.
        if record.openedMinutes != nil {
            return LockedCallWords.redoQuestion(title: MeetingFiles.title(of: record), when: day, minutes: minutes)
        }
        return redoQuestion(title: MeetingFiles.title(of: record), when: day, minutes: minutes)
    }

    /// Under the question about `record`: `redoReason`, or for a call the
    /// new plan just opened, that the rest of it is open now.
    public static func redoReason(for record: MeetingRecord) -> String {
        record.openedMinutes.map { LockedCallWords.redoReason(opened: $0) } ?? redoReason
    }

    /// Under the question. Only the writer is named: a call Free stopped
    /// listening to at its limit has no more words to write from, so
    /// promising the rest of it would be a promise the redo can't keep.
    public static let redoReason = String(localized: "Its notes were written on your Mac.")

    /// The question about a call with a transcript and no notes yet, which
    /// is every Free call since 2026-12-18: these would be its first notes,
    /// so nothing is "redone" and nothing "was written on your Mac".
    public func writeQuestion(title: String, when: String, minutes: Int) -> String {
        String(localized: "Write notes for “\(title)” (\(when), \(minutes) min)?")
    }

    /// Under `writeQuestion`.
    public static let noNotesYet = String(localized: "It has a transcript and no notes yet.")

    // MARK: - The calls the card offers notes for

    /// One call the card can write notes for online.
    public struct RedoCall: Equatable, Sendable {
        public var folder: URL
        public var record: MeetingRecord
        /// Its page has notes (the Mac wrote them, on Lifetime or before
        /// 2026-12-18); otherwise a transcript and a title only.
        public var hasNotes: Bool

        public init(folder: URL, record: MeetingRecord, hasNotes: Bool) {
            self.folder = folder
            self.record = record
            self.hasNotes = hasNotes
        }
    }

    /// How far back the card looks: the week a Free call's sealed part is
    /// kept, and a day. A call older than that is one the person has moved
    /// on from, and its page offers notes anyway.
    public static let looksBack: TimeInterval = CallLock.keptFor + 86_400
    /// The most calls one press writes: each counts toward the month's notes.
    public static let mostCalls = 10

    /// Every recent call the notes window would offer to write online now,
    /// on `plan` (`CallNotesOffers`), newest first. Until 2026-12-21 only the
    /// last call was offered, and every other call a new subscriber had
    /// opened kept its "first 60 minutes" page. `page` reads a call's notes.
    public static func redoCalls(_ calls: [(folder: URL, record: MeetingRecord)],
                                 page: (URL) -> String?, plan: PlanSnapshot,
                                 online: CallNotesOffers.Online, now: Date = Date()) -> [RedoCall] {
        let since = now.addingTimeInterval(-looksBack)
        return calls
            .filter { $0.record.endedAt != nil && $0.record.startedAt >= since }
            .sorted { $0.record.startedAt > $1.record.startedAt }
            .compactMap { call -> RedoCall? in
                let text = page(call.folder)
                let offers = CallNotesOffers.of(call.record, page: text, plan: plan, online: online)
                guard offers.redo == .rewritesOnline else { return nil }
                return RedoCall(folder: call.folder, record: call.record,
                                hasNotes: text.map(MeetingFiles.hasNotes) ?? false)
            }
            .prefix(mostCalls)
            .map { $0 }
    }

    /// The row's offer, for the calls `redoCalls` found.
    public struct Offer: Equatable, Sendable {
        public var question: String
        public var reason: String
        /// "Redo" for notes the Mac wrote, "Write notes" for calls with none.
        public var button: String
        /// Newest first.
        public var folders: [URL]
    }

    /// One call is asked about by name; several in one question, written
    /// one after the other on one press. Nil for none.
    public func offer(_ calls: [RedoCall], now: Date = Date(), calendar: Calendar = .current) -> Offer? {
        guard let first = calls.first else { return nil }
        guard calls.count == 1 else {
            return Offer(question: String(localized: "Write notes for your \(calls.count) calls from the last week?"),
                         reason: String(localized: "Each is written online and counts toward this month's notes."),
                         button: String(localized: "Write notes"), folders: calls.map(\.folder))
        }
        if first.hasNotes {
            return Offer(question: redoQuestion(for: first.record, now: now, calendar: calendar),
                         reason: Self.redoReason(for: first.record), button: String(localized: "Redo"),
                         folders: [first.folder])
        }
        let record = first.record
        let end = record.endedAt ?? record.startedAt
        let minutes = max(1, Int((end.timeIntervalSince(record.startedAt) / 60).rounded()))
        let reason = record.openedMinutes.map { opened in
            opened == 1
                ? String(localized: "It has a transcript and no notes yet. Its last minute was kept on this Mac, and is open now.")
                : String(localized: "It has a transcript and no notes yet. Its last \(opened) minutes were kept on this Mac, and are open now.")
        } ?? Self.noNotesYet
        return Offer(question: writeQuestion(title: MeetingFiles.title(of: record),
                                             when: Self.day(of: record, now: now, calendar: calendar),
                                             minutes: minutes),
                     reason: reason, button: String(localized: "Write notes"), folders: [first.folder])
    }

    /// While they are written: "Writing notes for call 2 of 3…".
    public static func writing(_ number: Int, of count: Int) -> String {
        count == 1 ? String(localized: "Writing them online…")
            : String(localized: "Writing notes for call \(number) of \(count)…")
    }

    /// Once written.
    public static func written(_ count: Int) -> String {
        count == 1 ? String(localized: "New notes are on the call's page.")
            : String(localized: "New notes are on the pages of \(count) calls.")
    }

    /// The one moment that says what upgrading opened: the recent Free calls
    /// whose sealed part a paid plan opened (`MeetingRecord.openedMinutes`),
    /// how many, and how many minutes came back. Nil when none did.
    public static func openedLine(_ calls: [(folder: URL, record: MeetingRecord)], now: Date = Date()) -> String? {
        let since = now.addingTimeInterval(-looksBack)
        let opened = calls.compactMap { $0.record.startedAt >= since ? $0.record.openedMinutes : nil }
        guard !opened.isEmpty else { return nil }
        let minutes = opened.reduce(0, +)
        switch (opened.count, minutes) {
        case (1, 1): return String(localized: "1 call opened: 1 more minute is in its transcript.")
        case (1, _): return String(localized: "1 call opened: \(minutes) more minutes are in its transcript.")
        default: return String(localized: "\(opened.count) calls opened: \(minutes) more minutes are in their transcripts.")
        }
    }

    /// The call's day as the Calls tab says it, lower case mid-sentence.
    private static func day(of record: MeetingRecord, now: Date, calendar: Calendar) -> String {
        var day = CallsCard.dayHeading(record.startedAt, now: now, calendar: calendar)
        if day == String(localized: "Today") || day == String(localized: "Yesterday") { day = day.lowercased() }
        return day
    }
}

extension WelcomeCard {
    /// The card a change of entitlement earns, or nil.
    ///
    /// Only money known to be flowing is welcomed, and only to a plan bigger
    /// than the one before. A late payment going through is not: an overdue
    /// Pro was Pro all along, so the card would announce nothing new.
    public static func due(before: Entitlement, after: Entitlement) -> WelcomeCard? {
        guard after.isPaid else { return nil }
        return after.plan.rank > before.plan.rank ? WelcomeCard(after.plan) : nil
    }
}
