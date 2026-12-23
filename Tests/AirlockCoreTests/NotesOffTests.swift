import CryptoKit
import XCTest
@testable import AirlockCore

/// A call that goes on without notes always says so, with the reason, for
/// as long as it is on (`MeetingNotesFlow.notesOff`): Free's 60 minutes
/// used by the call before it, the limit reached, nobody speaking, or the
/// call app having let go of the microphone.
final class NotesOffTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_468_600)
    private let boot: TimeInterval = 86_400
    private let limit = PlanLimits.freeNotesListen
    private let pro = PlanSnapshot(plan: .pro, isPaid: true)

    private func at(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }
    private func zoom(at date: Date) -> OngoingCall {
        OngoingCall(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: date)
    }

    private func send(_ flow: inout MeetingNotesFlow, _ event: MeetingNotesFlow.Event, _ seconds: TimeInterval,
                      plan: PlanSnapshot = .free, locks: Bool = false) -> [MeetingNotesFlow.Effect] {
        flow.apply(event, enabled: true, autoStart: false, running: boot + seconds, plan: plan, locks: locks)
    }

    /// A look with somebody talking, so only the cap can end the notes.
    private func look(_ flow: inout MeetingNotesFlow, _ seconds: TimeInterval, plan: PlanSnapshot = .free,
                      locks: Bool = false) -> [MeetingNotesFlow.Effect] {
        send(&flow, .tick(.init(now: at(seconds), lastSpeech: at(seconds))), seconds, plan: plan, locks: locks)
    }

    private func notes(plan: PlanSnapshot = .free, locks: Bool = false) -> MeetingNotesFlow {
        var flow = MeetingNotesFlow()
        _ = send(&flow, .callStarted(zoom(at: now), at: now), 0, plan: plan, locks: locks)
        _ = send(&flow, .accept(at: now), 0, plan: plan, locks: locks)
        return flow
    }

    private func isRecording(_ flow: MeetingNotesFlow) -> Bool {
        if case .recording = flow.phase { return true }
        return false
    }

    /// Notes that used Free's 60 minutes, their call over and the line closed.
    private func usedUp(endedAt ended: TimeInterval) -> MeetingNotesFlow {
        var flow = notes()
        _ = look(&flow, limit)
        _ = send(&flow, .saved(folder: "f"), limit + 5)
        _ = send(&flow, .callEnded(at: at(ended)), ended)
        _ = send(&flow, .dismiss, ended + 1)
        return flow
    }

    // MARK: - The call after one that used its 60 minutes

    func testTheNextCallSaysItsNotesAreUsedUp() {
        let ended = limit + 60
        var flow = usedUp(endedAt: ended)
        XCTAssertNil(flow.notesOff, "the call ended: nothing left to say")
        let back = zoom(at: at(ended + 120))
        XCTAssertEqual(send(&flow, .callStarted(back, at: at(ended + 120)), ended + 120), [])
        XCTAssertEqual(flow.phase, .idle, "still no offer")
        XCTAssertEqual(flow.notesOff, .init(call: back, reason: .usedUp, since: at(ended + 120)),
                       "and it says why, instead of nothing")
        XCTAssertEqual(flow.pillMark(now: at(ended + 400), muted: false), .off, "for as long as the call is on")
        XCTAssertEqual(flow.notesOff?.line,
                       "This call follows on from one that used its 60 minutes on Free, "
                        + "so it isn't being written down.")

        // Closing the panel's lines does not take it down; the call ending does.
        _ = send(&flow, .dismiss, ended + 500)
        XCTAssertNotNil(flow.notesOff)
        _ = send(&flow, .callEnded(at: at(ended + 900)), ended + 900)
        XCTAssertNil(flow.notesOff)
        XCTAssertEqual(flow.pillMark(now: at(ended + 901), muted: false), .none)
    }

    func testPressingTakeNotesWhileUsedUpSaysItAgain() {
        let ended = limit + 60
        var flow = usedUp(endedAt: ended)
        let back = zoom(at: at(ended + 120))
        _ = send(&flow, .callStarted(back, at: at(ended + 120)), ended + 120)
        // The one "Take notes" button, with a call on and no offer.
        XCTAssertEqual(send(&flow, .takeNotesInPerson(at: at(ended + 300)), ended + 300), [])
        XCTAssertEqual(flow.notesOff, .init(call: back, reason: .usedUp, since: at(ended + 300)),
                       "the same line, said again from the press")
    }

    /// Every call, and every meeting in the room, has its own 60 minutes
    /// (the owner's call, 2026-12-21): notes in the room a few minutes after
    /// a call that used its hour start, and are capped at their own.
    func testAMeetingInTheRoomMinutesAfterHasItsOwnSixtyMinutes() {
        let ended = limit + 60
        var flow = usedUp(endedAt: ended)
        let start = ended + 300
        XCTAssertEqual(send(&flow, .takeNotesInPerson(at: at(start)), start),
                       [.startNotes(.inPerson(at: at(start)), continuing: false)])
        XCTAssertNil(flow.notesOff)
        XCTAssertEqual(look(&flow, start + limit - 1), [])
        XCTAssertEqual(look(&flow, start + limit), [.finishNotes])
    }

    /// Right after, within the time a call that drops is still the same
    /// call (`sameMeetingWindow`). Later than that it is a meeting of its
    /// own, with its own 60 minutes (`testAMeetingInTheRoomMinutesAfterHasItsOwnSixtyMinutes`).
    func testTakeNotesInTheRoomRightAfterSaysWhyNothingStarts() {
        var flow = usedUp(endedAt: limit + 60)
        XCTAssertEqual(send(&flow, .takeNotesInPerson(at: at(limit + 170)), limit + 170), [])
        XCTAssertEqual(flow.notesOff?.reason, .usedUp)
        XCTAssertEqual(flow.notesOff?.call.isInPerson, true)
        XCTAssertEqual(flow.notesOff?.line,
                       "This meeting follows on from one that used its 60 minutes on Free, "
                        + "so it isn't being written down.")
        XCTAssertEqual(flow.pillMark(now: at(limit + 171), muted: false), .none, "no call, so no pill to mark")
        // No call will end to take it down: closing it does.
        _ = send(&flow, .dismiss, limit + 260)
        XCTAssertNil(flow.notesOff)
    }

    func testAnOfferAcceptedOnceUsedUpSaysSoToo() {
        // Notes in the room use the 60 minutes; a call is on offer meanwhile.
        var flow = MeetingNotesFlow()
        _ = send(&flow, .takeNotesInPerson(at: now), 0)
        _ = look(&flow, limit)
        _ = send(&flow, .saved(folder: "f"), limit + 5)
        _ = send(&flow, .dismiss, limit + 6)
        // A call ten minutes and a bit later is a new meeting, offered…
        let call = zoom(at: at(limit + 700))
        _ = send(&flow, .callStarted(call, at: at(limit + 700)), limit + 700)
        XCTAssertEqual(flow.phase, .offering(call))
        XCTAssertNil(flow.notesOff, "an offer is not notes being off")
    }

    func testAnotherAppsCallIsANewMeetingAndSaysNothing() {
        var flow = usedUp(endedAt: limit + 60)
        _ = send(&flow, .callStarted(zoom(at: at(limit + 120)), at: at(limit + 120)), limit + 120)
        XCTAssertNotNil(flow.notesOff)
        let teams = OngoingCall(bundleID: "com.microsoft.teams2", appName: "Microsoft Teams", startedAt: at(limit + 200))
        _ = send(&flow, .callStarted(teams, at: at(limit + 200)), limit + 200)
        XCTAssertEqual(flow.phase, .offering(teams))
        XCTAssertNil(flow.notesOff)
    }

    func testOnProTheNextCallIsOfferedAsEver() {
        var flow = usedUp(endedAt: limit + 60)
        let back = zoom(at: at(limit + 120))
        _ = send(&flow, .callStarted(back, at: at(limit + 120)), limit + 120, plan: pro)
        XCTAssertEqual(flow.phase, .offering(back))
        XCTAssertNil(flow.notesOff)
    }

    // MARK: - The limit reached with nothing to seal the rest with

    func testNotesTheLimitStoppedKeepAMarkForTheRestOfTheCall() {
        var flow = notes()
        XCTAssertEqual(look(&flow, limit), [.finishNotes])
        XCTAssertEqual(flow.notesOff?.reason, .limit)
        XCTAssertEqual(flow.pillMark(now: at(limit + 1), muted: false), .off)
        _ = send(&flow, .saved(folder: "f"), limit + 5)
        _ = send(&flow, .dismiss, limit + 700)
        XCTAssertEqual(flow.pillMark(now: at(limit + 701), muted: false), .off,
                       "not only a 30 second word: the mark lasts")
        XCTAssertEqual(flow.notesOff?.line,
                       "The transcript stopped at 60 minutes on Free. Nothing said since then is written down.")
        XCTAssertEqual(send(&flow, .takeNotesAgain(at: at(limit + 800)), limit + 800), [],
                       "nothing to start again: the plan's time is what ran out")
        // The detector finding the same call again changes the stamp, not the reason.
        _ = send(&flow, .callStarted(zoom(at: now), at: at(limit + 900)), limit + 900)
        XCTAssertEqual(flow.notesOff?.reason, .limit)
        _ = send(&flow, .callEnded(at: at(limit + 1000)), limit + 1000)
        XCTAssertNil(flow.notesOff)
    }

    func testLockedNotesGoOnAndAreNeverOff() {
        var flow = notes(locks: true)
        XCTAssertEqual(look(&flow, limit, locks: true), [.lockNotes])
        XCTAssertNil(flow.notesOff)
        let word = flow.limitWord(running: boot + limit, plan: .free, locks: true)
        let notice = CallPillNotice.current(flow: flow, limit: word, health: .init(), saveFailing: false)
        XCTAssertEqual(notice, .limit(.stillListening))
        XCTAssertEqual(notice?.mark(over: flow.pillMark(now: at(limit + 600), muted: false)), .sealed,
                       "a lasting mark while the rest is heard and sealed")
        XCTAssertEqual(notice?.mark(over: .paused), .paused, "a pause keeps its ring")
    }

    // MARK: - Sealing the rest fails

    func testWhenSealingFailsNothingSaysTheRestIsKept() {
        var flow = notes(locks: true)
        _ = look(&flow, limit, locks: true)
        XCTAssertTrue(flow.locked)
        XCTAssertEqual(send(&flow, .lockFailed(at: at(limit + 1)), limit + 1, locks: true), [.finishNotes])
        XCTAssertEqual(flow.phase, .writing(zoom(at: now)))
        XCTAssertFalse(flow.locked, "nothing is kept, so nothing says it is")
        XCTAssertTrue(flow.stoppedAtLimit)
        XCTAssertEqual(flow.limitWord(running: boot + limit + 1, plan: .free, locks: true), .stopped)
        XCTAssertEqual(flow.notesOff?.reason, .sealFailed)
        XCTAssertEqual(flow.notesOff?.line,
                       "The transcript stopped at 60 minutes on Free. The rest of this call couldn't be kept, "
                        + "so nothing said since then is written down.")
        XCTAssertEqual(flow.pillMark(now: at(limit + 2), muted: false), .off)
        _ = send(&flow, .saved(folder: "f"), limit + 5, locks: true)
        XCTAssertFalse(flow.locked)
        // The call dropping and coming back does not carry on as locked.
        _ = send(&flow, .callEnded(at: at(limit + 60)), limit + 60, locks: true)
        XCTAssertEqual(send(&flow, .callStarted(zoom(at: at(limit + 90)), at: at(limit + 90)), limit + 90, locks: true), [])
        XCTAssertFalse(isRecording(flow))
        XCTAssertEqual(flow.notesOff?.reason, .usedUp)
    }

    func testLockFailedOnlyMeansSomethingWhileLocked() {
        var flow = notes(locks: true)
        XCTAssertEqual(send(&flow, .lockFailed(at: at(10)), 10, locks: true), [])
        XCTAssertTrue(isRecording(flow))
    }

    // MARK: - The side window

    func testTheSideWindowSaysWhereTheLimitFell() throws {
        var record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: now)
        XCTAssertNil(CallLive.limitLine(record))
        XCTAssertEqual(CallLive.overWord(record, notesStopped: false), "Ended")
        record.endedAt = at(limit)
        record.stoppedAtLimit = limit
        XCTAssertEqual(CallLive.limitLine(record), "Free's notes stop here, at 60 minutes")
        XCTAssertEqual(CallLive.endedLine(record), "Notes stopped · 60 min", "the call goes on: only the notes ended")
        XCTAssertEqual(CallLive.overWord(record, notesStopped: false), "Notes stopped")

        var plain = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: now)
        plain.endedAt = at(780)
        XCTAssertEqual(CallLive.endedLine(plain), "Call ended · 13 min")
        XCTAssertEqual(CallLive.endedLine(plain, notesStopped: true), "Notes stopped · 13 min")
        XCTAssertEqual(CallLive.overWord(plain, notesStopped: true), "Notes stopped")

        var sealed = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: now)
        let sealer = try CallLock.Sealer(publicKey: Curve25519.KeyAgreement.PrivateKey().publicKey, machine: "mac",
                                         keptUntil: CallLock.keptUntil(startedAt: now), from: limit)
        sealed.locked = sealer.part
        XCTAssertEqual(CallLive.limitLine(sealed), "From here on, kept 7 days for Pro")
    }

    // MARK: - Nobody speaking, and the call app letting go

    func testNobodySpeakingForFifteenMinutesSaysSo() {
        var flow = notes(plan: pro)
        let quiet = MeetingNotesFlow.silenceLimit
        XCTAssertEqual(send(&flow, .tick(.init(now: at(600 + quiet), lastSpeech: at(600))), 600 + quiet, plan: pro),
                       [.finishNotes])
        XCTAssertEqual(flow.notesOff, .init(call: zoom(at: now), reason: .silence, since: at(600 + quiet)))
        XCTAssertEqual(flow.notesOff?.line, "Nobody spoke for 15 minutes, so the notes stopped.")
        XCTAssertEqual(flow.pillMark(now: at(700 + quiet), muted: false), .off)
        XCTAssertEqual(CallPillNotice.off(.silence).word, "Notes stopped: no one spoke")
        _ = send(&flow, .saved(folder: "f"), 620 + quiet, plan: pro)
        XCTAssertNotNil(flow.notesOff, "still said once the notes are ready")
    }

    func testStartAgainSoonCarriesOnIntoTheSameNotes() {
        var flow = notes(plan: pro)
        let stopped = 600 + MeetingNotesFlow.silenceLimit
        _ = send(&flow, .tick(.init(now: at(stopped), lastSpeech: at(600))), stopped, plan: pro)
        XCTAssertEqual(flow.phase, .writing(zoom(at: now)))
        XCTAssertEqual(send(&flow, .takeNotesAgain(at: at(stopped + 60)), stopped + 60, plan: pro),
                       [.startNotes(zoom(at: now), continuing: true)], "one press, the same folder")
        XCTAssertTrue(isRecording(flow))
        XCTAssertEqual(flow.firstStarted, now)
        XCTAssertNil(flow.notesOff)
        XCTAssertEqual(flow.pillMark(now: at(stopped + 61), muted: false), .recording)
    }

    func testStartAgainLaterStartsNewNotesInOnePress() {
        var flow = notes(plan: pro)
        let stopped = 600 + MeetingNotesFlow.silenceLimit
        _ = send(&flow, .tick(.init(now: at(stopped), lastSpeech: at(600))), stopped, plan: pro)
        _ = send(&flow, .saved(folder: "f"), stopped + 20, plan: pro)
        let late = stopped + MeetingNotesFlow.sameMeetingWindow + 60
        XCTAssertEqual(send(&flow, .takeNotesAgain(at: at(late)), late, plan: pro),
                       [.startNotes(zoom(at: now), continuing: false)])
        XCTAssertTrue(isRecording(flow))
        XCTAssertEqual(flow.firstStarted, at(late))
    }

    func testTheCallAppLettingGoWhileTheOtherSideTalksSaysSo() {
        var flow = notes(plan: pro)
        _ = send(&flow, .callEnded(at: at(600)), 600, plan: pro)
        // Muted in a browser: the other side talks on and holds the stop off…
        let held = 600 + MeetingNotesFlow.talkingLimit - 1
        XCTAssertEqual(send(&flow, .tick(.init(now: at(held), callOnMic: false, lastSpeech: at(held),
                                               theirLastSpeech: at(held))), held, plan: pro), [])
        XCTAssertNil(flow.notesOff)
        // …for fifteen minutes, and no longer.
        let over = 600 + MeetingNotesFlow.talkingLimit
        XCTAssertEqual(send(&flow, .tick(.init(now: at(over), callOnMic: false, lastSpeech: at(over),
                                               theirLastSpeech: at(over))), over, plan: pro), [.finishNotes])
        XCTAssertEqual(flow.notesOff?.reason, .appLetGo)
        XCTAssertEqual(flow.notesOff?.line, "Zoom stopped using the microphone 15 minutes ago, so the notes stopped.")
        XCTAssertEqual(flow.pillMark(now: at(over + 1), muted: false), .none,
                       "the detector has no call, so there is no pill to mark")

        // Started again, the notes are taken by hand of the app: nothing
        // follows a microphone the app no longer holds.
        var byHand = zoom(at: now)
        byHand.byHand = true
        XCTAssertEqual(send(&flow, .takeNotesAgain(at: at(over + 30)), over + 30, plan: pro),
                       [.startNotes(byHand, continuing: true)])
        XCTAssertEqual(flow.phase, .recording(byHand, since: at(over + 30)))
    }

    func testACallThatSimplyEndsSaysNothingAboutStopping() {
        var flow = notes(plan: pro)
        _ = send(&flow, .callEnded(at: at(600)), 600, plan: pro)
        XCTAssertEqual(send(&flow, .tick(.init(now: at(660), callOnMic: false)), 660, plan: pro), [.finishNotes])
        XCTAssertNil(flow.notesOff)
        var stopped = notes(plan: pro)
        _ = send(&stopped, .stop, 600, plan: pro)
        XCTAssertNil(stopped.notesOff)
        XCTAssertEqual(send(&stopped, .takeNotesAgain(at: at(700)), 700, plan: pro), [])
    }

    func testTheReasonWithoutACallIsClosedByHand() {
        var flow = MeetingNotesFlow()
        _ = send(&flow, .takeNotesInPerson(at: now), 0, plan: pro)
        let quiet = MeetingNotesFlow.silenceLimit
        XCTAssertEqual(send(&flow, .tick(.init(now: at(quiet))), quiet, plan: pro), [.finishNotes])
        XCTAssertEqual(flow.notesOff?.reason, .silence)
        XCTAssertEqual(flow.notesOff?.lastsUntilTheCallEnds, false)
        _ = send(&flow, .saved(folder: "f"), quiet + 5, plan: pro)
        _ = send(&flow, .dismiss, quiet + 60, plan: pro)
        XCTAssertNil(flow.notesOff)
    }

    // MARK: - What the pill says

    func testThePillSaysTheMostPressingThingFirst() {
        var missing = CallChannelHealth()
        let since = now
        missing.update(yours: .init(since: since, lastInput: at(100), lastSpeech: at(100), heardAnything: true),
                       theirs: .init(since: since, lastInput: since), youAreMuted: false, now: at(100))
        XCTAssertTrue(missing.theirsMissing)
        let flow = notes(plan: pro)
        XCTAssertEqual(CallPillNotice.current(flow: flow, limit: nil, health: missing, saveFailing: false),
                       .notHeard(.them))
        XCTAssertEqual(CallPillNotice.current(flow: flow, limit: nil, health: missing, saveFailing: true),
                       .notSaving)
        XCTAssertNil(CallPillNotice.current(flow: flow, limit: nil, health: .init(), saveFailing: false))
        XCTAssertEqual(CallPillNotice.notHeard(.them).mark(over: .recording), .problem)
        XCTAssertEqual(CallPillNotice.notHeard(.them).tone, .problem)
        XCTAssertEqual(CallPillNotice.off(.usedUp).word, "Not listening: follows a 60-min call")
        XCTAssertEqual(CallPillNotice.limit(.locksSoon).word, "60 min transcript, rest kept")
        XCTAssertEqual(MeetingNotesFlow.PillMark.offer.spokenLabel, "Notes aren't being taken of this call")
    }
}
