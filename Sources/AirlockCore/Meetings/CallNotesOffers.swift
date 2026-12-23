import Foundation

/// What the notes window offers beside a call's notes, by plan and by what
/// the Mac could write: a look at what Pro writes, notes written again with
/// the better model, or what to do about a Mac that wrote none.
///
/// **Free sees every one of them and is limited**: the better model is
/// offered with a Pro tag and opens the plans, never hidden. Nothing here
/// is offered on notes written online, on notes still waiting to be written
/// online (`CloudNotesRedo` does that by itself), or in a copy with no online
/// notes at all, where the offer would lead nowhere.
///
/// Read from the page on disk and the record beside it, like the window, so
/// a page from before plans gets the same offers as a new one.
public struct CallNotesOffers: Equatable, Sendable {
    /// "Redo with better notes".
    public enum Redo: Equatable, Sendable {
        /// On a plan that doesn't write notes online: opens the plans, with
        /// a Pro tag on the button.
        case opensPlans
        /// Writes these notes again online, counted in this month's.
        case rewritesOnline
    }

    /// A page without notes because nothing was to write them: the Mac had
    /// no model, or the plan has none written.
    public enum Empty: Equatable, Sendable {
        /// The plan has no notes written (Free): Pro writes them online.
        case notesOnPro
        /// Apple Intelligence is switched off: turn it on in System Settings.
        case turnOnAppleIntelligence
        /// This Mac can't run Apple's model: Pro writes them online.
        case cantWriteNotes
    }

    /// What the online notes service can do from this Mac now.
    public struct Online: Equatable, Sendable {
        /// Online notes exist in this copy: switched on, with a server to ask.
        public var exists: Bool
        /// "Write notes online" is on in Settings.
        public var settingOn: Bool
        /// Not to be asked now: this month's are used up, the server said
        /// this licence can't have them, or there is no licence to ask with.
        public var blocked: Bool

        public init(exists: Bool, settingOn: Bool, blocked: Bool) {
            self.exists = exists
            self.settingOn = settingOn
            self.blocked = blocked
        }

        /// A copy with no online notes.
        public static let none = Online(exists: false, settingOn: false, blocked: true)
    }

    /// "See what Pro writes", beside notes the Mac wrote, or no notes, on a
    /// plan that doesn't write them online.
    public var seePro: Bool
    public var redo: Redo?
    public var empty: Empty?
    /// "Try Pro notes on this call, free", on the "Notes and to-dos are on
    /// Pro" card: this Mac's one free try (`FreeNotesTry`).
    public var freeTry: Bool

    public init(seePro: Bool = false, redo: Redo? = nil, empty: Empty? = nil, freeTry: Bool = false) {
        self.seePro = seePro
        self.redo = redo
        self.empty = empty
        self.freeTry = freeTry
    }

    /// Whether the redo button carries the Pro tag: only where it opens
    /// the plans.
    public var redoTagged: Bool { redo == .opensPlans }

    /// What to offer beside `page`, the notes of `record`, on `plan` now.
    /// The plan now, not the one the call started on: a redo is asked for
    /// today, and whoever has stopped paying is shown the plans rather than
    /// a button the server would refuse. `freeTryUsed` is whether this Mac
    /// has had its free try of Pro's notes (`FreeNotesTry.usedKey`); left
    /// out, it counts as had, so nothing offers it by accident.
    public static func of(_ record: MeetingRecord, page: String?, plan: PlanSnapshot,
                          online: Online, freeTryUsed: Bool = true) -> CallNotesOffers {
        notes(of: record, page: page, plan: plan, online: online, freeTryUsed: freeTryUsed)
    }

    private static func notes(of record: MeetingRecord, page: String?, plan: PlanSnapshot,
                              online: Online, freeTryUsed: Bool) -> CallNotesOffers {
        guard let page else { return CallNotesOffers() }
        let writer = record.notesWriter
        let hasNotes = MeetingFiles.hasNotes(page)
        let empty = hasNotes ? nil : empty(of: page)
        let writtenOnline = writer?.place == .online
        let waiting = writer?.waitsForOnline == true
        let writesOnline = plan.limits.writesNotesOnline
        guard online.exists, !writtenOnline, !waiting else { return CallNotesOffers(empty: empty) }

        // Past here, any notes on the page are the Mac's.
        let macNotes = hasNotes
        // Lifetime writes its notes on the Mac by what it is, not for want of
        // paying, and its Plans page offers nothing: no offer leads there.
        let lifetime = plan.plan == .lifetime
        let seePro = !writesOnline && !lifetime && (macNotes || empty == .cantWriteNotes || empty == .notesOnPro)

        var redo: Redo?
        let enoughSaid = NumberedTranscript(record).wordCount >= MeetingNotes.minimumWords
        if record.endedAt != nil, enoughSaid {
            if !writesOnline {
                // The empty card says what Pro does on a Mac that can't
                // write notes; here only notes there are get the button.
                if macNotes, !lifetime { redo = .opensPlans }
            } else if online.settingOn, !online.blocked, writer?.why != .tooLong {
                // Not for a call too long to send: it would fail the same
                // way, and its page already says why.
                // Notes without them too: a call from before this plan, on
                // a Mac with no model, gets its first notes this way.
                redo = .rewritesOnline
            }
        }
        let freeTry = !hasNotes && FreeNotesTry.offered(record, empty: empty, plan: plan, used: freeTryUsed,
                                                        online: online)
        return CallNotesOffers(seePro: seePro, redo: redo, empty: empty, freeTry: freeTry)
    }

    /// Which page without notes this is, from its first paragraph under
    /// the date (`MeetingFiles.titleOnlyLines`, `noModelLines`); nil for
    /// any other.
    static func empty(of page: String) -> Empty? {
        for block in MeetingPage.blocks(of: page) {
            guard case .paragraph(let text) = block else { continue }
            if MeetingFiles.saysNotesOnPro(text) { return .notesOnPro }
            if text.hasPrefix(MeetingFiles.turnOnAppleIntelligence) { return .turnOnAppleIntelligence }
            if text.hasPrefix(MeetingFiles.macCantWriteNotes) { return .cantWriteNotes }
        }
        return nil
    }
}

/// A line under the date that the window draws as a notice of its own
/// rather than as text: how much of the call the notes cover, why they were
/// written on the Mac, why there are none yet. Read back from the page's
/// own wording (`MeetingFiles`), so the file stays the record.
public enum CallNotesNotice: Equatable, Sendable {
    /// "These notes cover the first 60 minutes."
    case cover(String)
    /// The month's online notes ran out, so the Mac wrote these.
    case allowanceUsed(String)
    /// No notes yet: the month's online notes ran out. Without "No notes yet."
    case waitingForAllowance(String)
    /// No notes yet: the online notes service didn't answer.
    case waitingForService(String)
    /// No notes yet: offline when the call ended.
    case waitingForNetwork(String)
    /// No notes yet: Airlock couldn't confirm the Pro payment.
    case waitingForPayment(String)
    /// The Mac's notes, to be written online once it is back online.
    case improvedOnline(String)
    /// No notes, and no more tries: the online notes service couldn't
    /// write them (`MeetingFiles.noNotesGaveUpLine`).
    case gaveUp(String)
    /// The Mac had no model: the window's empty card says it instead
    /// (`CallNotesOffers.Empty`).
    case noModel
    /// These notes were this Mac's one free try of Pro's notes
    /// (`MeetingFiles.freeTryLine`), with "Get Pro" beside it.
    case freeTry(String)

    /// The notice `paragraph` is, or nil for any other line.
    public static func of(_ paragraph: String) -> CallNotesNotice? {
        let text = plain(paragraph)
        let waiting = MeetingFiles.noNotesYet + " "
        if MeetingFiles.saysCover(text) { return .cover(text) }
        if text.hasPrefix(MeetingFiles.allowanceUsedMacLead) { return .allowanceUsed(text) }
        if text == MeetingFiles.offlineLine { return .improvedOnline(text) }
        if text == MeetingFiles.noNotesGaveUpLine { return .gaveUp(text) }
        if text == MeetingFiles.freeTryLine { return .freeTry(text) }
        if text.hasPrefix(MeetingFiles.turnOnAppleIntelligence) || text.hasPrefix(MeetingFiles.macCantWriteNotes)
            || MeetingFiles.saysNotesOnPro(text) {
            return .noModel
        }
        guard text.hasPrefix(waiting) else { return nil }
        let rest = String(text.dropFirst(waiting.count))
        if text == MeetingFiles.noNotesOfflineLine { return .waitingForNetwork(rest) }
        if text == MeetingFiles.noNotesFailedLine { return .waitingForService(rest) }
        if text == MeetingFiles.noNotesPaymentLine { return .waitingForPayment(rest) }
        if text.hasPrefix(MeetingFiles.noNotesAllowanceLead) || text.hasPrefix(MeetingFiles.earlierNoNotesAllowanceLead) {
            return .waitingForAllowance(rest)
        }
        return nil
    }

    /// The page's cards with the notices taken out of the lines above the
    /// first heading, and the notices in the order they were written. The
    /// lines above the first heading go when nothing else is left in them.
    public static func split(_ sections: [MeetingPage.Section])
        -> (notices: [CallNotesNotice], sections: [MeetingPage.Section]) {
        var notices: [CallNotesNotice] = []
        var kept: [MeetingPage.Section] = []
        for section in sections {
            guard section.heading == nil else {
                kept.append(section)
                continue
            }
            let lines = section.lines.filter { line in
                guard case .paragraph(let text) = line.block, let notice = of(text) else { return true }
                notices.append(notice)
                return false
            }
            if !lines.isEmpty { kept.append(MeetingPage.Section(heading: nil, lines: lines)) }
        }
        return (notices, kept)
    }

    /// The words without the italics they are written in.
    public static func plain(_ paragraph: String) -> String {
        var text = Substring(paragraph.trimmingCharacters(in: .whitespaces))
        for mark in ["_", "*"] where text.count > 2 && text.hasPrefix(mark) && text.hasSuffix(mark) {
            text = text.dropFirst().dropLast()
            break
        }
        return String(text)
    }
}
