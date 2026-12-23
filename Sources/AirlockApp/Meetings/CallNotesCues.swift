import AirlockCore
import AppKit
import Observation

/// Call notes heard as well as seen, and stopped from the keyboard (review
/// A11Y-04; the rules are `NotesCue`, Core, tested). Settings › Meeting notes
/// holds both switches:
/// - "Play a sound when notes start": a short, quiet sound when notes start
///   listening, played as a system sound so it follows the Mac's alert
///   volume like Airlock's other sounds (`Sounds.play`). On by default.
///   It answers its own switch, not Settings › General › Sounds: it says
///   that something is being heard, which the level was never asked about.
/// - "Shortcut to stop notes": ⌃⌥⌘N by default, registered only while notes
///   are about to start (it skips the countdown) or listening (it stops
///   them). On by default, since it is taken from no app the rest of the time.
///
/// VoiceOver hears the countdown and the start, with the key named.
@MainActor
@Observable
final class CallNotesCues {
    static let shared = CallNotesCues()

    static let soundKey = "meetings.startSound"
    static let stopKeyEnabledKey = "meetings.stopKeyEnabled"
    static let stopKeyKey = "meetings.stopKey"
    /// The sound's file, in Resources/Sounds (made by
    /// `scripts/make-dictation-sounds.py --install-notes`).
    static let soundName = "AirlockNotesStart"

    static var playsSound: Bool { Defaults.bool(soundKey, default: true) }

    var stopKeyEnabled: Bool = Defaults.bool(CallNotesCues.stopKeyEnabledKey, default: true) {
        didSet {
            guard stopKeyEnabled != oldValue else { return }
            Defaults.set(stopKeyEnabled, Self.stopKeyEnabledKey)
            apply()
        }
    }

    var stopKey: GlobalHotkey.Binding = Defaults.binding(CallNotesCues.stopKeyKey,
                                                         default: .controlOptionCommandN) {
        didSet {
            guard stopKey != oldValue else { return }
            Defaults.setBinding(stopKey, Self.stopKeyKey)
            apply()
        }
    }

    /// Why the key could not be held the last time it was wanted, for
    /// Settings (`GlobalHotkey.lastError`).
    private(set) var stopKeyError: String?

    /// The key's spoken name, or nil while it is switched off: a key that
    /// does nothing is never promised.
    var spokenStopKey: String? { stopKeyEnabled ? stopKey.spokenName : nil }

    /// The key as printed beside Stop and Skip, or nil when pressing it
    /// would do nothing: switched off, or refused by another app.
    var workingStopKey: String? {
        stopKeyEnabled && stopKeyError == nil ? stopKey.displayName : nil
    }

    @ObservationIgnored private let registration = GlobalHotkey()
    @ObservationIgnored private var phase: MeetingNotesFlow.Phase = .idle
    @ObservationIgnored private var held: NotesCue.KeyPress?
    @ObservationIgnored private var onPress: ((NotesCue.KeyPress) -> Void)?

    /// Called by the notes model on every step: holds or lets go of the key
    /// as the phase asks, and plays and says what a start or a countdown
    /// asks for.
    func follow(_ effects: [MeetingNotesFlow.Effect], from before: MeetingNotesFlow.Phase,
                to after: MeetingNotesFlow.Phase, callTitle: (OngoingCall) -> String,
                onPress: @escaping (NotesCue.KeyPress) -> Void) {
        self.onPress = onPress
        phase = after
        if NotesCue.stopKey(in: after, switchOn: stopKeyEnabled) != held { apply() }

        if NotesCue.playsStartSound(for: effects, switchOn: Self.playsSound) {
            Sounds.play(Self.soundName)
        }
        if NotesCue.playsStartSound(for: effects, switchOn: true) {
            announce(NotesCue.startAnnouncement(key: spokenStopKey))
        }
        if case let .startingSoon(call, _) = after, !Self.sameCountdown(before, after) {
            announce(NotesCue.countdownAnnouncement(call: callTitle(call),
                                                    seconds: Int(MeetingNotesFlow.countdown),
                                                    key: spokenStopKey))
        }
    }

    private static func sameCountdown(_ before: MeetingNotesFlow.Phase, _ after: MeetingNotesFlow.Phase) -> Bool {
        if case .startingSoon = before { return before == after }
        return false
    }

    private func apply() {
        let wanted = NotesCue.stopKey(in: phase, switchOn: stopKeyEnabled)
        held = wanted
        registration.unregister()
        stopKeyError = nil
        guard wanted != nil else { return }
        registration.register(stopKey) { [weak self] in
            guard let self, let press = self.held else { return }
            MeetingDiagnostics.log("notes: stop key pressed (\(press))")
            self.onPress?(press)
        }
        stopKeyError = registration.lastError
    }

    /// High priority: somebody is being listened to, or is about to be.
    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
