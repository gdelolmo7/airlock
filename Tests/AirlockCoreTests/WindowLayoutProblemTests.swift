import XCTest
@testable import AirlockCore

/// A layout that did nothing says why. Each of these used to be silent.
final class WindowLayoutProblemTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 860)
    private var leftHalf: CGRect { WindowLayout.leftHalf.frame(in: visible) }

    func testAWindowThatMovedHasNothingToSay() {
        let before = CGRect(x: 300, y: 200, width: 700, height: 500)
        XCTAssertNil(WindowLayoutProblem.afterMove(from: before, to: leftHalf, endedAt: leftHalf, within: visible))
    }

    func testAWindowThatStayedExactlyWhereItWasWontMove() {
        let before = CGRect(x: 300, y: 200, width: 700, height: 500)
        XCTAssertEqual(WindowLayoutProblem.afterMove(from: before, to: leftHalf, endedAt: before, within: visible),
                       .wontMove)
        XCTAssertEqual(WindowLayoutProblem.afterMove(from: before, to: leftHalf, endedAt: nil, within: visible),
                       .wontMove, "and one that can't even be read back")
    }

    /// Pressing the same layout again is not a refusal: it is already there.
    func testAWindowAlreadyInThatLayoutIsNotAProblem() {
        XCTAssertNil(WindowLayoutProblem.afterMove(from: leftHalf, to: leftHalf, endedAt: leftHalf, within: visible))
        let nearly = leftHalf.offsetBy(dx: 1, dy: -1)
        XCTAssertNil(WindowLayoutProblem.afterMove(from: nearly, to: leftHalf, endedAt: nearly, within: visible))
    }

    /// A window that keeps its own size sits in the middle of the layout,
    /// and asked again it has nowhere closer to go.
    func testAFixedSizeWindowAlreadyAsCloseAsItGetsIsNotAProblem() {
        let size = CGSize(width: 500, height: 400)
        let settled = WindowLayout.placement(of: size, toward: leftHalf, within: visible)
        XCTAssertNil(WindowLayoutProblem.afterMove(from: settled, to: leftHalf, endedAt: settled, within: visible))
        // Moved there from elsewhere, keeping its size: it moved.
        let elsewhere = CGRect(origin: CGPoint(x: 900, y: 100), size: size)
        XCTAssertNil(WindowLayoutProblem.afterMove(from: elsewhere, to: leftHalf, endedAt: settled, within: visible))
    }

    func testNoScreenThatWayIsOnlySaidWhereThereIsAnotherScreenAtAll() {
        XCTAssertNil(WindowLayoutProblem.noScreen(displays: 1),
                     "one screen: the window is already in the half asked for")
        XCTAssertEqual(WindowLayoutProblem.noScreen(displays: 2), .noScreenThatWay)
        XCTAssertEqual(WindowLayoutProblem.noScreen(displays: 3), .noScreenThatWay)
    }

    func testEachProblemHasItsOwnWords() {
        let all: [WindowLayoutProblem] = [.noWindow, .fullScreen, .wontMove, .noScreenThatWay,
                                          .nothingToPutBack, .noWindowsToArrange]
        XCTAssertEqual(Set(all.map(\.title)).count, all.count)
        XCTAssertEqual(Set(all.map(\.body)).count, all.count)
        XCTAssertEqual(WindowLayoutProblem.fullScreen.title, "This window is full screen")
        XCTAssertEqual(WindowLayoutProblem.fullScreen.body, "It can't be placed until it leaves full screen.")
        XCTAssertEqual(WindowLayoutProblem.wontMove.title, "This window can't be placed")
        XCTAssertEqual(WindowLayoutProblem.noScreenThatWay.body,
                       "There's no display that way, so the window stayed where it is.")
        XCTAssertEqual(WindowLayoutProblem.noWindow.body, "Click the window you want to move, then try again.")
        XCTAssertEqual(WindowLayoutProblem.nothingToPutBack.title, "Nothing to put back")
        XCTAssertEqual(WindowLayoutProblem.noWindowsToArrange.title, "No windows to arrange")
    }
}
