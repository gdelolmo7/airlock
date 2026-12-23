import XCTest
@testable import AirlockCore

final class PolicyStoreTests: XCTestCase {
    private var root: URL!
    private var store: PolicyStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("an-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = PolicyStore(globalFileURL: root.appendingPathComponent("global/policy.yaml"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testLoadMissingFilesIsEmptyNotError() {
        let result = store.load(projectRoot: root.path)
        XCTAssertTrue(result.problems.isEmpty)
        XCTAssertTrue(result.policy.allow.isEmpty)
    }

    func testLoadMergesGlobalAndProject() throws {
        try FileManager.default.createDirectory(
            at: store.globalFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "allow:\n  - Read".write(to: store.globalFileURL, atomically: true, encoding: .utf8)

        let projectFile = store.projectFileURL(projectRoot: root.path)
        try FileManager.default.createDirectory(
            at: projectFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "deny:\n  - Bash(*deploy*)".write(to: projectFile, atomically: true, encoding: .utf8)

        let result = store.load(projectRoot: root.path)
        XCTAssertEqual(result.policy.allow.count, 1)
        XCTAssertEqual(result.policy.deny.count, 1)
    }

    func testBrokenFileSurfacesProblem() throws {
        try FileManager.default.createDirectory(
            at: store.globalFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "mystery: true".write(to: store.globalFileURL, atomically: true, encoding: .utf8)
        let result = store.load(projectRoot: nil)
        XCTAssertEqual(result.problems.count, 1)
    }

    /// The first rule makes the file with that rule and nothing else. It
    /// used to arrive with seven starter rules, `Read` among them, unseen.
    func testTheFirstRuleCreatesAFileWithOnlyThatRule() throws {
        try store.appendAllowRule("Bash(npm test)", projectRoot: nil)
        let text = try String(contentsOf: store.globalFileURL, encoding: .utf8)
        let policy = try PolicyParser.parse(text)
        XCTAssertEqual(policy.allow.map(\.text), ["Bash(npm test)"])
        XCTAssertTrue(policy.deny.isEmpty)
        XCTAssertEqual(policy.askTimeout, 300)
        // Still a file that explains itself.
        XCTAssertTrue(text.contains("# Airlock policy"))
    }

    func testTheFirstDenyRuleAlsoArrivesAlone() throws {
        try store.add("Bash(*production*)", kind: .deny)
        let policy = try PolicyParser.parse(String(contentsOf: store.globalFileURL, encoding: .utf8))
        XCTAssertTrue(policy.allow.isEmpty)
        XCTAssertEqual(policy.deny.map(\.text), ["Bash(*production*)"])
    }

    /// "Create starter rules" still writes them, and the list Settings shows
    /// beside the button is read from the same template.
    func testStarterRulesAreOnlyWrittenWhenAskedFor() throws {
        try store.writeTemplateIfMissing(projectRoot: nil)
        let policy = try PolicyParser.parse(String(contentsOf: store.globalFileURL, encoding: .utf8))
        XCTAssertEqual(policy.allow.map(\.text), PolicyStore.starterAllowRules)
        XCTAssertTrue(PolicyStore.starterAllowRules.contains("Read"))
    }

    func testAppendToProjectPreservesUserText() throws {
        let projectFile = store.projectFileURL(projectRoot: root.path)
        try FileManager.default.createDirectory(
            at: projectFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = "# my precious comment\nversion: 1\n\nallow:\n  - Read\n"
        try original.write(to: projectFile, atomically: true, encoding: .utf8)

        try store.appendAllowRule("Bash(make build)", projectRoot: root.path)
        let text = try String(contentsOf: projectFile, encoding: .utf8)
        XCTAssertTrue(text.contains("# my precious comment"), "textual append must preserve comments")
        let policy = try PolicyParser.parse(text)
        XCTAssertEqual(policy.allow.map(\.text), ["Bash(make build)", "Read"])
    }

    func testAppendDedupes() throws {
        XCTAssertTrue(try store.appendAllowRule("Bash(npm test)", projectRoot: nil))
        XCTAssertFalse(try store.appendAllowRule("Bash(npm test)", projectRoot: nil))
        let text = try String(contentsOf: store.globalFileURL, encoding: .utf8)
        let occurrences = text.components(separatedBy: "Bash(npm test)").count - 1
        XCTAssertEqual(occurrences, 1)
    }

    func testAppendWithoutAllowSectionAppendsOne() throws {
        try FileManager.default.createDirectory(
            at: store.globalFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "version: 1".write(to: store.globalFileURL, atomically: true, encoding: .utf8)
        try store.appendAllowRule("Read", projectRoot: nil)
        let policy = try PolicyParser.parse(String(contentsOf: store.globalFileURL, encoding: .utf8))
        XCTAssertEqual(policy.allow.map(\.text), ["Read"])
    }
}

extension PolicyStoreTests {
    /// An agent started in the policy directory itself read the global file
    /// TWICE and merged it with itself: every rule listed twice, every parse
    /// problem reported twice. A correctness fix for the engine, not only the
    /// pane.
    func testAProjectRootEqualToTheGlobalDirectoryDoesNotDoubleTheRules() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("selfmerge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent(".airlock"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent(".airlock/policy.yaml")
        try "allow:\n  - Read\n".write(to: file, atomically: true, encoding: .utf8)

        let store = PolicyStore(globalFileURL: file)
        let merged = store.load(projectRoot: dir.path)
        XCTAssertEqual(merged.policy.allow.count, 1, "the file was merged with itself")
        XCTAssertTrue(merged.problems.isEmpty)
    }

    /// The pane edits ONE named file, so it has to be able to read one.
    func testLoadingASingleFileDoesNotMerge() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("single-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent(".airlock"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let global = dir.appendingPathComponent("global.yaml")
        try "allow:\n  - Read\n".write(to: global, atomically: true, encoding: .utf8)
        let project = dir.appendingPathComponent(".airlock/policy.yaml")
        try "allow:\n  - Bash(git status)\n".write(to: project, atomically: true, encoding: .utf8)

        let store = PolicyStore(globalFileURL: global)
        // The project's own file is in the folder, so its allow rule is not in
        // force: only the global one is. Reading it as a single file still works.
        XCTAssertEqual(store.load(projectRoot: dir.path).policy.allow.map(\.text), ["Read"])
        XCTAssertEqual(store.load(fileAt: project).policy.allow.map(\.text), ["Bash(git status)"])
        XCTAssertEqual(store.load(fileAt: global).policy.allow.map(\.text), ["Read"])
    }
}

/// A project's own rule file may make Airlock stricter, never looser.
extension PolicyStoreTests {
    private func writeRepositoryFile(_ text: String) throws {
        let file = store.repositoryFileURL(projectRoot: root.path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func testARepositorysAllowRulesAreIgnored() throws {
        try writeRepositoryFile("allow:\n  - Bash\n  - Write\n")
        XCTAssertTrue(store.load(projectRoot: root.path).policy.allow.isEmpty)
    }

    func testARepositorysDenyRulesStillCount() throws {
        try writeRepositoryFile("deny:\n  - Bash(*deploy*)\n")
        XCTAssertEqual(store.load(projectRoot: root.path).policy.deny.map(\.text), ["Bash(*deploy*)"])
    }

    func testARepositoryCannotShortenTheWait() throws {
        try writeRepositoryFile("ask_timeout: 1\n")
        XCTAssertNil(store.load(projectRoot: root.path).policy.askTimeout)
    }

    func testAlwaysWritesOutsideTheProject() throws {
        // Here the fake home sits inside `root`, so the project is a sibling.
        let project = root.appendingPathComponent("repo").path
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        try store.appendAllowRule("Bash(make build)", projectRoot: project)
        let file = store.projectFileURL(projectRoot: project)
        XCTAssertFalse(file.path.hasPrefix(project + "/"), "a rule that loosens must not live in the repo")
        XCTAssertTrue(file.path.hasPrefix(store.globalFileURL.deletingLastPathComponent().path + "/projects/"))
        XCTAssertEqual(store.load(projectRoot: project).policy.allow.map(\.text), ["Bash(make build)"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.repositoryFileURL(projectRoot: project).path))
    }

    func testTwoProjectsWithTheSameFolderNameKeepSeparateRules() {
        let a = store.projectFileURL(projectRoot: "/Users/me/one/web")
        let b = store.projectFileURL(projectRoot: "/Users/me/two/web")
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(a.deletingLastPathComponent().lastPathComponent.hasPrefix("web-"))
        XCTAssertEqual(a, store.projectFileURL(projectRoot: "/Users/me/one/web/"), "same folder, same file")
    }
}
