import XCTest
@testable import AirlockCore

/// Where the quick prompt opens Claude: which folder, which terminal, and the
/// exact words handed to each (review AGT-21).
final class QuickPromptPlaceTests: XCTestCase {
    private let workspace = "/Users/you/Airlock"

    private func session(_ id: String, cwd: String?, minutesAgo: Double) -> AgentSession {
        AgentSession(id: id, agent: .claudeCode, projectName: "p", cwd: cwd,
                     lastActivity: Date(timeIntervalSince1970: 10_000 - minutesAgo * 60))
    }

    // MARK: - Folders offered

    func testTheAgentsProjectsComeFirstMostRecentFirst() {
        let sessions = [session("a", cwd: "/Users/you/code/api", minutesAgo: 30),
                        session("b", cwd: "/Users/you/code/web", minutesAgo: 2)]
        XCTAssertEqual(QuickPromptFolders.recent(sessions: sessions, remembered: [], workspace: workspace),
                       ["/Users/you/code/web", "/Users/you/code/api"])
    }

    func testFoldersPickedBeforeFollowWithoutRepeats() {
        let sessions = [session("a", cwd: "/Users/you/code/api", minutesAgo: 1)]
        let remembered = ["/Users/you/code/api/", "/Users/you/notes"]
        XCTAssertEqual(QuickPromptFolders.recent(sessions: sessions, remembered: remembered, workspace: workspace),
                       ["/Users/you/code/api", "/Users/you/notes"])
    }

    func testAirlocksOwnFolderHasItsOwnLineAndIsNeverRepeated() {
        let sessions = [session("a", cwd: workspace, minutesAgo: 1), session("b", cwd: nil, minutesAgo: 2)]
        XCTAssertEqual(QuickPromptFolders.recent(sessions: sessions, remembered: ["/"], workspace: workspace), [])
    }

    func testTheMenuStaysShort() {
        let sessions = (0..<10).map { session("s\($0)", cwd: "/p/\($0)", minutesAgo: Double($0)) }
        let folders = QuickPromptFolders.recent(sessions: sessions, remembered: [], workspace: workspace)
        XCTAssertEqual(folders.count, QuickPromptFolders.menuLimit)
        XCTAssertEqual(folders.first, "/p/0")
    }

    func testRememberingPutsTheFolderFirstAndKeepsTheListShort() {
        let list = (0..<8).map { "/p/\($0)" }
        let after = QuickPromptFolders.remember("/p/5/", in: list)
        XCTAssertEqual(after.first, "/p/5")
        XCTAssertEqual(after.count, QuickPromptFolders.rememberLimit)
        XCTAssertEqual(after.filter { $0 == "/p/5" }.count, 1)
    }

    // MARK: - Folder used

    func testThePickedFolderIsUsedWhileItExists() {
        XCTAssertEqual(QuickPromptFolders.chosen(stored: "/Users/you/code/api", workspace: workspace) { _ in true },
                       "/Users/you/code/api")
    }

    func testAFolderThatIsGoneFallsBackToAirlocksOwn() {
        XCTAssertEqual(QuickPromptFolders.chosen(stored: "/Users/you/old", workspace: workspace) { _ in false },
                       workspace)
        XCTAssertEqual(QuickPromptFolders.chosen(stored: nil, workspace: workspace) { _ in true }, workspace)
    }

    func testTheMenuNamesAFolderByItsOwnName() {
        XCTAssertEqual(QuickPromptFolders.label("/Users/you/code/my api"), "my api")
        XCTAssertEqual(QuickPromptFolders.label("/"), "/")
    }

    // MARK: - Terminal used

    func testThePickedTerminalIsUsedWhileItIsInstalled() {
        XCTAssertEqual(QuickTerminal.preferred(stored: "ghostty", installed: [.terminal, .ghostty, .iterm]), .ghostty)
    }

    func testWithoutAPickITermStillComesBeforeTerminal() {
        XCTAssertEqual(QuickTerminal.preferred(stored: nil, installed: [.terminal, .iterm]), .iterm)
        XCTAssertEqual(QuickTerminal.preferred(stored: nil, installed: [.terminal]), .terminal)
    }

    func testAPickedTerminalThatWasRemovedFallsBack() {
        XCTAssertEqual(QuickTerminal.preferred(stored: "kitty", installed: [.terminal]), .terminal)
        XCTAssertEqual(QuickTerminal.preferred(stored: "nonsense", installed: [.terminal, .iterm]), .iterm)
    }

    // MARK: - What each terminal is handed

    func testTheShellLineGoesIntoTheFolderThenStartsClaude() {
        XCTAssertEqual(QuickPromptFolders.shellLine(folder: "/Users/you/code/api", prompt: nil, makesFolder: false),
                       "cd '/Users/you/code/api' && claude")
    }

    func testOnlyAirlocksOwnFolderIsMadeFirst() {
        XCTAssertEqual(QuickPromptFolders.shellLine(folder: workspace, prompt: nil, makesFolder: true),
                       "mkdir -p '/Users/you/Airlock' && cd '/Users/you/Airlock' && claude")
    }

    func testAFolderWithAQuoteInItsNameArrivesWhole() {
        XCTAssertEqual(QuickPromptFolders.shellLine(folder: "/Users/you/Guille's app", prompt: nil, makesFolder: false),
                       #"cd '/Users/you/Guille'\''s app' && claude"#)
    }

    func testThePromptRidesAsBase64SoTheShellNeverReadsIt() {
        let prompt = #"fix the "login" bug; rm -rf $HOME `whoami`"#
        let command = QuickPromptFolders.claudeCommand(prompt: prompt)
        let b64 = Data(prompt.utf8).base64EncodedString()
        XCTAssertEqual(command, "claude \"$(echo '\(b64)' | base64 --decode)\"")
        XCTAssertFalse(command.contains("rm -rf"))
        XCTAssertEqual(QuickPromptFolders.claudeCommand(prompt: "  \n"), "claude")
    }

    func testATerminalStartedWithACommandKeepsAShellAfterClaude() {
        XCTAssertEqual(QuickPromptFolders.windowScript(folder: "/p", prompt: nil, makesFolder: false, shell: "/bin/zsh"),
                       "cd '/p' && claude; exec '/bin/zsh' -l")
    }

    func testITermAndTerminalAreDrivenByAppleScript() {
        XCTAssertNil(QuickTerminal.iterm.openArguments(appPath: "/A", folder: "/p", shell: "/bin/zsh", script: "s"))
        XCTAssertNil(QuickTerminal.terminal.openArguments(appPath: "/A", folder: "/p", shell: "/bin/zsh", script: "s"))
        XCTAssertTrue(QuickTerminal.iterm.takesAppleScript && QuickTerminal.terminal.takesAppleScript)
    }

    func testEachOtherTerminalGetsTheFolderAndTheCommandAsSeparateArguments() {
        let folder = "/Users/you/my app"
        let command = ["/bin/zsh", "-l", "-i", "-c", "s"]
        func args(_ terminal: QuickTerminal) -> [String] {
            terminal.openArguments(appPath: "/Applications/X.app", folder: folder, shell: "/bin/zsh", script: "s") ?? []
        }
        let start = ["-na", "/Applications/X.app", "--args"]
        XCTAssertEqual(args(.ghostty), start + ["--working-directory=\(folder)", "-e"] + command)
        XCTAssertEqual(args(.wezterm), start + ["start", "--cwd", folder, "--"] + command)
        XCTAssertEqual(args(.kitty), start + ["--directory", folder] + command)
        XCTAssertEqual(args(.alacritty), start + ["--working-directory", folder, "-e"] + command)
    }

    func testEveryTerminalHasItsOwnBundleAndName() {
        XCTAssertEqual(Set(QuickTerminal.allCases.map(\.bundleID)).count, QuickTerminal.allCases.count)
        XCTAssertEqual(Set(QuickTerminal.allCases.map(\.name)).count, QuickTerminal.allCases.count)
    }
}
