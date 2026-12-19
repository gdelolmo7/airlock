import Foundation

/// "You're on Pro. Thank you." The notch card after paying: what just
/// unlocked, in the words of the plan's own card, and an offer to write the
/// last call's notes again with the better model.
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
        Row(symbol: "laptopcomputer", sentence: String(localized: "Works on every Mac, with or without Apple Intelligence."))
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
        var day = CallsCard.dayHeading(record.startedAt, now: now, calendar: calendar)
        // Mid-sentence: "Today" becomes "today", a weekday keeps its capital.
        if day == String(localized: "Today") || day == String(localized: "Yesterday") { day = day.lowercased() }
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

    /// The call the card offers to redo: the last one, when its notes can
    /// be written again online now, on `plan`, the way the notes window
    /// would offer it (`CallNotesOffers`). Nil otherwise, and the card then
    /// has no redo row: an older call is one the person has likely moved on
    /// from, and the window offers it anyway. `page` reads a call's notes.
    public static func redoCall(_ calls: [(folder: URL, record: MeetingRecord)],
                                page: (URL) -> String?, plan: PlanSnapshot,
                                online: CallNotesOffers.Online) -> (folder: URL, record: MeetingRecord)? {
        guard let last = calls.filter({ $0.record.endedAt != nil })
            .max(by: { $0.record.startedAt < $1.record.startedAt }) else { return nil }
        let offers = CallNotesOffers.of(last.record, page: page(last.folder), plan: plan, online: online)
        return offers.redo == .rewritesOnline ? last : nil
    }
}

extension WelcomeCard {
    /// The card a change of entitlement earns, or nil.
    ///
    /// Only money known to be flowing is welcomed, and only to a plan bigger
    /// than the one before. A trial counts as Free here, because it paid for
    /// nothing: buying Pro at the end of one is the purchase this card
    /// thanks. A late payment going through is not: an overdue Pro was Pro
    /// all along, so the card would announce nothing new.
    public static func due(before: Entitlement, after: Entitlement) -> WelcomeCard? {
        guard after.isPaid else { return nil }
        let was: AirlockPlan
        if case .trialing = before { was = .free } else { was = before.plan }
        return after.plan.rank > was.rank ? WelcomeCard(after.plan) : nil
    }
}
