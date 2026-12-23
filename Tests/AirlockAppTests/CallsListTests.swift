@testable import AirlockCore
import AirlockTestSupport
import XCTest
@testable import AirlockApp

/// The calls window's list (review CALL-12, CALL-13, CALL-14): a call can
/// be moved to the Trash after asking, the list can be sorted, and a search
/// says where in each call it found the words and opens the transcript
/// there. Every folder is a temporary one, and "the Trash" in these tests
/// is a plain delete, never the Mac's own.
@MainActor
final class CallsListTests: XCTestCase {
    private static let monday = Date(timeIntervalSince1970: 1_791_000_000)

    // MARK: - Deleting

    func testDeletingAsksFirstThenMovesTheCallAndShowsTheNextOne() async throws {
        let scratch = TestScratch("cl")
        let store = MeetingStore(root: scratch.root)
        let oldest = try save(at: Self.monday, in: store)
        let middle = try save(at: Self.monday.addingTimeInterval(3_600), in: store)
        let newest = try save(at: Self.monday.addingTimeInterval(7_200), in: store)
        let library = library(on: store)
        var trashed: [String] = []
        library.deleteCall = { folder in
            trashed.append(folder.lastPathComponent)
            return try store.trash(folder) { try FileManager.default.removeItem(at: $0) }
        }
        library.reload(selecting: middle)
        await library.settled()

        library.askToDelete(middle)
        XCTAssertEqual(library.deleting, middle, "asked, not done")
        XCTAssertEqual(trashed, [])
        XCTAssertEqual(library.rows.count, 3)

        library.delete(middle)
        XCTAssertNil(library.deleting)
        XCTAssertEqual(trashed, [middle])
        XCTAssertEqual(library.rows.map(\.id), [newest, oldest])
        XCTAssertEqual(library.selectedID, oldest, "the call below it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.root.appendingPathComponent(middle).path))
        await library.settled()
        XCTAssertEqual(library.selected?.id, oldest)

        library.delete(oldest)
        XCTAssertEqual(library.selectedID, newest, "the last one goes to the one above")
    }

    /// The call being written down now can't be deleted: the window offers
    /// no button, and asking anyway does nothing.
    func testTheCallBeingTakenCannotBeDeleted() {
        let ended = Self.call("live", start: Self.monday)
        var record = ended.record
        record.endedAt = nil
        let call = CallNotesLibrary.Call(folder: ended.folder, record: record, page: nil)
        let library = CallNotesLibrary(previewing: [call, Self.call("other", start: Self.monday.addingTimeInterval(-3_600))],
                                       live: true)
        XCTAssertFalse(library.canDelete(call.id))
        library.askToDelete(call.id)
        XCTAssertNil(library.deleting)
        library.delete(call.id)
        XCTAssertEqual(library.rows.count, 2)
        XCTAssertTrue(library.canDelete("other"))
    }

    func testAFolderTheTrashRefusesSaysSoAndStaysListed() async throws {
        let scratch = TestScratch("cl")
        let store = MeetingStore(root: scratch.root)
        let only = try save(at: Self.monday, in: store)
        let library = library(on: store)
        library.deleteCall = { _ in throw CocoaError(.fileWriteNoPermission) }
        library.reloadOnNewest()
        await library.settled()
        library.delete(only)
        XCTAssertEqual(library.rows.map(\.id), [only])
        XCTAssertNotNil(library.deleteProblem)
    }

    // MARK: - Sorting

    func testTheListSortsNewestOldestOrLongestFirst() {
        let short = Self.call("short", start: Self.monday, minutes: 5)
        let long = Self.call("long", start: Self.monday.addingTimeInterval(-86_400), minutes: 90)
        let mid = Self.call("mid", start: Self.monday.addingTimeInterval(-2 * 86_400), minutes: 30)
        let library = CallNotesLibrary(previewing: [short, long, mid])
        XCTAssertEqual(library.shown.map(\.id), ["short", "long", "mid"])
        library.sort = .oldest
        XCTAssertEqual(library.shown.map(\.id), ["mid", "long", "short"])
        library.sort = .longest
        XCTAssertEqual(library.shown.map(\.id), ["long", "mid", "short"])
        let sections = CallNotesLibrary.sections(library.shown, sort: .longest)
        XCTAssertEqual(sections.count, 1, "longest first has no day headings")
        XCTAssertEqual(sections.first?.heading, CallNotesLibrary.Sort.longest.label)
        XCTAssertEqual(CallNotesLibrary.sections(library.shown, sort: .newest).count, 3)
    }

    // MARK: - Searching inside calls

    /// On disk, the search waits for typing to pause, reads each call's
    /// words once, keeps the calls that have them, and picking one opens
    /// its transcript where the words were said; ⌘G steps on.
    func testSearchingFindsThePlaceAndPickingOpensTheTranscriptThere() async throws {
        let scratch = TestScratch("cl")
        let store = MeetingStore(root: scratch.root)
        let budget = try save(at: Self.monday, said: [(30, "Hello all"), (3_000, "The budget is tight"),
                                                      (6_000, "Back to the budget")], in: store)
        let other = try save(at: Self.monday.addingTimeInterval(86_400), said: [(10, "Nothing to see")], in: store)
        let library = library(on: store)
        library.reloadOnNewest()
        await library.settled()
        XCTAssertEqual(library.selectedID, other)

        library.search = "BUDGET"
        await library.settled()
        XCTAssertEqual(library.shown.map(\.id), [budget])
        let found = try XCTUnwrap(library.found?[budget])
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found.moments, [3_000, 6_000])
        XCTAssertEqual(found.best?.text, "The budget is tight")

        library.choose(budget, reduceMotion: true)
        await library.settled()
        XCTAssertEqual(library.selected?.id, budget)
        XCTAssertEqual(library.tab, .transcript)
        let call = try XCTUnwrap(library.selected)
        let entries = MeetingTimeline.shown(of: call.record)
        XCTAssertEqual(library.spotlight?.entry, MeetingTimeline.spoken(at: 3_000, in: entries))

        library.jump(by: 1, reduceMotion: true)
        XCTAssertEqual(library.foundAt, 1)
        XCTAssertEqual(library.spotlight?.entry, MeetingTimeline.spoken(at: 6_000, in: entries))
        library.jump(by: 1, reduceMotion: true)
        XCTAssertEqual(library.foundAt, 0, "round to the first again")
        library.jump(by: -1, reduceMotion: true)
        XCTAssertEqual(library.foundAt, 1)

        library.search = ""
        await library.settled()
        XCTAssertNil(library.found)
        XCTAssertEqual(library.shown.count, 2)
    }

    // MARK: - Hundreds of calls

    /// Opening the list reads the index, not every call's whole record: a
    /// second open reads no record at all, and only the chosen call is held
    /// whole. Prints how long each open took, for a person to read.
    func testHundredsOfCallsOpenFromTheIndex() async throws {
        let scratch = TestScratch("cl")
        let store = MeetingStore(root: scratch.root)
        let lines = (0..<400).map { (Double($0) * 9, "A fairly ordinary sentence said on a long call, number \($0).") }
        for index in 0..<300 {
            _ = try save(at: Self.monday.addingTimeInterval(Double(index) * 3_600), said: lines, in: store)
        }
        var clock = ContinuousClock.now
        _ = store.calls()
        let everyRecord = ContinuousClock.now - clock
        clock = .now
        XCTAssertEqual(MeetingIndex.refresh(root: scratch.root).read, 300)
        let firstLook = ContinuousClock.now - clock
        clock = .now
        XCTAssertEqual(MeetingIndex.refresh(root: scratch.root).read, 0)
        let index = ContinuousClock.now - clock
        print("300 calls: every record \(everyRecord), first look \(firstLook), from the index \(index)")

        let library = library(on: store)
        library.reloadOnNewest()
        await library.settled()
        XCTAssertEqual(library.rows.count, 300)
        XCTAssertNotNil(library.selected)
    }

    // MARK: - Helpers

    private func library(on store: MeetingStore) -> CallNotesLibrary {
        CallNotesLibrary(store: store)
    }

    private static func call(_ folder: String, start: Date, minutes: Double = 30) -> CallNotesLibrary.Call {
        let record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: start,
                                   endedAt: start.addingTimeInterval(minutes * 60),
                                   event: MeetingEvent(title: folder, start: start))
        return CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/\(folder)"), record: record, page: nil)
    }

    private func save(at start: Date, said: [(TimeInterval, String)] = [], in store: MeetingStore) throws -> String {
        let record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: start,
                                   endedAt: start.addingTimeInterval(7_200),
                                   segments: said.map { MeetingSegment(speaker: .them, start: $0.0, end: $0.0 + 4, text: $0.1) })
        let folder = try store.makeFolder(for: record)
        try store.saveTranscript(record, in: folder)
        return folder.lastPathComponent
    }
}
