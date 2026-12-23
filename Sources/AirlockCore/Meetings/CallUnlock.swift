import CryptoKit
import Foundation

/// What happens to a call's locked part on this Mac: asked to open on a paid
/// plan, removed at the end of its week, left alone otherwise. Pure, so the
/// app's service only carries it out (`CallUnlockService`).
public enum CallUnlock {
    /// The plan opens locked calls: Pro, with money known to be
    /// flowing. The server asks the same of the token (not past its
    /// `checkBy`), so an overdue licence isn't asked for and wouldn't be
    /// answered.
    public static func opens(on plan: PlanSnapshot) -> Bool {
        plan.plan != .free && plan.isPaid
    }

    /// What to do with one call now.
    public enum Step: Equatable, Sendable {
        case nothing
        /// The week is over: the lines and the key go.
        case remove
        /// Ask the server for the key.
        case ask
    }

    /// A call still being heard is left to the notes, which own it; one the
    /// server already said it can't open (`givenUp`) isn't asked again.
    ///
    /// **A part somebody has paid to open is not removed for a failure that
    /// can still be put right** (the owner's rule, 2026-12-18: a call never
    /// loses words). At the end of its week, on a paid plan, with a problem
    /// that may still clear (`Problem.mayStillOpen`), it is kept and asked
    /// for again, for `keepsTryingFor` more. Only one that can never open
    /// goes at its week, and the page says so beforehand.
    public static func step(for record: MeetingRecord, plan: PlanSnapshot, now: Date,
                            givenUp: Bool = false) -> Step {
        guard let part = record.locked, record.endedAt != nil, part.removedAt == nil else { return .nothing }
        let never = givenUp || part.problem == .cantOpen
        let asks = opens(on: plan) && part.key != nil && !never
        if now >= part.keptUntil {
            let stillTrying = asks && part.problem?.mayStillOpen == true
                && now < part.keptUntil.addingTimeInterval(keepsTryingFor)
            return stillTrying ? .ask : .remove
        }
        return asks ? .ask : .nothing
    }

    /// How long past its week a part is kept while a paid plan keeps
    /// failing to open it for a reason that may clear.
    public static let keepsTryingFor: TimeInterval = 7 * 86_400

    /// Why a paid plan hasn't opened a locked part.
    public enum Problem: String, Codable, Equatable, Sendable {
        /// The server couldn't be asked, or didn't answer.
        case unreachable
        /// The licence wasn't accepted.
        case licence
        /// The licence isn't paid up.
        case notPaid
        /// The licence is set up on another Mac.
        case otherMac
        /// The key doesn't open, and asking again won't change that.
        case cantOpen

        /// Whether it may yet open: everything but a key that doesn't.
        public var mayStillOpen: Bool { self != .cantOpen }
    }

    /// What `reply` leaves to say on the call's page; nil when it opened or
    /// its week is over.
    public static func problem(after reply: CallUnlockWire.Reply, outcome: Outcome) -> Problem? {
        switch reply {
        case .key: outcome == .givenUp ? .cantOpen : nil
        case .gone: nil
        case .wontOpen: .cantOpen
        case .badToken: .licence
        case .notPaid: .notPaid
        case .otherMachine: .otherMac
        case .unavailable: .unreachable
        }
    }

    // MARK: - Before it goes

    /// How long before the end of its week the Mac says a part is going.
    public static let warnsBefore: TimeInterval = 86_400

    /// Whether to say now that `record`'s locked part goes tomorrow: once,
    /// in its last day, while it is still there and nothing is opening it.
    /// A paid plan is opening it, or its page says why not.
    public static func warns(_ record: MeetingRecord, plan: PlanSnapshot, now: Date) -> Bool {
        guard let part = record.locked, record.endedAt != nil, part.removedAt == nil, part.key != nil,
              part.warnedAt == nil, !opens(on: plan) else { return false }
        return now >= part.keptUntil.addingTimeInterval(-warnsBefore) && now < part.keptUntil
    }

    /// A Mac notification about a locked part.
    public struct Notice: Equatable, Sendable {
        public var title: String
        public var body: String
    }

    /// The day before: which call (by when it was, never by what was said
    /// in it: a notification can land on a shared screen), how much, and
    /// the way to keep it.
    public static func goesTomorrow(_ record: MeetingRecord, timeZone: TimeZone = .current) -> Notice {
        let when = LockedCallWords.day(record.startedAt, timeZone: timeZone)
        let minutes = record.lockedMinutes ?? 1
        return Notice(
            title: String(localized: "The rest of a call is kept until tomorrow"),
            body: minutes == 1
                ? String(localized: "The last minute of your call on \(when) is removed tomorrow. Pro opens it and writes notes of the whole call.")
                : String(localized: "The last \(minutes) minutes of your call on \(when) are removed tomorrow. Pro opens them and writes notes of the whole call."))
    }

    /// Once it has gone, when nothing said so beforehand (the Mac was off
    /// through its last day).
    public static func wasRemoved(_ record: MeetingRecord, timeZone: TimeZone = .current) -> Notice {
        let when = LockedCallWords.day(record.startedAt, timeZone: timeZone)
        let minutes = record.lockedMinutes ?? 1
        return Notice(
            title: String(localized: "The rest of a call was removed"),
            body: minutes == 1
                ? String(localized: "The last minute of your call on \(when) was kept for \(LockedCallWords.keptDays) days and has been removed. Its notes and the first \(PlanLimits.freeNotesListenMinutes) minutes are still in Calls.")
                : String(localized: "The last \(minutes) minutes of your call on \(when) were kept for \(LockedCallWords.keptDays) days and have been removed. Its notes and the first \(PlanLimits.freeNotesListenMinutes) minutes are still in Calls."))
    }

    /// What came of asking.
    public enum Outcome: Equatable, Sendable {
        /// The call is whole: this many minutes were opened.
        case opened(minutes: Int)
        /// Past its week: removed.
        case removed
        /// It won't open, now or later: don't ask about this call again.
        case givenUp
        /// About the licence, not the call (refused, not paid, another Mac):
        /// stop asking until the plan changes.
        case stop
        /// Couldn't ask: try again later.
        case later
    }

    /// Every one of the part's keys came back (`CallUnlockWire.requestBodies`,
    /// in that order): the lines are opened and the call is whole.
    public static func apply(keys: [Data], to record: inout MeetingRecord) -> Outcome {
        guard let part = record.locked, !keys.isEmpty,
              let lines = try? CallLock.open(part, with: keys.map { SymmetricKey(data: $0) }) else { return .givenUp }
        let minutes = record.lockedMinutes ?? 1
        record.unlock(lines)
        return .opened(minutes: minutes)
    }

    /// `reply` carried out on `record`.
    public static func apply(_ reply: CallUnlockWire.Reply, to record: inout MeetingRecord) -> Outcome {
        guard let part = record.locked else { return .givenUp }
        switch reply {
        case .key(let key):
            return apply(keys: [key], to: &record)
        case .gone:
            // The server's clock says the week is over; the Mac's may lag.
            record.locked?.removeIfDue(at: max(Date(), part.keptUntil))
            return .removed
        case .wontOpen:
            return .givenUp
        case .badToken, .notPaid, .otherMachine:
            return .stop
        case .unavailable:
            return .later
        }
    }
}
