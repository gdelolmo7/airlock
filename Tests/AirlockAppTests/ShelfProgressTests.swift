import AirlockCore
import AppKit
import XCTest
@testable import AirlockApp

/// Long shelf work says how far it has got and can be stopped, and a stop
/// leaves nothing half made and the original where it was (review WID-04).
@MainActor
final class ShelfProgressTests: XCTestCase {
    private var root: URL!
    private var shelf: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-progress-\(UUID().uuidString)")
        shelf = root.appendingPathComponent("Airlock/tray")
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ name: String, bytes: Int = 5, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private var leftovers: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: shelf.path)) ?? [])
            .filter { $0.hasPrefix(ShelfCopy.arrivingPrefix) }
    }

    // MARK: - The copy

    func testACopyCountsItsBytesUpToTheWhole() throws {
        let source = try file("film.mov", bytes: 3_000_000)
        let progress = ShelfProgress(.copying)
        try ShelfCopy.copy(source, to: shelf.appendingPathComponent("film.mov"), progress: progress, clone: false)

        XCTAssertEqual(progress.arrival.fraction, 1)
        XCTAssertEqual(try Data(contentsOf: shelf.appendingPathComponent("film.mov")).count, 3_000_000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "a copy leaves the original")
        XCTAssertEqual(leftovers, [])
    }

    func testAFolderIsCopiedWholeAndCountedAcrossItsFiles() throws {
        let folder = root.appendingPathComponent("Shoot")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try file("a.raw", bytes: 1_500_000, in: folder)
        _ = try file("b.raw", bytes: 500_000, in: folder)
        let progress = ShelfProgress(.copying)

        try ShelfCopy.copy(folder, to: shelf.appendingPathComponent("Shoot"), progress: progress, clone: false)

        XCTAssertEqual(progress.arrival.fraction, 1)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: shelf.appendingPathComponent("Shoot").path)),
                       ["a.raw", "b.raw"])
    }

    func testAStopHalfWayLeavesNothingOnTheShelfAndTheOriginalWhereItWas() throws {
        let source = try file("big.mov", bytes: 8_000_000)
        // Stopped at the first count of bytes, as the x would mid-copy.
        let progress = ShelfProgress(.copying, heard: { $0.stop() })
        let destination = shelf.appendingPathComponent("big.mov")

        XCTAssertThrowsError(try ShelfCopy.copy(source, to: destination, progress: progress, clone: false)) {
            XCTAssertEqual($0 as? ShelfCopy.Failure, .stopped)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(leftovers, [], "the half-written copy is gone too")
        XCTAssertEqual(try Data(contentsOf: source).count, 8_000_000)
    }

    /// A copy on the shelf's own APFS disk is a clone and takes no room, so
    /// it is never refused for room; one from another disk would be.
    func testACloneOnTheSameDiskIsNeverRefusedForRoom() throws {
        XCTAssertTrue(ShelfCopy.clonesFree(try file("same-disk.mov"), into: shelf))
    }

    func testAStoppedMoveIsNeverStartedAndTakesNothing() throws {
        let source = try file("notes.txt")
        let progress = ShelfProgress(.moving)
        progress.stop()
        let item = TrayIngestPlan.Item(source: source, destination: shelf.appendingPathComponent("notes.txt"),
                                       disposition: .move)

        XCTAssertThrowsError(try TrayModel.place(item, progress: progress)) {
            XCTAssertEqual($0 as? ShelfCopy.Failure, .stopped)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.destination.path))
    }

    func testAMoveOnTheSameDiskTakesTheFileAndNeverWritesOverAnother() throws {
        let source = try file("report.pdf")
        let item = TrayIngestPlan.Item(source: source, destination: shelf.appendingPathComponent("report.pdf"),
                                       disposition: .move)
        XCTAssertTrue(try TrayModel.place(item, progress: ShelfProgress(.moving)), "moved")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.destination.path))

        // Something already holds the name: refused, both left alone.
        let second = try file("report.pdf", bytes: 9)
        XCTAssertThrowsError(try TrayModel.place(item.withSource(second), progress: ShelfProgress(.moving)))
        XCTAssertEqual(try Data(contentsOf: second).count, 9)
        XCTAssertEqual(try Data(contentsOf: item.destination).count, 5)
    }

    func testACopyThatIsAskedForLeavesTheOriginal() throws {
        let source = try file("keep.txt")
        let item = TrayIngestPlan.Item(source: source, destination: shelf.appendingPathComponent("keep.txt"),
                                       disposition: .copy)
        XCTAssertFalse(try TrayModel.place(item, progress: ShelfProgress(.copying)), "copied")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.destination.path))
    }

    /// A quit or a crash mid-copy leaves a hidden half file; the next start
    /// clears it and nothing else.
    func testLeftoversOfACutShortCopyAreClearedAtStart() throws {
        let leftover = try file(ShelfCopy.arrivingPrefix + "1234", in: shelf)
        let kept = try file("kept.txt", in: shelf)
        let tray = TrayModel(layout: WorkspaceLayout(root: root.appendingPathComponent("Airlock")))
        tray.start()

        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertEqual(tray.items.map(\.name), ["kept.txt"])
    }

    // MARK: - The tile

    func testAnArrivingFileSaysWhatIsHappeningUntilItLands() async throws {
        let tray = TrayModel(layout: WorkspaceLayout(root: root.appendingPathComponent("Airlock")))
        let source = try file("holiday.mov")
        XCTAssertTrue(tray.accept(urls: [source], gesture: .handoff))

        XCTAssertEqual(tray.ingesting, ["holiday.mov"])
        XCTAssertEqual(tray.arrivals["holiday.mov"]?.verb, .copying, "a handoff copies, and the tile says so")

        for _ in 0..<200 where !tray.ingesting.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(tray.ingesting, [])
        XCTAssertNil(tray.arrivals["holiday.mov"])
    }

    func testTheXTakesTheTileAwayAtOnceAndLeavesThatFileWhereItWas() async throws {
        let tray = TrayModel(layout: WorkspaceLayout(root: root.appendingPathComponent("Airlock")))
        let (a, b) = (try file("a.mov"), try file("b.mov"))
        XCTAssertTrue(tray.accept(urls: [a, b], gesture: .drag(allowsMove: true)))
        XCTAssertEqual(tray.arrivals["b.mov"]?.verb, .moving)

        // Before the work has started: the second file is never touched.
        tray.stopArriving("b.mov")
        XCTAssertEqual(tray.ingesting, ["a.mov"], "its tile goes at once")
        XCTAssertNil(tray.arrivals["b.mov"])

        for _ in 0..<200 where !tray.ingesting.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path), "the other one still moved")
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path), "the stopped one stayed")
        XCTAssertEqual(tray.items.map(\.name), ["a.mov"])
        XCTAssertNil(tray.lastError, "a stop is not a problem")
    }

    func testAStoppedDropIsSaidAsStoppedNotAsMovedOrCopied() {
        XCTAssertEqual(DropPocketNote.shelfEnded(TrayIngestResult(added: 0, failures: [], stopped: 1)).line,
                       "Stopped")
        XCTAssertEqual(DropPocketNote.shelfEnded(TrayIngestResult(added: 1, moved: 1, failures: [], stopped: 1)).line,
                       "Moved to the shelf", "one of two arrived")
    }

    // MARK: - Drop box work

    /// "Write it out" runs under a watch that used to ignore a cancel, so a
    /// stop from the shelf would have waited for the speech engine.
    func testWatchedWorkAnswersAStopAtOnce() async {
        let work = Task {
            try await DropWork.watched { _ in
                try await Task.sleep(for: .seconds(30))
                return 1
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        let started = ContinuousClock.now
        work.cancel()
        let result = await work.result

        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5))
    }

    func testAPictureCopyStoppedBeforeItIsPutOnTheShelfIsThrownAway() throws {
        let destination = shelf.appendingPathComponent("photo.jpg")
        XCTAssertThrowsError(try PictureConverter.write(to: destination, unless: { true }) { temporary in
            try Data("pixels".utf8).write(to: temporary)
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
}

private extension TrayIngestPlan.Item {
    func withSource(_ source: URL) -> TrayIngestPlan.Item {
        TrayIngestPlan.Item(source: source, destination: destination, disposition: disposition)
    }
}
