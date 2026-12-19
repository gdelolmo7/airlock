import Foundation

/// Whether the transcript of the call that is on is reaching the disk.
///
/// The notes model writes the transcript a second after every change, so a
/// crash loses a sentence at most. A write that fails (a full disk, a
/// folder that went away) used to be a line in the log: the call went on,
/// the lines went on arriving on screen, and none of them were kept. Now
/// the pill, the panel and the window beside the call say so while it
/// lasts (`CallPillNotice.notSaving`), the save is tried again every
/// `retryEvery`, and it says how much would be lost.
///
/// Pure: the model tells it what happened, with the time.
public struct CallNotesSaving: Equatable, Sendable {
    /// How often a save that failed is tried again, changes or none.
    public static let retryEvery: TimeInterval = 10

    /// Since when saves have failed; nil while the last one worked.
    public private(set) var failingSince: Date?
    /// How many lines the last save that worked held.
    public private(set) var savedLines = 0
    /// Whether any save of this call has worked.
    public private(set) var everSaved = false

    public init() {}

    /// For the state gallery.
    public init(failingSince: Date, savedLines: Int) {
        self.failingSince = failingSince
        self.savedLines = savedLines
        everSaved = true
    }

    public var isFailing: Bool { failingSince != nil }

    public mutating func saved(lines: Int) {
        failingSince = nil
        savedLines = lines
        everSaved = true
    }

    public mutating func failed(at: Date) {
        if failingSince == nil { failingSince = at }
    }

    /// How many of the call's `lines` no save has kept.
    public func unsaved(of lines: Int) -> Int { max(0, lines - savedLines) }

    /// The panel's sentence while saves fail, with how much is at stake;
    /// nil while they work.
    public func line(lines: Int) -> String? {
        guard isFailing else { return nil }
        let fix = String(localized: "Check that your Mac has free space. Airlock keeps trying.")
        let lead: String
        switch unsaved(of: lines) {
        case 0: lead = String(localized: "Airlock can't save this call's notes right now. Everything said so far is saved.")
        case 1: lead = String(localized: "Airlock can't save this call's notes right now. The last line isn't saved yet.")
        case let count: lead = String(localized: "Airlock can't save this call's notes right now. The last \(count) lines aren't saved yet.")
        }
        return lead + " " + fix
    }

    /// What the notes say when they stop for good because nothing could be
    /// saved (`CallLive.Stopped.notSaved`), without promising a transcript
    /// that didn't reach the disk.
    public func stoppedLine(lines: Int) -> String {
        guard isFailing, unsaved(of: lines) > 0 else { return CallLive.Stopped.notSaved }
        return everSaved
            ? String(localized: "Couldn't save the notes, or the end of the transcript. What was saved before is in Calls.")
            : String(localized: "Couldn't save this call. Check that your Mac has free space, then take notes again.")
    }
}
