import XCTest
@testable import AirlockCore

/// With the server's key in the build, Free's notes don't stop at 30
/// minutes: the rest of the call is locked, still heard, and said so.
final class LockedNotesFlowTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_468_600)
    private let boot: TimeInterval = 86_400
    private let half = PlanLimits.freeNotesListen

    private func at(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }
    private func zoom(at date: Date) -> OngoingCall {
        OngoingCall(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: date)
    }

    private func send(_ flow: inout MeetingNotesFlow, _ event: MeetingNotesFlow.Event, _ seconds: TimeInterval,
                      plan: PlanSnapshot = .free, locks: Bool = true) -> [MeetingNotesFlow.Effect] {
        flow.apply(event, enabled: true, autoStart: false, running: boot + seconds, plan: plan, locks: locks)
    }

    private func look(_ flow: inout MeetingNotesFlow, _ seconds: TimeInterval, callOnMic: Bool? = nil,
                      plan: PlanSnapshot = .free, locks: Bool = true) -> [MeetingNotesFlow.Effect] {
        send(&flow, .tick(.init(now: at(seconds), callOnMic: callOnMic, lastSpeech: at(seconds))), seconds,
             plan: plan, locks: locks)
    }

    private func notes(plan: PlanSnapshot = .free, locks: Bool = true) -> MeetingNotesFlow {
        var flow = MeetingNotesFlow()
        _ = send(&flow, .callStarted(zoom(at: now), at: now), 0, plan: plan, locks: locks)
        _ = send(&flow, .accept(at: now), 0, plan: plan, locks: locks)
        return flow
    }

    private func isRecording(_ flow: MeetingNotesFlow) -> Bool {
        if case .recording = flow.phase { return true }
        return false
    }

    func testAtTheLimitTheRestIsLockedOnceAndTheNotesGoOn() {
        var flow = notes()
        XCTAssertEqual(look(&flow, half - 1), [])
        XCTAssertFalse(flow.locked)
        XCTAssertEqual(look(&flow, half), [.lockNotes])
        XCTAssertTrue(flow.locked)
        XCTAssertTrue(isRecording(flow), "still listening")
        XCTAssertFalse(flow.stoppedAtLimit)
        XCTAssertEqual(look(&flow, half + 1), [], "locked once")
        XCTAssertEqual(look(&flow, half * 3), [])
        XCTAssertTrue(isRecording(flow))
    }

    func testWithoutTheKeyTheNotesStopAsBefore() {
        var flow = notes(locks: false)
        XCTAssertEqual(look(&flow, half, locks: false), [.finishNotes])
        XCTAssertFalse(flow.locked)
        XCTAssertTrue(flow.stoppedAtLimit)
    }

    func testProIsNeverLocked() {
        let pro = PlanSnapshot(plan: .pro, isPaid: true)
        var flow = notes(plan: pro)
        XCTAssertEqual(look(&flow, half * 2, plan: pro), [])
        XCTAssertFalse(flow.locked)
    }

    /// Locked notes end the ways notes end, and stay locked while written
    /// and ready, until they are put away.
    func testLockedNotesEndAsUsualAndStayLockedUntilDismissed() {
        var flow = notes()
        _ = look(&flow, half)
        XCTAssertEqual(send(&flow, .stop, half + 600), [.finishNotes])
        XCTAssertTrue(flow.locked)
        _ = send(&flow, .saved(folder: "f"), half + 605)
        XCTAssertTrue(flow.locked)
        XCTAssertEqual(flow.limitWord(running: boot + half + 605, plan: .free, locks: true), .kept)
        _ = send(&flow, .dismiss, half + 700)
        XCTAssertFalse(flow.locked)
        XCTAssertNil(flow.limitWord(running: boot + half + 700, plan: .free, locks: true))
    }

    func testQuietForFifteenMinutesStillEndsLockedNotes() {
        var flow = notes()
        _ = look(&flow, half)
        let quiet = at(half + MeetingNotesFlow.silenceLimit)
        XCTAssertEqual(send(&flow, .tick(.init(now: quiet, lastSpeech: at(half))), half + MeetingNotesFlow.silenceLimit),
                       [.finishNotes])
        XCTAssertTrue(flow.locked)
    }

    /// The call drops and is back within the window: it carries on, locked,
    /// with no offer, though its notes are used up.
    func testTheSameCallBackSoonCarriesOnLocked() {
        var flow = notes()
        _ = look(&flow, half)
        _ = send(&flow, .callEnded(at: at(half + 600)), half + 600)
        XCTAssertEqual(look(&flow, half + 600 + MeetingNotesFlow.micHold, callOnMic: false), [.finishNotes])
        _ = send(&flow, .saved(folder: "f"), half + 610)
        let back = half + 660
        XCTAssertEqual(send(&flow, .callStarted(zoom(at: at(back)), at: at(back)), back),
                       [.startNotes(zoom(at: at(back)), continuing: true)])
        XCTAssertTrue(isRecording(flow))
        XCTAssertTrue(flow.locked, "back locked")
        XCTAssertEqual(look(&flow, back + 60), [], "and not locked a second time")
    }

    /// Without the key, the same call back is not offered notes: they are
    /// used up, as before.
    func testWithoutTheKeyTheSameCallBackIsUsedUp() {
        var flow = notes(locks: false)
        _ = look(&flow, half, locks: false)
        _ = send(&flow, .saved(folder: "f"), half + 5, locks: false)
        XCTAssertEqual(send(&flow, .callStarted(zoom(at: at(half + 60)), at: at(half + 60)), half + 60, locks: false),
                       [])
        XCTAssertFalse(isRecording(flow))
    }

    /// Stopped by hand, locked notes don't come back by themselves.
    func testStoppedByHandTheCallBackIsNotTakenAgain() {
        var flow = notes()
        _ = look(&flow, half)
        _ = send(&flow, .stop, half + 60)
        _ = send(&flow, .saved(folder: "f"), half + 65)
        _ = send(&flow, .callEnded(at: at(half + 70)), half + 70)
        XCTAssertEqual(send(&flow, .callStarted(zoom(at: at(half + 90)), at: at(half + 90)), half + 90), [])
        XCTAssertFalse(isRecording(flow))
    }

    /// Every call has its own 60 minutes: a new call in the same app five
    /// minutes after a locked one is offered notes, and is locked at its own
    /// limit, not straight away.
    func testANewCallMinutesAfterALockedOneHasItsOwnSixtyMinutes() {
        var flow = notes()
        _ = look(&flow, half)
        _ = send(&flow, .callEnded(at: at(half + 600)), half + 600)
        _ = look(&flow, half + 600 + MeetingNotesFlow.micHold, callOnMic: false)
        _ = send(&flow, .saved(folder: "f"), half + 610)
        _ = send(&flow, .dismiss, half + 700)
        let next = half + 900
        _ = send(&flow, .callStarted(zoom(at: at(next)), at: at(next)), next)
        XCTAssertEqual(flow.phase, .offering(zoom(at: at(next))))
        XCTAssertEqual(send(&flow, .accept(at: at(next)), next), [.startNotes(zoom(at: at(next)), continuing: false)])
        XCTAssertFalse(flow.locked)
        XCTAssertEqual(look(&flow, next + half - 1), [])
        XCTAssertEqual(look(&flow, next + half), [.lockNotes])
    }

    /// The count kept at a quit past the limit, as a relaunch reads it back.
    private func keptPastTheLimit() throws -> NotesListening {
        var before = notes()
        _ = look(&before, half)
        _ = look(&before, half + 600)
        let kept = try XCTUnwrap(before.listening?.kept(at: boot + half + 600))
        return try JSONDecoder().decode(NotesListening.self, from: JSONEncoder().encode(kept))
    }

    /// A crash or an update past minute 60: the same call, still on when
    /// the app is back, carries on locked into its folder, and the rest is
    /// sealed rather than lost. It is never dropped as a short call.
    func testAQuitPastTheLimitCarriesOnLockedIntoTheSameCall() throws {
        var flow = MeetingNotesFlow()
        flow.restore(try keptPastTheLimit(), resumesLocked: true)
        let back = half + 660
        XCTAssertEqual(send(&flow, .callStarted(zoom(at: at(back)), at: at(back)), back),
                       [.startNotes(zoom(at: at(back)), continuing: true)])
        XCTAssertTrue(isRecording(flow))
        XCTAssertTrue(flow.locked)
        XCTAssertNil(flow.notesOff)
        XCTAssertEqual(flow.limitWord(running: boot + back, plan: .free, locks: true), .stillListening)
        XCTAssertEqual(look(&flow, back + 60), [], "not locked a second time")
        _ = send(&flow, .callEnded(at: at(back + 120)), back + 120)
        XCTAssertEqual(look(&flow, back + 120 + MeetingNotesFlow.micHold, callOnMic: false), [.finishNotes],
                       "two minutes after the relaunch, and written, not dropped")
    }

    /// Without its folder to carry on into, without the key, or for another
    /// app's call, a relaunch changes nothing: used up, or a new call.
    func testARelaunchCarriesOnLockedOnlyIntoItsOwnCall() throws {
        let back = half + 660
        var noFolder = MeetingNotesFlow()
        noFolder.restore(try keptPastTheLimit())
        XCTAssertEqual(send(&noFolder, .callStarted(zoom(at: at(back)), at: at(back)), back), [])
        XCTAssertEqual(noFolder.notesOff?.reason, .usedUp)

        var noKey = MeetingNotesFlow()
        noKey.restore(try keptPastTheLimit(), resumesLocked: true)
        XCTAssertEqual(send(&noKey, .callStarted(zoom(at: at(back)), at: at(back)), back, locks: false), [])
        XCTAssertEqual(noKey.notesOff?.reason, .usedUp)

        var otherApp = MeetingNotesFlow()
        otherApp.restore(try keptPastTheLimit(), resumesLocked: true)
        let teams = OngoingCall(bundleID: "com.microsoft.teams2", appName: "Microsoft Teams", startedAt: at(back))
        _ = send(&otherApp, .callStarted(teams, at: at(back)), back)
        XCTAssertEqual(otherApp.phase, .offering(teams))

        var tooLate = MeetingNotesFlow()
        tooLate.restore(try keptPastTheLimit(), resumesLocked: true)
        let late = half + 600 + NotesListening.carriesOnAfterRelaunch + 1
        _ = send(&tooLate, .callStarted(zoom(at: at(late)), at: at(late)), late)
        XCTAssertEqual(tooLate.phase, .offering(zoom(at: at(late))), "eleven minutes on: another call")
    }

    // MARK: - The words

    func testTheWordsAroundALockedCall() {
        var flow = notes()
        _ = look(&flow, half - 300)
        XCTAssertEqual(flow.limitWord(running: boot + half - 300, plan: .free, locks: true), .locksSoon)
        XCTAssertEqual(flow.limitWord(running: boot + half - 300, plan: .free), .stopsSoon)
        _ = look(&flow, half)
        XCTAssertEqual(flow.limitWord(running: boot + half, plan: .free, locks: true), .stillListening)

        typealias Word = MeetingNotesFlow.LimitWord
        XCTAssertEqual(Word.locksSoon.pillWord, "60 min transcript, rest kept", "nothing stops: the rest is kept")
        XCTAssertEqual(Word.stillListening.pillWord, "Still listening")
        XCTAssertEqual(Word.kept.pillWord, "60 min saved, rest kept",
                       "never \"Notes ready\": still being saved, on a plan that writes none")
        XCTAssertEqual(Word.locksSoon.line,
                       "Free's transcript covers the first 60 minutes. After that Airlock goes on listening "
                        + "and holds the rest 7 days, for Pro.")
        XCTAssertEqual(Word.stillListening.line,
                       "The transcript covers the first 60 minutes. The rest is kept 7 days, for Pro.")
        XCTAssertEqual(Word.kept.line, "The transcript covers the first 60 minutes. The rest is kept 7 days, for Pro.")
    }

    func testTheLockedCallWords() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let until = Date(timeIntervalSince1970: 1_792_073_400) // Thursday 15 October 2026, 14:10 UTC
        XCTAssertEqual(LockedCallWords.day(until, timeZone: utc), "Thursday 15 October")
        XCTAssertEqual(LockedCallWords.clock(until, timeZone: utc), "14:10")
        XCTAssertEqual(LockedCallWords.ready(minutes: 12, until: until, timeZone: utc),
                       "The transcript covers the first 60 minutes. The last 12 are kept until Thursday 15 October, for Pro.")
        XCTAssertEqual(LockedCallWords.ready(minutes: 1, until: until, timeZone: utc),
                       "The transcript covers the first 60 minutes. The last minute is kept until Thursday 15 October, for Pro.")
        XCTAssertEqual(LockedCallWords.kept(minutes: 12, until: until, timeZone: utc),
                       "The last 12 minutes are kept on this Mac until Thursday 15 October. "
                        + "Pro opens them and writes notes of the whole call.")
        XCTAssertEqual(LockedCallWords.removed(minutes: 12, on: until, timeZone: utc),
                       "The other 12 minutes were kept for 7 days and removed on Thursday 15 October.")
        XCTAssertEqual(LockedCallWords.removed(minutes: 1, on: until, timeZone: utc),
                       "The other minute was kept for 7 days and removed on Thursday 15 October.")
        XCTAssertEqual(LockedCallWords.waitingTitle(minutes: 12), "12 more minutes are waiting")
        XCTAssertEqual(LockedCallWords.waitingTitle(minutes: 1), "1 more minute is waiting")
        XCTAssertEqual(LockedCallWords.waitingDetail(from: until.addingTimeInterval(-720), to: until,
                                                     until: until, timeZone: utc),
                       "13:58 to 14:10, kept on this Mac until Thursday 15 October. "
                        + "Pro opens them and writes notes of the whole call.")
        XCTAssertEqual(LockedCallWords.redoQuestion(title: "Weekly sync", when: "Today 9:00", minutes: 52),
                       "Write the notes of “Weekly sync” (Today 9:00, 52 min) again, for the whole call?")
        XCTAssertEqual(LockedCallWords.redoReason(opened: 22),
                       "Free's notes covered the first 60 minutes. The other 22 were kept on this Mac, and are open now.")
    }
}
