import AirlockCore
import AirlockTestSupport
import AppKit
import XCTest
@testable import AirlockApp

/// Pausing the history and forgetting old copies, through the model that
/// watches the pasteboard (release F, row F3).
///
/// A pasteboard of its own, never the one the person is using; the history
/// files in a scratch folder; and the two stored preferences put back as
/// they were found.
@MainActor
final class ClipboardPauseForgetModelTests: XCTestCase {
    private var sandbox: TestScratch!
    private var pasteboard: NSPasteboard!
    private var saved: [String: Any] = [:]
    private let keys = [ClipboardWidgetModel.enabledKey, ClipboardPause.key, ClipboardForgetting.key]

    override func setUp() {
        super.setUp()
        sandbox = TestScratch("airlock-clipboard-pause")
        setenv("AIRLOCK_STATE_HOME", sandbox.root.path, 1)
        pasteboard = NSPasteboard.withUniqueName()
        for key in keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in keys {
            if let value = saved[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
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

    private func model(history: ClipboardHistory = ClipboardHistory()) -> ClipboardWidgetModel {
        let clipboard = ClipboardWidgetModel(history: history, pasteboard: pasteboard, frontmostApp: { nil })
        clipboard.isEnabled = true
        return clipboard
    }

    // MARK: - Pause

    func testNothingCopiedWhilePausedIsKept() {
        let clipboard = model()
        let now = Date()
        clipboard.pauseHistory(.fifteenMinutes, now: now)
        copy("a password typed by hand")
        clipboard.poll(now: now.addingTimeInterval(60))
        XCTAssertTrue(clipboard.history.items.isEmpty)
        XCTAssertEqual(pasteboard.string(forType: .string), "a password typed by hand",
                       "copying itself still works")
    }

    /// Ended by itself: quietly, and from the next copy, never with what
    /// was copied during the pause.
    func testWhenThePauseEndsHistoryStartsAgainFromTheNextCopy() {
        let clipboard = model()
        let now = Date()
        clipboard.pauseHistory(.fifteenMinutes, now: now)
        copy("during")
        clipboard.poll(now: now.addingTimeInterval(16 * 60))
        XCTAssertNil(clipboard.pause, "the pause is over")
        XCTAssertTrue(clipboard.history.items.isEmpty, "what was copied during the pause stays out")
        XCTAssertNil(UserDefaults.standard.object(forKey: ClipboardPause.key))

        copy("after")
        clipboard.poll(now: now.addingTimeInterval(17 * 60))
        XCTAssertEqual(clipboard.history.items.compactMap(\.text), ["after"])
    }

    func testResumeStartsFromTheNextCopy() {
        let clipboard = model()
        clipboard.pauseHistory(.untilResumed)
        copy("during")
        clipboard.resumeHistory()
        clipboard.poll()
        XCTAssertTrue(clipboard.history.items.isEmpty)
        copy("after")
        clipboard.poll()
        XCTAssertEqual(clipboard.history.items.compactMap(\.text), ["after"])
    }

    /// Words Airlock itself puts on the clipboard are not kept either.
    func testAirlocksOwnCopiesAreNotKeptWhilePaused() {
        let clipboard = model()
        clipboard.pauseHistory(.oneHour)
        XCTAssertFalse(clipboard.keepInHistoryOnly("call notes"))
        XCTAssertTrue(clipboard.history.items.isEmpty)
    }

    /// A relaunch inside the pause is still paused; one after it is not.
    func testThePauseSurvivesARestartUntilItsEnd() {
        let first = model()
        let now = Date()
        first.pauseHistory(.oneHour, now: now)

        let relaunched = ClipboardWidgetModel(pasteboard: pasteboard, frontmostApp: { nil })
        XCTAssertNotNil(relaunched.pause)

        UserDefaults.standard.set(try! JSONEncoder().encode(
            ClipboardPause(until: now.addingTimeInterval(-60), since: now.addingTimeInterval(-3_660))),
                                  forKey: ClipboardPause.key)
        let later = ClipboardWidgetModel(pasteboard: pasteboard, frontmostApp: { nil })
        XCTAssertNil(later.pause)
    }

    // MARK: - Forget

    func testForgettingTakesOldUnpinnedCopiesAndTheirPictures() throws {
        let now = Date()
        let store = ClipboardStore()
        XCTAssertTrue(store.fileURL.path.hasPrefix(sandbox.root.path), "never the real folder")
        let oldPicture = try store.writeImage(Data([0x1]))
        let history = ClipboardHistory(items: [
            ClipboardItem(payload: .text("new"), fingerprint: "t:new", copiedAt: now),
            ClipboardItem(payload: .text("old pin"), fingerprint: "t:pin",
                          copiedAt: now.addingTimeInterval(-90 * 86_400), pinned: true),
            ClipboardItem(payload: .image(file: oldPicture, width: 4, height: 4), fingerprint: "i:old",
                          copiedAt: now.addingTimeInterval(-10 * 86_400)),
        ])
        let clipboard = model(history: history)

        clipboard.forgetOld(now: now)
        XCTAssertEqual(clipboard.history.items.count, 3, "Never is the default: nothing goes")

        clipboard.forgetting = .afterSevenDays
        clipboard.forgetOld(now: now)
        XCTAssertEqual(clipboard.history.items.compactMap(\.text), ["old pin", "new"])
        XCTAssertEqual(UserDefaults.standard.object(forKey: ClipboardForgetting.key) as? Int, 7)

        clipboard.persistNow() // waits for the queued deletes too
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.imageURL(for: oldPicture).path))
        XCTAssertEqual(store.load().items.compactMap(\.text), ["old pin", "new"])
    }
}

/// Settings search finds both by the words people use, in English and in
/// Spanish, and both land on Settings › Clipboard.
@MainActor
final class ClipboardPauseForgetSearchTests: XCTestCase {
    func testPauseIsFoundByItsObviousWords() {
        for word in ["pause", "privacy", "stop", "pausa", "pausar", "privacidad", "parar", "detener"] {
            XCTAssertTrue(SettingsAnchor.search(word).contains(.clipboardPause), word)
        }
        XCTAssertEqual(SettingsAnchor.search("pause clipboard").first, .clipboardPause)
        XCTAssertEqual(SettingsAnchor.clipboardPause.pane, .clipboard)
    }

    func testForgettingIsFoundByItsObviousWords() {
        for word in ["forget", "delete", "older", "auto-delete", "autodelete", "privacy",
                     "olvidar", "borrar", "eliminar", "antiguas", "borrado automático"] {
            XCTAssertTrue(SettingsAnchor.search(word).contains(.forgetOldCopies), word)
        }
        XCTAssertEqual(SettingsAnchor.search("forget").first, .forgetOldCopies)
        XCTAssertEqual(SettingsAnchor.forgetOldCopies.pane, .clipboard)
    }
}
