import AirlockTestSupport
import XCTest
@testable import AirlockCore

/// A Claude Code started with its own settings folder (`CLAUDE_CONFIG_DIR`)
/// reads that folder's settings, not `~/.claude`'s. Connect used to write only
/// the default file and say "Connected"; those sessions never reached the
/// notch. Every folder here is in a temporary home.
final class ClaudeConfigFoldersTests: XCTestCase {
    private let scratch = TestScratch("an-cfg")
    private var home: URL { scratch.folder("home") }

    override func tearDownWithError() throws { scratch.remove() }

    /// A folder Claude has used as its own: it keeps a `.claude.json` inside.
    @discardableResult
    private func claudeFolder(_ relative: String) throws -> URL {
        let folder = scratch.folder("home/" + relative)
        try Data("{}".utf8).write(to: folder.appendingPathComponent(".claude.json"))
        return folder
    }

    private func paths(_ urls: [URL]) -> [String] {
        urls.map { $0.standardizedFileURL.path.replacingOccurrences(of: home.standardizedFileURL.path, with: "~") }
    }

    func testTheDefaultFolderIsAlwaysFirst() {
        XCTAssertEqual(paths(ClaudeConfigFolders.find(home: home, environment: [:])), ["~/.claude"])
    }

    func testFoldersClaudeHasUsedAreFound() throws {
        try claudeFolder(".claude-work")
        try claudeFolder(".config/claude-personal")
        scratch.folder("home/.claude-backup")   // no .claude.json: not one of Claude's
        scratch.folder("home/.claude/projects")
        XCTAssertEqual(paths(ClaudeConfigFolders.find(home: home, environment: [:])),
                       ["~/.claude", "~/.claude-work", "~/.config/claude-personal"])
    }

    /// The setup tool run from a terminal sees the variable itself.
    func testTheVariableCountsWhereItIsSeen() throws {
        let elsewhere = scratch.folder("elsewhere/claude")
        let found = ClaudeConfigFolders.find(home: home, environment: ["CLAUDE_CONFIG_DIR": elsewhere.path])
        XCTAssertEqual(found.map { $0.standardizedFileURL.path }.last, elsewhere.standardizedFileURL.path)
        let tilde = ClaudeConfigFolders.find(home: home, environment: ["CLAUDE_CONFIG_DIR": "~/.claude"])
        XCTAssertEqual(tilde.count, 1, "the default folder once")
    }

    // MARK: - Connecting all of them

    func testConnectConnectsEveryFolderAndDisconnectTakesAirlockOutOfAll() throws {
        let work = try claudeFolder(".claude-work")
        let installers = ClaudeHookInstallers(folders: ClaudeConfigFolders.find(home: home, environment: [:]))
        XCTAssertEqual(installers.status(), .notInstalled)

        try installers.install(hookBinaryPath: "/x/airlock-hook")
        XCTAssertEqual(installers.status(), .installed)
        XCTAssertEqual(ClaudeHookInstaller(configURL: work.appendingPathComponent("settings.json")).status(), .installed)
        XCTAssertEqual(ClaudeHookInstaller(configURL: home.appendingPathComponent(".claude/settings.json")).status(), .installed)

        try installers.uninstall()
        XCTAssertEqual(installers.status(), .notInstalled)
    }

    /// A folder that turns up after Connect: partly connected, named, and
    /// Connect again adds it.
    func testAFolderNotConnectedYetIsNamed() throws {
        let before = ClaudeHookInstallers(folders: ClaudeConfigFolders.find(home: home, environment: [:]))
        try before.install(hookBinaryPath: "/x/airlock-hook")
        XCTAssertEqual(before.status(), .installed)

        try claudeFolder(".claude-work")
        let after = ClaudeHookInstallers(folders: ClaudeConfigFolders.find(home: home, environment: [:]))
        guard case let .partlyInstalled(reason) = after.status() else {
            return XCTFail("expected partly connected, got \(after.status())")
        }
        XCTAssertTrue(reason.contains(".claude-work"), reason)
        XCTAssertTrue(after.configPath.hasSuffix(".claude-work/settings.json"), "the file to show is the one that needs a hand")

        try after.install(hookBinaryPath: "/x/airlock-hook")
        XCTAssertEqual(after.status(), .installed)
    }

    /// Partly connected still reaches the notch: the Agents tab counts it.
    func testPartlyConnectedCountsAsConnected() {
        let connection = AgentsConnection([
            .init(name: "Claude Code", status: .partlyInstalled("x"), settingsPath: "/x"),
        ])
        XCTAssertEqual(connection.connected, ["Claude Code"])
        XCTAssertTrue(AgentsPresence.resolve(choice: nil, hookStatuses: [.partlyInstalled("x")]))
    }
}
