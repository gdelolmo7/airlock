import Foundation

/// The folders Claude Code keeps its settings in on this Mac.
///
/// `~/.claude` always. Besides it, any folder somebody points
/// `CLAUDE_CONFIG_DIR` at (a work and a personal account, say): Claude then
/// reads that folder's `settings.json` instead, so hooks written only to
/// `~/.claude` are never run by those sessions and nothing of them reached the
/// notch, while Settings said "Connected".
///
/// An app opened from the Dock never sees a shell's variables, so such a
/// folder is found by what Claude leaves in it: a `.claude.json` of its own
/// (the default folder keeps that file beside it, in the home folder). Looked
/// for directly in the home folder (`~/.claude-work`) and in `~/.config`; and
/// `CLAUDE_CONFIG_DIR` itself counts when the process does see it, as the
/// setup tool run from a terminal does.
public enum ClaudeConfigFolders {
    public static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        let fm = FileManager.default
        let standard = home.appendingPathComponent(".claude", isDirectory: true)
        var found = [standard]
        var seen: Set<String> = [real(standard)]
        func add(_ url: URL) {
            guard seen.insert(real(url)).inserted else { return }
            found.append(url)
        }

        if let variable = environment["CLAUDE_CONFIG_DIR"]?.trimmingCharacters(in: .whitespaces), !variable.isEmpty {
            let path = variable == "~" ? home.path
                : variable.hasPrefix("~/") ? home.path + variable.dropFirst(1)
                : variable
            if path.hasPrefix("/") { add(URL(fileURLWithPath: path, isDirectory: true)) }
        }

        var candidates: [URL] = []
        for (folder, prefix) in [(home, ".claude"), (home.appendingPathComponent(".config"), "claude")] {
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names.sorted() where name.hasPrefix(prefix) && name != ".claude" {
                candidates.append(folder.appendingPathComponent(name, isDirectory: true))
            }
        }
        for candidate in candidates {
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: candidate.path, isDirectory: &isFolder), isFolder.boolValue,
                  fm.fileExists(atPath: candidate.appendingPathComponent(".claude.json").path) else { continue }
            add(candidate)
        }
        return found
    }

    private static func real(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

/// Claude Code's hooks in every settings folder it has on this Mac
/// (`ClaudeConfigFolders`), as one install: Connect connects them all,
/// Disconnect takes Airlock out of all of them, and the status says which are
/// not connected.
public struct ClaudeHookInstallers: HookInstaller {
    public let folders: [URL]

    public init(folders: [URL]) {
        self.folders = folders
    }

    public static func onThisMac() -> ClaudeHookInstallers {
        ClaudeHookInstallers(folders: ClaudeConfigFolders.find())
    }

    var installers: [ClaudeHookInstaller] {
        folders.map { ClaudeHookInstaller(configURL: $0.appendingPathComponent("settings.json")) }
    }

    /// The file to show: the first one that needs a hand, else the first.
    public var configPath: String {
        let all = installers
        return (all.first { $0.status() != .installed } ?? all.first)?.configPath
            ?? ClaudeHookInstaller().configPath
    }

    /// Every file, where each is.
    public var configPaths: [String] { installers.map(\.configPath) }

    /// Each folder in turn. One that fails stops nothing before it; the error
    /// is the first one met, after every folder has been tried.
    public func install(hookBinaryPath: String) throws {
        try each { try $0.install(hookBinaryPath: hookBinaryPath) }
    }

    public func uninstall() throws {
        try each { try $0.uninstall() }
    }

    @discardableResult
    public func upgrade() throws -> [String] {
        var added: [String] = []
        try each { installer in
            for event in try installer.upgrade() where !added.contains(event) { added.append(event) }
        }
        return added
    }

    public func status() -> HookInstallStatus {
        let all = installers
        let statuses = all.map { $0.status() }
        if statuses.allSatisfy({ $0 == .notInstalled }) { return .notInstalled }
        for status in statuses { if case .conflict = status { return status } }
        if statuses.allSatisfy({ $0 == .installed }) { return .installed }
        var reasons: [String] = []
        for (installer, status) in zip(all, statuses) {
            switch status {
            case .partlyInstalled(let reason):
                reasons.append(reason)
            case .notInstalled:
                let folder = HomePath.tilde(installer.configURL.deletingLastPathComponent().path)
                reasons.append(String(localized: "Claude Code's settings folder \(folder) isn't connected yet. Connect again to add Airlock there too."))
            case .installed, .conflict:
                break
            }
        }
        return .partlyInstalled(reasons.joined(separator: " "))
    }

    public func hookProgramPaths() -> [String] {
        Array(Set(installers.flatMap { $0.hookProgramPaths() })).sorted()
    }

    private func each(_ body: (ClaudeHookInstaller) throws -> Void) throws {
        var first: Error?
        for installer in installers {
            do { try body(installer) } catch { if first == nil { first = error } }
        }
        if let first { throw first }
    }
}
