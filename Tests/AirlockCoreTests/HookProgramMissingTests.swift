import XCTest
@testable import AirlockCore

/// An agent's settings can still run Airlock's hook program after the program
/// itself has gone. Every hook then fails open: no session shows, and the
/// settings file went on reading "connected".
final class HookProgramMissingTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("an-hookprogram-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var claude: ClaudeHookInstaller {
        ClaudeHookInstaller(configURL: directory.appendingPathComponent("settings.json"))
    }
    private var codex: CodexHookInstaller {
        CodexHookInstaller(configURL: directory.appendingPathComponent("config.toml"))
    }

    // MARK: - Reading the program out of a command

    func testTheProgramIsReadOutOfBothAgentsCommands() {
        XCTAssertEqual(HookProgram.path(in: "'/Users/me/.airlock/bin/airlock-hook' --source claude-code --event Stop"),
                       "/Users/me/.airlock/bin/airlock-hook")
        XCTAssertEqual(HookProgram.path(in: "/Users/me/.airlock/bin/airlock-hook --source codex --event Stop"),
                       "/Users/me/.airlock/bin/airlock-hook")
        XCTAssertEqual(HookProgram.path(in: "'/Users/me/Application Support/it'\\''s/airlock-hook' --source claude-code"),
                       "/Users/me/Application Support/it's/airlock-hook", "spaces and a quote survive")
        XCTAssertNil(HookProgram.path(in: "~/bin/my-logger.sh"), "not shaped like ours")
        XCTAssertNil(HookProgram.path(in: " --source claude-code"))
    }

    func testEachInstallerNamesTheProgramItsSettingsRun() throws {
        XCTAssertEqual(claude.hookProgramPaths(), [], "nothing installed")
        XCTAssertEqual(codex.hookProgramPaths(), [])

        try claude.install(hookBinaryPath: "/Users/me/Application Support/Airlock/airlock-hook")
        try codex.install(hookBinaryPath: "/Users/me/.airlock/bin/airlock-hook")
        XCTAssertEqual(claude.hookProgramPaths(), ["/Users/me/Application Support/Airlock/airlock-hook"])
        XCTAssertEqual(codex.hookProgramPaths(), ["/Users/me/.airlock/bin/airlock-hook"])
    }

    func testSomebodyElsesHooksAreNotOurProgram() throws {
        try Data(#"{"hooks":{"PreToolUse":[{"matcher":"","hooks":[{"type":"command","command":"~/bin/airlock-hook-logger.sh --source mine"}]}]}}"#.utf8)
            .write(to: claude.configURL)
        XCTAssertEqual(claude.hookProgramPaths(), [])
    }

    // MARK: - Connected means the program is there

    func testSettingsThatRunAMissingProgramAreNotConnected() throws {
        let program = directory.appendingPathComponent("bin/airlock-hook")
        try claude.install(hookBinaryPath: program.path)
        try codex.install(hookBinaryPath: program.path)

        XCTAssertEqual(claude.status(), .installed, "the settings file alone still says so")
        XCTAssertEqual(claude.connectionStatus(), .notInstalled, "nothing is there to run")
        XCTAssertEqual(codex.connectionStatus(), .notInstalled)

        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        XCTAssertEqual(claude.connectionStatus(), .installed)
        XCTAssertEqual(codex.connectionStatus(), .installed)
    }

    func testNothingElseIsChangedByTheCheck() throws {
        XCTAssertEqual(claude.connectionStatus(), .notInstalled, "never installed stays never installed")
        try Data("[[hooks.Stop]]\nhooks = [{ command = \"/x/airlock-hook --flag\" }]\n".utf8).write(to: codex.configURL)
        guard case .conflict = codex.connectionStatus() else {
            return XCTFail("a conflict stays a conflict, program or no program")
        }
    }

    // MARK: - Putting it back at launch

    private func makeSource() throws -> URL {
        let executable = directory.appendingPathComponent("app/Airlock")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("app".utf8).write(to: executable)
        try Data("hook-v3".utf8).write(to: executable.deletingLastPathComponent()
            .appendingPathComponent(HookBinaryStager.binaryName))
        return executable
    }

    func testAMissingProgramTheSettingsStillRunIsRestored() throws {
        let executable = try makeSource()
        let staged = directory.appendingPathComponent("home/.airlock/bin/airlock-hook")
        try claude.install(hookBinaryPath: staged.path)

        XCTAssertTrue(try HookBinaryStager.restoreIfMissing(near: executable,
                                                            pointedAtBy: claude.hookProgramPaths(),
                                                            destination: staged))
        XCTAssertEqual(try Data(contentsOf: staged), Data("hook-v3".utf8))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: staged.path))
        XCTAssertEqual(claude.connectionStatus(), .installed)

        XCTAssertFalse(try HookBinaryStager.restoreIfMissing(near: executable,
                                                             pointedAtBy: claude.hookProgramPaths(),
                                                             destination: staged), "already there")
    }

    /// Restoring is never installing: with nothing pointing at it, a missing
    /// file means nobody connected an agent.
    func testNothingIsStagedForSomebodyWhoNeverConnected() throws {
        let executable = try makeSource()
        let staged = directory.appendingPathComponent("home/.airlock/bin/airlock-hook")
        XCTAssertFalse(try HookBinaryStager.restoreIfMissing(near: executable, pointedAtBy: [], destination: staged))
        XCTAssertFalse(try HookBinaryStager.restoreIfMissing(near: executable,
                                                             pointedAtBy: ["/somewhere/else/airlock-hook"],
                                                             destination: staged))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    func testWithNoCopyToRestoreFromNothingHappens() throws {
        let staged = directory.appendingPathComponent("home/.airlock/bin/airlock-hook")
        XCTAssertFalse(try HookBinaryStager.restoreIfMissing(near: directory.appendingPathComponent("nowhere/Airlock"),
                                                             pointedAtBy: [staged.path], destination: staged))
        XCTAssertFalse(try HookBinaryStager.restoreIfMissing(near: nil, pointedAtBy: [staged.path], destination: staged))
    }
}
