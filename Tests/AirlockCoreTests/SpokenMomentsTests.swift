import XCTest
@testable import AirlockCore

/// What VoiceOver hears (review A11Y-03).
final class SpokenMomentsTests: XCTestCase {
    private let call = OngoingCall(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: Date(timeIntervalSince1970: 0))
    private func title(_ call: OngoingCall) -> String { call.appName }

    /// An answer taken, keep awake, the output and an agent finishing are
    /// said; answers wait their turn and the rest never interrupt.
    func testMomentsThatSpeak() {
        XCTAssertEqual(SpokenMoments.line(for: .approved)?.priority, .medium)
        XCTAssertEqual(SpokenMoments.line(for: .denied)?.priority, .medium)
        XCTAssertEqual(SpokenMoments.line(for: .keepAwakeOn)?.priority, .low)
        XCTAssertEqual(SpokenMoments.line(for: .keepAwakeStopped)?.priority, .low)
        XCTAssertEqual(SpokenMoments.line(for: .outputSwitched)?.priority, .low)
        XCTAssertEqual(SpokenMoments.line(for: .agentFinished)?.priority, .low)
    }

    /// Not news: the pointer, a tab (VoiceOver reads the selection), a scroll,
    /// a hover, and every ⌘C made in another app. The gate has its own
    /// sentence, so it is not said twice.
    func testMomentsThatStaySilent() {
        for moment: Moment in [.pointerArrived, .islandOpened, .islandClosed, .tabChanged, .scrolledToEnd,
                               .fileOver, .copied, .gateArrived] {
            XCTAssertNil(SpokenMoments.line(for: moment), "\(moment)")
        }
    }

    func testPickingFromTheClipboardSaysWhatHappened() {
        XCTAssertEqual(SpokenMoments.picked(pasted: true).text, "Pasted")
        XCTAssertEqual(SpokenMoments.picked(pasted: false).text, "Copied")
    }

    /// An offer and a countdown wait on the person, so they interrupt.
    func testAnOfferAndACountdownInterrupt() {
        let offer = SpokenMoments.call(from: .idle, to: .offering(call), title: title)
        XCTAssertEqual(offer?.priority, .high)
        XCTAssertTrue(offer?.text.contains("Zoom") ?? false)
        let soon = SpokenMoments.call(from: .idle, to: .startingSoon(call, startsAt: Date()), title: title)
        XCTAssertEqual(soon?.priority, .high)
        XCTAssertTrue(soon?.text.contains("Zoom") ?? false)
    }

    func testStartingAndStoppingAreSaid() {
        XCTAssertEqual(SpokenMoments.call(from: .offering(call), to: .recording(call, since: Date()), title: title)?.text,
                       "Taking notes")
        XCTAssertEqual(SpokenMoments.call(from: .recording(call, since: Date()), to: .writing(call), title: title)?.text,
                       "Stopped taking notes")
        XCTAssertEqual(SpokenMoments.call(from: .recording(call, since: Date()), to: .idle, title: title)?.text,
                       "Stopped taking notes")
    }

    /// The flow's ticks restate the same phase every second: said once.
    func testTheSamePhaseIsNotSaidAgain() {
        XCTAssertNil(SpokenMoments.call(from: .offering(call), to: .offering(call), title: title))
        let since = Date()
        XCTAssertNil(SpokenMoments.call(from: .recording(call, since: since), to: .recording(call, since: since),
                                        title: title))
        XCTAssertNil(SpokenMoments.call(from: .offering(call), to: .idle, title: title))
        XCTAssertNil(SpokenMoments.call(from: .writing(call), to: .ready(folder: "f", call: call), title: title))
    }

    func testAFailureInterruptsWithItsReason() {
        let line = SpokenMoments.call(from: .recording(call, since: Date()), to: .failed("No microphone"), title: title)
        XCTAssertEqual(line, SpokenLine("No microphone", .high))
    }

    /// Notes ready says the to-dos; writing is left to the stop beside it.
    func testTheGlanceAfterACall() {
        XCTAssertNil(SpokenMoments.glance(.writing))
        XCTAssertEqual(SpokenMoments.glance(.ready(todos: 2))?.text, "Call notes ready, 2 to-dos")
        XCTAssertEqual(SpokenMoments.glance(.ready(todos: 0))?.priority, .medium)
        XCTAssertNotNil(SpokenMoments.glance(.saved))
        XCTAssertNotNil(SpokenMoments.glance(.later))
    }

    func testTheSameSentenceInAMomentIsSaidOnce() {
        var dedupe = SpokenDedupe()
        let now = Date()
        XCTAssertTrue(dedupe.admit("Moved to the shelf", at: now))
        XCTAssertFalse(dedupe.admit("Moved to the shelf", at: now.addingTimeInterval(0.2)))
        XCTAssertTrue(dedupe.admit("Copied", at: now.addingTimeInterval(0.3)))
        XCTAssertTrue(dedupe.admit("Moved to the shelf", at: now.addingTimeInterval(0.4)))
        XCTAssertTrue(dedupe.admit("Moved to the shelf", at: now.addingTimeInterval(3)))
    }
}
