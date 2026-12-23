import XCTest
import AirlockCore
@testable import AirlockApp

/// What setup tells a newcomer at the end (review SET-07, LEAD-01, SET-15).
/// Each of these is a sentence that has to follow a setting or a fact on the
/// Mac, so the choice of sentence is what is tested, not the words.
@MainActor
final class FirstRunWordsTests: XCTestCase {
    /// The last step says how to open the notch again, and only names the
    /// way that works: resting the pointer does nothing with "Open on hover"
    /// off, and a click always works.
    func testHowToOpenItAgainFollowsOpenOnHover() {
        let hover = OnboardingAgentText.reopen(opensOnHover: true)
        let click = OnboardingAgentText.reopen(opensOnHover: false)
        XCTAssertNotEqual(hover, click)
        XCTAssertTrue(hover.localizedCaseInsensitiveContains("pointer"), hover)
        XCTAssertTrue(hover.localizedCaseInsensitiveContains("click"), hover)
        XCTAssertFalse(click.localizedCaseInsensitiveContains("pointer"), click)
        XCTAssertTrue(click.localizedCaseInsensitiveContains("click"), click)
    }

    /// The voice model's download is said in setup while it is still to
    /// come, with the size Settings gives (the pinned files, to the nearest
    /// ten), and not at all once it is here or when nothing will fetch it.
    func testTheVoiceDownloadIsSaidOnlyWhileItIsToCome() {
        let note = OnboardingAgentText.voiceDownload(installed: false, wanted: true)
        XCTAssertNotNil(note)
        XCTAssertTrue(note?.contains("\(CallVoiceDownload.megabytes) MB") == true, note ?? "")
        XCTAssertNil(OnboardingAgentText.voiceDownload(installed: true, wanted: true), "already here")
        XCTAssertNil(OnboardingAgentText.voiceDownload(installed: false, wanted: false),
                     "call notes or Tell voices apart off: nothing downloads")
    }

    /// The size said is the real one: about 102 MB of pinned files.
    func testTheSizeSaidIsTheRealSize() {
        let bytes = CallVoiceModel.files.reduce(0) { $0 + $1.size }
        XCTAssertEqual(Double(bytes) / 1_000_000, Double(CallVoiceDownload.megabytes), accuracy: 5)
    }

    /// The window's last step: somebody who said they don't use coding agents
    /// is not told they skipped something, and agents are never the condition
    /// for being set up.
    func testTheWindowsLastStepDoesNotScoldWhoDeclinedAgents() {
        let declined = OnboardingWindowText.finishSubtitle(connected: false, declined: true)
        let skipped = OnboardingWindowText.finishSubtitle(connected: false, declined: false)
        let connected = OnboardingWindowText.finishSubtitle(connected: true, declined: false)
        XCTAssertFalse(declined.localizedCaseInsensitiveContains("skipped"), declined)
        XCTAssertFalse(declined.localizedCaseInsensitiveContains("agent"), declined)
        XCTAssertEqual(Set([declined, skipped, connected]).count, 3)
    }
}
