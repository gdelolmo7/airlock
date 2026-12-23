import Foundation

/// What the notch says when a hold of the dictation or ask key cannot record,
/// or ends without the words landing where the person expected.
///
/// **Why the notch and not Settings.** A hold happens while you are looking at
/// another app, and the notch is the only part of Airlock you were watching.
/// These sentences used to live only in `DictationModel.statusMessage`, which
/// only Settings › Dictation draws — so a denied microphone, a missing speech
/// model or a cut-off at the limit looked exactly like the key doing nothing.
/// The notch opened (or did not) and closed again without a word.
///
/// The sentences live here rather than beside the view so they can be tested,
/// and so the notch and the gallery cannot word the same problem two ways.
/// Rules 3, 4 and 6 of `docs/how-airlock-talks.md`: plain words, one button
/// named after what it does, never a raw system message.
public enum DictationHoldNotice: Equatable, Sendable {
    /// macOS refused the microphone.
    case microphoneDenied
    /// No on-device speech model for this language, and none obtainable.
    /// Carries the identifier; the sentence says the language by name.
    case noSpeechModel(locale: String)
    /// The language's speech model is still downloading. Not a fault: it
    /// ends by itself, so it has no button.
    case speechModelDownloading(locale: String, percent: Int?)
    /// The language's speech model didn't download; "Try again" fetches it
    /// again.
    case speechModelDidNotDownload(locale: String)
    /// A developer run from source: neither macOS prompt can appear.
    case notBundled
    /// The audio engine would not start — an unusual input, or one busy
    /// elsewhere. What went wrong is in the log; the person gets ours.
    case microphoneFailedToStart
    /// The first hold was spent on macOS's own microphone prompt, and it was
    /// allowed. `key` is the held key's name ("⌃ Control").
    case microphoneAllowed(key: String)
    /// The hold ran and the recogniser found no words. `key` is the held
    /// key's name, so "try again" says which one.
    case nothingCaught(key: String)
    /// Nothing in front could take text, so the words went to the clipboard.
    case copiedNowhereToType
    /// Airlock doesn't type (Accessibility is off), so the words went to the
    /// clipboard. Not a problem: it is how dictation works until the person
    /// asks for typing, which macOS guards with a frightening warning, so it
    /// is never pushed (`offerTyping`, once).
    case copiedToPaste
    /// The first `copiedToPaste`, which also offers typing, once ever. Ignored,
    /// the card goes and the words stay on the clipboard; typing can still be
    /// turned on in Settings › Dictation.
    case offerTyping
    /// A key or a click came while the person was talking. The hold kept
    /// listening, and the words went to the clipboard rather than to wherever
    /// that key or click left the cursor (`HoldInterruption`).
    case copiedAfterKeyOrClick
    /// Airlock typed the words but could not see them arrive anywhere — the
    /// app said a text box had the focus and nothing took them — so they are
    /// on the clipboard too (`DictationLanding`).
    case copiedNotSeenLanding
    /// The dictation reached its ceiling and was typed up to there. `minutes`
    /// is that ceiling: five for a hold, ten when locked on by a tap.
    case reachedLimit(minutes: Int)
    /// Tidying up failed or was refused, so the words went in as spoken.
    case tidyingFailed
    /// "Tidy up what I said" is on and this Mac has no Apple Intelligence to
    /// do it with, so every dictation goes in as spoken. Only Settings said
    /// why, and nobody dictating is looking at Settings. Said once, ever,
    /// after such a dictation (`tidyingOutOfReach`). `switchedOff` is the Mac
    /// that could run it and has it off; `copied` is a dictation that went to
    /// the clipboard because Airlock doesn't type, which this card then says
    /// too, so it never takes the place of where the words are.
    case tidyingNeedsAppleIntelligence(switchedOff: Bool, copied: Bool)
    /// Another app holds secure keyboard input — a password field, usually —
    /// which is why this hold took a second to open. `holder` is that app's
    /// name when it can be found.
    case secureInput(holder: String?)
    /// The person fixed a dictated word by hand, and Airlock offers to keep
    /// the new spelling (`DictationCorrection`). One tap on the button keeps it;
    /// doing nothing keeps nothing.
    case rememberWord(String)
    /// The same, with "Add without asking" on: already kept, and this says so
    /// once, so a word never joins the list unseen.
    case rememberedWord(String)

    /// The one thing the card's button does, when it has one.
    public enum Fix: Equatable, Sendable {
        /// Privacy & Security › Microphone in System Settings.
        case openMicrophoneSettings
        /// Settings › Voice, at the input picker.
        case chooseInput
        /// Settings › Voice, at the language picker.
        case chooseLanguage
        /// Asks for Accessibility and opens its list in System Settings,
        /// the only place macOS turns it on.
        case typeForMe
        /// Puts the fixed word on "Words to know".
        case rememberWord
        /// Settings › Dictation, at "Tidy up what I said", where the switch
        /// and the way to Apple Intelligence are.
        case openTidySettings
        /// Asks macOS for the language's speech model again.
        case retryDownload

        public var button: String {
            switch self {
            case .openMicrophoneSettings: return String(localized: "Open System Settings")
            case .chooseInput: return String(localized: "Choose input…")
            case .chooseLanguage: return String(localized: "Choose language…")
            case .typeForMe: return String(localized: "Type for me")
            case .rememberWord: return String(localized: "Remember")
            case .openTidySettings: return String(localized: "Open Settings")
            case .retryDownload: return String(localized: "Try again")
            }
        }
    }

    /// How it reads at a glance. Only what stops dictation is drawn as a
    /// problem; the rest is news about a hold that worked, and colouring it as
    /// a fault is how a notice trains people to dismiss notices.
    ///
    /// Amber, never red, for the problems: nothing is lost, and the card is
    /// meant to be read calmly.
    public enum Tone: Equatable, Sendable {
        /// Dictation will not work until something is changed.
        case problem
        /// Something to know; nothing is broken.
        case note
    }

    public var sentence: String {
        switch self {
        case .microphoneDenied:
            return String(localized: "Airlock can't use the microphone.")
        case .noSpeechModel(let locale):
            return Self.noSpeechModelSentence(locale: locale)
        case .speechModelDownloading(let locale, let percent):
            return Self.downloadingSentence(locale: locale, percent: percent)
        case .speechModelDidNotDownload(let locale):
            return Self.didNotDownloadSentence(locale: locale)
        case .notBundled:
            return Self.notBundledSentence
        case .microphoneFailedToStart:
            return String(localized: "The microphone couldn't start. Try again in a moment.")
        case .microphoneAllowed(let key):
            return String(localized: "Microphone allowed. Hold \(key) again to dictate.")
        case .nothingCaught(let key):
            return String(localized: "Didn't catch anything. Hold \(key) and try again.")
        case .copiedNowhereToType:
            return String(localized: "There was nowhere to type, so your words are on the clipboard.")
        case .copiedToPaste:
            return Self.onTheClipboardSentence
        case .offerTyping:
            return Self.onTheClipboardSentence + " "
                + String(localized: "Airlock can type them for you instead. macOS will show a stern warning, but Airlock only types what you dictate.")
        case .copiedAfterKeyOrClick:
            return String(localized: "You pressed a key or clicked while talking, so your words are on the clipboard.")
        case .copiedNotSeenLanding:
            return String(localized: "Your words didn't seem to land in a text box, so they're on the clipboard too.")
        case .reachedLimit(let minutes):
            return String(localized: "Dictation stops at \(minutes) minutes. Everything before that was typed.")
        case .tidyingFailed:
            return Self.tidyingFailedSentence
        case .tidyingNeedsAppleIntelligence(let switchedOff, let copied):
            let why = switchedOff
                ? String(localized: "Your words weren't tidied up. That needs Apple Intelligence, which is switched off on this Mac.")
                : String(localized: "Your words weren't tidied up. That needs Apple Intelligence, which this Mac can't run.")
            return copied ? Self.onTheClipboardSentence + " " + why : why
        case .secureInput(let holder):
            if let holder {
                return String(localized: "\(holder) is keeping your typing private, so the notch waits a second before it opens.")
            }
            return String(localized: "Another app is keeping your typing private, so the notch waits a second before it opens.")
        case .rememberWord(let word):
            return String(localized: "You changed a word. Spell it “\(word)” from now on?")
        case .rememberedWord(let word):
            return String(localized: "“\(word)” is in your words now. Dictation will spell it your way.")
        }
    }

    public var fix: Fix? {
        switch self {
        case .microphoneDenied: return .openMicrophoneSettings
        case .microphoneFailedToStart: return .chooseInput
        case .noSpeechModel: return .chooseLanguage
        case .speechModelDidNotDownload: return .retryDownload
        case .offerTyping: return .typeForMe
        case .rememberWord: return .rememberWord
        case .tidyingNeedsAppleIntelligence: return .openTidySettings
        default: return nil
        }
    }

    public var tone: Tone {
        switch self {
        case .microphoneDenied, .noSpeechModel, .speechModelDidNotDownload, .notBundled, .microphoneFailedToStart:
            return .problem
        case .speechModelDownloading,
             .microphoneAllowed, .nothingCaught, .copiedNowhereToType, .copiedAfterKeyOrClick, .copiedNotSeenLanding,
             .copiedToPaste, .offerTyping,
             .reachedLimit, .tidyingFailed, .tidyingNeedsAppleIntelligence, .secureInput, .rememberWord, .rememberedWord:
            return .note
        }
    }

    /// An SF Symbol name. Kept with the sentence so the gallery and the notch
    /// draw the same card from the same value.
    public var icon: String {
        switch self {
        case .microphoneDenied: return "mic.slash"
        case .noSpeechModel: return "globe"
        case .speechModelDownloading: return "arrow.down.circle"
        case .speechModelDidNotDownload: return "wifi.exclamationmark"
        case .notBundled: return "shippingbox"
        case .microphoneFailedToStart: return "mic.badge.xmark"
        case .microphoneAllowed: return "mic"
        case .nothingCaught: return "ear"
        case .copiedNowhereToType, .copiedAfterKeyOrClick, .copiedNotSeenLanding, .copiedToPaste:
            return "doc.on.clipboard"
        case .offerTyping: return "keyboard"
        case .reachedLimit: return "timer"
        case .tidyingFailed, .tidyingNeedsAppleIntelligence: return "wand.and.stars"
        case .secureInput: return "lock"
        case .rememberWord, .rememberedWord: return "character.book.closed"
        }
    }

    /// How long the notch keeps it before closing on its own. Nil for the one
    /// that belongs to a hold still in progress: it goes when the hold does.
    ///
    /// A card with a button stays longer, because reading it and deciding is
    /// slower than reading it — but not for ever: with only one button there is
    /// no other way to close it, and a notch stuck open over your work is a
    /// worse problem than the one it reports.
    public var closesAfter: TimeInterval? {
        if case .secureInput = self { return nil }
        return fix == nil ? 4 : 10
    }

    /// What a readiness blocker says in the notch. Nil for the two a hold never
    /// reports there: a switched-off feature watches no key, and an
    /// unanswered microphone is asked about instead.
    public init?(_ blocker: DictationReadiness.Blocker) {
        switch blocker {
        case .disabled, .microphoneUndetermined: return nil
        case .microphoneDenied: self = .microphoneDenied
        case .noSpeechModel(let locale): self = .noSpeechModel(locale: locale)
        case .speechModelDownloading(let locale, let percent):
            self = .speechModelDownloading(locale: locale, percent: percent)
        case .speechModelDidNotDownload(let locale): self = .speechModelDidNotDownload(locale: locale)
        case .notBundled: self = .notBundled
        }
    }

    /// What to say once a transcript has been delivered, if anything.
    ///
    /// One at a time, so where the words went comes first: a sentence that
    /// was not typed matters more than one typed up to the limit or typed
    /// untidied, and saying "everything before that was typed" over words
    /// that went to the clipboard would be false. `afterKeyOrClick` says why
    /// they were copied, when they were.
    public static func afterDelivery(copied: Bool, afterKeyOrClick: Bool = false,
                                     reachedLimit: Bool, limitMinutes: Int = 5,
                                     tidyingFailed: Bool,
                                     tidyingOutOfReach: DictationHoldNotice? = nil) -> DictationHoldNotice? {
        if copied { return afterKeyOrClick ? .copiedAfterKeyOrClick : .copiedNowhereToType }
        if reachedLimit { return .reachedLimit(minutes: limitMinutes) }
        if tidyingFailed { return .tidyingFailed }
        return tidyingOutOfReach
    }

    /// The one card that says tidying up can't happen on this Mac, or nil.
    ///
    /// Only with the switch on (`wanted`), only where there is no Apple
    /// Intelligence to wait for, and only until it has been said once
    /// (`saidBefore`): after that the row in Settings › Dictation carries it,
    /// and a card after every dictation would be the app nagging about a Mac
    /// the person cannot change. A model that is still downloading says
    /// nothing here: that ends by itself.
    public static func tidyingOutOfReach(_ availability: ModelAvailability, wanted: Bool,
                                         saidBefore: Bool, copied: Bool = false) -> DictationHoldNotice? {
        guard wanted, !saidBefore else { return nil }
        switch availability {
        case .needsAppleIntelligence: return .tidyingNeedsAppleIntelligence(switchedOff: true, copied: copied)
        case .deviceNotEligible: return .tidyingNeedsAppleIntelligence(switchedOff: false, copied: copied)
        case .ready, .modelNotReady, .unknown: return nil
        }
    }

    /// What to say when the words went to the clipboard because Airlock
    /// doesn't type: the offer the first time, ever, and after that only
    /// where they are.
    public static func copiedWithoutTyping(typingOffered: Bool) -> DictationHoldNotice {
        typingOffered ? .copiedToPaste : .offerTyping
    }

    // MARK: - Sentences shared with Settings

    /// Where the words are when Airlock doesn't type: both copy cards open
    /// with it, so the offer never words it a second way.
    static let onTheClipboardSentence = String(localized: "Your words are on the clipboard. ⌘V pastes them.")

    /// Shared with `DictationReadiness.Blocker.message`, so the notch and
    /// Settings never word it two ways.
    static let notBundledSentence = String(localized: "Dictation only works in the installed Airlock app.")

    /// Shared with `CleanupService`, which puts the same words in Settings.
    public static let tidyingFailedSentence =
        String(localized: "Tidying up didn't work, so your words were typed as you said them.")

    /// The language by name, never the identifier: `en_US` is how the speech
    /// framework spells it, not how anyone does.
    ///
    /// Named in `displayLocale`, which is the person's own — so a Spanish Mac
    /// reads "inglés (Estados Unidos)" — and a parameter so the test can pin it.
    static func noSpeechModelSentence(locale: String, displayLocale: Locale = .current) -> String {
        String(localized: "Dictation isn't available in \(languageName(locale, displayLocale: displayLocale)) on this Mac yet. Choose another language to dictate in.")
    }

    /// While the language's model downloads: "Getting Catalan (Spain) ready:
    /// 40%." The percentage only once macOS knows the size.
    static func downloadingSentence(locale: String, percent: Int?,
                                    displayLocale: Locale = .current) -> String {
        let name = languageName(locale, displayLocale: displayLocale)
        guard let percent else {
            return String(localized: "Getting \(name) ready for dictation. It works once that's done.")
        }
        return String(localized: "Getting \(name) ready for dictation: \(percent)%. It works once that's done.")
    }

    /// The download stopped without the model. Not "isn't available": the
    /// Mac can do this language, it just didn't get it.
    static func didNotDownloadSentence(locale: String, displayLocale: Locale = .current) -> String {
        String(localized: "\(languageName(locale, displayLocale: displayLocale)) didn't download. Check that this Mac is online, then try again.")
    }

    /// "English (United States)" for `en_US`; "your language" when there is no
    /// identifier or nothing can name it — an empty string or a code in the
    /// middle of a sentence is worse than the vaguer phrase. The Mac's own
    /// `en_US@rg=eszzzz` is named too (`SpokenLanguages.plain`).
    public static func languageName(_ identifier: String, displayLocale: Locale = .current) -> String {
        guard let name = SpokenLanguages.name(identifier, displayLocale: displayLocale),
              name != identifier else { return String(localized: "your language") }
        return name
    }
}
