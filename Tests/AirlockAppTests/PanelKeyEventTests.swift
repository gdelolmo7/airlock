import AppKit
import Carbon.HIToolbox
import XCTest
import AirlockCore
@testable import AirlockApp

/// The open panel's keys, read off real key events (review A11Y-02).
@MainActor
final class PanelKeyEventTests: XCTestCase {
    private func press(_ keyCode: Int, _ characters: String, _ flags: NSEvent.ModifierFlags = []) -> PanelKeys.Key? {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: 0, context: nil, characters: characters,
                                     charactersIgnoringModifiers: characters, isARepeat: false,
                                     keyCode: UInt16(keyCode))!
        return PanelKeyEvent.key(of: event)
    }

    func testTabKeys() {
        XCTAssertEqual(press(kVK_Tab, "\t", .control), .nextTab)
        XCTAssertEqual(press(kVK_Tab, "\t", [.control, .shift]), .previousTab)
        XCTAssertEqual(press(kVK_ANSI_RightBracket, "]", [.command, .shift]), .nextTab)
        XCTAssertEqual(press(kVK_ANSI_LeftBracket, "[", [.command, .shift]), .previousTab)
        XCTAssertEqual(press(kVK_ANSI_3, "3", .control), .tabNumber(3))
    }

    /// Plain Tab walks focus and ⌘1 belongs to Clipboard and the request
    /// card: neither is the panel's.
    func testKeysThatAreNotThePanels() {
        XCTAssertNil(press(kVK_Tab, "\t"))
        XCTAssertNil(press(kVK_ANSI_1, "1", .command))
        XCTAssertNil(press(kVK_ANSI_C, "c"))
        XCTAssertNil(press(kVK_LeftArrow, "", .command))
        XCTAssertNil(press(kVK_Escape, "\u{1b}", .shift))
    }

    func testShelfAndEscapeKeys() {
        XCTAssertEqual(press(kVK_Escape, "\u{1b}"), .escape)
        XCTAssertEqual(press(kVK_DownArrow, ""), .arrow(.down))
        XCTAssertEqual(press(kVK_Return, "\r"), .returnKey)
        XCTAssertEqual(press(kVK_Delete, "\u{7f}", .command), .remove)
        XCTAssertEqual(press(kVK_ANSI_C, "c", .command), .copy)
    }

    /// Off until switched on, and three keys no other Airlock shortcut uses.
    func testOpenAirlocksDefaultKeys() {
        XCTAssertEqual(OpenPanelHotkey.defaultBinding.displayName, "⌃⌥⌘N")
        let others: [GlobalHotkey.Binding] = [.commandShiftC, .commandShiftA, .controlOptionCommandA,
                                              .controlOptionCommandD, .controlOptionCommandW]
        XCTAssertFalse(others.contains(OpenPanelHotkey.defaultBinding))
    }

    func testSearchFindsTheShortcuts() {
        XCTAssertTrue(SettingsAnchor.search("shortcut").contains(.openPanelShortcut))
        XCTAssertTrue(SettingsAnchor.search("atajos").contains(.keyboardShortcuts))
    }
}
