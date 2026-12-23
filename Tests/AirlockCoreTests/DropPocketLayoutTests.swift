import XCTest
import CoreGraphics
@testable import AirlockCore

/// The box's places: what a drop lands on is what lit up.
final class DropPocketLayoutTests: XCTestCase {
    private let photo = DropOffer.make(sources: [.picture(.heic)], abilities: .everything)
    private let three = DropOffer.make(sources: [.picture(.heic), .picture(.png), .picture(.webp)],
                                       abilities: .everything)
    private let film = DropOffer.make(sources: [.video(isMP4: false)], abilities: .everything)

    private func centre(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// The middle of a place in a row, as the row is drawn.
    private func centre(of index: Int, in row: CGRect, count: Int, spacing: CGFloat) -> CGPoint {
        let width = PictureRowLayout.chipWidth(rowWidth: row.width, count: count, spacing: spacing)
        return CGPoint(x: row.minX + CGFloat(index) * (width + spacing) + width / 2, y: row.midY)
    }

    func testWithoutChoicesItIsTheShelfOverAirDrop() {
        let layout = DropPocketLayout(offer: .none)
        XCTAssertNil(layout.formatRow)
        XCTAssertTrue(layout.airDropIsAlone)
        XCTAssertEqual(layout.shelf.width, DropPocketLayout.width, "the shelf runs across the box")
        XCTAssertGreaterThan(layout.shelf.height, layout.boxRow.height, "and is the biggest place to drop")
        XCTAssertGreaterThan(layout.boxRow.minY, layout.shelf.maxY)
        XCTAssertEqual(layout.size, CGSize(width: DropPocketLayout.width, height: layout.boxRow.maxY))
    }

    /// The shelf, the formats, then AirDrop and the actions, down the box.
    func testTheShelfThenFormatsThenTheBoxes() throws {
        let layout = DropPocketLayout(offer: photo)
        let formats = try XCTUnwrap(layout.formatRow)
        XCTAssertGreaterThan(formats.minY, layout.shelf.maxY)
        XCTAssertGreaterThan(layout.boxRow.minY, formats.maxY)
        XCTAssertFalse(layout.airDropIsAlone)
        XCTAssertEqual(layout.size.height, layout.boxRow.maxY)
    }

    /// Formats without actions keep AirDrop's low row; actions without
    /// formats move up into the strip's place.
    func testARowThatIsMissingLeavesNoHole() {
        let formats = DropPocketLayout(formats: 3, actions: 0)
        XCTAssertTrue(formats.airDropIsAlone)
        XCTAssertEqual(formats.boxRow.height, DropPocketLayout.aloneHeight)

        let actions = DropPocketLayout(formats: 0, actions: 2)
        XCTAssertNil(actions.formatRow)
        XCTAssertEqual(actions.boxRow.minY, formats.formatRow?.minY)
    }

    func testEachPlaceTakesItsOwnDrop() {
        let layout = DropPocketLayout(offer: three)
        XCTAssertEqual(layout.target(at: centre(layout.shelf), offer: three), .shelf)
        for (index, choice) in three.formats.enumerated() {
            let point = centre(of: index, in: layout.formatChips!, count: three.formats.count,
                               spacing: DropPocketLayout.stripSpacing)
            XCTAssertEqual(layout.target(at: point, offer: three), .choice(choice))
        }
        XCTAssertEqual(three.boxes.first, .airDrop)
        for (index, target) in three.boxes.enumerated() {
            let point = centre(of: index, in: layout.boxRow, count: three.boxes.count, spacing: DropPocketLayout.gap)
            XCTAssertEqual(layout.target(at: point, offer: three), target)
        }
    }

    /// Between two places, between two rows or off the box: the shelf, the
    /// harmless place.
    func testEverywhereElseIsTheShelf() {
        let layout = DropPocketLayout(offer: three)
        let row = layout.formatChips!
        let spacing = DropPocketLayout.stripSpacing
        let width = PictureRowLayout.chipWidth(rowWidth: row.width, count: three.formats.count, spacing: spacing)
        let gap = CGPoint(x: row.minX + width + spacing / 2, y: row.midY)
        XCTAssertEqual(layout.target(at: gap, offer: three), .shelf)
        let boxWidth = PictureRowLayout.chipWidth(rowWidth: layout.boxRow.width, count: three.actions.count + 1,
                                                  spacing: DropPocketLayout.gap)
        XCTAssertEqual(layout.target(at: CGPoint(x: boxWidth + DropPocketLayout.gap / 2, y: layout.boxRow.midY),
                                     offer: three), .shelf, "between AirDrop and the first action")
        XCTAssertEqual(layout.target(at: CGPoint(x: 50, y: layout.boxRow.minY - DropPocketLayout.gap / 2),
                                     offer: three), .shelf, "between the strip and the boxes")
        XCTAssertEqual(layout.target(at: CGPoint(x: 1, y: layout.formatRow!.midY), offer: three), .shelf,
                       "the strip's own edge, outside its choices")
        XCTAssertEqual(layout.target(at: CGPoint(x: -10, y: -10), offer: three), .shelf)
    }

    func testWithoutChoicesTheWholeLastRowIsAirDrop() {
        let layout = DropPocketLayout(offer: .none)
        for x in [5, layout.boxRow.midX, layout.boxRow.maxX - 5] {
            XCTAssertEqual(layout.target(at: CGPoint(x: x, y: layout.boxRow.midY), offer: .none), .airDrop)
        }
    }

    func testAFilmGetsItsOwnRows() {
        let layout = DropPocketLayout(offer: film)
        let first = layout.formatChips!
        let width = PictureRowLayout.chipWidth(rowWidth: first.width, count: film.formats.count,
                                               spacing: DropPocketLayout.stripSpacing)
        XCTAssertEqual(layout.target(at: CGPoint(x: first.minX + width / 2, y: first.midY), offer: film),
                       .choice(.mp4))
    }

    // MARK: - What it says before

    func testTheLineSaysWhatADropWouldDo() {
        XCTAssertEqual(DropPocketTarget.shelf.caption(count: 0), "Drop to keep it here")
        XCTAssertEqual(DropPocketTarget.shelf.caption(count: 3), "Drop to keep them here")
        XCTAssertEqual(DropPocketTarget.airDrop.caption(count: 1), "Send it with AirDrop")
        XCTAssertEqual(DropPocketTarget.choice(.picture(.jpeg)).caption(count: 3), "Make 3 JPG copies")
    }

    // MARK: - What it says after

    func testTheLineSaysWhatTheDropDid() {
        XCTAssertEqual(DropPocketNote.done(.shelf, count: 1).line, "Copied to the shelf")
        XCTAssertEqual(DropPocketNote.done(.shelf, count: 1, moved: true).line, "Moved to the shelf")
        XCTAssertEqual(DropPocketNote.done(.airDrop, count: 1).line, "Opening AirDrop")
        XCTAssertEqual(DropPocketNote.done(.choice(.picture(.png)), count: 1).line,
                       "Making a PNG copy on the shelf")
        XCTAssertEqual(DropPocketNote.done(.choice(.picture(.avif)), count: 1).line,
                       "Making an AVIF copy on the shelf")
        XCTAssertEqual(DropPocketNote.done(.choice(.picture(.jpeg)), count: 3).line,
                       "Making 3 JPG copies on the shelf")
        XCTAssertEqual(DropPocketNote.done(.choice(.onePDF), count: 3).line,
                       "Putting all 3 in one PDF on the shelf")
        XCTAssertEqual(DropPocketNote.done(.choice(.smaller), count: 1).line,
                       "Making a smaller copy on the shelf", "what follows the comma is for before the drop")
        XCTAssertEqual(DropPocketNote.done(.choice(.copyText), count: 1).line,
                       "Reading the words, then they're yours to paste")
        XCTAssertTrue(DropPocketNote.done(.shelf, count: 1).ok)
    }

    func testARefusalSaysWhy() {
        let note = DropPocketNote.refused("AirDrop isn't available for Notes.txt.")
        XCTAssertFalse(note.ok)
        XCTAssertEqual(note.line, "AirDrop isn't available for Notes.txt.")
        XCTAssertEqual(DropPocketNote.refused(nil).line, "That couldn't go on the shelf.")
    }
}
