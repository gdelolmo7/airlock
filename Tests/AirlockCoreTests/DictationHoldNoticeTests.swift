import XCTest
@testable import AirlockCore

/// What the notch says when a hold cannot record, or ends somewhere other
/// than where the words were expected (card B4).
final class DictationHoldNoticeTests: XCTestCase {
    private static let every: [DictationHoldNotice] = [
        .microphoneDenied, .noSpeechModel(locale: "en_US"), .notBundled, .microphoneFailedToStart,
        .microphoneAllowed(key: "⌃ Control"), .nothingCaught(key: "⌃ Control"), .copiedNowhereToType,
        .copiedAfterKeyOrClick, .copiedNotSeenLanding, .reachedLimit(minutes: 5), .reachedLimit(minutes: 10), .tidyingFailed, .secureInput(holder: "1Password"), .secureInput(holder: nil),
        .speechModelDownloading(locale: "ca_ES", percent: 40), .speechModelDownloading(locale: "ca_ES", percent: nil),
        .speechModelDidNotDownload(locale: "ca_ES"),
    ]

    func testTheSentencesTheNotchShows() {
        XCTAssertEqual(DictationHoldNotice.microphoneDenied.sentence, "Airlock can't use the microphone.")
        XCTAssertEqual(DictationHoldNotice.microphoneFailedToStart.sentence,
                       "The microphone couldn't start. Try again in a moment.")
        XCTAssertEqual(DictationHoldNotice.notBundled.sentence,
                       "Dictation only works in the installed Airlock app.")
        XCTAssertEqual(DictationHoldNotice.microphoneAllowed(key: "⌃ Control").sentence,
                       "Microphone allowed. Hold ⌃ Control again to dictate.")
        XCTAssertEqual(DictationHoldNotice.nothingCaught(key: "⌃ Control").sentence,
                       "Didn't catch anything. Hold ⌃ Control and try again.")
        XCTAssertEqual(DictationHoldNotice.secureInput(holder: nil).sentence,
                       "Another app is keeping your typing private, so the notch waits a second before it opens.")
    }

    /// Rules 1 and 3 of `docs/how-airlock-talks.md`: a sentence or two, and
    /// none of the words a person should never meet.
    func testEverySentenceIsShortAndPlain() {
        for notice in Self.every {
            let sentence = notice.sentence
            XCTAssertTrue(sentence.hasSuffix("."), "\(notice) should read as a sentence")
            let sentences = sentence.split(whereSeparator: { $0 == "." }).count
            XCTAssertLessThanOrEqual(sentences, 2, "\(notice): \(sentence)")
            for word in ["error", "failed to", "package-app", "`", "_US", "localizedDescription", "OK"] {
                XCTAssertFalse(sentence.contains(word), "\(notice) says \"\(word)\": \(sentence)")
            }
        }
    }

    /// Rule 4: one button, named after what it does — and only where there is
    /// something to do.
    func testButtonsAreNamedAfterWhatTheyDo() {
        XCTAssertEqual(DictationHoldNotice.microphoneDenied.fix, .openMicrophoneSettings)
        XCTAssertEqual(DictationHoldNotice.microphoneDenied.fix?.button, "Open System Settings")
        XCTAssertEqual(DictationHoldNotice.microphoneFailedToStart.fix, .chooseInput)
        XCTAssertEqual(DictationHoldNotice.noSpeechModel(locale: "de_DE").fix, .chooseLanguage)
        XCTAssertEqual(DictationHoldNotice.microphoneFailedToStart.fix?.button, "Choose input…")
        for notice in Self.every where notice.tone != .problem || notice == .notBundled {
            XCTAssertNil(notice.fix, "\(notice)")
        }
    }

    /// Only what stops dictation is drawn as a problem.
    func testOnlyWhatStopsDictationIsAProblem() {
        let problems = Self.every.filter { $0.tone == .problem }
        XCTAssertEqual(problems, [.microphoneDenied, .noSpeechModel(locale: "en_US"), .notBundled,
                                  .microphoneFailedToStart, .speechModelDidNotDownload(locale: "ca_ES")])
    }

    /// Without a button it closes itself quickly; with one, later but still on
    /// its own — the button is the only other way to close it. The one about a
    /// hold still running goes with the hold.
    func testHowLongEachStays() {
        XCTAssertEqual(DictationHoldNotice.nothingCaught(key: "⌃ Control").closesAfter, 4)
        XCTAssertEqual(DictationHoldNotice.microphoneDenied.closesAfter, 10)
        XCTAssertNil(DictationHoldNotice.secureInput(holder: nil).closesAfter)
        for notice in Self.every {
            if let seconds = notice.closesAfter { XCTAssertGreaterThan(seconds, 2, "\(notice)") }
        }
    }

    func testTheLanguageIsNamedNotCoded() {
        let english = Locale(identifier: "en_GB")
        XCTAssertEqual(DictationHoldNotice.languageName("en_US", displayLocale: english), "English (United States)")
        XCTAssertEqual(DictationHoldNotice.noSpeechModelSentence(locale: "de_DE", displayLocale: english),
                       "Dictation isn't available in German (Germany) on this Mac yet. "
                           + "Choose another language to dictate in.")
        // Nothing to name: a vaguer phrase rather than an empty gap.
        XCTAssertEqual(DictationHoldNotice.languageName("", displayLocale: english), "your language")
    }

    /// Review WID-12: "Getting Catalan ready: 40%", "Catalan didn't
    /// download. Try again", and only then "not available on this Mac".
    func testADownloadSaysItIsDownloading() {
        let english = Locale(identifier: "en_GB")
        XCTAssertEqual(DictationHoldNotice.downloadingSentence(locale: "ca_ES", percent: 40, displayLocale: english),
                       "Getting Catalan (Spain) ready for dictation: 40%. It works once that's done.")
        XCTAssertEqual(DictationHoldNotice.downloadingSentence(locale: "ca_ES", percent: nil, displayLocale: english),
                       "Getting Catalan (Spain) ready for dictation. It works once that's done.")
        XCTAssertEqual(DictationHoldNotice.didNotDownloadSentence(locale: "ca_ES", displayLocale: english),
                       "Catalan (Spain) didn't download. Check that this Mac is online, then try again.")
        // Still coming is news, with nothing to press; not coming is a problem
        // with one button that fetches it again.
        XCTAssertEqual(DictationHoldNotice.speechModelDownloading(locale: "ca_ES", percent: 40).tone, .note)
        XCTAssertNil(DictationHoldNotice.speechModelDownloading(locale: "ca_ES", percent: 40).fix)
        XCTAssertEqual(DictationHoldNotice.speechModelDidNotDownload(locale: "ca_ES").fix, .retryDownload)
        XCTAssertEqual(DictationHoldNotice.Fix.retryDownload.button, "Try again")
        XCTAssertEqual(DictationHoldNotice(.speechModelDownloading(locale: "ca_ES", percent: 7)),
                       .speechModelDownloading(locale: "ca_ES", percent: 7))
        XCTAssertEqual(DictationHoldNotice(.speechModelDidNotDownload(locale: "ca_ES")),
                       .speechModelDidNotDownload(locale: "ca_ES"))
    }

    func testBlockersMapToNotices() {
        XCTAssertEqual(DictationHoldNotice(.microphoneDenied), .microphoneDenied)
        XCTAssertEqual(DictationHoldNotice(.noSpeechModel(locale: "fr_FR")), .noSpeechModel(locale: "fr_FR"))
        XCTAssertEqual(DictationHoldNotice(.notBundled), .notBundled)
        // A switched-off feature watches no key; an unanswered microphone is
        // asked about instead of reported.
        XCTAssertNil(DictationHoldNotice(.disabled))
        XCTAssertNil(DictationHoldNotice(.microphoneUndetermined))
    }

    /// Where the words went comes first: "everything before that was typed"
    /// over words that went to the clipboard would be false.
    func testAfterDeliveryPrecedence() {
        XCTAssertNil(DictationHoldNotice.afterDelivery(copied: false, reachedLimit: false, tidyingFailed: false))
        XCTAssertEqual(DictationHoldNotice.afterDelivery(copied: true, reachedLimit: true, tidyingFailed: true),
                       .copiedNowhereToType)
        XCTAssertEqual(DictationHoldNotice.afterDelivery(copied: false, reachedLimit: true, tidyingFailed: true),
                       .reachedLimit(minutes: 5))
        XCTAssertEqual(DictationHoldNotice.afterDelivery(copied: false, reachedLimit: true, limitMinutes: 10,
                                                         tidyingFailed: false),
                       .reachedLimit(minutes: 10))
        XCTAssertTrue(DictationHoldNotice.reachedLimit(minutes: 10).sentence.contains("10 minutes"))
        XCTAssertEqual(DictationHoldNotice.afterDelivery(copied: false, reachedLimit: false, tidyingFailed: true),
                       .tidyingFailed)
    }

    /// Words copied because of a key or click say so, not "nowhere to type":
    /// there was somewhere, and the person is looking at it.
    func testWordsCopiedAfterAKeyOrClickSayWhy() {
        XCTAssertEqual(DictationHoldNotice.afterDelivery(copied: true, afterKeyOrClick: true,
                                                         reachedLimit: true, tidyingFailed: true),
                       .copiedAfterKeyOrClick)
        XCTAssertEqual(DictationHoldNotice.copiedAfterKeyOrClick.sentence,
                       "You pressed a key or clicked while talking, so your words are on the clipboard.")
        XCTAssertEqual(DictationHoldNotice.copiedAfterKeyOrClick.tone, .note)
        XCTAssertNil(DictationHoldNotice.copiedAfterKeyOrClick.fix)
        // Copying is the one thing the flag changes: nothing copied, nothing said about it.
        XCTAssertNil(DictationHoldNotice.afterDelivery(copied: false, afterKeyOrClick: true,
                                                       reachedLimit: false, tidyingFailed: false))
    }

    /// Words typed that nothing visibly took are copied too, and the notch
    /// says so in plain words, calmly: nothing is broken and nothing is lost.
    func testWordsNotSeenLandingSaySoCalmly() {
        let notice = DictationHoldNotice.copiedNotSeenLanding
        XCTAssertEqual(notice.sentence,
                       "Your words didn't seem to land in a text box, so they're on the clipboard too.")
        XCTAssertEqual(notice.tone, .note)
        XCTAssertNil(notice.fix)
        XCTAssertEqual(notice.icon, "doc.on.clipboard")
        XCTAssertEqual(notice.closesAfter, 4)
    }

    /// Without typing, dictation copies, and that is how it works rather than
    /// a fault: calm, no button, and where the words are.
    func testWordsCopiedBecauseAirlockDoesntTypeSayWhereTheyAre() {
        let notice = DictationHoldNotice.copiedToPaste
        XCTAssertEqual(notice.sentence, "Your words are on the clipboard. ⌘V pastes them.")
        XCTAssertEqual(notice.tone, .note)
        XCTAssertNil(notice.fix)
        XCTAssertEqual(notice.icon, "doc.on.clipboard")
        XCTAssertEqual(notice.closesAfter, 4)
    }

    /// Typing is offered once, the first time, and never pushed after: macOS
    /// guards it with a frightening warning, which the card says before it
    /// appears.
    func testTypingIsOfferedOnceAndSaysWhatMacOSWillShow() {
        XCTAssertEqual(DictationHoldNotice.copiedWithoutTyping(typingOffered: false), .offerTyping)
        XCTAssertEqual(DictationHoldNotice.copiedWithoutTyping(typingOffered: true), .copiedToPaste)

        let offer = DictationHoldNotice.offerTyping
        XCTAssertTrue(offer.sentence.contains("⌘V"), "the words are already usable")
        XCTAssertTrue(offer.sentence.contains("warning"), "macOS's warning is no surprise")
        XCTAssertEqual(offer.tone, .note)
        XCTAssertEqual(offer.fix, .typeForMe)
        XCTAssertEqual(offer.fix?.button, "Type for me")
        XCTAssertEqual(offer.closesAfter, 10, "a card with a button stays long enough to decide")
        XCTAssertFalse(offer.sentence.contains("Accessibility"),
                       "the card names what changes, the list that opens names the permission")
    }

    /// The reason is the framework's own enum case — it reads as code.
    func testUnknownModelAvailabilityHidesTheReason() {
        let message = ModelAvailability.unknown("unavailable(reason: Foo.bar)").message(feature: "cleanup")
        XCTAssertEqual(message, "Cleanup isn't available on this Mac right now.")
    }

    // MARK: - Tidying up this Mac can't do

    /// "Tidy up what I said" on a Mac without Apple Intelligence left every
    /// dictation untidied and only Settings said why. Said once, in the notch.
    func testTidyingThisMacCannotDoIsSaidOnce() {
        XCTAssertEqual(DictationHoldNotice.tidyingOutOfReach(.deviceNotEligible, wanted: true, saidBefore: false),
                       .tidyingNeedsAppleIntelligence(switchedOff: false, copied: false))
        XCTAssertEqual(DictationHoldNotice.tidyingOutOfReach(.needsAppleIntelligence, wanted: true, saidBefore: false),
                       .tidyingNeedsAppleIntelligence(switchedOff: true, copied: false))
        // Once is once.
        XCTAssertNil(DictationHoldNotice.tidyingOutOfReach(.deviceNotEligible, wanted: true, saidBefore: true))
        // The switch off: nothing was asked for, so nothing is missing.
        XCTAssertNil(DictationHoldNotice.tidyingOutOfReach(.deviceNotEligible, wanted: false, saidBefore: false))
        // A Mac that can tidy, or will once its model is here, says nothing.
        for able in [ModelAvailability.ready, .modelNotReady, .unknown("x")] {
            XCTAssertNil(DictationHoldNotice.tidyingOutOfReach(able, wanted: true, saidBefore: false))
        }
    }

    func testTidyingCardSaysWhyAndLeadsToSettings() {
        let cannot = DictationHoldNotice.tidyingNeedsAppleIntelligence(switchedOff: false, copied: false)
        XCTAssertEqual(cannot.sentence,
                       "Your words weren't tidied up. That needs Apple Intelligence, which this Mac can't run.")
        XCTAssertEqual(cannot.fix, .openTidySettings)
        XCTAssertEqual(cannot.fix?.button, "Open Settings")
        XCTAssertEqual(cannot.tone, .note)
        XCTAssertEqual(cannot.closesAfter, 10)
        let off = DictationHoldNotice.tidyingNeedsAppleIntelligence(switchedOff: true, copied: true)
        // Where the words are comes first when they were copied.
        XCTAssertEqual(off.sentence,
                       "Your words are on the clipboard. ⌘V pastes them. Your words weren't tidied up. "
                       + "That needs Apple Intelligence, which is switched off on this Mac.")
    }

    /// Where the words went, the limit and a failed tidy all come before it,
    /// and it is not lost for that: it waits for the next dictation.
    func testTidyingCardComesLastAfterDelivery() {
        let tidy = DictationHoldNotice.tidyingNeedsAppleIntelligence(switchedOff: false, copied: false)
        XCTAssertEqual(DictationHoldNotice.afterDelivery(copied: false, reachedLimit: false, tidyingFailed: false,
                                                         tidyingOutOfReach: tidy), tidy)
        XCTAssertEqual(DictationHoldNotice.afterDelivery(copied: true, reachedLimit: false, tidyingFailed: false,
                                                         tidyingOutOfReach: tidy), .copiedNowhereToType)
        XCTAssertEqual(DictationHoldNotice.afterDelivery(copied: false, reachedLimit: true, tidyingFailed: false,
                                                         tidyingOutOfReach: tidy), .reachedLimit(minutes: 5))
    }
}
