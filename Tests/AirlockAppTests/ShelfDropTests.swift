import AirlockCore
import AppKit
import XCTest
@testable import AirlockApp

/// A drop on the shelf says what became of it: being kept (and then how the
/// copy went), or refused for this drop's own reason. The drop box used to
/// say "Kept on the shelf" before the copy had happened, and to explain a
/// refusal with whatever the shelf had last complained about.
@MainActor
final class ShelfDropTests: XCTestCase {
    private var root: URL!
    private var pasteboard: NSPasteboard!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        pasteboard = NSPasteboard.withUniqueName()
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: root)
    }

    private func tray() -> TrayModel { TrayModel(layout: WorkspaceLayout(root: root.appendingPathComponent("Airlock"))) }

    private func file(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data("hello".utf8).write(to: url)
        return url
    }

    private func put(_ urls: [URL]) {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    func testAFileIsBeingKeptAndThenSaysHowItWent() async throws {
        let tray = tray()
        put([try file("notes.txt")])
        var ended: TrayIngestResult?

        let answer = tray.drop(pasteboard: pasteboard, gesture: .handoff) { ended = $0 }
        XCTAssertEqual(answer, .keeping, "not kept yet: the copy has not happened")
        XCTAssertNil(ended)

        for _ in 0..<200 where ended == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(ended, TrayIngestResult(added: 1, failures: []))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("Airlock/tray/notes.txt").path))
    }

    /// WID-02: a drop that moves says so, and the file has left its folder;
    /// one that copies says so, and the original is still there.
    func testTheDropBoxSaysWhetherTheFileWasMovedOrCopied() async throws {
        let tray = tray()
        let moving = try file("moving.txt")
        put([moving])
        var ended: TrayIngestResult?
        _ = tray.drop(pasteboard: pasteboard, gesture: .drag(allowsMove: true)) { ended = $0 }
        for _ in 0..<200 where ended == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(ended, TrayIngestResult(added: 1, moved: 1, failures: []))
        XCTAssertFalse(FileManager.default.fileExists(atPath: moving.path), "gone from where it was")
        XCTAssertEqual(DropPocketNote.shelfEnded(try XCTUnwrap(ended)).line, "Moved to the shelf")

        let copying = try file("copying.txt")
        put([copying])
        ended = nil
        _ = tray.drop(pasteboard: pasteboard, gesture: .drag(allowsMove: false)) { ended = $0 }
        for _ in 0..<200 where ended == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(ended, TrayIngestResult(added: 1, moved: 0, failures: []))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copying.path), "the original stays")
        XCTAssertEqual(DropPocketNote.shelfEnded(try XCTUnwrap(ended)).line, "Copied to the shelf")
    }

    func testACopyThatFailsIsHeardWithItsReason() async throws {
        let tray = tray()
        // On the pasteboard, and gone by the time the copy runs.
        let url = try file("gone.txt")
        put([url])
        try FileManager.default.removeItem(at: url)
        var ended: TrayIngestResult?

        XCTAssertEqual(tray.drop(pasteboard: pasteboard, gesture: .handoff) { ended = $0 }, .keeping)
        for _ in 0..<200 where ended == nil { try await Task.sleep(nanoseconds: 10_000_000) }

        let result = try XCTUnwrap(ended)
        XCTAssertEqual(result.added, 0)
        XCTAssertEqual(result.failures.map(\.name), ["gone.txt"])
        XCTAssertFalse(DropPocketNote.shelfEnded(result).ok)
        XCTAssertEqual(tray.lastError, result.message, "and the Shelf tab keeps the same words")
    }

    func testTextIsRefusedForBeingText() {
        let tray = tray()
        pasteboard.clearContents()
        pasteboard.setString("just some words", forType: .string)

        XCTAssertEqual(tray.drop(pasteboard: pasteboard, gesture: .handoff),
                       .refused(TrayDropKind.text.explanation))
        XCTAssertNil(tray.lastError, "the drop box says it; the Shelf tab had nothing go wrong")
    }

    func testSomethingAlreadyOnTheShelfSaysSo() throws {
        let tray = tray()
        let shelf = root.appendingPathComponent("Airlock/tray")
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        let onShelf = shelf.appendingPathComponent("already.txt")
        try Data("x".utf8).write(to: onShelf)
        put([onShelf])

        XCTAssertEqual(tray.drop(pasteboard: pasteboard, gesture: .handoff),
                       .refused(ShelfRefusal.alreadyThere(count: 1)))
        XCTAssertFalse(tray.accept(pasteboard: pasteboard, gesture: .handoff), "and the old answer is unchanged")
    }

    /// The reason shown is this drop's, never one left by an earlier drop.
    func testAnEarlierProblemIsNeverGivenAsThisDropsReason() async throws {
        let tray = tray()
        let url = try file("gone.txt")
        put([url])
        try FileManager.default.removeItem(at: url)
        var ended = false
        _ = tray.drop(pasteboard: pasteboard, gesture: .handoff) { _ in ended = true }
        for _ in 0..<200 where !ended { try await Task.sleep(nanoseconds: 10_000_000) }
        let earlier = try XCTUnwrap(tray.lastError)

        let stamp = tray.errorStamp
        pasteboard.clearContents()
        pasteboard.setString("just some words", forType: .string)
        let answer = tray.drop(pasteboard: pasteboard, gesture: .handoff)

        XCTAssertEqual(answer, .refused(TrayDropKind.text.explanation))
        XCTAssertNotEqual(answer, .refused(earlier))
        XCTAssertNil(tray.problem(since: stamp), "nothing new was written, so nothing old is offered")
        XCTAssertEqual(tray.lastError, earlier, "the Shelf tab still has its own message")
    }
}
