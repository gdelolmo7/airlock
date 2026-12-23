import XCTest
@testable import AirlockCore

/// The keyboard route into the notch and around it (review A11Y-02, WID-08).
final class PanelKeysTests: XCTestCase {
    // MARK: The "Open Airlock" shortcut

    func testClosedPanelOpens() {
        XCTAssertEqual(PanelHotkey.press(panelOpen: false, holdsKeyboard: false, setupRunning: false), .open)
    }

    /// Opened by a peek or a click, it is visible but not listening: the key
    /// hands it the keyboard instead of closing what the person wants to use.
    func testOpenPanelWithoutTheKeyboardTakesIt() {
        XCTAssertEqual(PanelHotkey.press(panelOpen: true, holdsKeyboard: false, setupRunning: false),
                       .takeKeyboard)
    }

    func testOpenPanelHoldingTheKeyboardCloses() {
        XCTAssertEqual(PanelHotkey.press(panelOpen: true, holdsKeyboard: true, setupRunning: false), .close)
    }

    /// Closing the panel during setup ends setup.
    func testNothingDuringSetup() {
        XCTAssertEqual(PanelHotkey.press(panelOpen: true, holdsKeyboard: true, setupRunning: true), .nothing)
        XCTAssertEqual(PanelHotkey.press(panelOpen: false, holdsKeyboard: false, setupRunning: true), .nothing)
    }

    // MARK: Tabs

    private func context(tabs: Int = 5, on selected: Int = 0) -> PanelKeys.Context {
        PanelKeys.Context(tabCount: tabs, selectedTab: selected)
    }

    func testControlTabMovesRightAndGoesRound() {
        XCTAssertEqual(PanelKeys.decide(.nextTab, in: context(on: 1)), .selectTab(2))
        XCTAssertEqual(PanelKeys.decide(.nextTab, in: context(on: 4)), .selectTab(0))
        XCTAssertEqual(PanelKeys.decide(.previousTab, in: context(on: 0)), .selectTab(4))
        XCTAssertEqual(PanelKeys.decide(.previousTab, in: context(on: 3)), .selectTab(2))
    }

    /// Home alone: there is nowhere to go, so the key is not eaten.
    func testOneTabPassesTheKey() {
        XCTAssertEqual(PanelKeys.decide(.nextTab, in: context(tabs: 1)), .pass)
    }

    func testNumbersJumpToTheirTabAndNoFurther() {
        XCTAssertEqual(PanelKeys.decide(.tabNumber(1), in: context(on: 3)), .selectTab(0))
        XCTAssertEqual(PanelKeys.decide(.tabNumber(5), in: context()), .selectTab(4))
        XCTAssertEqual(PanelKeys.decide(.tabNumber(6), in: context()), .pass)
        XCTAssertEqual(PanelKeys.decide(.tabNumber(0), in: context()), .pass)
    }

    // MARK: Escape

    func testEscapeClosesFromAnyTab() {
        for tab in 0..<5 {
            XCTAssertEqual(PanelKeys.decide(.escape, in: context(on: tab)), .close)
        }
    }

    /// The request card dismisses with Escape and Clipboard's first Escape
    /// empties the search: the panel must not take it from them.
    func testEscapeIsTheScreensWhereItHasOne() {
        var ctx = context()
        ctx.screenTakesEscape = true
        XCTAssertEqual(PanelKeys.decide(.escape, in: ctx), .pass)
    }

    func testEscapeWhileArrangingStopsArranging() {
        var ctx = context()
        ctx.arranging = true
        XCTAssertEqual(PanelKeys.decide(.escape, in: ctx), .stopArranging)
    }

    /// Setup, dictation: the panel's keys stand aside, every one.
    func testStandingAsideTakesNothing() {
        var ctx = context(on: 2)
        ctx.standsAside = true
        ctx.onShelfWithFiles = true
        ctx.shelfHasSelection = true
        for key: PanelKeys.Key in [.nextTab, .previousTab, .tabNumber(1), .escape, .arrow(.left),
                                   .returnKey, .remove, .copy] {
            XCTAssertEqual(PanelKeys.decide(key, in: ctx), .pass, "\(key)")
        }
    }

    // MARK: The Shelf

    func testArrowsMoveOnTheShelfOnly() {
        var ctx = context(on: 2)
        XCTAssertEqual(PanelKeys.decide(.arrow(.left), in: ctx), .pass)
        ctx.onShelfWithFiles = true
        XCTAssertEqual(PanelKeys.decide(.arrow(.left), in: ctx), .shelfMove(.left))
        XCTAssertEqual(PanelKeys.decide(.arrow(.down), in: ctx), .shelfMove(.down))
    }

    /// Return, ⌘⌫ and ⌘C act on the chosen file, and only when there is one:
    /// otherwise ⌘C must go on copying whatever text is selected.
    func testShelfActionsNeedAChosenFile() {
        var ctx = context(on: 2)
        ctx.onShelfWithFiles = true
        XCTAssertEqual(PanelKeys.decide(.returnKey, in: ctx), .pass)
        XCTAssertEqual(PanelKeys.decide(.remove, in: ctx), .pass)
        XCTAssertEqual(PanelKeys.decide(.copy, in: ctx), .pass)
        ctx.shelfHasSelection = true
        XCTAssertEqual(PanelKeys.decide(.returnKey, in: ctx), .shelfOpen)
        XCTAssertEqual(PanelKeys.decide(.remove, in: ctx), .shelfRemove)
        XCTAssertEqual(PanelKeys.decide(.copy, in: ctx), .shelfCopy)
    }

    /// A text field with the cursor keeps its arrows, Return and ⌘C.
    func testTypingKeepsItsKeys() {
        var ctx = context(on: 2)
        ctx.onShelfWithFiles = true
        ctx.shelfHasSelection = true
        ctx.typing = true
        XCTAssertEqual(PanelKeys.decide(.arrow(.right), in: ctx), .pass)
        XCTAssertEqual(PanelKeys.decide(.returnKey, in: ctx), .pass)
        XCTAssertEqual(PanelKeys.decide(.copy, in: ctx), .pass)
        XCTAssertEqual(PanelKeys.decide(.nextTab, in: ctx), .selectTab(3))
    }

    // MARK: Grid

    func testGridStartsOnTheFirstFile() {
        XCTAssertEqual(GridCursor.move(from: nil, count: 7, columns: 4, .down), 0)
        XCTAssertEqual(GridCursor.move(from: nil, count: 7, columns: 4, .left), 0)
        XCTAssertNil(GridCursor.move(from: nil, count: 0, columns: 4, .down))
    }

    func testGridStepsAndRowsWithoutWrapping() {
        XCTAssertEqual(GridCursor.move(from: 1, count: 7, columns: 4, .right), 2)
        XCTAssertEqual(GridCursor.move(from: 6, count: 7, columns: 4, .right), 6)
        XCTAssertEqual(GridCursor.move(from: 0, count: 7, columns: 4, .left), 0)
        XCTAssertEqual(GridCursor.move(from: 1, count: 7, columns: 4, .down), 5)
        XCTAssertEqual(GridCursor.move(from: 5, count: 7, columns: 4, .up), 1)
        XCTAssertEqual(GridCursor.move(from: 1, count: 7, columns: 4, .up), 1)
    }

    /// Down from above a gap in a short last row lands on the last file.
    func testDownIntoAShortLastRowReachesTheLastFile() {
        XCTAssertEqual(GridCursor.move(from: 3, count: 7, columns: 4, .down), 6)
        XCTAssertEqual(GridCursor.move(from: 6, count: 7, columns: 4, .down), 6)
    }

    func testAStaleChoiceStartsOver() {
        XCTAssertEqual(GridCursor.move(from: 9, count: 3, columns: 4, .right), 0)
    }

    // MARK: Lists

    func testListStepsAndStopsAtTheEnds() {
        let ids = ["a", "b", "c"]
        XCTAssertEqual(ListCursor.step(ids, from: "a", down: true), "b")
        XCTAssertEqual(ListCursor.step(ids, from: "c", down: true), "c")
        XCTAssertEqual(ListCursor.step(ids, from: "a", down: false), "a")
        XCTAssertEqual(ListCursor.step(ids, from: nil, down: true), "a")
        XCTAssertEqual(ListCursor.step(ids, from: nil, down: false), "c")
        XCTAssertEqual(ListCursor.step(ids, from: "gone", down: true), "a")
        XCTAssertNil(ListCursor.step([String](), from: nil, down: true))
    }
}
