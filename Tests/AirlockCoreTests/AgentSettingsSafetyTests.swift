import AirlockTestSupport
import XCTest
@testable import AirlockCore

/// Connect and Disconnect never cost the person anything in their agent's own
/// settings file.
///
/// - A file Airlock can't read is never taken for an empty one: Connect used to
///   read one stray byte in `~/.codex/config.toml` as "no file", write its own
///   block over it, and say it had worked.
/// - Connect changes only Airlock's own entries in Claude's settings, so the
///   person's formatting, key order and numbers stay exactly as they wrote
///   them; Disconnect takes out exactly those entries again.
/// - Disconnect takes out the status line too, giving back theirs.
///
/// Every file here lives in a temp folder; the real `~/.claude` and `~/.codex`
/// are never named.
final class AgentSettingsSafetyTests: XCTestCase {
    private let scratch = TestScratch("an-safety")
    private let hook = "/Users/me/.airlock/bin/airlock-hook"

    override func tearDownWithError() throws { scratch.remove() }

    private func write(_ bytes: [UInt8], to url: URL) throws {
        try Data(bytes).write(to: url)
    }

    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url)
    }

    private func bytes(_ url: URL) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: url))
    }

    private func assertUnreadable(_ expression: @autoclosure () throws -> Void, agent: AgentKind,
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard let unreadable = error as? AgentSettingsUnreadable else {
                return XCTFail("expected AgentSettingsUnreadable, got \(error)", file: file, line: line)
            }
            XCTAssertEqual(unreadable.agent, agent, file: file, line: line)
        }
    }

    // MARK: - a file that can't be read is not an empty file

    /// The reported case: one Latin-1 byte in a comment.
    func testCodexConnectRefusesAFileThatIsNotText() throws {
        let config = scratch.file("config.toml")
        let original = Array("model = \"gpt-5\"\n# caf".utf8) + [0xE9] + Array("\napproval_policy = \"never\"\n".utf8)
        try write(original, to: config)
        let installer = CodexHookInstaller(configURL: config)

        assertUnreadable(try installer.install(hookBinaryPath: hook), agent: .codex)
        XCTAssertEqual(try bytes(config), original, "not one byte changed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path + ".airlock.bak"),
                       "nothing written, so nothing backed up")

        assertUnreadable(try installer.uninstall(), agent: .codex)
        XCTAssertEqual(try bytes(config), original)
    }

    func testCodexConnectRefusesAFileItHasNoPermissionToRead() throws {
        let config = scratch.file("config.toml")
        let original = Array("model = \"gpt-5\"\n".utf8)
        try write(original, to: config)
        chmod(config.path, 0o200)
        defer { chmod(config.path, 0o600) }
        let installer = CodexHookInstaller(configURL: config)

        assertUnreadable(try installer.install(hookBinaryPath: hook), agent: .codex)
        chmod(config.path, 0o600)
        XCTAssertEqual(try bytes(config), original)
    }

    /// No file at all is still the ordinary first connect.
    func testCodexConnectStillCreatesAMissingFile() throws {
        let config = scratch.file("config.toml")
        try CodexHookInstaller(configURL: config).install(hookBinaryPath: hook)
        XCTAssertTrue(try String(contentsOf: config, encoding: .utf8).contains(CodexHookInstaller.beginMarker))
    }

    func testClaudeConnectRefusesSettingsThatAreNotText() throws {
        let settings = scratch.file("settings.json")
        let original = Array("{\n  \"model\": \"caf".utf8) + [0xE9] + Array("\"\n}\n".utf8)
        try write(original, to: settings)

        assertUnreadable(try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook),
                         agent: .claudeCode)
        assertUnreadable(try ClaudeStatusLineInstaller(configURL: settings).install(bridgeBinaryPath: hook),
                         agent: .claudeCode)
        assertUnreadable(try ClaudeHookInstaller(configURL: settings).uninstall(), agent: .claudeCode)
        XCTAssertEqual(try bytes(settings), original)
    }

    func testClaudeConnectRefusesSettingsItHasNoPermissionToRead() throws {
        let settings = scratch.file("settings.json")
        let original = Array("{\"model\": \"opus\"}".utf8)
        try write(original, to: settings)
        chmod(settings.path, 0o200)
        defer { chmod(settings.path, 0o600) }

        assertUnreadable(try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook),
                         agent: .claudeCode)
        chmod(settings.path, 0o600)
        XCTAssertEqual(try bytes(settings), original)
    }

    /// Valid JSON that is not an object used to be read as `{}` and replaced
    /// with Airlock's hooks; broken JSON used to surface as a raw Cocoa error.
    func testClaudeConnectRefusesSettingsThatAreNotASettingsObject() throws {
        let settings = scratch.file("settings.json")
        for original in ["[\"x\"]", "{\n  // a comment\n  \"model\": \"opus\",\n}\n", "\"just a string\""] {
            try write(original, to: settings)
            assertUnreadable(try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook),
                             agent: .claudeCode)
            assertUnreadable(try ClaudeStatusLineInstaller(configURL: settings).install(bridgeBinaryPath: hook),
                             agent: .claudeCode)
            XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), original)
        }
    }

    /// What the person reads, in Settings and on the Agents card alike.
    func testTheRefusalIsSaidPlainly() {
        let codex = AgentSettingsUnreadable(agent: .codex, path: "/tmp/x")
        XCTAssertEqual(PlainProblem.file(codex),
                       "Airlock couldn't read your Codex settings file, so it changed nothing.")
        XCTAssertEqual(codex.localizedDescription,
                       "Airlock couldn't read your Codex settings file, so it changed nothing.")
        XCTAssertEqual(PlainProblem.file(AgentSettingsUnreadable(agent: .claudeCode, path: "/tmp/x")),
                       "Airlock couldn't read your Claude Code settings file, so it changed nothing.")
        XCTAssertFalse(PlainProblem.isPermission(codex),
                       "not the 'macOS didn't let Airlock' sentence: that one is about writing")
    }

    // MARK: - only Airlock's own entries change

    /// A dotfiles-kept settings file: four-space indent, keys in the person's
    /// own order, a number JSONSerialization would respell, unicode, escaped
    /// slashes, their own hooks and their own status line.
    private let dotfiles = """
    {
        "zeta": 0.1,
        "model": "opus",
        "path": "a\\/b",
        "greeting": "caf\\u00e9 ☕",
        "permissions": {"allow": ["Bash(git status)"], "deny": []},
        "hooks": {
            "PreToolUse": [
                {
                    "matcher": "Bash",
                    "hooks": [{"type": "command", "command": "~/bin/guard.sh"}]
                }
            ],
            "Stop": [{"matcher": "", "hooks": [{"type": "command", "command": "say done"}]}]
        },
        "statusLine": {"type": "command", "command": "~/.claude/statusline.sh 'two words'", "padding": 0},
        "alpha": true
    }

    """

    func testConnectThenDisconnectGivesBackTheFileByteForByte() throws {
        let settings = scratch.file("settings.json")
        try write(dotfiles, to: settings)
        let original = try bytes(settings)

        try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook)
        try ClaudeStatusLineInstaller(configURL: settings).install(bridgeBinaryPath: hook)
        try ClaudeHookInstaller(configURL: settings).uninstall()

        XCTAssertEqual(String(decoding: try bytes(settings), as: UTF8.self), dotfiles)
        XCTAssertEqual(try bytes(settings), original)
    }

    /// While connected, everything of theirs is still there exactly as they
    /// wrote it: only lines naming Airlock are new.
    func testWhileConnectedTheirLinesAreUntouched() throws {
        let settings = scratch.file("settings.json")
        try write(dotfiles, to: settings)

        try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook)
        try ClaudeStatusLineInstaller(configURL: settings).install(bridgeBinaryPath: hook)
        let text = try String(contentsOf: settings, encoding: .utf8)

        for kept in ["    \"zeta\": 0.1,\n    \"model\": \"opus\",\n    \"path\": \"a\\/b\",",
                     "\"greeting\": \"caf\\u00e9 ☕\"",
                     "\"permissions\": {\"allow\": [\"Bash(git status)\"], \"deny\": []},",
                     "\"hooks\": [{\"type\": \"command\", \"command\": \"~/bin/guard.sh\"}]",
                     "\"alpha\": true\n}\n"] {
            XCTAssertTrue(text.contains(kept), "lost or reformatted: \(kept)\n---\n\(text)")
        }
        XCTAssertFalse(text.contains("0.10000000000000001"))
        XCTAssertFalse(text.contains("\" : "), "no Apple-style colons in a file that had none")

        // Every line of theirs is still there, in order, except the two
        // whose one-line lists gained an Airlock entry (Stop) or whose command
        // Airlock wrapped (statusLine).
        var rest = text.components(separatedBy: "\n")[...]
        for line in dotfiles.components(separatedBy: "\n")
        where !line.contains("\"Stop\"") && !line.contains("\"statusLine\"") {
            guard let at = rest.firstIndex(of: line) else {
                return XCTFail("line lost, moved or reformatted: \(line)\n---\n\(text)")
            }
            rest = rest[rest.index(after: at)...]
        }
        XCTAssertTrue(text.contains("\"Stop\": [{\"matcher\": \"\", \"hooks\": [{\"type\": \"command\", \"command\": \"say done\"}]}, {"),
                      "a one-line list stays one line, theirs first:\n\(text)")

        // And in meaning it is theirs plus ours.
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        XCTAssertEqual(root["zeta"] as? Double, 0.1)
        XCTAssertEqual(root["path"] as? String, "a/b")
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        let pre = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        XCTAssertEqual(pre.count, 2, "theirs, then ours")
        XCTAssertEqual(pre.first?["matcher"] as? String, "Bash")
        XCTAssertEqual(hooks.count, 8)
    }

    /// Claude's own two-space style, and a one-line file, both survive.
    func testOtherShapesRoundTripToo() throws {
        let shapes = [
            "{\n  \"model\": \"sonnet\"\n}\n",
            "{\"model\":\"sonnet\",\"alpha\":1}",
            "{ \"model\": \"sonnet\", \"hooks\": {} }",
            "{\n\t\"model\": \"sonnet\",\n\t\"statusLine\": {\n\t\t\"type\": \"command\",\n\t\t\"command\": \"echo hi\"\n\t}\n}",
            "{}",
            "{\n}\n",
        ]
        for (n, shape) in shapes.enumerated() {
            let settings = scratch.file("settings-\(n).json")
            try write(shape, to: settings)
            try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook)
            try ClaudeStatusLineInstaller(configURL: settings).install(bridgeBinaryPath: hook)
            XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any],
                            "valid JSON while connected: \(shape)")
            XCTAssertEqual(ClaudeHookInstaller(configURL: settings).status(), .installed)
            try ClaudeHookInstaller(configURL: settings).uninstall()
            let expected: String
            switch shape {
            case "{ \"model\": \"sonnet\", \"hooks\": {} }":
                expected = "{ \"model\": \"sonnet\" }"   // an empty hooks table is tidied away, as before
            case "{\n}\n":
                // An object emptied again can't know it once held a line
                // break; the same in meaning, and only for an empty file.
                expected = "{}\n"
            default:
                expected = shape
            }
            XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), expected, "shape \(n)")
        }
    }

    /// Asking again changes nothing: no rewrite, no new backup.
    func testConnectingTwiceDoesNotRewrite() throws {
        let settings = scratch.file("settings.json")
        try write(dotfiles, to: settings)
        try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook)
        let once = try bytes(settings)
        try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook)
        XCTAssertEqual(try bytes(settings), once)
    }

    // MARK: - Disconnect takes the status line out too

    func testDisconnectGivesBackTheirStatusLine() throws {
        let settings = scratch.file("settings.json")
        let original = "{\n  \"statusLine\": {\n    \"type\": \"command\",\n    \"command\": \"~/.claude/line.sh\"\n  }\n}\n"
        try write(original, to: settings)
        try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook)
        UsageConnection(settingsURL: settings).sync(wantsUsage: true, bridgeBinaryPath: hook)
        XCTAssertTrue(ClaudeStatusLineInstaller(configURL: settings).isInstalled())

        // What Settings › Coding agents › Disconnect calls.
        try ClaudeHookInstaller(configURL: settings).uninstall()

        XCTAssertFalse(ClaudeStatusLineInstaller(configURL: settings).isInstalled())
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), original)
    }

    func testDisconnectRemovesAStatusLineAirlockAdded() throws {
        let settings = scratch.file("settings.json")
        let original = "{\n  \"model\": \"opus\"\n}\n"
        try write(original, to: settings)
        try ClaudeHookInstaller(configURL: settings).install(hookBinaryPath: hook)
        UsageConnection(settingsURL: settings).sync(wantsUsage: true, bridgeBinaryPath: hook)

        try ClaudeHookInstaller(configURL: settings).uninstall()

        let text = try String(contentsOf: settings, encoding: .utf8)
        XCTAssertFalse(text.contains("airlock-hook"), text)
        XCTAssertEqual(text, original)
    }

    /// A Mac already disconnected by an older build still carries the bridge
    /// with no hooks beside it. Nothing offered to remove it; the next launch
    /// now does, giving their own line back.
    func testALeftoverBridgeWithoutHooksIsTakenOutAtLaunch() throws {
        let settings = scratch.file("settings.json")
        let original = "{\n  \"statusLine\": {\"type\": \"command\", \"command\": \"~/.claude/line.sh\"}\n}\n"
        try write(original, to: settings)
        try ClaudeStatusLineInstaller(configURL: settings).install(bridgeBinaryPath: hook)
        XCTAssertEqual(UsageConnection(settingsURL: settings).state(), .hooksMissing)

        XCTAssertEqual(UsageConnection(settingsURL: settings).sync(wantsUsage: true, bridgeBinaryPath: hook),
                       .disconnected)
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), original)
        XCTAssertEqual(UsageConnection(settingsURL: settings).sync(wantsUsage: true, bridgeBinaryPath: hook), .none,
                       "and it is never put back without hooks")
    }
}
