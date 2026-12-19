import XCTest
@testable import AirlockCore

/// What the drop box says about a drop on the shelf: "Kept" only once it is
/// kept, and a refusal in its own words, never an earlier drop's.
final class ShelfDropWordsTests: XCTestCase {

    // MARK: - Kept only once it is kept

    func testWhileTheCopyRunsTheBoxSaysItIsOnItsWay() {
        let one = DropPocketNote.keeping(count: 1)
        XCTAssertEqual(one.line, "Putting it on the shelf")
        XCTAssertTrue(one.ok)
        XCTAssertEqual(one.work, .going, "the box waits for the copy, as it does for a chip's work")
        XCTAssertEqual(DropPocketNote.keeping(count: 3).line, "Putting them on the shelf")
        XCTAssertNotEqual(one.line, DropPocketNote.done(.shelf, count: 1).line, "not 'Kept' yet")
    }

    func testACopyThatWorkedSaysKept() {
        let note = DropPocketNote.shelfEnded(TrayIngestResult(added: 2, failures: []))
        XCTAssertEqual(note, DropPocketNote.done(.shelf, count: 2))
        XCTAssertEqual(note.line, "Kept on the shelf")
    }

    func testACopyThatFailedSaysWhyInTheShelfsOwnWords() {
        let result = TrayIngestResult(added: 0, failures: [
            .init(name: "Film.mov", reason: "There isn't enough room on the disk."),
        ])
        let note = DropPocketNote.shelfEnded(result)
        XCTAssertFalse(note.ok)
        XCTAssertEqual(note.work, .failed)
        XCTAssertEqual(note.line, result.message)
        XCTAssertEqual(note.line, "Film.mov couldn't go on the Shelf. There isn't enough room on the disk.")
    }

    func testSomeKeptAndSomeNotIsStillAReasonToRead() {
        let note = DropPocketNote.shelfEnded(TrayIngestResult(added: 1, failures: [
            .init(name: "Film.mov", reason: "It's no longer where it was."),
        ]))
        XCTAssertFalse(note.ok)
    }

    // MARK: - A refusal carries its own reason

    func testAlreadyOnTheShelf() {
        XCTAssertEqual(ShelfRefusal.alreadyThere(count: 1), "That's already on the shelf.")
        XCTAssertEqual(ShelfRefusal.alreadyThere(count: 3), "Those are already on the shelf.")
    }

    func testALinkOrTextSaysWhatItIsAndWhatToDragInstead() {
        XCTAssertEqual(ShelfRefusal.notAFile(.text), TrayDropKind.text.explanation)
        XCTAssertEqual(ShelfRefusal.notAFile(.webLink), TrayDropKind.webLink.explanation)
        XCTAssertEqual(ShelfRefusal.notAFile(.unknown("com.example.thing")), TrayDropKind.unknownExplanation)
        XCTAssertNil(ShelfRefusal.notAFile(.files))
        XCTAssertNil(ShelfRefusal.notAFile(.imageData))
    }

    func testWithNoReasonTheLineStillNamesThePlace() {
        XCTAssertEqual(DropPocketNote.refused(nil).line, "That couldn't go on the shelf.")
        XCTAssertEqual(DropPocketNote.refused(nil, on: .shelf).line, "That couldn't go on the shelf.")
        XCTAssertEqual(DropPocketNote.refused(nil, on: .airDrop).line, "That couldn't be sent with AirDrop.")
        XCTAssertEqual(DropPocketNote.refused(nil, on: .choice(.splitPages)).line, "Nothing could be made from that.")
        XCTAssertEqual(DropPocketNote.refused("Its own reason.", on: .airDrop).line, "Its own reason.")
        XCTAssertFalse(DropPocketNote.refused(nil, on: .airDrop).ok)
    }

    func testTheLateNotificationHasATitle() {
        XCTAssertEqual(ShelfRefusal.lateTitle, "A file didn't reach the shelf")
    }
}
