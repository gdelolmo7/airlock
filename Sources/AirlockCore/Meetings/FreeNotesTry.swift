import Foundation

/// Free's one try of Pro's online notes (the owner's call, 2026-12-21).
///
/// Airlock has no trial, so somebody on Free may have one of their own calls
/// written up the way Pro writes it, once. On a Free call's page where it
/// says notes and to-dos are on Pro, the window offers "Try Pro notes on this
/// call, free" for as long as this Mac has never used it. Pressed, the part
/// of the call Free kept (at most its first 60 minutes) goes to the licence
/// server's `/free-notes`, which writes it exactly as Pro's notes are
/// written, and the page then shows notes and to-dos like a Pro call's, with
/// a line saying this was the one free try (`MeetingFiles.freeTryLine`).
///
/// **The server enforces "once"**, by a hash of the Mac's id in its database
/// and a spend cap a day for all free tries together
/// (`worker/src/freetry.js`). The flag kept here (`usedKey`) is only the fast,
/// offline half: it hides the offer the moment notes come back or the server
/// says this Mac already had its try, and never brings it back.
///
/// The one exception to "Free gets the transcript only": it is not a plan
/// limit, so `PlanLimits` does not change, and `PlansTests` names it.
public enum FreeNotesTry {
    /// How many free tries one Mac has: one.
    public static let timesPerMac = 1

    /// Set once this Mac has had its try, or the server said it had. Never
    /// cleared: the offer does not come back.
    public static let usedKey = "meetings.freeNotesTry.used"

    /// How much of a call is sent: what Free keeps, its first 60 minutes.
    public static var longest: TimeInterval { PlanLimits.freeNotesListen }

    /// The longest prompt sent, a little under the server's
    /// (`FREE_TRY_MAX_PROMPT`, 150,000), counted as the server counts
    /// (`CloudNotes.size`). An hour of fast talk is about 85,000.
    public static let promptLimit = 145_000

    /// Where the request goes, under the licence server's address.
    public static let path = "free-notes"

    // MARK: - When it is offered

    /// Whether `record`'s page offers the free try now: a Free call heard
    /// live (not a recording added by hand), ended, with enough said in its
    /// first 60 minutes, whose page says notes and to-dos are on Pro; on a
    /// Mac on Free that has never had its try, in a copy with online notes,
    /// with "Write notes online" not switched off.
    public static func offered(_ record: MeetingRecord, page: String?, plan: PlanSnapshot, used: Bool,
                               online: CallNotesOffers.Online) -> Bool {
        guard let page, !MeetingFiles.hasNotes(page) else { return false }
        return offered(record, empty: CallNotesOffers.empty(of: page), plan: plan, used: used, online: online)
    }

    static func offered(_ record: MeetingRecord, empty: CallNotesOffers.Empty?, plan: PlanSnapshot, used: Bool,
                        online: CallNotesOffers.Online) -> Bool {
        guard !used, plan.plan == .free, !plan.limits.writesNotesOnline, empty == .notesOnPro,
              online.exists, online.settingOn,
              record.recording == nil, record.endedAt != nil,
              record.notesWriter?.place != .online, record.notesWriter?.waitsForOnline != true
        else { return false }
        return NumberedTranscript(kept(record)).wordCount >= MeetingNotes.minimumWords
    }

    /// `record` with only what Free kept of it: the lines that began in its
    /// first 60 minutes.
    public static func kept(_ record: MeetingRecord) -> MeetingRecord {
        guard record.segments.contains(where: { $0.start >= longest }) else { return record }
        var kept = record
        kept.replaceSegments(with: record.segments.filter { $0.start < longest })
        return kept
    }

    // MARK: - The request

    /// The request's body: the Mac, the meeting and the shape. No token: a
    /// Free Mac has none. No rules: the server's are used.
    public static func requestBody(machine: String, prompt: String, shape: String = CloudNotes.topicsShape) -> Data {
        let body = ["machine": machine, "prompt": prompt, "shape": shape]
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    /// What the server said.
    public enum Reply: Equatable, Sendable {
        /// 200: the notes, as text for `CloudNotes.parse`.
        case notes(text: String, model: String?)
        /// 409: this Mac already had its try.
        case used
        /// 429 `busy`: today's free tries are spent; tomorrow it may go.
        case busy
        /// 413: more than the free try takes.
        case tooLarge
        /// Anything else: a 5xx, the per-address limit, an answer that
        /// can't be read, a timeout.
        case unavailable
        /// The request never left: no network.
        case offline

        public static func read(status: Int, body: Data) -> Reply {
            let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            switch status {
            case 200:
                guard let text = object["notes"] as? String, !text.isEmpty else { return .unavailable }
                return .notes(text: text, model: object["model"] as? String)
            case 409: return object["error"] as? String == "used" ? .used : .unavailable
            case 429: return object["error"] as? String == "busy" ? .busy : .unavailable
            case 413: return .tooLarge
            default: return .unavailable
            }
        }

        /// For the log: the kind only.
        public var logName: String {
            switch self {
            case .notes: "notes"
            case .used: "already used on this Mac"
            case .busy: "busy today"
            case .tooLarge: "too large"
            case .unavailable: "unavailable"
            case .offline: "offline"
            }
        }
    }

    /// Whether this Mac has had its try once `reply` came back: notes came
    /// (the server counted them, whatever becomes of them here), or the
    /// server says it already had it. A busy day, a failure and no network
    /// keep the offer.
    public static func usedAfter(_ reply: Reply) -> Bool {
        switch reply {
        case .notes, .used: true
        case .busy, .tooLarge, .unavailable, .offline: false
        }
    }

    // MARK: - What the window says

    /// What came of pressing it.
    public enum Outcome: Equatable, Sendable {
        /// The notes are on the page.
        case written
        /// The server says this Mac already had its try.
        case used
        /// Today's free tries are spent.
        case busy
        /// The call is longer than the free try takes.
        case tooLong
        case offline
        /// Nothing that holds up came back.
        case failed
    }

    /// What the card says under where the button was, or nil once the notes
    /// are on the page.
    public static func said(_ outcome: Outcome) -> String? {
        switch outcome {
        case .written: nil
        case .used: String(localized: "This Mac has already used its free try of Pro notes.")
        case .busy: String(localized: "Free tries are busy today, try again tomorrow.")
        case .tooLong: String(localized: "This call is too long for the free try.")
        case .offline: String(localized: "This Mac is offline. Try again once it's back online.")
        case .failed: String(localized: "The online notes service didn't answer. Try again in a while.")
        }
    }
}
