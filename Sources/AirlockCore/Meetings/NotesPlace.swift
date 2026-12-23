import Foundation

/// Where a call's notes will be written, said before they start: under
/// "Take notes" in the notch's offer, and under "Call notes" in Settings.
/// Both used to say "on this Mac" whatever the plan, and on a Mac that
/// can't write notes at all.
public enum NotesPlace: Equatable, Sendable {
    /// Online, or once the Mac is back online: the Mac never writes them
    /// for a plan that has them online.
    case online
    /// On this Mac, with Apple's model.
    case mac
    /// By Claude, with the person's own Anthropic key (`OwnKeyNotes`),
    /// asked first on every plan: the words leave the Mac for Anthropic,
    /// not for Airlock's server.
    case ownKey
    /// Apple Intelligence is switched off: the transcript only, until it is on.
    case needsAppleIntelligence
    /// Nothing writes them: the transcript (and a title) only, and what
    /// would get notes.
    case transcriptOnly(Hint)

    public enum Hint: Equatable, Sendable {
        /// Nothing in this copy would.
        case none
        /// Pro writes them online.
        case upgrade
        /// The plan writes them online, but "Write notes online" is off.
        case switchOn
    }

    /// `online` is the service as this Mac sees it, `plan` the plan's
    /// limits, `availability` Apple's model on this Mac. Only Lifetime,
    /// and a copy with no online notes at all, write them on the Mac
    /// (`PlanLimits.writesNotesOnMac`); every other plan writes them
    /// online or not at all. A month's online notes used up still reads
    /// as online: they are written once they come back. `ownKey`, a key
    /// saved in Settings, comes before all of it.
    public static func of(online: CallNotesOffers.Online, plan: PlanLimits,
                          availability: ModelAvailability, ownKey: Bool = false) -> NotesPlace {
        if ownKey { return .ownKey }
        guard online.exists, !plan.writesNotesOnMac else { return onMac(availability) }
        guard plan.writesNotesOnline else { return .transcriptOnly(.upgrade) }
        return online.settingOn ? .online : .transcriptOnly(.switchOn)
    }

    private static func onMac(_ availability: ModelAvailability) -> NotesPlace {
        switch availability {
        case .needsAppleIntelligence: .needsAppleIntelligence
        case .deviceNotEligible: .transcriptOnly(.none)
        // Still downloading, or a reason this copy doesn't know: the Mac is
        // the place, and the notes say so if it can't.
        case .ready, .modelNotReady, .unknown: .mac
        }
    }

    /// Whether notes and to-dos are written at all, or only a transcript
    /// and a title: "Writing your notes…" or "Saving the transcript…".
    public var writesNotes: Bool {
        switch self {
        case .online, .mac, .ownKey: true
        case .needsAppleIntelligence, .transcriptOnly: false
        }
    }

    /// Under "Take notes" in the notch.
    public var offerLine: String {
        switch self {
        case .ownKey: String(localized: "Words only, no audio kept. Notes are written by Claude with your own key.")
        case .online: String(localized: "Words only, no audio kept. Notes are written online; nothing said is kept there.")
        case .mac: String(localized: "Words only, written on this Mac. No audio is kept.")
        case .needsAppleIntelligence: String(localized: "Words only, no audio kept. Turn on Apple Intelligence for notes and to-dos.")
        case .transcriptOnly(.upgrade): String(localized: "Words only, no audio kept. This Mac keeps the transcript; Pro also writes notes.")
        case .transcriptOnly(.switchOn): String(localized: "Words only, no audio kept. Switch on Write notes online in Settings for notes.")
        case .transcriptOnly(.none): String(localized: "Words only, no audio kept. This Mac keeps the transcript.")
        }
    }

    /// Under the offer line, where a Free user starts a call: the limit and
    /// what happens past it, said before the call rather than at minute 55.
    /// Nil on a plan with no cap, and wherever notes are written (only Free
    /// is capped, and Free writes none). `locks` is whether the rest can be
    /// sealed (the server's key is in this build); without it the notes stop.
    public func limitLine(plan: PlanLimits, locks: Bool) -> String? {
        guard self == .transcriptOnly(.upgrade), plan.notesListenFor != nil else { return nil }
        let minutes = PlanLimits.freeNotesListenMinutes
        return locks
            ? String(localized: "Free keeps the first \(minutes) minutes of each call. The rest is sealed on this Mac for \(LockedCallWords.keptDays) days, for Pro.")
            : String(localized: "Free keeps the first \(minutes) minutes of each call.")
    }

    /// The end of the "Call notes" row in Settings, after "Offers to take
    /// notes when a call starts."
    public var settingsLine: String {
        switch self {
        case .ownKey: String(localized: "Written by Claude with your own key")
        case .online: String(localized: "Written online, or once you're back online")
        case .mac: String(localized: "Written on your Mac")
        case .needsAppleIntelligence: String(localized: "Turn on Apple Intelligence for notes; until then, the transcript only")
        case .transcriptOnly(.upgrade): String(localized: "This Mac keeps the transcript; Pro also writes notes")
        case .transcriptOnly(.switchOn): String(localized: "This Mac keeps the transcript; switch on Write notes online for notes")
        case .transcriptOnly(.none): String(localized: "This Mac keeps the transcript")
        }
    }
}
