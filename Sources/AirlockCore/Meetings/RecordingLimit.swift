import Foundation

/// Free's 60 minutes, for a recording added by hand (the owner's call,
/// 2026-12-21: "same 60-minute rule as a live call"). Until then a recording
/// was read whole on Free, so a call recorded with anything else and added
/// as a file had no limit at all.
///
/// As on a live call: the first `cap` seconds are read in plain view, the
/// rest is sealed for Pro (`CallLock`), and the page says how much the
/// transcript covers (`MeetingRecord.stoppedAtLimit`). The week the rest is
/// kept counts from when the recording was added, not from when it was
/// recorded: a voice memo from last month is not gone the moment it is read.
/// With no key to seal it to, the rest is left out, as a live call stops.
public struct RecordingLimit: Sendable {
    /// Seconds into the recording where the plain part ends.
    public let cap: TimeInterval
    /// Seals the rest; nil when it can't be sealed.
    public let sealer: CallLock.Sealer?

    /// The limit for a recording `seconds` long read on `plan`, sealed with
    /// `seal` if it gives a sealer (handed the cap); nil when the plan
    /// reads it whole or it is no longer than the cap.
    public init?(plan: PlanSnapshot, seconds: TimeInterval,
                 seal: (TimeInterval) -> CallLock.Sealer?) {
        guard let cap = plan.limits.notesListenFor, seconds > cap else { return nil }
        self.cap = cap
        sealer = seal(cap)
    }

    /// Before any line: the part is in place, so lines past the cap are
    /// sealed as they arrive.
    public func start(_ record: inout MeetingRecord) {
        if let sealer { record.locked = sealer.part }
    }

    /// One line heard: plain before the cap, sealed or left out after it.
    public func add(_ segment: MeetingSegment, to record: inout MeetingRecord) {
        if let sealer { return record.add(segment, sealing: sealer) }
        guard segment.start < cap else { return }
        record.add(segment)
    }

    /// A line from the other listening: never past the cap in plain text.
    public func addShadow(_ line: MeetingShadowLine, to record: inout MeetingRecord) {
        guard line.segment.start < cap else { return }
        record.addShadow(line)
    }

    /// One side heard again in another language from `seam` on.
    public func switchLanguage(_ record: inout MeetingRecord, of speaker: MeetingSpeaker, at seam: TimeInterval,
                               to language: String, lines: [MeetingSegment], keptAs replaced: String?) {
        if let sealer {
            return record.switchLanguage(of: speaker, at: seam, to: language, lines: lines, keptAs: replaced,
                                         sealing: sealer)
        }
        record.switchLanguage(of: speaker, at: seam, to: language, lines: lines.filter { $0.start < cap },
                              keptAs: replaced)
    }

    /// Read to the end: the page says how much the transcript covers.
    public func finish(_ record: inout MeetingRecord) {
        record.stoppedAtLimit = cap
    }
}
