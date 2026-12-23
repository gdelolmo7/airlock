import XCTest
@testable import AirlockCore

/// Call notes that start, or are about to, are heard as well as seen, and can
/// be stopped from the keyboard (review A11Y-04; the owner's call 2026-12-21:
/// a short sound when notes start, with a switch).
final class NotesCueTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_468_600)
    private func call(_ id: String = "us.zoom.xos") -> OngoingCall {
        OngoingCall(bundleID: id, appName: "Zoom", startedAt: now)
    }

    private func at(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

    // MARK: The start sound

    func testAnAcceptedOfferPlaysTheStartSound() {
        var flow = MeetingNotesFlow(keepingFrom: 0)
        let offered = flow.apply(.callStarted(call(), at: now), enabled: true, autoStart: false)
        XCTAssertFalse(NotesCue.playsStartSound(for: offered, switchOn: true), "an offer is not a start")
        let accepted = flow.apply(.accept(at: now), enabled: true, autoStart: false)
        XCTAssertTrue(NotesCue.playsStartSound(for: accepted, switchOn: true))
    }

    func testAlwaysPlaysItWhenTheCountdownRunsOutNotWhenItBegins() {
        var flow = MeetingNotesFlow(keepingFrom: 0)
        let counting = flow.apply(.callStarted(call(), at: now), enabled: true, autoStart: true)
        XCTAssertFalse(NotesCue.playsStartSound(for: counting, switchOn: true))
        let started = flow.apply(.accept(at: at(MeetingNotesFlow.countdown)), enabled: true, autoStart: true)
        XCTAssertTrue(NotesCue.playsStartSound(for: started, switchOn: true))
    }

    func testNotesTakenByHandPlayIt() {
        var flow = MeetingNotesFlow(keepingFrom: 0)
        let effects = flow.apply(.takeNotesInPerson(at: now), enabled: true, autoStart: false)
        XCTAssertTrue(NotesCue.playsStartSound(for: effects, switchOn: true))
    }

    func testTheSwitchOffSilencesIt() {
        var flow = MeetingNotesFlow(keepingFrom: 0)
        _ = flow.apply(.callStarted(call(), at: now), enabled: true, autoStart: false)
        let accepted = flow.apply(.accept(at: now), enabled: true, autoStart: false)
        XCTAssertFalse(NotesCue.playsStartSound(for: accepted, switchOn: false))
    }

    /// A call that drops and comes straight back carries on into the same
    /// notes: they were announced when they began, and a chime on every
    /// headset switch would be noise.
    func testNotesCarriedOnIntoTheSameMeetingDoNotPlayItAgain() {
        var flow = MeetingNotesFlow(keepingFrom: 0)
        _ = flow.apply(.callStarted(call(), at: now), enabled: true, autoStart: false)
        _ = flow.apply(.accept(at: now), enabled: true, autoStart: false)
        _ = flow.apply(.callEnded(at: at(600)), enabled: true, autoStart: false)
        _ = flow.apply(.tick(.init(now: at(606), callOnMic: false)), enabled: true, autoStart: false)
        let back = flow.apply(.callStarted(call(), at: at(650)), enabled: true, autoStart: false)
        XCTAssertEqual(back, [.startNotes(call(), continuing: true)])
        XCTAssertFalse(NotesCue.playsStartSound(for: back, switchOn: true))
    }

    // MARK: The stop key

    func testTheKeyIsHeldOnlyWhileNotesAreAboutToStartOrListening() {
        let c = call()
        XCTAssertNil(NotesCue.stopKey(in: .idle, switchOn: true))
        XCTAssertNil(NotesCue.stopKey(in: .offering(c), switchOn: true), "nothing is being heard yet")
        XCTAssertEqual(NotesCue.stopKey(in: .startingSoon(c, startsAt: at(3)), switchOn: true), .skipCountdown)
        XCTAssertEqual(NotesCue.stopKey(in: .recording(c, since: now), switchOn: true), .stop)
        XCTAssertNil(NotesCue.stopKey(in: .writing(c), switchOn: true))
        XCTAssertNil(NotesCue.stopKey(in: .ready(folder: "f", call: c), switchOn: true))
        XCTAssertNil(NotesCue.stopKey(in: .failed("x"), switchOn: true))
    }

    func testTheKeyIsNeverHeldWithItsSwitchOff() {
        let c = call()
        XCTAssertNil(NotesCue.stopKey(in: .startingSoon(c, startsAt: at(3)), switchOn: false))
        XCTAssertNil(NotesCue.stopKey(in: .recording(c, since: now), switchOn: false))
    }

    // MARK: What VoiceOver hears

    func testTheCountdownNamesTheSecondsAndTheKey() {
        XCTAssertEqual(NotesCue.countdownAnnouncement(call: "Zoom", seconds: 3, key: "Control-Option-Command-N"),
                       "Airlock takes notes of Zoom in 3 seconds. Press Control-Option-Command-N to skip.")
    }

    func testWithNoKeyNoKeyIsPromised() {
        XCTAssertEqual(NotesCue.countdownAnnouncement(call: "Zoom", seconds: 3, key: nil),
                       "Airlock takes notes of Zoom in 3 seconds.")
        XCTAssertEqual(NotesCue.startAnnouncement(key: nil), "Airlock is taking notes.")
    }

    func testTheStartNamesTheKeyThatStopsIt() {
        XCTAssertEqual(NotesCue.startAnnouncement(key: "Control-Option-Command-N"),
                       "Airlock is taking notes. Press Control-Option-Command-N to stop.")
    }
}
