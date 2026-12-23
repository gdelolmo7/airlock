import Foundation

/// What is said about a Free call's locked part (`LockedPart`): on the
/// ready card, on the notes window's notice, at the end of the transcript,
/// and on the welcome card once a paid plan opens it.
public enum LockedCallWords {
    /// How many days the part is kept, as said.
    public static var keptDays: Int { Int(CallLock.keptFor / 86_400) }

    /// "Tuesday 27 October".
    public static func day(_ date: Date, timeZone: TimeZone = .current) -> String {
        format("EEEE d MMMM", template: "EEEEdMMMM", date, timeZone)
    }

    /// "9:30".
    public static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        format("H:mm", template: "Hmm", date, timeZone)
    }

    /// In English, the British pattern these sentences were written around;
    /// in any other language, the Mac's own way of writing it.
    private static func format(_ pattern: String, template: String, _ date: Date, _ timeZone: TimeZone) -> String {
        let format = DateFormatter()
        format.timeZone = timeZone
        if Locale.current.language.languageCode == .english {
            format.locale = Locale(identifier: "en_GB")
            format.dateFormat = pattern
        } else {
            format.locale = .current
            format.setLocalizedDateFormatFromTemplate(template)
        }
        return format.string(from: date)
    }

    /// The ready card's line: "The transcript covers the first 60 minutes.
    /// The last 12 are kept until Tuesday 27 October, for Pro."
    public static func ready(minutes: Int, until: Date, timeZone: TimeZone = .current) -> String {
        let untilDay = day(until, timeZone: timeZone)
        return minutes == 1
            ? String(localized: "The transcript covers the first \(PlanLimits.freeNotesListenMinutes) minutes. The last minute is kept until \(untilDay), for Pro.")
            : String(localized: "The transcript covers the first \(PlanLimits.freeNotesListenMinutes) minutes. The last \(minutes) are kept until \(untilDay), for Pro.")
    }

    /// Said after the window's "These notes cover the first 60 minutes…"
    /// while the part is kept.
    public static func kept(minutes: Int, until: Date, timeZone: TimeZone = .current) -> String {
        let untilDay = day(until, timeZone: timeZone)
        return minutes == 1
            ? String(localized: "The last minute is kept on this Mac until \(untilDay). Pro opens them and writes notes of the whole call.")
            : String(localized: "The last \(minutes) minutes are kept on this Mac until \(untilDay). Pro opens them and writes notes of the whole call.")
    }

    /// The same once its week is over.
    public static func removed(minutes: Int, on date: Date, timeZone: TimeZone = .current) -> String {
        let removedDay = day(date, timeZone: timeZone)
        return minutes == 1
            ? String(localized: "The other minute was kept for \(keptDays) days and removed on \(removedDay).")
            : String(localized: "The other \(minutes) minutes were kept for \(keptDays) days and removed on \(removedDay).")
    }

    /// At the end of the transcript, where the locked part would be.
    public static func waitingTitle(minutes: Int) -> String {
        minutes == 1 ? String(localized: "1 more minute is waiting") : String(localized: "\(minutes) more minutes are waiting")
    }

    /// Under `waitingTitle`: "9:30 to 9:42, kept on this Mac until Tuesday
    /// 27 October. Pro opens them and writes notes of the whole call."
    public static func waitingDetail(from: Date, to: Date, until: Date, timeZone: TimeZone = .current) -> String {
        String(localized: "\(clock(from, timeZone: timeZone)) to \(clock(to, timeZone: timeZone)), kept on this Mac until \(day(until, timeZone: timeZone)). Pro opens them and writes notes of the whole call.")
    }

    /// On the call's page, on a plan that opens locked parts, when it has
    /// not opened (`CallUnlock.Problem`): what happened, in place of "Pro
    /// opens them", which would be telling a subscriber to subscribe.
    public static func problem(_ problem: CallUnlock.Problem, minutes: Int, until: Date,
                               timeZone: TimeZone = .current) -> String {
        switch problem {
        case .unreachable:
            return String(localized: "The rest of this call (\(minutes) min) is kept on this Mac. Airlock couldn't reach its server to open it, and keeps trying.")
        case .licence:
            return String(localized: "The rest of this call (\(minutes) min) is kept on this Mac. Your licence couldn't be checked, so it isn't open yet.")
        case .notPaid:
            return String(localized: "The rest of this call (\(minutes) min) is kept on this Mac. It opens once your subscription's payment has gone through.")
        case .otherMac:
            return String(localized: "The rest of this call (\(minutes) min) is kept on this Mac. Your licence is set up on another Mac, so it can't be opened here yet.")
        case .cantOpen:
            return String(localized: "The rest of this call (\(minutes) min) can't be opened on this Mac. It is removed on \(day(until, timeZone: timeZone)).")
        }
    }

    /// The one button beside `problem`, or nil when there is nothing to do.
    public enum ProblemButton: Equatable, Sendable {
        /// Ask the server again now.
        case tryAgain
        /// Settings › Plans, where the licence and the payment are.
        case plans
    }

    public static func button(for problem: CallUnlock.Problem) -> ProblemButton? {
        switch problem {
        case .unreachable, .licence: .tryAgain
        case .notPaid, .otherMac: .plans
        case .cantOpen: nil
        }
    }

    /// What to say of a part still kept, for a plan: the problem a paid plan
    /// met, or nil for the usual "kept until… Pro opens them".
    public static func problem(of record: MeetingRecord, plan: PlanSnapshot,
                               timeZone: TimeZone = .current) -> (line: String, button: ProblemButton?)? {
        guard let part = record.locked, part.removedAt == nil, CallUnlock.opens(on: plan),
              let found = part.problem, let minutes = record.lockedMinutes else { return nil }
        return (problem(found, minutes: minutes, until: part.keptUntil, timeZone: timeZone), button(for: found))
    }

    /// The welcome card's redo question, for a call a paid plan just opened.
    public static func redoQuestion(title: String, when: String, minutes: Int) -> String {
        String(localized: "Write the notes of “\(title)” (\(when), \(minutes) min) again, for the whole call?")
    }

    /// Under it.
    public static func redoReason(opened minutes: Int) -> String {
        minutes == 1
            ? String(localized: "Free's notes covered the first \(PlanLimits.freeNotesListenMinutes) minutes. The other minute was kept on this Mac, and is open now.")
            : String(localized: "Free's notes covered the first \(PlanLimits.freeNotesListenMinutes) minutes. The other \(minutes) were kept on this Mac, and are open now.")
    }
}
