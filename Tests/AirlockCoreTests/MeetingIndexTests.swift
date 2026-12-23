import AirlockCore
import AirlockTestSupport
import XCTest
@testable import AirlockCore

/// The meetings index (review CALL-14): lists are drawn from it, and a
/// call's record is read again only when its files changed.
final class MeetingIndexTests: XCTestCase {
    private let scratch = TestScratch("mi")
    private static let monday = Date(timeIntervalSince1970: 1_791_000_000)

    func testListsEveryKeptCallNewestFirstWithItsFacts() throws {
        let store = MeetingStore(root: scratch.root)
        let older = try save(at: Self.monday, said: ["Hello"], in: store)
        let newer = try save(at: Self.monday.addingTimeInterval(3_600), title: "Budget review",
                             said: ["Hi", "The budget"], page: "# Budget review\n\n- [ ] Send the sheet\n- [x] Book a room\n",
                             in: store)

        let listings = store.listings()
        XCTAssertEqual(listings.map(\.folder), [newer, older])
        let first = try XCTUnwrap(listings.first)
        XCTAssertEqual(first.title, "Budget review")
        XCTAssertEqual(first.todos, 1)
        XCTAssertTrue(first.hasNotes)
        XCTAssertEqual(first.record.endedAt, Self.monday.addingTimeInterval(3_600 + 1_800))
        XCTAssertGreaterThan(first.bytes, 0)
        XCTAssertTrue(first.record.segments.isEmpty, "no word of the call is in a listing")
        XCTAssertFalse(listings[1].hasNotes)
    }

    func testASecondLookReadsNoRecordUntilACallChanges() throws {
        let store = MeetingStore(root: scratch.root)
        let a = try save(at: Self.monday, in: store)
        _ = try save(at: Self.monday.addingTimeInterval(60), in: store)
        _ = try save(at: Self.monday.addingTimeInterval(120), in: store)

        XCTAssertEqual(MeetingIndex.refresh(root: scratch.root).read, 3)
        XCTAssertEqual(MeetingIndex.refresh(root: scratch.root).read, 0, "the index answers")
        XCTAssertTrue(FileManager.default.fileExists(atPath: MeetingIndex.url(in: scratch.root).path))

        let folder = scratch.root.appendingPathComponent(a)
        try store.saveGivenTitle("Renamed by hand", in: folder)
        let again = MeetingIndex.refresh(root: scratch.root)
        XCTAssertEqual(again.read, 1, "only the call that changed")
        XCTAssertEqual(again.listings.first { $0.folder == a }?.title, "Renamed by hand")

        try store.saveEditedNotes("# X\n\n- [ ] One\n- [ ] Two\n", in: folder)
        let notes = MeetingIndex.refresh(root: scratch.root)
        XCTAssertEqual(notes.read, 1, "a notes page written is a change too")
        XCTAssertEqual(notes.listings.first { $0.folder == a }?.todos, 2)
    }

    func testADeletedCallLeavesTheListAndTheIndex() throws {
        let store = MeetingStore(root: scratch.root)
        let a = try save(at: Self.monday, in: store)
        let b = try save(at: Self.monday.addingTimeInterval(60), in: store)
        XCTAssertEqual(store.listings().count, 2)
        try store.remove(scratch.root.appendingPathComponent(a))
        XCTAssertEqual(store.listings().map(\.folder), [b])
        let index = try String(contentsOf: MeetingIndex.url(in: scratch.root), encoding: .utf8)
        XCTAssertFalse(index.contains(a))
    }

    func testAShortCallWaitingToGoAndAnUnreadableFolderAreNotListed() throws {
        let store = MeetingStore(root: scratch.root)
        var record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: Self.monday,
                                   endedAt: Self.monday.addingTimeInterval(60))
        record.droppedAt = Self.monday.addingTimeInterval(60)
        try store.saveTranscript(record, in: try store.makeFolder(for: record))
        let broken = scratch.root.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: broken.appendingPathComponent(MeetingFiles.recordName))
        try FileManager.default.createDirectory(at: scratch.root.appendingPathComponent("not a call"),
                                                withIntermediateDirectories: true)
        XCTAssertTrue(store.listings().isEmpty)
        XCTAssertEqual(MeetingIndex.refresh(root: scratch.root).read, 0, "an unreadable record isn't tried again")
    }

    func testABrokenIndexIsReadAgainFromTheFolders() throws {
        let store = MeetingStore(root: scratch.root)
        let a = try save(at: Self.monday, in: store)
        _ = store.listings()
        try Data("not json".utf8).write(to: MeetingIndex.url(in: scratch.root))
        let again = MeetingIndex.refresh(root: scratch.root)
        XCTAssertEqual(again.listings.map(\.folder), [a])
        XCTAssertEqual(again.read, 1)
    }

    func testNoFolderYetIsNoCallsAndWritesNothing() {
        let root = scratch.file("Meetings")
        XCTAssertTrue(MeetingStore(root: root).listings().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    /// The index file is the store's, not a call: nothing that lists or
    /// removes calls sees it.
    func testTheIndexIsNeverACall() throws {
        let store = MeetingStore(root: scratch.root)
        _ = try save(at: Self.monday, in: store)
        _ = store.listings()
        XCTAssertEqual(store.calls().count, 1)
        XCTAssertThrowsError(try store.remove(scratch.root.appendingPathComponent(MeetingIndex.folderName)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.root.path).filter { $0.hasPrefix(".") },
                       [MeetingIndex.folderName], "nothing written beside the calls but the index's own folder")
        let attributes = try FileManager.default.attributesOfItem(
            atPath: MeetingIndex.url(in: scratch.root).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    /// The notch's Calls tab says the same from the index as from the
    /// records themselves.
    func testTheTabsRowsFromTheIndexMatchTheRowsFromTheRecords() throws {
        let store = MeetingStore(root: scratch.root)
        for hour in 0..<8 {
            _ = try save(at: Self.monday.addingTimeInterval(Double(hour) * 3_600), title: "Call \(hour)",
                         page: hour % 2 == 0 ? "# T\n\n- [ ] Do it\n" : nil, in: store)
        }
        let fromRecords = CallsCard.rows(from: store.calls()) { store.notesPage(in: $0) }
        let fromIndex = CallsCard.rows(listings: store.listings())
        XCTAssertEqual(fromIndex, fromRecords)
        XCTAssertEqual(CallsCard.thisWeek(listings: store.listings(), now: Self.monday),
                       CallsCard.thisWeek(store.calls(), now: Self.monday))
    }

    func testHoldingSaysHowManyAndHowMuch() {
        XCTAssertEqual(MeetingStore.Holding(calls: 0, bytes: 0).line(), "No calls yet.")
        XCTAssertTrue(MeetingStore.Holding(calls: 1, bytes: 2_000).line().hasPrefix("1 call, "))
        let many = MeetingStore.Holding(calls: 214, bytes: 38_000_000).line()
        XCTAssertTrue(many.hasPrefix("214 calls, "), many)
        XCTAssertTrue(many.hasSuffix(", kept until you delete them."), many)
        XCTAssertTrue(many.contains("MB"), many)
    }

    func testThePlaceIsSaidFromTheHomeFolder() {
        let home = URL(fileURLWithPath: "/Users/ana", isDirectory: true)
        XCTAssertEqual(MeetingStore(root: URL(fileURLWithPath: "/Users/ana/Airlock/Meetings")).place(home: home),
                       "your home folder › Airlock › Meetings")
        XCTAssertEqual(MeetingStore(root: URL(fileURLWithPath: "/Volumes/X/Meetings")).place(home: home),
                       "/Volumes/X/Meetings")
    }

    // MARK: - Helpers

    private func save(at start: Date, title: String? = nil, said: [String] = [], page: String? = nil,
                      in store: MeetingStore) throws -> String {
        let segments = said.enumerated().map { index, text in
            MeetingSegment(speaker: .them, start: Double(index) * 10, end: Double(index) * 10 + 5, text: text)
        }
        let record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: start,
                                   endedAt: start.addingTimeInterval(1_800), segments: segments,
                                   event: title.map { MeetingEvent(title: $0, start: start) })
        let folder = try store.makeFolder(for: record)
        try store.saveTranscript(record, in: folder)
        if let page { try store.saveNotes(page, in: folder) }
        return folder.lastPathComponent
    }
}
