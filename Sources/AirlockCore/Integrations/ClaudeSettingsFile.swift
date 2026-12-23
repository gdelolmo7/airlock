import Foundation

/// Shared read/write for `~/.claude/settings.json` — used by the hook and
/// status-line installers so backup/atomic-write behavior can't drift. The
/// write itself is `ConfigFileWriter`'s, shared with Codex for the same reason.
enum ClaudeSettingsFile {
    /// The settings as an object: empty when there is no file (or nothing in
    /// it), and `AgentSettingsUnreadable` when there is one Airlock can't read
    /// or that isn't a JSON object. Valid JSON that wasn't an object used to
    /// be read as `{}`, and Connect then replaced the file with its hooks.
    static func read(_ url: URL) throws -> [String: Any] {
        try load(url).root
    }

    /// Change the settings and write back only what changed.
    ///
    /// The file's own text is edited in place (`JSONTextEdit`): every key,
    /// space and number of the person's stays as they wrote it, Airlock's
    /// entries go in at the end of their object or list, and taking them out
    /// gives back the file as it was. Nothing changed means nothing written —
    /// no rewrite, no backup.
    static func edit(_ url: URL, _ change: (inout [String: Any]) throws -> Void) throws {
        let (text, before) = try load(url)
        var root = before
        try change(&root)
        guard !(root as NSDictionary).isEqual(to: before) else { return }
        let updated: [UInt8]
        do {
            updated = try JSONTextEdit.apply(root, to: text)
        } catch {
            throw AgentSettingsUnreadable(agent: .claudeCode, path: url.path)
        }
        try ConfigFileWriter.replace(url, with: Data(updated))
    }

    private static func load(_ url: URL) throws -> (text: [UInt8]?, root: [String: Any]) {
        guard let data = try ConfigFileWriter.contents(of: url, agent: .claudeCode) else { return (nil, [:]) }
        let bytes = [UInt8](data)
        if !bytes.contains(where: { !JSONTextEdit.isSpace($0) }) { return (bytes, [:]) }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AgentSettingsUnreadable(agent: .claudeCode, path: url.path)
        }
        return (bytes, root)
    }
}

/// Manages the `statusLine` entry in Claude's settings.
///
/// The bridge borrows the status-line channel for rate-limit data. If the
/// user already has a custom status line, it is CHAINED (encoded into our
/// command as base64 and re-executed with the same stdin), so their display
/// is pixel-identical — and restored verbatim on uninstall.
public struct ClaudeStatusLineInstaller: Sendable {
    public let configURL: URL

    public init(configURL: URL? = nil) {
        self.configURL = configURL ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".claude/settings.json")
    }

    /// Both identities — see `ClaudeHookInstaller.ourBinaryName`, which this
    /// is the status line's half of.
    ///
    /// **Not `command.contains("airlock")`.** That claimed anybody's status
    /// line whose path happened to contain the word — a script under
    /// `~/airlock-tools/`, say — and claiming one is worse here than in the
    /// hooks: `install` keeps the chain of a command it thinks is already ours
    /// rather than chaining it, so their status line would have been dropped
    /// rather than wrapped. The program has to be our binary by name, and the
    /// command has to be the one we write, with `--statusline`.
    static let marker = "airlock-hook"
    static let legacyMarker = "agentic-notch-hook"

    static func isOurCommand(_ command: String) -> Bool {
        guard command.contains("--statusline") else { return false }
        return command.split(whereSeparator: \.isWhitespace).contains { word in
            let bare = String(word).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            let name = (bare as NSString).lastPathComponent
            return name == marker || name == legacyMarker
        }
    }

    public func install(bridgeBinaryPath: String) throws {
        try ClaudeSettingsFile.edit(configURL) { root in
            Self.installing(bridgeBinaryPath: bridgeBinaryPath, into: &root)
        }
    }

    /// Remove our bridge; restore the user's original command when we chained
    /// one, otherwise drop the key entirely.
    public func uninstall() throws {
        try ClaudeSettingsFile.edit(configURL) { root in Self.removing(from: &root) }
    }

    /// Only the command changes; whatever else their entry carries (padding,
    /// anything newer) stays, so taking ours out gives it back exactly.
    static func installing(bridgeBinaryPath: String, into root: inout [String: Any]) {
        let existing = root["statusLine"] as? [String: Any]
        let existingCommand = existing?["command"] as? String

        var chainB64: String?
        if let existingCommand, Self.isOurCommand(existingCommand) {
            // Reinstall: keep whatever chain the previous install captured.
            chainB64 = Self.chainArgument(in: existingCommand)
        } else if let existingCommand, !existingCommand.isEmpty {
            chainB64 = Data(existingCommand.utf8).base64EncodedString()
        }

        var command = "'\(bridgeBinaryPath)' --statusline"
        if let chainB64 { command += " --chain-b64 \(chainB64)" }

        var entry = existing ?? [:]
        entry["type"] = "command"
        entry["command"] = command
        root["statusLine"] = entry
    }

    /// Takes our bridge out of `root`, giving back the command it wrapped.
    /// Shared with `ClaudeHookInstaller.uninstall`, so Disconnect takes the
    /// status line out in the same write as the hooks.
    static func removing(from root: inout [String: Any]) {
        guard var entry = root["statusLine"] as? [String: Any],
              let command = entry["command"] as? String,
              Self.isOurCommand(command) else { return }

        if let chainB64 = Self.chainArgument(in: command),
           let data = Data(base64Encoded: chainB64),
           let original = String(data: data, encoding: .utf8) {
            entry["command"] = original
            root["statusLine"] = entry
        } else {
            root.removeValue(forKey: "statusLine")
        }
    }

    public func isInstalled() -> Bool {
        guard let root = try? ClaudeSettingsFile.read(configURL),
              let entry = root["statusLine"] as? [String: Any],
              let command = entry["command"] as? String else { return false }
        return Self.isOurCommand(command)
    }

    static func chainArgument(in command: String) -> String? {
        let tokens = command.split(separator: " ")
        guard let index = tokens.firstIndex(of: "--chain-b64"), index + 1 < tokens.count else { return nil }
        return String(tokens[index + 1])
    }
}
