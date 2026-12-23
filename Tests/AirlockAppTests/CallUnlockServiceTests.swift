@testable import AirlockCore
import AirlockTestSupport
import CryptoKit
import XCTest
@testable import AirlockApp

/// A stand-in for `/unlock`: opens the sealed key as the server would, or
/// answers what it is told to. Nothing here reaches the network.
private actor UnlockServer {
    private let key: Curve25519.KeyAgreement.PrivateKey
    private var answers: [CallUnlockWire.Reply?]
    private(set) var asked = 0

    /// A nil answer is the real one: the key, opened.
    init(_ key: Curve25519.KeyAgreement.PrivateKey, answers: [CallUnlockWire.Reply?] = []) {
        self.key = key
        self.answers = answers
    }

    func answer(_ body: Data) -> CallUnlockWire.Reply {
        asked += 1
        if !answers.isEmpty, let told = answers.removeFirst() { return told }
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let enc = (object["enc"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let sealed = (object["key"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let keptUntil = object["keptUntil"] as? Int,
              var recipient = try? HPKE.Recipient(privateKey: key, ciphersuite: CallLock.suite,
                                                  info: CallLock.info, encapsulatedKey: enc),
              let opened = try? recipient.open(sealed, authenticating: CallLock.aad(
                  machine: object["machine"] as? String,
                  keptUntil: Date(timeIntervalSince1970: TimeInterval(keptUntil)))) else { return .wontOpen }
        return .key(opened)
    }
}

/// Locked calls looked after in the app: opened on a paid plan, removed at
/// the end of their week, left alone while the notes hold them. Made-up
/// calls only.
@MainActor
final class CallUnlockServiceTests: XCTestCase {
    private let startedAt = Date(timeIntervalSince1970: 1_791_468_600)
    private let server = Curve25519.KeyAgreement.PrivateKey()
    private let pro = PlanSnapshot(plan: .pro, isPaid: true)

    private var prefs: TestDefaults!
    private var defaults: UserDefaults!
    private var scratch: TestScratch!
    private var store: MeetingStore!

    override func setUp() {
        super.setUp()
        prefs = TestDefaults("CallUnlockServiceTests")
        defaults = prefs.defaults
        scratch = TestScratch("cus")
        store = MeetingStore(root: scratch.root)
    }

    override func tearDown() {
        prefs.remove()
        prefs = nil
        scratch = nil
        super.tearDown()
    }

    /// A finished Free call on disk, locked at 30 minutes, heard for 12 more.
    private func lockedCall() throws -> URL {
        let sealer = try CallLock.Sealer(publicKey: server.publicKey, machine: "MAC-1",
                                         keptUntil: CallLock.keptUntil(startedAt: startedAt), from: 30 * 60)
        var record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: startedAt)
        record.add(MeetingSegment(speaker: .them, start: 60, end: 64, text: "Before the limit."))
        record.locked = sealer.part
        record.add(MeetingSegment(speaker: .them, start: 1_810, end: 1_814, text: "The budget is forty thousand."),
                   sealing: sealer)
        record.endedAt = startedAt.addingTimeInterval(42 * 60)
        let folder = try store.makeFolder(for: record)
        try store.saveTranscript(record, in: folder)
        return folder
    }

    private func service(_ unlockServer: UnlockServer, plan: PlanSnapshot,
                         now: Date? = nil) -> CallUnlockService {
        let service = CallUnlockService(defaults: defaults, store: store,
                                        transport: { body, _ in await unlockServer.answer(body) })
        service.plan = { plan }
        service.access = { (URL(string: "https://unlock.invalid/unlock")!, "token") }
        let now = now ?? startedAt.addingTimeInterval(3_600)
        service.now = { now }
        return service
    }

    private func transcript(_ folder: URL) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(MeetingFiles.transcriptName), encoding: .utf8)
    }

    func testOnProTheCallOpensAndTheTranscriptIsWhole() async throws {
        let folder = try lockedCall()
        XCTAssertFalse(try transcript(folder).contains("budget"))
        let unlockServer = UnlockServer(server)
        var changed = 0
        let service = service(unlockServer, plan: pro)
        service.onChanged = { changed += 1 }
        await service.look()

        let record = try XCTUnwrap(store.loadRecord(in: folder))
        XCTAssertNil(record.locked)
        XCTAssertEqual(record.openedMinutes, 12)
        XCTAssertTrue(try transcript(folder).contains("The budget is forty thousand."))
        XCTAssertEqual(changed, 1)

        await service.look()
        let asked = await unlockServer.asked
        XCTAssertEqual(asked, 1, "an open call isn't asked about again")
    }

    /// A call carried on after a relaunch has a key for each stretch: each
    /// is asked for, and the call opens whole only with all of them.
    func testACallCarriedOnAfterARelaunchAsksForEachKeyAndOpensWhole() async throws {
        let folder = try lockedCall()
        var record = try XCTUnwrap(store.loadRecord(in: folder))
        let carried = try CallLock.Sealer(extending: try XCTUnwrap(record.locked), publicKey: server.publicKey)
        record.locked = carried.part
        record.add(MeetingSegment(speaker: .me, start: 2_400, end: 2_404, text: "After the relaunch."), sealing: carried)
        try store.saveTranscript(record, in: folder)

        let unlockServer = UnlockServer(server)
        await service(unlockServer, plan: pro).look()
        let asked = await unlockServer.asked
        XCTAssertEqual(asked, 2, "one request per key")
        let opened = try XCTUnwrap(store.loadRecord(in: folder))
        XCTAssertNil(opened.locked)
        XCTAssertTrue(try transcript(folder).contains("The budget is forty thousand."))
        XCTAssertTrue(try transcript(folder).contains("After the relaunch."))
    }

    /// The second key refused (a payment going through): nothing opens, and
    /// the page says why, as for a call with one key.
    func testOneKeyRefusedOpensNothing() async throws {
        let folder = try lockedCall()
        var record = try XCTUnwrap(store.loadRecord(in: folder))
        let carried = try CallLock.Sealer(extending: try XCTUnwrap(record.locked), publicKey: server.publicKey)
        record.locked = carried.part
        try store.saveTranscript(record, in: folder)

        await service(UnlockServer(server, answers: [nil, .notPaid]), plan: pro).look()
        let kept = try XCTUnwrap(store.loadRecord(in: folder))
        XCTAssertNotNil(kept.locked?.key)
        XCTAssertEqual(kept.locked?.problem, .notPaid)
    }

    func testAnOpenedCallsPageStopsSayingItCoversTheFirstMinutes() async throws {
        let folder = try lockedCall()
        var record = try XCTUnwrap(store.loadRecord(in: folder))
        record.stoppedAtLimit = 30 * 60
        try store.saveTranscript(record, in: folder)
        try store.saveNotes(MeetingFiles.notesPage(for: record, notes: nil, writer: nil), in: folder)
        // A page with no notes says the transcript covers them.
        XCTAssertTrue(try XCTUnwrap(store.notesPage(in: folder)).contains(MeetingFiles.transcriptCoverLead))

        await service(UnlockServer(server), plan: pro).look()

        XCTAssertNil(store.loadRecord(in: folder)?.locked)
        let page = try XCTUnwrap(store.notesPage(in: folder))
        for lead in [MeetingFiles.coverLead, MeetingFiles.transcriptCoverLead] {
            XCTAssertFalse(page.contains(lead), page)
            XCTAssertFalse(try XCTUnwrap(store.writtenNotes(in: folder)).contains(lead))
        }
        XCTAssertTrue(page.hasPrefix("# Notes"), "the rest of the page stays")
    }

    func testOnFreeNothingIsAsked() async throws {
        let folder = try lockedCall()
        let unlockServer = UnlockServer(server)
        await service(unlockServer, plan: .free).look()
        let asked = await unlockServer.asked
        XCTAssertEqual(asked, 0)
        XCTAssertNotNil(store.loadRecord(in: folder)?.locked?.key)
    }

    func testACallTheNotesHoldIsLeftForLater() async throws {
        let folder = try lockedCall()
        let unlockServer = UnlockServer(server)
        let service = service(unlockServer, plan: pro)
        service.isHolding = { $0.lastPathComponent == folder.lastPathComponent }
        await service.look()
        let asked = await unlockServer.asked
        XCTAssertEqual(asked, 0)
        XCTAssertNotNil(store.loadRecord(in: folder)?.locked)
    }

    func testAtTheEndOfTheWeekItIsRemovedOnFree() async throws {
        let folder = try lockedCall()
        let week = CallLock.keptUntil(startedAt: startedAt)
        await service(UnlockServer(server), plan: .free, now: week).look()
        let part = try XCTUnwrap(store.loadRecord(in: folder)?.locked)
        XCTAssertNil(part.key)
        XCTAssertEqual(part.lines, [])
        XCTAssertEqual(part.removedAt, week)
    }

    func testTheDayBeforeTheMacSaysSoOnceAndNothingMoreWhenItGoes() async throws {
        let folder = try lockedCall()
        let week = CallLock.keptUntil(startedAt: startedAt)
        var said: [String] = []
        let dayBefore = service(UnlockServer(server), plan: .free, now: week.addingTimeInterval(-3_600))
        dayBefore.notify = { notice, _ in said.append(notice.title) }
        await dayBefore.look()
        await dayBefore.look()
        XCTAssertEqual(said, ["The rest of a call is kept until tomorrow"], "once, however often it looks")
        XCTAssertNotNil(store.loadRecord(in: folder)?.locked?.warnedAt)
        XCTAssertNotNil(store.loadRecord(in: folder)?.locked?.key, "still there")

        let after = service(UnlockServer(server), plan: .free, now: week)
        after.notify = { notice, _ in said.append(notice.title) }
        await after.look()
        XCTAssertNil(store.loadRecord(in: folder)?.locked?.key)
        XCTAssertEqual(said.count, 1, "warned the day before: not said again as it goes")
    }

    func testAPartThatGoesUnwarnedSaysSoThen() async throws {
        let folder = try lockedCall()
        var said: [(String, String)] = []
        // The Mac was off through its last day.
        let late = service(UnlockServer(server), plan: .free,
                           now: CallLock.keptUntil(startedAt: startedAt).addingTimeInterval(86_400))
        late.notify = { notice, name in said.append((notice.title, name)) }
        await late.look()
        await late.look()
        XCTAssertEqual(said.map(\.0), ["The rest of a call was removed"])
        XCTAssertEqual(said.first?.1, folder.lastPathComponent, "a click opens that call")
    }

    func testOnProAServerThatCantBeReachedLeavesTheReasonAndKeepsThePartPastItsWeek() async throws {
        let folder = try lockedCall()
        let week = CallLock.keptUntil(startedAt: startedAt)
        let down = UnlockServer(server, answers: [.unavailable, .unavailable])
        var changed = 0
        let first = service(down, plan: pro)
        first.onChanged = { changed += 1 }
        await first.look()
        XCTAssertEqual(store.loadRecord(in: folder)?.locked?.problem, .unreachable, "the page says why")
        XCTAssertEqual(changed, 1)

        // The week ends with the server still down: kept, and asked again.
        var said = 0
        let atWeek = service(down, plan: pro, now: week.addingTimeInterval(60))
        atWeek.notify = { _, _ in said += 1 }
        await atWeek.look()
        XCTAssertNotNil(store.loadRecord(in: folder)?.locked?.key, "paid for: not removed for a failure that may clear")
        XCTAssertEqual(said, 0)

        // The server is back: the call opens.
        await service(down, plan: pro, now: week.addingTimeInterval(3_600)).look()
        XCTAssertNil(store.loadRecord(in: folder)?.locked)
        XCTAssertEqual(store.loadRecord(in: folder)?.openedMinutes, 12)
    }

    func testARefusalAboutTheLicenceIsSaidOnEveryLockedCall() async throws {
        let one = try lockedCall()
        var other = try XCTUnwrap(store.loadRecord(in: one))
        other.startedAt = startedAt.addingTimeInterval(-86_400)
        other.endedAt = other.startedAt.addingTimeInterval(42 * 60)
        let two = try store.makeFolder(for: other)
        try store.saveTranscript(other, in: two)
        let unlockServer = UnlockServer(server, answers: [.otherMachine])
        await service(unlockServer, plan: pro).look()
        let asked = await unlockServer.asked
        XCTAssertEqual(asked, 1, "one refusal about the licence is enough to stop asking")
        XCTAssertEqual(store.loadRecord(in: one)?.locked?.problem, .otherMac)
        XCTAssertEqual(store.loadRecord(in: two)?.locked?.problem, .otherMac)
    }

    func testACallThatWontOpenIsNotAskedAgain() async throws {
        let folder = try lockedCall()
        let unlockServer = UnlockServer(server, answers: [.wontOpen])
        let service = service(unlockServer, plan: pro)
        await service.look()
        await service.look()
        let asked = await unlockServer.asked
        XCTAssertEqual(asked, 1)
        XCTAssertNotNil(store.loadRecord(in: folder)?.locked?.key, "kept until its week ends")
        XCTAssertEqual(store.loadRecord(in: folder)?.locked?.problem, .cantOpen, "and its page says it can't open")
    }

    func testARefusedLicenceStopsTheRoundAndAsksNextTime() async throws {
        _ = try lockedCall()
        let unlockServer = UnlockServer(server, answers: [.notPaid, .unavailable])
        let service = service(unlockServer, plan: pro)
        await service.look()
        await service.look()
        await service.look()
        let asked = await unlockServer.asked
        XCTAssertEqual(asked, 3, "neither is about the call")
    }
}
