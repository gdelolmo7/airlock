import XCTest
@testable import AirlockApp
@testable import AirlockCore

/// The boxes under the rail while files are dragged out of the shelf: the
/// drop must land on the box that lit, and nowhere when there is none.
@MainActor
final class ShelfActionsLayoutTests: XCTestCase {
    private let rail = CGSize(width: 600, height: 40)
    private let film = DropOffer.make(sources: [.video(isMP4: false)], abilities: .everything)

    private func y(row: Int) -> CGFloat {
        rail.height + ShelfActionsLayout.boxesTop
            + CGFloat(row) * (PictureRowLayout.height + ShelfActionsLayout.rowGap) + 10
    }

    func testFormatsThenActionsAndNothingForNothing() {
        XCTAssertEqual(ShelfActionsLayout.rows(film), [film.formats, film.actions])
        XCTAssertEqual(ShelfActionsLayout.height(.none), 0)
        XCTAssertEqual(ShelfActionsLayout.height(film),
                       ShelfActionsLayout.boxesTop + 2 * PictureRowLayout.height + ShelfActionsLayout.rowGap)
    }

    func testEachRowTakesItsOwnDrop() {
        XCTAssertEqual(ShelfActionsLayout.choice(atRailLocal: CGPoint(x: 5, y: y(row: 0)), rail: rail, offer: film),
                       film.formats.first)
        XCTAssertEqual(ShelfActionsLayout.choice(atRailLocal: CGPoint(x: 595, y: y(row: 1)), rail: rail, offer: film),
                       film.actions.last)
    }

    func testTheRailTheLineAndBelowAreNoBox() {
        for local in [CGPoint(x: 5, y: 10), CGPoint(x: 5, y: rail.height + 4), CGPoint(x: 5, y: y(row: 2))] {
            XCTAssertNil(ShelfActionsLayout.choice(atRailLocal: local, rail: rail, offer: film), "\(local)")
        }
    }
}
