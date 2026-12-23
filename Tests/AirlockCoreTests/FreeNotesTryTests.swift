import Foundation
import XCTest
@testable import AirlockCore

/// Free's one try of Pro's online notes (`FreeNotesTry`): when the call's
/// page offers it, when it never does again, what is sent, how the server's
/// answers are read, and the page it leaves.
final class FreeNotesTryTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let gb = Locale(identifier: "en_GB")
    private let online = CallNotesOffers.Online(exists: true, settingOn: true, blocked: true)
    private static let pro = PlanSnapshot(plan: .pro, isPaid: true)
    private static let lifetime = PlanSnapshot(plan: .lifetime, isPaid: true)
    private static let overdue = PlanSnapshot(plan: .pro, isPaid: false, paymentLate: true)

    private var ended: Date { NotesComparisonSample.record.endedAt! }

    /// A Free call heard live, with the page a Free call gets: a transcript,
    /// a title, and "Notes and to-dos are on Pro".
    private func freeCall(_ change: (inout MeetingRecord) -> Void = { _ in }) -> (record: MeetingRecord, page: String) {
        var record = NotesComparisonSample.record
        record.notesWriter = .mac(at: ended, why: .plan, plan: .free)
        change(&record)
        let page = MeetingFiles.notesPage(for: record, notes: nil, writer: record.notesWriter,
                                          locale: gb, timeZone: utc)
        return (record, page)
    }

    private func offers(_ call: (record: MeetingRecord, page: String), plan: PlanSnapshot = .free,
                        used: Bool = false, online: CallNotesOffers.Online? = nil) -> CallNotesOffers {
        CallNotesOffers.of(call.record, page: call.page, plan: plan, online: online ?? self.online,
                           freeTryUsed: used)
    }

    // MARK: - When it shows

    /// On Free, on a call heard live whose page says notes are on Pro, while
    /// this Mac never had its try: beside the card and the look at Pro.
    func testAFreeCallsPageOffersTheTryWhileItWasNeverUsed() {
        let call = freeCall()
        XCTAssertEqual(CallNotesOffers.empty(of: call.page), .notesOnPro)
        XCTAssertEqual(offers(call), CallNotesOffers(seePro: true, empty: .notesOnPro, freeTry: true))
        XCTAssertTrue(FreeNotesTry.offered(call.record, page: call.page, plan: .free, used: false, online: online))
    }

    /// "Blocked" is about a licence to ask with, which Free never has: the
    /// free try asks without one.
    func testFreeHavingNoLicenceDoesNotHideIt() {
        XCTAssertTrue(offers(freeCall(), online: CallNotesOffers.Online(exists: true, settingOn: true, blocked: true)).freeTry)
        XCTAssertTrue(offers(freeCall(), online: CallNotesOffers.Online(exists: true, settingOn: true, blocked: false)).freeTry)
    }

    // MARK: - When it never shows

    /// Once used, or once the server said this Mac had it: never again, on
    /// any call.
    func testOnceUsedItIsNeverOfferedAgain() {
        XCTAssertFalse(offers(freeCall(), used: true).freeTry)
        XCTAssertEqual(offers(freeCall(), used: true), CallNotesOffers(seePro: true, empty: .notesOnPro))
        // Left out, it counts as used: nothing offers it by accident.
        let call = freeCall()
        XCTAssertFalse(CallNotesOffers.of(call.record, page: call.page, plan: .free, online: online).freeTry)
        // This Mac's: never carried to another Mac, and kept by "Reset
        // settings", so neither brings the offer back.
        XCTAssertEqual(AirlockPreferences.role(of: FreeNotesTry.usedKey), .thisMac)
    }

    /// The server's answer is what sets the flag: notes counted, or "this Mac
    /// already had it". A busy day, a failure, no network keep the offer.
    func testWhatTheServerSaidDecidesWhetherItWasUsed() {
        XCTAssertTrue(FreeNotesTry.usedAfter(.notes(text: "{}", model: nil)))
        XCTAssertTrue(FreeNotesTry.usedAfter(.used))
        for kept: FreeNotesTry.Reply in [.busy, .tooLarge, .unavailable, .offline] {
            XCTAssertFalse(FreeNotesTry.usedAfter(kept), "\(kept)")
        }
    }

    /// Only Free: Pro writes its own, Lifetime is never sold anything, an
    /// overdue Pro is still Pro.
    func testOnlyFreeIsOfferedIt() {
        for plan in [Self.pro, Self.lifetime, Self.overdue] {
            XCTAssertFalse(offers(freeCall(), plan: plan).freeTry, "\(plan)")
        }
    }

    /// A recording added by hand is not "a call of their own heard live".
    func testARecordingAddedByHandIsNotOfferedIt() {
        let recording = freeCall { $0.recording = MeetingRecording(fileName: "Kitchen planning.m4a", seconds: 2_400) }
        XCTAssertFalse(offers(recording).freeTry)
    }

    /// A call still going, one with too little said, a page with notes (the
    /// try's own included), and one waiting for notes online.
    func testOnlyAnEndedCallWithEnoughSaidAndNoNotes() {
        XCTAssertFalse(offers(freeCall { $0.endedAt = nil }).freeTry, "still going")

        var short = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: ended.addingTimeInterval(-60))
        short.endedAt = ended
        short.add(MeetingSegment(speaker: .them, start: 1, end: 3, text: "Hi there."))
        short.notesWriter = .mac(at: ended, why: .plan, plan: .free)
        let shortPage = MeetingFiles.notesPage(for: short, notes: nil, writer: short.notesWriter, locale: gb, timeZone: utc)
        XCTAssertFalse(offers((short, shortPage)).freeTry, "too little said")

        var tried = NotesComparisonSample.record
        tried.notesWriter = .freeTry(model: "openai/gpt-6.1-sol", at: ended)
        let triedPage = MeetingFiles.notesPage(for: tried, notes: MeetingNotes(summary: "A summary."),
                                               writer: tried.notesWriter, locale: gb, timeZone: utc)
        XCTAssertFalse(offers((tried, triedPage)).freeTry, "the try's own notes")
    }

    /// A copy with no online notes, and "Write notes online" switched off:
    /// the person said no to transcripts going online.
    func testNotWithoutOnlineNotesOrWithTheSettingOff() {
        XCTAssertFalse(offers(freeCall(), online: CallNotesOffers.Online.none).freeTry)
        XCTAssertFalse(offers(freeCall(), online: CallNotesOffers.Online(exists: true, settingOn: false, blocked: true)).freeTry)
    }

    // MARK: - What is sent

    /// Only what Free kept: the lines that began in the first 60 minutes.
    func testOnlyTheFirstSixtyMinutesAreSent() {
        var record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: ended.addingTimeInterval(-4_000))
        record.add(MeetingSegment(speaker: .them, start: 10, end: 20, text: "We start with the budget."))
        record.add(MeetingSegment(speaker: .me, start: 3_590, end: 3_605, text: "Last point before the hour."))
        record.add(MeetingSegment(speaker: .them, start: 3_610, end: 3_620, text: "This is past the hour."))
        let kept = FreeNotesTry.kept(record)
        XCTAssertEqual(kept.segments.map(\.start), [10, 3_590])
        XCTAssertEqual(FreeNotesTry.longest, PlanLimits.freeNotesListen)
        let prompt = CallNotesPrompts.cloud(for: kept, language: nil)
        XCTAssertFalse(prompt.contains("past the hour"))
        XCTAssertFalse(prompt.contains("[S3 1:00"), "no line the server would refuse as past minute 60")
        // A call inside the hour is sent as it is.
        XCTAssertEqual(FreeNotesTry.kept(NotesComparisonSample.record), NotesComparisonSample.record)
    }

    /// The Mac's id, the meeting and the shape; no token and no rules.
    func testTheRequestCarriesTheMacAndTheMeetingOnly() throws {
        let body = FreeNotesTry.requestBody(machine: "6F1A2B3C-0000", prompt: "TRANSCRIPT START\nx\nTRANSCRIPT END")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(object, ["machine": "6F1A2B3C-0000", "prompt": "TRANSCRIPT START\nx\nTRANSCRIPT END",
                                "shape": "topics"])
        XCTAssertLessThan(FreeNotesTry.promptLimit, 150_000, "a little under the server's FREE_TRY_MAX_PROMPT")
        XCTAssertEqual(FreeNotesTry.path, "free-notes")
        XCTAssertEqual(FreeNotesTry.timesPerMac, 1)
    }

    // MARK: - The server's answers

    func testTheServersAnswersAreRead() {
        let read = { (status: Int, body: String) in FreeNotesTry.Reply.read(status: status, body: Data(body.utf8)) }
        XCTAssertEqual(read(200, #"{"notes":"{\"summary\":\"x\"}","model":"openai/gpt-6.1-sol","freeTry":"used"}"#),
                       .notes(text: #"{"summary":"x"}"#, model: "openai/gpt-6.1-sol"))
        XCTAssertEqual(read(200, "{}"), .unavailable)
        XCTAssertEqual(read(409, #"{"error":"used","message":"This Mac has already used its free try of Pro notes."}"#), .used)
        XCTAssertEqual(read(429, #"{"error":"busy","message":"…","retryAt":"2026-12-22T00:00:00Z"}"#), .busy)
        XCTAssertEqual(read(429, #"{"error":"Too many attempts. Try again shortly."}"#), .unavailable,
                       "the per-address damper is not a busy day")
        XCTAssertEqual(read(413, #"{"error":"too-large"}"#), .tooLarge)
        XCTAssertEqual(read(503, #"{"error":"unavailable"}"#), .unavailable)
        XCTAssertEqual(read(400, #"{"error":"no-machine"}"#), .unavailable)
    }

    /// Each answer has its sentence, and the notes say nothing: the page does.
    func testEachOutcomeIsSaidPlainly() {
        XCTAssertNil(FreeNotesTry.said(.written))
        XCTAssertEqual(FreeNotesTry.said(.used), "This Mac has already used its free try of Pro notes.")
        XCTAssertEqual(FreeNotesTry.said(.busy), "Free tries are busy today, try again tomorrow.")
        XCTAssertEqual(FreeNotesTry.said(.tooLong), "This call is too long for the free try.")
        XCTAssertNotNil(FreeNotesTry.said(.offline))
        XCTAssertNotNil(FreeNotesTry.said(.failed))
    }

    // MARK: - The page it leaves

    /// Notes and to-dos like a Pro call's, with the line saying this was the
    /// one free try, drawn as a notice; written online, so nothing more is
    /// offered on it.
    func testThePageAfterTheTrySaysSo() {
        var record = NotesComparisonSample.record
        record.notesWriter = .freeTry(model: "openai/gpt-6.1-sol", at: ended)
        let page = MeetingFiles.notesPage(for: record, notes: MeetingNotes(
            summary: "Travel is halved.", todos: [.init(text: "Send the numbers", owner: "Marta", at: 383)]),
            writer: record.notesWriter, locale: gb, timeZone: utc)
        XCTAssertTrue(page.contains("_\(MeetingFiles.freeTryLine)_"))
        XCTAssertTrue(MeetingFiles.hasNotes(page))
        XCTAssertTrue(page.contains("Written online by Airlock, with OpenAI's GPT."))
        XCTAssertEqual(CallNotesNotice.of("_\(MeetingFiles.freeTryLine)_"), .freeTry(MeetingFiles.freeTryLine))
        XCTAssertEqual(MeetingNotesShown.line(MeetingFiles.freeTryLine),
                       "These notes were your one free try of Pro notes. Pro writes them for every call.")
        XCTAssertEqual(CallNotesOffers.of(record, page: page, plan: .free, online: online, freeTryUsed: true),
                       CallNotesOffers())
        // No notes, no line: a try that wrote nothing claims nothing.
        let none = MeetingFiles.notesPage(for: record, notes: nil, writer: record.notesWriter, locale: gb, timeZone: utc)
        XCTAssertFalse(none.contains(MeetingFiles.freeTryLine))
    }

    /// Kept in `meeting.json`; every other writer's file stays as it was.
    func testTheWriterRemembersItWasTheFreeTry() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let tried = MeetingNotesWriter.freeTry(model: "openai/gpt-6.1-sol", at: ended)
        XCTAssertEqual(tried.place, .online)
        XCTAssertEqual(tried.plan, .free)
        XCTAssertEqual(try decoder.decode(MeetingNotesWriter.self, from: encoder.encode(tried)), tried)
        let pro = MeetingNotesWriter.online(model: "openai/gpt-6.1-sol", at: ended, plan: Self.pro)
        XCTAssertFalse(String(decoding: try encoder.encode(pro), as: UTF8.self).contains("freeTry"))
        XCTAssertFalse(try decoder.decode(MeetingNotesWriter.self, from: encoder.encode(pro)).freeTry)
    }
}
