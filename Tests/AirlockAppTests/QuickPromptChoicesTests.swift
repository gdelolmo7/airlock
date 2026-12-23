import AirlockTestSupport
import XCTest
import AirlockCore
@testable import AirlockApp

/// The quick prompt's folder and terminal, kept between launches.
@MainActor
final class QuickPromptChoicesTests: XCTestCase {
    private var store: TestDefaults!
    private var defaults: UserDefaults!
    private var folders: Set<String> = ["/Users/you/code/api", "/Users/you/code/web"]

    override func setUp() {
        store = TestDefaults("QuickPromptChoicesTests")
        defaults = store.defaults
    }

    override func tearDown() {
        store.remove()
        store = nil
    }

    private func choices(apps: Set<String> = []) -> QuickPromptChoices {
        QuickPromptChoices(defaults: defaults, workspace: "/Users/you/Airlock",
                           fileExists: { [folders] in folders.contains($0) },
                           appURL: { apps.contains($0) ? URL(fileURLWithPath: "/Applications/\($0).app") : nil })
    }

    func testUnpickedItOpensInAirlocksFolderAsBefore() {
        let place = choices()
        XCTAssertEqual(place.folder, "/Users/you/Airlock")
        XCTAssertTrue(place.isWorkspace)
        XCTAssertEqual(place.terminal, .terminal)
        XCTAssertEqual(place.installed, [.terminal])
    }

    func testAPickedFolderIsKeptAndRemembered() {
        choices().pick(folder: "/Users/you/code/api")
        let next = choices()
        XCTAssertEqual(next.folder, "/Users/you/code/api")
        XCTAssertFalse(next.isWorkspace)
        XCTAssertEqual(next.remembered, ["/Users/you/code/api"])
    }

    func testPickingAirlocksFolderAgainForgetsThePick() {
        let place = choices()
        place.pick(folder: "/Users/you/code/api")
        place.pick(folder: "/Users/you/Airlock/")
        XCTAssertTrue(place.isWorkspace)
        XCTAssertNil(defaults.string(forKey: QuickPromptChoices.folderKey))
        XCTAssertEqual(place.remembered, ["/Users/you/code/api"], "still offered")
    }

    func testAFolderThatIsGoneIsNeitherUsedNorOffered() {
        let place = choices()
        place.pick(folder: "/Users/you/code/api")
        folders.remove("/Users/you/code/api")
        let next = choices()
        XCTAssertTrue(next.isWorkspace)
        XCTAssertEqual(next.folders(from: []), [])
    }

    func testOnlyInstalledTerminalsAreOfferedAndThePickIsKept() {
        let apps: Set<String> = [QuickTerminal.iterm.bundleID, QuickTerminal.ghostty.bundleID]
        let place = choices(apps: apps)
        XCTAssertEqual(place.installed, [.iterm, .terminal, .ghostty])
        XCTAssertEqual(place.terminal, .iterm)
        place.pick(terminal: .ghostty)
        XCTAssertEqual(choices(apps: apps).terminal, .ghostty)
        XCTAssertEqual(choices(apps: []).terminal, .terminal, "a removed terminal falls back")
    }
}
