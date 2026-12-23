import AppKit
import AirlockCore

/// Where a new Claude session opens from the notch: which folder and which
/// terminal. Picked under the quick prompt and kept between launches; the
/// rules are `QuickPromptFolders` and `QuickTerminal` (Core).
///
/// Until 2026-12-21 every quick prompt opened in `~/Airlock`, in iTerm if it
/// was there and Terminal if not (review AGT-21), so a task about a project
/// started an agent somewhere the project wasn't.
@MainActor @Observable
final class QuickPromptChoices {
    static let folderKey = "quickPrompt.folder"
    static let recentKey = "quickPrompt.recentFolders"
    static let terminalKey = "quickPrompt.terminal"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fileExists: (String) -> Bool
    @ObservationIgnored private let appURL: (String) -> URL?

    /// Airlock's own folder, the place it always opened before.
    let workspace: String
    private var storedFolder: String?
    private(set) var remembered: [String]
    private var storedTerminal: String?

    init(defaults: UserDefaults = .standard,
         workspace: String = WorkspaceLayout.resolve().workspace.path,
         fileExists: @escaping (String) -> Bool = QuickPromptChoices.isFolder,
         appURL: @escaping (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }) {
        self.defaults = defaults
        self.workspace = workspace
        self.fileExists = fileExists
        self.appURL = appURL
        storedFolder = defaults.string(forKey: Self.folderKey)
        remembered = defaults.stringArray(forKey: Self.recentKey) ?? []
        storedTerminal = defaults.string(forKey: Self.terminalKey)
    }

    // MARK: Folder

    /// The folder the next session opens in.
    var folder: String {
        QuickPromptFolders.chosen(stored: storedFolder, workspace: workspace, exists: fileExists)
    }

    var isWorkspace: Bool { folder == QuickPromptFolders.standardized(workspace) }

    /// What the menu offers above "Choose…": the agents' own projects first.
    func folders(from sessions: [AgentSession]) -> [String] {
        QuickPromptFolders.recent(sessions: sessions, remembered: remembered, workspace: workspace)
            .filter(fileExists)
    }

    func pick(folder: String) {
        if QuickPromptFolders.standardized(folder) == QuickPromptFolders.standardized(workspace) {
            storedFolder = nil
            defaults.removeObject(forKey: Self.folderKey)
            return
        }
        storedFolder = folder
        remembered = QuickPromptFolders.remember(folder, in: remembered)
        defaults.set(folder, forKey: Self.folderKey)
        defaults.set(remembered, forKey: Self.recentKey)
    }

    /// Asks for any folder on the Mac.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Where should Claude start?")
        panel.prompt = String(localized: "Start Here")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: folder)
        // A menu bar app is not in front: the panel would open behind.
        NSApp.activate(ignoringOtherApps: true)
        Task { [weak self] in
            guard await panel.begin() == .OK, let url = panel.url else { return }
            self?.pick(folder: url.path)
        }
    }

    // MARK: Terminal

    /// The terminals on this Mac that can take the prompt. Terminal always.
    var installed: [QuickTerminal] {
        QuickTerminal.allCases.filter { $0 == .terminal || appURL($0.bundleID) != nil }
    }

    var terminal: QuickTerminal {
        QuickTerminal.preferred(stored: storedTerminal, installed: Set(installed))
    }

    func pick(terminal: QuickTerminal) {
        storedTerminal = terminal.rawValue
        defaults.set(terminal.rawValue, forKey: Self.terminalKey)
    }

    func appPath(for terminal: QuickTerminal) -> String? {
        appURL(terminal.bundleID)?.path
    }

    nonisolated static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
