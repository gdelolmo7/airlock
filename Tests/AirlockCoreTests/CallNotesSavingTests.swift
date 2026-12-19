import XCTest
@testable import AirlockCore

/// A transcript that stops reaching the disk mid-call is said while it
/// lasts, with how much isn't kept, and never promised afterwards.
final class CallNotesSavingTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_791_468_600)

    func testSavesThatWorkSayNothing() {
        var saving = CallNotesSaving()
        XCTAssertFalse(saving.isFailing)
        XCTAssertNil(saving.line(lines: 0))
        saving.saved(lines: 12)
        XCTAssertNil(saving.line(lines: 14))
        XCTAssertEqual(saving.stoppedLine(lines: 14), CallLive.Stopped.notSaved)
    }

    func testAFailedSaveSaysHowMuchIsNotKeptYet() {
        var saving = CallNotesSaving()
        saving.saved(lines: 12)
        saving.failed(at: start)
        saving.failed(at: start.addingTimeInterval(10))
        XCTAssertEqual(saving.failingSince, start, "since the first failure, not the last try")
        XCTAssertEqual(saving.unsaved(of: 15), 3)
        XCTAssertEqual(saving.line(lines: 15),
                       "Airlock can't save this call's notes right now. The last 3 lines aren't saved yet. "
                       + "Check that your Mac has free space. Airlock keeps trying.")
        XCTAssertEqual(saving.line(lines: 13),
                       "Airlock can't save this call's notes right now. The last line isn't saved yet. "
                       + "Check that your Mac has free space. Airlock keeps trying.")
        XCTAssertEqual(saving.line(lines: 12),
                       "Airlock can't save this call's notes right now. Everything said so far is saved. "
                       + "Check that your Mac has free space. Airlock keeps trying.")
    }

    func testASaveThatWorksAgainTakesItDown() {
        var saving = CallNotesSaving()
        saving.failed(at: start)
        XCTAssertTrue(saving.isFailing)
        saving.saved(lines: 20)
        XCTAssertFalse(saving.isFailing)
        XCTAssertNil(saving.line(lines: 20))
        XCTAssertEqual(saving.unsaved(of: 22), 2)
    }

    /// "The transcript so far is kept" is only said when it is.
    func testNotesThatStopNeverPromiseATranscriptThatWasNotSaved() {
        var saving = CallNotesSaving()
        saving.failed(at: start)
        XCTAssertEqual(saving.stoppedLine(lines: 4),
                       "Couldn't save this call. Check that your Mac has free space, then take notes again.")
        saving.saved(lines: 4)
        saving.failed(at: start.addingTimeInterval(60))
        XCTAssertEqual(saving.stoppedLine(lines: 9),
                       "Couldn't save the notes, or the end of the transcript. What was saved before is in Calls.")
        XCTAssertEqual(saving.stoppedLine(lines: 4), CallLive.Stopped.notSaved, "nothing was lost")
    }

    /// The pill says it before anything else, in amber, and keeps its mark.
    func testThePillSaysTheNotesAreNotSaving() {
        let call = OngoingCall(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: start)
        let flow = MeetingNotesFlow(previewing: .recording(call, since: start))
        let notice = CallPillNotice.current(flow: flow, limit: nil, health: CallChannelHealth(), saveFailing: true)
        XCTAssertEqual(notice, .notSaving)
        XCTAssertEqual(notice?.word, "Notes aren't saving")
        XCTAssertEqual(notice?.tone, .problem)
        XCTAssertEqual(notice?.mark(over: .recording), .problem)
        XCTAssertEqual(notice?.line, "Airlock can't save this call's notes right now. "
                       + "Check that your Mac has free space. Airlock keeps trying.")
        XCTAssertNil(CallPillNotice.current(flow: MeetingNotesFlow(previewing: .idle), limit: nil,
                                            health: CallChannelHealth(), saveFailing: true),
                     "only while notes are being taken")
    }
}
