import XCTest
@testable import AirlockCore

/// Free's 60 minutes are said where a call starts, counted down beside the
/// panel's timer, and the heads-up and the limit itself carry the way to
/// Pro. Until 2026-12-21 the first word was at minute 55, with no button.
final class FreeLimitSaidTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_468_600)
    private let boot: TimeInterval = 86_400
    private let limit = PlanLimits.freeNotesListen
    private let pro = PlanSnapshot(plan: .pro, isPaid: true)

    private func at(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }
    private func zoom() -> OngoingCall { OngoingCall(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: now) }

    private func send(_ flow: inout MeetingNotesFlow, _ event: MeetingNotesFlow.Event, _ seconds: TimeInterval,
                      plan: PlanSnapshot = .free, locks: Bool = true) {
        _ = flow.apply(event, enabled: true, autoStart: false, running: boot + seconds, plan: plan, locks: locks)
    }

    private func look(_ flow: inout MeetingNotesFlow, _ seconds: TimeInterval, plan: PlanSnapshot = .free) {
        send(&flow, .tick(.init(now: at(seconds), lastSpeech: at(seconds))), seconds, plan: plan)
    }

    private func notes(plan: PlanSnapshot = .free) -> MeetingNotesFlow {
        var flow = MeetingNotesFlow()
        send(&flow, .callStarted(zoom(), at: now), 0, plan: plan)
        send(&flow, .accept(at: now), 0, plan: plan)
        return flow
    }

    // MARK: - Before the call

    func testTheOfferOnFreeSaysTheSixtyMinutesAndTheSevenDays() {
        let free = PlanSnapshot.free.limits
        XCTAssertEqual(NotesPlace.transcriptOnly(.upgrade).limitLine(plan: free, locks: true),
                       "Free keeps the first 60 minutes of each call. The rest is sealed on this Mac for 7 days, for Pro.")
        XCTAssertEqual(NotesPlace.transcriptOnly(.upgrade).limitLine(plan: free, locks: false),
                       "Free keeps the first 60 minutes of each call.", "without the key the notes stop there")
        // Nothing to say where there is no cap: Pro, Lifetime, a trial from
        // before plans (which also reads as "transcript only").
        XCTAssertNil(NotesPlace.online.limitLine(plan: pro.limits, locks: true))
        XCTAssertNil(NotesPlace.mac.limitLine(plan: PlanSnapshot(plan: .lifetime, isPaid: true).limits, locks: true))
        XCTAssertNil(NotesPlace.transcriptOnly(.upgrade).limitLine(plan: PlanSnapshot.trial.limits, locks: true))
        XCTAssertNil(NotesPlace.transcriptOnly(.switchOn).limitLine(plan: pro.limits, locks: true))
    }

    // MARK: - During it

    func testTheMinutesLeftAreBesideTheTimerFromTheStart() {
        var flow = notes()
        look(&flow, 4 * 60)
        XCTAssertEqual(flow.minutesLeft(running: boot + 4 * 60, plan: .free), 56)
        XCTAssertEqual(flow.minutesLeft(running: boot + limit - 59, plan: .free), 1, "rounded up: never 0 too soon")
        XCTAssertEqual(MeetingNotesFlow.minutesLeftWord(56), "56 min left on Free")
        look(&flow, limit)
        XCTAssertTrue(flow.locked)
        XCTAssertNil(flow.minutesLeft(running: boot + limit, plan: .free), "past it, the lock says the rest")

        var proNotes = notes(plan: pro)
        look(&proNotes, 60, plan: pro)
        XCTAssertNil(proNotes.minutesLeft(running: boot + 60, plan: pro))
        XCTAssertNil(MeetingNotesFlow().minutesLeft(running: boot, plan: .free), "nothing taken")
    }

    func testTheHeadsUpAndTheLimitOfferProAndAMidCallUpgradeSaysWhenTheRestOpens() {
        var flow = notes()
        look(&flow, limit - 300)
        let headsUp = flow.limitWord(running: boot + limit - 300, plan: .free, locks: true)
        XCTAssertEqual(headsUp, .locksSoon)
        XCTAssertEqual(headsUp?.offersPro, true)
        XCTAssertEqual(MeetingNotesFlow.LimitWord.upgradeNow, "Get Pro now and this whole call is covered.")

        look(&flow, limit + 60)
        XCTAssertEqual(flow.limitWord(running: boot + limit + 60, plan: .free, locks: true), .stillListening)
        // Pro bought past the limit: still sealed until the call ends, and
        // said so, with nothing more to buy.
        let upgraded = flow.limitWord(running: boot + limit + 120, plan: pro, locks: true)
        XCTAssertEqual(upgraded, .opensAfterCall)
        XCTAssertEqual(upgraded?.offersPro, false)
        XCTAssertEqual(upgraded?.line, "You're on Pro now. The rest of this call opens when it ends.")
        XCTAssertEqual(upgraded?.pillWord, "On Pro now")
        XCTAssertEqual(CallPillNotice.limit(.opensAfterCall).mark(over: .recording), .sealed, "still sealed")
    }

    // MARK: - The closed notch

    /// At the limit the pill shows a lock: a click opens the panel, where
    /// the sentence and "See Pro" are, instead of bringing the call
    /// forward; hovering says what it means. The same while the pill says
    /// the limit in words.
    func testTheLockAndTheLimitWordsOpenThePanel() {
        XCTAssertTrue(MeetingNotesFlow.PillMark.sealed.opensPanel)
        XCTAssertEqual(MeetingNotesFlow.PillMark.sealed.hoverText,
                       "Free keeps the first 60 minutes. The rest is sealed on this Mac for Pro. Click for more.")
        for mark: MeetingNotesFlow.PillMark in [.ask, .offer, .off, .problem] { XCTAssertTrue(mark.opensPanel) }
        for mark: MeetingNotesFlow.PillMark in [.none, .recording, .muted, .paused] {
            XCTAssertFalse(mark.opensPanel, "a click on a call goes to the call")
            XCTAssertNil(mark.hoverText)
        }
        XCTAssertTrue(CallPillNotice.limit(.locksSoon).opensPanel)
        XCTAssertTrue(CallPillNotice.limit(.stopsSoon).opensPanel)
        XCTAssertTrue(CallPillNotice.limit(.stillListening).opensPanel)
        XCTAssertFalse(CallPillNotice.limit(.opensAfterCall).opensPanel, "nothing to buy")
        XCTAssertFalse(CallPillNotice.notSaving.opensPanel)
    }
}
