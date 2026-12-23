import SwiftUI
import AirlockCore

/// Dictation's rows (T) of the inventory.
///
/// **No `DictationModel` is ever built here.** Its init builds the audio
/// engine, the hold-key taps and the speech session, which is the microphone
/// path the gallery must not touch. What the island draws is reachable without
/// it: `ListeningStrip`, `HeardNothingCard` and `HoldNoticeCard` take plain values.
/// What is left is Settings › Dictation, which needs the live model — those
/// rows say so instead of being faked.
@MainActor
enum GalleryDictation {
    static let area = "Dictation"

    static var states: [GalleryState] {
        [
            strip("T1", "Listening, no words yet", words: ""),
            strip("T2", "Listening with words", words: words),
            strip("T3", "No text field (\"Release to copy it\")", words: words, route: .copy),
            strip("T5", "Key released, still finishing the last words", words: words, finishing: true),
            strip("T6", "Tidying up", words: words, listening: false),
            strip("T6a", "Tidying up before any words showed (no grey \"…\" above it)", words: "", listening: false),
            GalleryState("T7", area, "Heard nothing (input fault)") {
                HeardNothingCard(silent: .init(device: "MacBook Pro Microphone", cause: .inputProducedNothing),
                                 chooseInput: {}, dismiss: {})
            },
            GalleryState("T8", area, "Too short") {
                HeardNothingCard(silent: .init(device: "AirPods Pro", cause: .tooShort),
                                 chooseInput: {}, dismiss: {})
            },
            .notYet("T10", area, "Without typing (no Accessibility)",
                    why: "The notch cards are T23 and T23a. The Type for me row in Settings › Dictation: " + needsModel),
            .notYet("T11", area, "Input Monitoring missing / stale",
                    why: "A notification plus the Permissions rows in Settings. " + needsModel),
            notice("T12", "Microphone allowed after macOS's prompt (the hold before was spent on it)",
                   .microphoneAllowed(key: HoldKeyMonitor.Key.control.displayName)),
            notice("T13", "Nothing caught", .nothingCaught(key: HoldKeyMonitor.Key.control.displayName)),
            notice("T14", "Nothing to type into", .copiedNowhereToType),
            notice("T15", "Microphone denied", .microphoneDenied),
            notice("T16", "No speech model", .noSpeechModel(locale: "en_US")),
            notice("T16a", "Speech model downloading", .speechModelDownloading(locale: "ca_ES", percent: 40)),
            notice("T16b", "Speech model downloading, size not known yet",
                   .speechModelDownloading(locale: "ca_ES", percent: nil)),
            notice("T16c", "Speech model didn't download", .speechModelDidNotDownload(locale: "ca_ES")),
            .notYet("T17", area, "No subscription",
                    why: "Retired: nothing locks any more, so a hold is never turned away for the licence."),
            notice("T18", "Microphone failed to start", .microphoneFailedToStart),
            notice("T19", "Five-minute limit (holding)", .reachedLimit(minutes: 5)),
            notice("T19b", "Ten-minute limit (locked on)", .reachedLimit(minutes: 10)),
            notice("T20", "Clean-up failed / unavailable", .tidyingFailed),
            notice("T20a", "Tidying up needs Apple Intelligence, which this Mac can't run (said once)",
                   .tidyingNeedsAppleIntelligence(switchedOff: false, copied: false)),
            notice("T20b", "Tidying up needs Apple Intelligence, switched off, words on the clipboard (said once)",
                   .tidyingNeedsAppleIntelligence(switchedOff: true, copied: true)),
            GalleryState("T21", area, "Secure input on (above the hold it slowed down)") {
                VStack(alignment: .leading, spacing: 8) {
                    HoldNoticeCard(notice: .secureInput(holder: "1Password"))
                    listeningStrip(words: "", route: .type, listening: true)
                }
            },
            notice("T22", "A key or click while talking (words copied, not typed)", .copiedAfterKeyOrClick),
            notice("T23", "Without typing (no Accessibility): words copied, ⌘V pastes", .copiedToPaste),
            notice("T23a", "The first copy without typing: the one-time offer to type", .offerTyping),
            notice("T23b", "Typed, but not seen landing anywhere: words copied too", .copiedNotSeenLanding),
        ]
    }

    private static let needsModel = "That page needs the live dictation model, which starts the audio engine."

    /// A hold's notice, as the notch draws it in place of the strip.
    private static func notice(_ id: String, _ name: String, _ notice: DictationHoldNotice) -> GalleryState {
        GalleryState(id, area, name) { HoldNoticeCard(notice: notice) }
    }

    private static let words = "Can we move Thursday's call to four o'clock and send everyone the new link"

    /// The hold itself, as the open notch draws it. Levels are made-up peaks —
    /// a quiet room, or a mid-sentence wave — scaled the way the live meter is.
    private static func strip(_ id: String, _ name: String, words: String, route: DictationRoute = .type,
                              listening: Bool = true, finishing: Bool = false,
                              locked: Bool = false) -> GalleryState {
        GalleryState(id, area, name) {
            listeningStrip(words: words, route: route, listening: listening, finishing: finishing,
                           locked: locked)
        }
    }

    private static func listeningStrip(words: String, route: DictationRoute,
                                       listening: Bool, finishing: Bool = false,
                                       locked: Bool = false) -> ListeningStrip {
        ListeningStrip(isListening: listening, isFinishing: finishing, isLocked: locked,
                       route: route, destinationName: route == .copy ? "Finder" : "Notes",
                       liveText: words,
                       inputLevels: (words.isEmpty || !listening
                           ? [Float(0.002), 0.003, 0.002]
                           : [Float(0.05), 0.12, 0.08]).map(MicLevel.scale))
    }
}
