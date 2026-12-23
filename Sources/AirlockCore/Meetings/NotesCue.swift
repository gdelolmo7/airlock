import Foundation

/// How call notes make themselves known beyond the notch, and how they are
/// stopped without the pointer (review A11Y-04; the owner's call 2026-12-21:
/// "Yes, a short one, with a switch").
///
/// Until then, notes were offered and, with "Always", started with nothing
/// to hear: a person looking at the call window, or who cannot see the
/// notch, was being listened to without being told. Three things answer it,
/// each decided here so it can be tested without a call:
/// - **A short, quiet sound when notes start listening**: an offer taken,
///   "Always"'s countdown running out, or "Take notes" pressed. Switched off
///   in Settings › Meeting notes. Not for notes carried on into the same
///   meeting when a call drops and comes straight back: those were heard
///   starting already, and a chime at every headset switch would be noise.
/// - **A key that stops them from any app**, held only while notes are about
///   to start or listening, so it is never taken from other apps the rest
///   of the time. During the countdown it skips; while listening it stops.
/// - **What VoiceOver hears** as the countdown begins and as notes start,
///   naming that key, since a listener has no other way to find it.
public enum NotesCue {
    /// Whether one step of the flow should play the start sound.
    public static func playsStartSound(for effects: [MeetingNotesFlow.Effect], switchOn: Bool) -> Bool {
        guard switchOn else { return false }
        return effects.contains {
            if case .startNotes(_, continuing: false) = $0 { return true }
            return false
        }
    }

    /// What the stop key does when pressed.
    public enum KeyPress: Equatable, Sendable {
        /// "Always"'s countdown is skipped: not now, but the offer stays.
        case skipCountdown
        /// The notes stop and are written, as "Stop" does.
        case stop
    }

    /// What the stop key does in this phase, or nil when it is not held.
    public static func stopKey(in phase: MeetingNotesFlow.Phase, switchOn: Bool) -> KeyPress? {
        guard switchOn else { return nil }
        switch phase {
        case .startingSoon: return .skipCountdown
        case .recording: return .stop
        case .idle, .offering, .writing, .ready, .failed: return nil
        }
    }

    /// Spoken as "Always"'s countdown begins. `key` is the stop key's spoken
    /// name, or nil when it is switched off: a key that does nothing is never
    /// promised.
    public static func countdownAnnouncement(call: String, seconds: Int, key: String?) -> String {
        var sentence = String(localized: "Airlock takes notes of \(call) in \(seconds) seconds.")
        if let key { sentence += " " + String(localized: "Press \(key) to skip.") }
        return sentence
    }

    /// Spoken as notes start listening, beside the sound.
    public static func startAnnouncement(key: String?) -> String {
        var sentence = String(localized: "Airlock is taking notes.")
        if let key { sentence += " " + String(localized: "Press \(key) to stop.") }
        return sentence
    }
}
