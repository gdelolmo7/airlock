import CryptoKit
import XCTest
@testable import AirlockCore

/// What the Mac does with a call's locked part: asks for its key on a paid
/// plan, removes it at the end of its week, and carries out the answer.
final class CallUnlockTests: XCTestCase {
    private let startedAt = Date(timeIntervalSince1970: 1_791_468_600)
    private let from: TimeInterval = 30 * 60
    private let server = Curve25519.KeyAgreement.PrivateKey()
    private let pro = PlanSnapshot(plan: .pro, isPaid: true)

    /// A finished call, locked at 30 minutes and heard for 12 more.
    private func locked() throws -> MeetingRecord {
        let sealer = try CallLock.Sealer(publicKey: server.publicKey, machine: "MAC-1",
                                         keptUntil: CallLock.keptUntil(startedAt: startedAt), from: from)
        var record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: startedAt)
        record.add(MeetingSegment(speaker: .them, start: 60, end: 64, text: "Before the limit."))
        record.locked = sealer.part
        record.add(MeetingSegment(speaker: .them, start: from + 10, end: from + 14, text: "After it."), sealing: sealer)
        record.endedAt = startedAt.addingTimeInterval(from + 12 * 60)
        return record
    }

    /// The key the server would send back.
    private func serverKey(_ part: LockedPart) throws -> Data {
        let key = try XCTUnwrap(part.key)
        var recipient = try HPKE.Recipient(privateKey: server, ciphersuite: CallLock.suite, info: CallLock.info,
                                           encapsulatedKey: try XCTUnwrap(Data(base64Encoded: key.encapsulated)))
        return try recipient.open(try XCTUnwrap(Data(base64Encoded: key.sealed)),
                                  authenticating: CallLock.aad(machine: part.machine, keptUntil: part.keptUntil))
    }

    // MARK: - What to do

    func testOnlyAPaidPlanAsks() {
        XCTAssertTrue(CallUnlock.opens(on: pro))
        XCTAssertTrue(CallUnlock.opens(on: PlanSnapshot(plan: .pro, isPaid: true)))
        XCTAssertFalse(CallUnlock.opens(on: .free))
        XCTAssertFalse(CallUnlock.opens(on: PlanSnapshot(plan: .pro, isPaid: false)), "overdue")
    }

    func testAFinishedLockedCallIsAskedForOnAPaidPlan() throws {
        let record = try locked()
        let now = startedAt.addingTimeInterval(3600)
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: now), .ask)
        XCTAssertEqual(CallUnlock.step(for: record, plan: .free, now: now), .nothing)
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: now, givenUp: true), .nothing)
    }

    func testACallStillBeingHeardIsLeftAlone() throws {
        var record = try locked()
        record.endedAt = nil
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: startedAt.addingTimeInterval(3600)), .nothing)
    }

    func testAnUnlockedCallHasNothingToDo() {
        let record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: startedAt)
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: startedAt), .nothing)
    }

    func testAtTheEndOfTheWeekItIsRemovedOnAnyPlan() throws {
        var record = try locked()
        let week = try XCTUnwrap(record.locked).keptUntil
        XCTAssertEqual(CallUnlock.step(for: record, plan: .free, now: week.addingTimeInterval(-1)), .nothing)
        XCTAssertEqual(CallUnlock.step(for: record, plan: .free, now: week), .remove)
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: week), .remove)
        record.locked?.removeIfDue(at: week)
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: week), .nothing, "once")
    }

    // MARK: - A paid plan that couldn't open it

    func testAPartAPaidPlanCouldNotReachIsKeptPastItsWeekAndAskedForAgain() throws {
        var record = try locked()
        let week = try XCTUnwrap(record.locked).keptUntil
        record.locked?.problem = .unreachable
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: week), .ask, "not removed: it may still open")
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: week.addingTimeInterval(CallUnlock.keepsTryingFor - 1)),
                       .ask)
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: week.addingTimeInterval(CallUnlock.keepsTryingFor)),
                       .remove, "not kept for ever")
        XCTAssertEqual(CallUnlock.step(for: record, plan: .free, now: week), .remove,
                       "nobody is paying to open it: its week is its week")
        for problem in [CallUnlock.Problem.licence, .notPaid, .otherMac] {
            record.locked?.problem = problem
            XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: week), .ask, "\(problem) can be put right")
        }
    }

    func testAPartThatCanNeverOpenGoesAtItsWeekAndIsNotAskedFor() throws {
        var record = try locked()
        let week = try XCTUnwrap(record.locked).keptUntil
        record.locked?.problem = .cantOpen
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: week.addingTimeInterval(-60)), .nothing)
        XCTAssertEqual(CallUnlock.step(for: record, plan: pro, now: week), .remove)
        XCTAssertEqual(LockedCallWords.problem(.cantOpen, minutes: 12, until: week, timeZone: TimeZone(identifier: "UTC")!),
                       "The rest of this call (12 min) can't be opened on this Mac. It is removed on Thursday 15 October.")
        XCTAssertNil(LockedCallWords.button(for: .cantOpen))
    }

    func testEachAnswerLeavesItsReasonForThePage() throws {
        var record = try locked()
        func problem(_ reply: CallUnlockWire.Reply) -> CallUnlock.Problem? {
            var copy = record
            return CallUnlock.problem(after: reply, outcome: CallUnlock.apply(reply, to: &copy))
        }
        XCTAssertEqual(problem(.unavailable), .unreachable)
        XCTAssertEqual(problem(.badToken), .licence)
        XCTAssertEqual(problem(.notPaid), .notPaid)
        XCTAssertEqual(problem(.otherMachine), .otherMac)
        XCTAssertEqual(problem(.wontOpen), .cantOpen)
        XCTAssertEqual(problem(.key(Data(repeating: 1, count: 32))), .cantOpen, "a key that opens nothing")
        XCTAssertNil(problem(.gone))
        XCTAssertNil(problem(.key(try serverKey(try XCTUnwrap(record.locked)))))

        // The page says it only to a plan that opens locked parts.
        record.locked?.problem = .unreachable
        XCTAssertNil(LockedCallWords.problem(of: record, plan: .free), "Free is told Pro opens them, as before")
        let said = try XCTUnwrap(LockedCallWords.problem(of: record, plan: pro))
        XCTAssertEqual(said.line, "The rest of this call (12 min) is kept on this Mac. "
                        + "Airlock couldn't reach its server to open it, and keeps trying.")
        XCTAssertEqual(said.button, .tryAgain)
        XCTAssertEqual(LockedCallWords.button(for: .notPaid), .plans)
        XCTAssertEqual(LockedCallWords.button(for: .otherMac), .plans)
        XCTAssertEqual(LockedCallWords.button(for: .licence), .tryAgain)
    }

    func testTheReasonReadsBackFromTheFile() throws {
        var record = try locked()
        record.locked?.problem = .otherMac
        record.locked?.warnedAt = startedAt.addingTimeInterval(6 * 86_400)
        let back = try JSONDecoder().decode(MeetingRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(back.locked, record.locked)
        // A call saved before either was kept reads as having neither.
        var old = try locked()
        old.locked?.problem = nil
        let plain = try JSONDecoder().decode(MeetingRecord.self, from: JSONEncoder().encode(old))
        XCTAssertNil(plain.locked?.problem)
        XCTAssertNil(plain.locked?.warnedAt)
    }

    // MARK: - The day before it goes

    func testTheDayBeforeItSaysSoOnce() throws {
        var record = try locked()
        let week = try XCTUnwrap(record.locked).keptUntil
        XCTAssertFalse(CallUnlock.warns(record, plan: .free, now: week.addingTimeInterval(-86_401)))
        XCTAssertTrue(CallUnlock.warns(record, plan: .free, now: week.addingTimeInterval(-86_400)))
        XCTAssertTrue(CallUnlock.warns(record, plan: .free, now: week.addingTimeInterval(-1)))
        XCTAssertFalse(CallUnlock.warns(record, plan: .free, now: week), "gone by then")
        XCTAssertFalse(CallUnlock.warns(record, plan: pro, now: week.addingTimeInterval(-3_600)),
                       "a paid plan is opening it")
        record.locked?.warnedAt = week.addingTimeInterval(-86_400)
        XCTAssertFalse(CallUnlock.warns(record, plan: .free, now: week.addingTimeInterval(-3_600)), "once")
    }

    func testTheNoticesSayWhichCallByItsDayNeverByWhatWasSaid() throws {
        var record = try locked()
        record.topic = "Redundancies in the Lisbon office"
        let utc = TimeZone(identifier: "UTC")!
        let tomorrow = CallUnlock.goesTomorrow(record, timeZone: utc)
        XCTAssertEqual(tomorrow.title, "The rest of a call is kept until tomorrow")
        XCTAssertEqual(tomorrow.body, "The last 12 minutes of your call on Thursday 8 October are removed tomorrow. "
                        + "Pro opens them and writes notes of the whole call.")
        let gone = CallUnlock.wasRemoved(record, timeZone: utc)
        XCTAssertEqual(gone.title, "The rest of a call was removed")
        XCTAssertEqual(gone.body, "The last 12 minutes of your call on Thursday 8 October were kept for 7 days "
                        + "and have been removed. Its notes and the first 60 minutes are still in Calls.")
        XCTAssertFalse((tomorrow.body + gone.body).contains("Lisbon"))
    }

    // MARK: - The answer

    func testTheKeyOpensTheCall() throws {
        var record = try locked()
        let key = try serverKey(try XCTUnwrap(record.locked))
        XCTAssertEqual(CallUnlock.apply(.key(key), to: &record), .opened(minutes: 12))
        XCTAssertNil(record.locked)
        XCTAssertEqual(record.openedMinutes, 12)
        XCTAssertEqual(record.segments.map(\.text), ["Before the limit.", "After it."])
    }

    func testAKeyThatDoesNotOpenGivesUpAndLeavesTheCallAsItWas() throws {
        var record = try locked()
        let before = record
        XCTAssertEqual(CallUnlock.apply(.key(Data(repeating: 1, count: 32)), to: &record), .givenUp)
        XCTAssertEqual(record, before)
    }

    func testTheOtherAnswers() throws {
        var record = try locked()
        XCTAssertEqual(CallUnlock.apply(.wontOpen, to: &record), .givenUp)
        XCTAssertEqual(CallUnlock.apply(.badToken, to: &record), .stop)
        XCTAssertEqual(CallUnlock.apply(.notPaid, to: &record), .stop)
        XCTAssertEqual(CallUnlock.apply(.otherMachine, to: &record), .stop)
        XCTAssertEqual(CallUnlock.apply(.unavailable, to: &record), .later)
        XCTAssertNotNil(record.locked?.key, "none of them touch the call")

        XCTAssertEqual(CallUnlock.apply(.gone, to: &record), .removed)
        XCTAssertNil(record.locked?.key)
        XCTAssertEqual(record.locked?.lines, [])
        XCTAssertEqual(record.lockedMinutes, 12, "still said once removed")
    }
}
