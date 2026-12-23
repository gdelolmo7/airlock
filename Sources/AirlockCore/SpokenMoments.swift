import Foundation

/// A sentence for VoiceOver to say, and how much it may interrupt.
public struct SpokenLine: Equatable, Sendable {
    public enum Priority: Equatable, Sendable {
        /// Said when VoiceOver is free; dropped if something else is said.
        case low
        /// Waits its turn.
        case medium
        /// Interrupts: something is waiting on the person, or failed.
        case high
    }

    public let text: String
    public let priority: Priority

    public init(_ text: String, _ priority: Priority) {
        self.text = text
        self.priority = priority
    }
}

/// What VoiceOver hears when something happens in Airlock (review A11Y-03).
///
/// Before this, it heard about one thing: a request arriving. Everything
/// else that the notch shows by moving, ticking or glowing (an answer taken,
/// a call offered, notes starting and stopping, notes ready, a file landing
/// on the shelf, keep awake switching) passed in silence for somebody who
/// cannot see it. Sound and the trackpad already answer `Moment`s; this is
/// the third listener, and the one with words.
///
/// Pure, so which moments speak and how loudly can be pinned. What is NOT
/// said matters as much: the pointer arriving, a tab change (VoiceOver reads
/// the selected tab itself), a scroll's end and a file hovering are not news.
/// Neither is a copy made in another app: the clipboard sees every ⌘C on the
/// Mac, and "Copied" after each one, from an app nobody was using, is noise.
/// Picking a copy from Airlock's own list is said.
public enum SpokenMoments {
    /// The sentence for a moment, or nil when it is not worth saying.
    ///
    /// `gateArrived` is nil here because it has its own, richer sentence
    /// (`GateAnnouncement`, naming the agent, the risk and the key).
    public static func line(for moment: Moment) -> SpokenLine? {
        switch moment {
        case .approved: SpokenLine(String(localized: "Allowed"), .medium)
        case .denied: SpokenLine(String(localized: "Denied"), .medium)
        case .agentFinished: SpokenLine(String(localized: "An agent finished"), .low)
        case .keepAwakeOn: SpokenLine(String(localized: "Keeping this Mac awake"), .low)
        case .keepAwakeStopped: SpokenLine(String(localized: "Keep awake is off"), .low)
        case .outputSwitched: SpokenLine(String(localized: "Sound output changed"), .low)
        case .gateArrived, .agentFailed, .pointerArrived, .islandOpened, .islandClosed, .tabChanged,
             .listeningStarted, .listeningStopped, .copied, .pastedFromHistory, .fileOver, .fileDropped,
             .dropRefused, .permissionNeeded, .permissionFixed, .usageLimitClose, .scrolledToEnd,
             .gateLastMinute:
            nil
        }
    }

    /// Picking a copy from Airlock's clipboard: it was pasted into the app in
    /// front, or only put on the clipboard (auto-paste off or not allowed).
    public static func picked(pasted: Bool) -> SpokenLine {
        SpokenLine(pasted ? String(localized: "Pasted") : String(localized: "Copied"), .low)
    }

    /// What changed about the call's notes, from one phase to the next.
    /// `title` names the call the way the panel does ("Zoom", or the
    /// calendar's name for it).
    ///
    /// An offer and a countdown interrupt: both wait on the person, and the
    /// countdown starts notes by itself if nobody answers. Starting and
    /// stopping wait their turn. A failure interrupts, with its reason.
    public static func call(from before: MeetingNotesFlow.Phase, to after: MeetingNotesFlow.Phase,
                            title: (OngoingCall) -> String) -> SpokenLine? {
        switch (before, after) {
        case (.offering, .offering), (.startingSoon, .startingSoon), (.recording, .recording),
             (.failed, .failed):
            return nil
        case (_, .offering(let call)):
            return SpokenLine(String(localized: "Take notes of \(title(call))?"), .high)
        case (_, .startingSoon(let call, _)):
            let seconds = Int(MeetingNotesFlow.countdown)
            return SpokenLine(String(localized: "Notes of \(title(call)) start in \(seconds) seconds"), .high)
        case (_, .recording):
            return SpokenLine(String(localized: "Taking notes"), .medium)
        case (.recording, _) where !isFailure(after):
            return SpokenLine(String(localized: "Stopped taking notes"), .medium)
        case (_, .failed(let reason)):
            return SpokenLine(reason, .high)
        default:
            return nil
        }
    }

    /// The compact island's word after a call, said as it appears: notes
    /// ready (with the to-dos), saved without notes, notes later, too little
    /// said, not kept, or stopped. "Writing call notes" is left to the stop
    /// that comes with it (`call(from:to:)`), so the two are not said in a row.
    public static func glance(_ glance: CallNotesGlance) -> SpokenLine? {
        if case .writing = glance { return nil }
        guard let text = CompactSlot.callNotes(glance).accessibilityLabel else { return nil }
        if case .stopped = glance { return SpokenLine(text, .high) }
        return SpokenLine(text, .medium)
    }

    private static func isFailure(_ phase: MeetingNotesFlow.Phase) -> Bool {
        if case .failed = phase { return true }
        return false
    }
}

/// The same sentence twice in a moment is said once. Two paths often reach
/// one event (the drop box's note and the shelf finishing the copy both say
/// "Moved to the shelf"), and VoiceOver repeating itself reads as a glitch.
public struct SpokenDedupe: Sendable {
    public static let window: TimeInterval = 1.5

    private var last: (text: String, at: Date)?

    public init() {}

    public mutating func admit(_ text: String, at now: Date) -> Bool {
        if let last, last.text == text {
            let gap = now.timeIntervalSince(last.at)
            if gap >= 0, gap < Self.window { return false }
        }
        last = (text, now)
        return true
    }
}
