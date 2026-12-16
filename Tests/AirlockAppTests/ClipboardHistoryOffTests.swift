import AirlockCore
import AirlockTestSupport
import AppKit
import XCTest
@testable import AirlockApp

/// What is copied while clipboard history is off never reaches the history.
///
/// It did, once: the change count was last read before history went off, so
/// the first look after it came back on saw a change and kept whatever had
/// been copied in between. Settings promises the opposite.
///
/// The test writes to a pasteboard of its own, never the one the person is
/// using, keeps the history files in a scratch folder, and puts the stored
/// switch back as it found it.
@MainActor
final class ClipboardHistoryOffTests: XCTestCase {
    private var sandbox: TestScratch!
    private var pasteboard: NSPasteboard!
    private var savedSwitch: Any?

    override func setUp() {
        super.setUp()
        sandbox = TestScratch("airlock-history-off")
        setenv("AIRLOCK_STATE_HOME", sandbox.root.path, 1)
        pasteboard = NSPasteboard.withUniqueName()
        savedSwitch = UserDefaults.standard.object(forKey: ClipboardWidgetModel.enabledKey)
    }

    override func tearDown() {
        if let savedSwitch {
            UserDefaults.standard.set(savedSwitch, forKey: ClipboardWidgetModel.enabledKey)
        } else {
            UserDefaults.standard.removeObject(forKey: ClipboardWidgetModel.enabledKey)
        }
        pasteboard.releaseGlobally()
        unsetenv("AIRLOCK_STATE_HOME")
        sandbox.remove()
        super.tearDown()
    }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func testACopyMadeWhileHistoryWasOffIsNotKept() {
        let clipboard = ClipboardWidgetModel(pasteboard: pasteboard, frontmostApp: { nil })
        clipboard.isEnabled = true
        copy("kept while on")
        clipboard.poll()
        XCTAssertEqual(clipboard.history.items.compactMap(\.text), ["kept while on"])

        clipboard.isEnabled = false
        copy("copied while off")
        clipboard.isEnabled = true
        clipboard.poll()

        XCTAssertEqual(clipboard.history.items.compactMap(\.text), ["kept while on"],
                       "a copy made with history off must not appear when it comes back on")

        copy("copied after")
        clipboard.poll()
        XCTAssertEqual(clipboard.history.items.compactMap(\.text), ["copied after", "kept while on"],
                       "history picks up again with the next copy")
    }
}
