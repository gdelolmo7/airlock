import AirlockCore
import AppKit
import XCTest
@testable import AirlockApp

/// "Add selection" takes every file selected in Finder (WID-01), the file
/// that arrived last is first (WID-10), and a click on a rail card does
/// something or says why not (WID-15).
@MainActor
final class ShelfSelectionAndOrderTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-pick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func tray() -> TrayModel { TrayModel(layout: WorkspaceLayout(root: root.appendingPathComponent("Airlock"))) }

    // MARK: - Add selection (WID-01)

    /// The script's own loop, run on files of the test's instead of Finder's
    /// selection: two files, one with ", " in its name, come back as two
    /// whole paths. The old script could answer for one file only.
    func testEverySelectedFileComesBackWholeEvenWithACommaInItsName() async throws {
        let names = ["Report, final.pdf", "photo.jpg"]
        let urls = try names.map { name -> URL in
            let url = root.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            return url
        }
        let picked = urls.map { "POSIX file \"\($0.path)\" as alias" }.joined(separator: ", ")
        let outcome = await AppleScriptClient.performList("set picked to {\(picked)}\n" + TrayModel.pathsOfPicked)

        guard case .ok(let paths) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(paths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                       urls.map { $0.resolvingSymlinksInPath().path })
        XCTAssertEqual(TrayModel.finderPick(outcome), .files(paths.map { URL(fileURLWithPath: $0) }))
    }

    func testAListIsReadItemByItemAndOneAnswerIsAListOfOne() async {
        let list = await AppleScriptClient.performList(#"return {"/a/Report, final.pdf", "/b/c.txt"}"#)
        XCTAssertEqual(list, .ok(["/a/Report, final.pdf", "/b/c.txt"]))
        let one = await AppleScriptClient.performList(#"return "/a/one.txt""#)
        XCTAssertEqual(one, .ok(["/a/one.txt"]))
        let none = await AppleScriptClient.performList("return {}")
        XCTAssertEqual(none, .ok([]))
    }

    func testOnlyAnEmptySelectionIsCalledNothingSelected() {
        XCTAssertEqual(TrayModel.finderPick(.ok([])), .problem(TrayModel.nothingSelectedInFinder, nil))
        XCTAssertEqual(TrayModel.finderPick(.failed(code: AppleScriptClient.notPermitted)),
                       .problem(TrayModel.finderNotAllowed, .finderAutomation))
        XCTAssertEqual(TrayModel.finderPick(.failed(code: -1728)), .problem(TrayModel.finderDidNotAnswer, nil),
                       "Finder failing is not the person's empty selection")
    }

    func testTheFinderScriptCompiles() throws {
        // Compiling reads Finder's dictionary; nothing is sent to Finder.
        let script = try XCTUnwrap(NSAppleScript(source: TrayModel.finderSelectionScript))
        var error: NSDictionary?
        XCTAssertTrue(script.compileAndReturnError(&error), "\(String(describing: error))")
    }

    // MARK: - Newest first (WID-10)

    func testOrderIsByArrivalNotByLastChange() {
        let now = Date()
        let old = TrayItem(url: URL(fileURLWithPath: "/s/2023.pdf"), size: 1,
                           modified: now.addingTimeInterval(-86_400 * 900), isDirectory: false, added: now)
        let recent = TrayItem(url: URL(fileURLWithPath: "/s/shot.png"), size: 1,
                              modified: now.addingTimeInterval(-60), isDirectory: false,
                              added: now.addingTimeInterval(-60))
        XCTAssertEqual([recent, old].sorted(by: TrayItem.newestFirst).map(\.name), ["2023.pdf", "shot.png"])

        // Without an added date the modified date stands in, as before.
        let a = TrayItem(url: URL(fileURLWithPath: "/s/a"), size: 1, modified: now, isDirectory: false)
        let b = TrayItem(url: URL(fileURLWithPath: "/s/b"), size: 1, modified: now.addingTimeInterval(-5), isDirectory: false)
        XCTAssertEqual([b, a].sorted(by: TrayItem.newestFirst).map(\.name), ["a", "b"])
    }

    /// On disk: an old PDF moved onto a shelf of new files comes first.
    func testAnOldFileDroppedLastIsFirstOnTheShelf() async throws {
        let shelf = root.appendingPathComponent("Airlock/tray")
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: shelf.appendingPathComponent("screenshot.png"))
        let old = root.appendingPathComponent("contract.pdf")
        try Data("old".utf8).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_680_000_000)],
                                              ofItemAtPath: old.path)
        try await Task.sleep(for: .milliseconds(50))
        try FileManager.default.moveItem(at: old, to: shelf.appendingPathComponent("contract.pdf"))

        let tray = tray()
        tray.start()
        XCTAssertEqual(tray.items.map(\.name), ["contract.pdf", "screenshot.png"])
    }

    func testTheDesktopShelfKeepsTheShelfsOrder() {
        let files = [("contract.pdf", 1_680_000_000.0), ("screenshot.png", 1_800_000_000.0)].map {
            DeskShelfFiles.File(name: $0.0, size: 1, modified: Date(timeIntervalSince1970: $0.1), isFolder: false)
        }
        XCTAssertEqual(DeskShelfFiles.make(files, isOn: true, surface: nil).files.map(\.name),
                       ["contract.pdf", "screenshot.png"])
    }

    // MARK: - The rail's cards (WID-15)

    func testAClickWithNothingSelectedSaysWhatToDo() throws {
        let shelf = root.appendingPathComponent("Airlock/tray")
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        let tray = tray()
        tray.start()

        tray.railPressed(.airDrop)
        XCTAssertEqual(tray.lastError, TrayModel.railNeedsAFile, "an empty shelf has nothing to send yet")

        try Data("x".utf8).write(to: shelf.appendingPathComponent("a.txt"))
        tray.reload()
        for destination in TrayRailDestination.allCases {
            tray.dismissError()
            tray.railPressed(destination)
            XCTAssertEqual(tray.lastError, TrayModel.railNeedsASelection, "\(destination)")
        }
        XCTAssertEqual(tray.items.map(\.name), ["a.txt"], "and nothing was touched")
    }
}
