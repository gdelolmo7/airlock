import XCTest
@testable import AirlockCore

/// What the clipboard shortcut does to the panel.
final class ClipboardHotkeyTests: XCTestCase {
    func testFromClosedItOpensOnTheClipboard() {
        XCTAssertEqual(ClipboardHotkey.press(panelOpen: false, onClipboard: false, setupRunning: false), .open)
    }

    /// From another tab it switches rather than closing, or the key would
    /// seem to do nothing whenever the panel was open on Home.
    func testFromAnotherTabItSwitches() {
        XCTAssertEqual(ClipboardHotkey.press(panelOpen: true, onClipboard: false, setupRunning: false), .open)
    }

    func testOnTheClipboardItClosesTheSameWayItCameIn() {
        XCTAssertEqual(ClipboardHotkey.press(panelOpen: true, onClipboard: true, setupRunning: false), .close)
    }

    /// THE regression (SET-04): setup step 3 teaches the shortcut, and
    /// pressing it twice there closed the panel, which finished setup for
    /// good, before the permissions step. While setup holds the panel the
    /// key leaves it alone, whichever tab is highlighted.
    func testWhileSetupHoldsThePanelItNeverClosesIt() {
        for onClipboard in [false, true] {
            XCTAssertEqual(ClipboardHotkey.press(panelOpen: true, onClipboard: onClipboard, setupRunning: true),
                           .nothing, "onClipboard: \(onClipboard)")
        }
    }

    /// Pressed twice in a row during setup, the second press must not be a
    /// close either: the first one must not have moved anything.
    func testPressingItTwiceDuringSetupLeavesSetupUp() {
        var onClipboard = false
        for _ in 0..<2 {
            let action = ClipboardHotkey.press(panelOpen: true, onClipboard: onClipboard, setupRunning: true)
            XCTAssertNotEqual(action, .close)
            if action == .open { onClipboard = true }
        }
    }
}
