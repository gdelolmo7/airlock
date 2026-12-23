import AirlockCore
import AirlockTestSupport
import XCTest
@testable import AirlockApp

/// A stand-in for `/free-notes`: answers in turn, keeps what it was sent.
private actor FreeServer {
    private var replies: [FreeNotesTry.Reply]
    private(set) var prompts: [String] = []
    private(set) var machines: [String] = []

    init(_ replies: [FreeNotesTry.Reply]) { self.replies = replies }

    func answer(_ prompt: String, _ machine: String) -> FreeNotesTry.Reply {
        prompts.append(prompt)
        machines.append(machine)
        return replies.isEmpty ? .unavailable : replies.removeFirst()
    }
}

/// Free's one try of Pro's notes in the app (`CloudNotesService.freeTry`):
/// what is sent, the page it leaves, and that the offer goes for good once
/// the server counts the try or says it was had. Made-up calls only, in a
/// temporary folder; nothing reaches the network.
@MainActor
final class FreeNotesTryServiceTests: XCTestCase {
    private static let start = Date(timeIntervalSince1970: 1_791_468_600)
    private static let answer = #"""
        {"summary": "A call to plan the launch.",
         "decisions": [{"text": "Launch on the twentieth", "sources": ["S3"]}],
         "todos": [{"task": "Send the budget", "owner": "You", "due": "Thursday", "sources": ["S2"]}],
         "questions": [], "keyPoints": []}
        """#

    private var prefs: TestDefaults!
    private var scratch: TestScratch!
    private var store: MeetingStore!

    override func setUp() {
        super.setUp()
        prefs = TestDefaults("FreeNotesTryServiceTests")
        scratch = TestScratch("fnt")
        store = MeetingStore(root: scratch.root)
    }

    override func tearDown() {
        prefs.remove()
        prefs = nil
        scratch = nil
        super.tearDown()
    }

    private func service(_ server: FreeServer) -> CloudNotesService {
        let service = CloudNotesService(defaults: prefs.defaults, store: store,
                                        transport: { _, _, _ in .unavailable },
                                        freeTransport: { prompt, _, machine in await server.answer(prompt, machine) })
        service.plan = { .free }
        service.hasServer = { true }
        service.freeTryAccess = { (URL(string: "https://notes.invalid/free-notes")!, "6F1A2B3C-0000-4000-8000-00000000A1B2") }
        return service
    }

    /// A Free call heard past its hour, saved as a Free call is: transcript,
    /// title, "Notes and to-dos are on Pro".
    private func savedFreeCall() throws -> URL {
        let lines = ["Can you send me the budget by Friday?", "Sure, I'll send it on Thursday.",
                     "Good. Then we launch on the twentieth.", "Agreed. Who pays for the venue, though?",
                     "No idea yet. The old hall might be free again.", "The catering quote came in lower."]
        var segments = lines.enumerated().map { index, text in
            MeetingSegment(speaker: index.isMultiple(of: 2) ? .them : .me,
                           start: Double(index * 10), end: Double(index * 10 + 8), text: text)
        }
        segments.append(MeetingSegment(speaker: .them, start: 3_650, end: 3_660, text: "Said after the hour."))
        let writer = MeetingNotesWriter.mac(at: Self.start, why: .plan, plan: .free)
        let record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: Self.start,
                                   endedAt: Self.start.addingTimeInterval(3_700), segments: segments,
                                   notesWriter: writer, startedOn: .free)
        let folder = try store.makeFolder(for: record)
        try store.saveTranscript(record, in: folder)
        try store.saveNotes(MeetingFiles.notesPage(for: record, notes: nil, writer: writer), in: folder)
        return folder
    }

    func testNotesWrittenOncePutThemOnThePageAndHideTheOfferForGood() async throws {
        let folder = try savedFreeCall()
        let server = FreeServer([.notes(text: Self.answer, model: "openai/gpt-6.1-sol")])
        let service = service(server)
        XCTAssertFalse(service.freeTryUsed)

        let outcome = await service.freeTry(folder, log: { _ in })

        XCTAssertEqual(outcome, .written)
        XCTAssertTrue(service.freeTryUsed)
        let page = store.notesPage(in: folder) ?? ""
        XCTAssertTrue(page.contains("A call to plan the launch."))
        XCTAssertTrue(page.contains(MeetingFiles.freeTryLine))
        XCTAssertFalse(page.contains(MeetingFiles.notesOnPro))
        let writer = store.loadRecord(in: folder)?.notesWriter
        XCTAssertEqual(writer?.freeTry, true)
        XCTAssertEqual(writer?.place, .online)

        // Only what Free kept went, with the Mac's id.
        let prompts = await server.prompts
        XCTAssertEqual(prompts.count, 1)
        XCTAssertFalse(prompts[0].contains("Said after the hour."))
        let machines = await server.machines
        XCTAssertEqual(machines, ["6F1A2B3C-0000-4000-8000-00000000A1B2"])

        // Never asked again, on this call or any other.
        let again = await service.freeTry(try savedFreeCall(), log: { _ in })
        XCTAssertEqual(again, .used)
        let asked = await server.prompts.count
        XCTAssertEqual(asked, 1)
    }

    func testTheServerSayingThisMacHadItHidesTheOffer() async throws {
        let service = service(FreeServer([.used]))
        let outcome = await service.freeTry(try savedFreeCall(), log: { _ in })
        XCTAssertEqual(outcome, .used)
        XCTAssertTrue(service.freeTryUsed)
    }

    func testABusyDayOrAFailureKeepsTheOffer() async throws {
        let folder = try savedFreeCall()
        let service = service(FreeServer([.busy, .unavailable, .offline]))
        let busy = await service.freeTry(folder, log: { _ in })
        let failed = await service.freeTry(folder, log: { _ in })
        let offline = await service.freeTry(folder, log: { _ in })
        XCTAssertEqual([busy, failed, offline], [.busy, .failed, .offline])
        XCTAssertFalse(service.freeTryUsed)
        XCTAssertTrue((store.notesPage(in: folder) ?? "").contains(MeetingFiles.notesOnPro), "the page is untouched")
    }

    func testWithoutAMacIdItIsNeverOffered() {
        let service = service(FreeServer([]))
        service.freeTryAccess = { nil }
        XCTAssertTrue(service.freeTryUsed)
    }
}
