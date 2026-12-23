import Foundation

/// What the call pill says about the notes beyond their own mark: a few
/// words in the timer's place for `wordFor`, then, for what stays true, a
/// lasting mark until it no longer is.
///
/// The owner's rule (2026-12-18): on a call nothing may stop, or not
/// happen, without the person being told then, with the reason. The panel
/// says each of these in a sentence; the pill is what says it to somebody
/// who never opens the panel, and it must not open by itself for them (the
/// expansion contract). No sound: this sits beside a call.
public enum CallPillNotice: Equatable, Sendable {
    /// Free's limit, coming or reached (`MeetingNotesFlow.limitWord`).
    case limit(MeetingNotesFlow.LimitWord)
    /// Notes aren't being taken of the call that is on (`MeetingNotesFlow.notesOff`).
    case off(MeetingNotesFlow.NotesOff.Reason)
    /// A side of the call isn't reaching the notes (`CallChannelHealth`).
    case notHeard(Side)
    /// The transcript can't be saved right now (`CallNotesSaving`).
    case notSaving

    public enum Side: Equatable, Sendable {
        case you
        case them
        case both
        /// At a meeting in the room, where the microphone is everybody.
        case room
    }

    /// The colour it is said in: the notes' purple for what Airlock is
    /// doing, grey for what it has stopped doing, amber for what is going
    /// wrong and can be put right.
    public enum Tone: Equatable, Sendable {
        case notes
        case quiet
        case problem
    }

    /// How long the closed notch says the words (`MeetingNotesFlow.LimitWord.pillFor`).
    public static let wordFor = MeetingNotesFlow.LimitWord.pillFor

    /// What there is to say now, the most pressing first: what is being
    /// lost this minute, then what stopped, then the limit.
    /// - `limit`: the flow's word about the plan's limit.
    /// - `saveFailing`: the last save of the transcript failed.
    public static func current(flow: MeetingNotesFlow, limit: MeetingNotesFlow.LimitWord?,
                               health: CallChannelHealth, saveFailing: Bool) -> CallPillNotice? {
        if case let .recording(call, _) = flow.phase {
            if saveFailing { return .notSaving }
            // Paused, nothing is meant to reach the notes.
            if flow.pausedSince == nil {
                let theirs = health.theirsMissing || health.theirsNotAllowed
                if health.yoursMissing {
                    return .notHeard(call.isInPerson ? .room : theirs ? .both : .you)
                }
                if theirs { return .notHeard(.them) }
            }
        }
        if let off = flow.notesOff { return .off(off.reason) }
        return limit.map { .limit($0) }
    }

    public var word: String {
        switch self {
        case .limit(let word): word.pillWord
        // Not a monthly allowance: the call before this one used them.
        case .off(.usedUp): String(localized: "Not listening: follows a \(PlanLimits.freeNotesListenMinutes)-min call")
        case .off(.limit), .off(.sealFailed), .off(.appLetGo): MeetingNotesFlow.LimitWord.stopped.pillWord
        case .off(.silence): String(localized: "Notes stopped: no one spoke")
        case .notHeard(.you): String(localized: "Your side isn't heard")
        case .notHeard(.them): String(localized: "Other side isn't heard")
        case .notHeard(.both): String(localized: "Nothing is heard")
        case .notHeard(.room): String(localized: "Microphone isn't heard")
        case .notSaving: String(localized: "Notes aren't saving")
        }
    }

    /// The sentence for the window beside the call, which has no panel
    /// line: what isn't being written down. Nil for what that window says
    /// its own way (the limit, notes that stopped).
    public var line: String? {
        switch self {
        case .notHeard(.you):
            String(localized: "Your side isn't reaching Airlock. Only the other side is being written down.")
        case .notHeard(.them):
            String(localized: "The other side isn't reaching Airlock. Only your side is being written down.")
        case .notHeard(.both):
            String(localized: "Neither side is reaching Airlock. Nothing is being written down.")
        case .notHeard(.room):
            String(localized: "The microphone isn't reaching Airlock. Nothing is being written down.")
        case .notSaving:
            String(localized: "Airlock can't save this call's notes right now. Check that your Mac has free space. Airlock keeps trying.")
        case .limit, .off:
            nil
        }
    }

    public var tone: Tone {
        switch self {
        case .limit(.stopsSoon), .limit(.locksSoon), .limit(.stillListening), .limit(.opensAfterCall): .notes
        case .limit, .off: .quiet
        case .notHeard, .notSaving: .problem
        }
    }

    /// The pill's mark once the words have had their time: the notes' own
    /// (`flowMark`), unless this stays true and has a mark of its own. A
    /// pause keeps its ring, since it is the one to undo first.
    public func mark(over flowMark: MeetingNotesFlow.PillMark) -> MeetingNotesFlow.PillMark {
        switch self {
        case .notHeard, .notSaving:
            flowMark == .recording || flowMark == .muted ? .problem : flowMark
        case .limit(.stillListening), .limit(.opensAfterCall):
            flowMark == .recording ? .sealed : flowMark
        case .limit, .off:
            flowMark
        }
    }
}

public extension CallPillNotice {
    /// Whether a click on the pill opens the panel while these words are
    /// said, rather than bringing the call forward: Free's limit, coming
    /// or reached, is said whole in the panel, with "See Pro".
    var opensPanel: Bool {
        if case .limit(let word) = self { return word.offersPro }
        return false
    }
}

public extension MeetingNotesFlow.PillMark {
    /// Whether a click on the call pill with this mark opens the panel, where
    /// the offer, the reason or the way on is; otherwise it brings the call
    /// forward. The lock past Free's limit opens the panel too: what it
    /// means and "See Pro" are there, and nowhere in the closed notch.
    var opensPanel: Bool {
        switch self {
        case .ask, .offer, .off, .problem, .sealed: true
        case .none, .startingSoon, .recording, .muted, .paused: false
        }
    }

    /// The pointer's hover text, for a mark that says nothing in words.
    var hoverText: String? {
        switch self {
        case .sealed: String(localized: "Free keeps the first \(PlanLimits.freeNotesListenMinutes) minutes. The rest is sealed on this Mac for Pro. Click for more.")
        default: nil
        }
    }

    /// What VoiceOver says for a mark that is a picture with no word beside
    /// it; nil for the ones the pill's words or timer already say.
    var spokenLabel: String? {
        switch self {
        case .offer: String(localized: "Notes aren't being taken of this call")
        case .off: String(localized: "Notes of this call have stopped")
        case .sealed: String(localized: "The transcript covers the first \(PlanLimits.freeNotesListenMinutes) minutes. The rest is kept.")
        case .problem: String(localized: "Something isn't reaching the notes")
        case .none, .ask, .startingSoon, .recording, .muted, .paused: nil
        }
    }
}

public extension MeetingNotesFlow.NotesOff {
    /// The panel's sentence: what happened, with the reason.
    var line: String {
        let minutes = PlanLimits.freeNotesListenMinutes
        switch reason {
        case .usedUp:
            return call.isInPerson
                ? String(localized: "This meeting follows on from one that used its \(minutes) minutes on Free, so it isn't being written down.")
                : String(localized: "This call follows on from one that used its \(minutes) minutes on Free, so it isn't being written down.")
        case .limit:
            return String(localized: "The transcript stopped at \(minutes) minutes on Free. Nothing said since then is written down.")
        case .sealFailed:
            return String(localized: "The transcript stopped at \(minutes) minutes on Free. The rest of this call couldn't be kept, so nothing said since then is written down.")
        case .silence:
            return String(localized: "Nobody spoke for \(Int(MeetingNotesFlow.silenceLimit / 60)) minutes, so the notes stopped.")
        case .appLetGo:
            return String(localized: "\(call.appName) stopped using the microphone \(Int(MeetingNotesFlow.talkingLimit / 60)) minutes ago, so the notes stopped.")
        }
    }
}
