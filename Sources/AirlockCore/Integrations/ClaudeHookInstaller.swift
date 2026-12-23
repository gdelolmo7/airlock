import Foundation

/// Manages Claude Code hook entries in `~/.claude/settings.json`.
///
/// Idempotent and reversible: install replaces only our own managed entries
/// (identified by the binary name in the command), and uninstall leaves every
/// user-authored hook untouched. Only the entries that change are edited in
/// the file's text (`ClaudeSettingsFile.edit`), so the person's own layout
/// survives; writes are atomic (temp file + rename) and a one-time backup is
/// kept.
public struct ClaudeHookInstaller: HookInstaller {
    /// The events Claude waits on for a notch decision (24h Claude-side
    /// timeout): PreToolUse before a call runs, and PermissionRequest when
    /// Claude is about to ask in its own window. Everything else is
    /// fire-and-forget with a short leash.
    private static let blockingEvents = ["PreToolUse", "PermissionRequest"]

    /// Every event an install subscribes to. One added here reaches existing
    /// installs through `upgrade`, not only new ones.
    private static let events = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
        "PostToolUse", "Stop", "SessionEnd", "Notification",
    ]

    /// Our hook commands, under either identity.
    ///
    /// `legacyMarker` is not dead weight: an install written before the Airlock
    /// rename says `agentic-notch-hook`, and a matcher that only knew the new
    /// name would read those entries as somebody else's — reporting "not
    /// installed", refusing to uninstall them, and adding a second set alongside
    /// the first. Recognise both; only ever write the new one.
    private static let marker = "airlock-hook"
    private static let legacyMarker = "agentic-notch-hook"

    /// The name our binary is run under by this command, or nil when the
    /// command is not ours at all.
    ///
    /// **It used to be `command.contains("airlock-hook")`.** A hook of the
    /// user's own at `~/bin/airlock-hook-logger.sh` satisfies that, and what
    /// follows is not cosmetic: `upgrade` would have taken their script as the
    /// install to extend and wired THEIR command into the events it added, and
    /// `uninstall` would have deleted their entries as ours.
    ///
    /// So the program has to be ours by name — the last component of a whole
    /// word, which is quoting-proof, since a quoted path with spaces still ends
    /// in `…/airlock-hook'` — and the command has to run it the way we run it,
    /// with `--source`. Both identities count; only the new one is ever
    /// written.
    static func ourBinaryName(in command: String) -> String? {
        guard command.contains(" --source ") else { return nil }
        for word in command.split(whereSeparator: \.isWhitespace) {
            let bare = String(word).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            let name = (bare as NSString).lastPathComponent
            if name == marker || name == legacyMarker { return name }
        }
        return nil
    }

    static func isOurCommand(_ command: String) -> Bool { ourBinaryName(in: command) != nil }

    public let configURL: URL

    public init(configURL: URL? = nil) {
        self.configURL = configURL ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".claude/settings.json")
    }

    public var configPath: String { configURL.path }

    /// Every event, or none: an event whose entry in the file is not the list
    /// Claude documents stops the install before anything is written, and the
    /// error names it (`ClaudeHooksUnusable`).
    ///
    /// **It used to skip such an event and say "installed".** With
    /// `"PreToolUse": {…}` in the file, Connect wrote the other seven events
    /// and reported success, and no request ever reached the notch.
    public func install(hookBinaryPath: String) throws {
        try ClaudeSettingsFile.edit(configURL) { root in
            if root["hooks"] != nil, !(root["hooks"] is [String: Any]) {
                throw ClaudeHooksUnusable(path: configURL.path, events: ["hooks"])
            }
            var hooks = root["hooks"] as? [String: Any] ?? [:]
            let unusable = Self.events.filter { Self.entries(in: hooks, event: $0) == nil }
            guard unusable.isEmpty else { throw ClaudeHooksUnusable(path: configURL.path, events: unusable) }

            // Claude runs this via /bin/sh -c — quote the binary path so it
            // survives spaces (found live: unquoted "…/Application Support/…"
            // shell-split and broke).
            let invocation = "\(Self.shellQuoted(hookBinaryPath)) --source claude-code"
            for event in Self.events {
                guard var entries = Self.entries(in: hooks, event: event) else { continue }
                entries.removeAll(where: Self.isManaged)
                entries.append(Self.entry(for: event, invocation: invocation))
                hooks[event] = entries
            }

            root["hooks"] = hooks
        }
    }

    /// The events an install subscribes to, for saying what Connect added.
    public static var subscribedEvents: [String] { events }

    /// The events with no entry of Airlock's, when the file has some: nil
    /// when nothing of Airlock's is there at all.
    public func missingEvents() -> [String]? {
        guard let root = try? readSettings(),
              let hooks = root["hooks"] as? [String: Any] else { return nil }
        let present = Self.events.filter { event in
            (hooks[event] as? [[String: Any]])?.contains(where: Self.isManaged) ?? false
        }
        let anyOurs = hooks.values.contains { ($0 as? [[String: Any]])?.contains(where: Self.isManaged) ?? false }
        guard anyOurs else { return nil }
        return Self.events.filter { !present.contains($0) }
    }

    /// Subscribes an existing install to the events it predates, and touches
    /// nothing else.
    ///
    /// An install is written once, so an event added later — PermissionRequest
    /// was the first — would never be heard on a Mac that installed before it:
    /// nobody reinstalls something that works. `install` is not the answer
    /// either, since it rewrites every managed entry and moves each one behind
    /// the user's own. This only adds what is missing, running the same
    /// binary, quoted the same way, as the install's own entries.
    ///
    /// Upgrading is never installing: with no install to extend, nothing is
    /// written. Nor with only pre-rename entries — the app's migration rewrites
    /// those whole, new events included, before this runs, and a new entry
    /// must never name the old binary. A second run finds nothing missing and
    /// does not write. Returns the events it added.
    @discardableResult
    public func upgrade() throws -> [String] {
        var added: [String] = []
        try ClaudeSettingsFile.edit(configURL) { root in
            guard var hooks = root["hooks"] as? [String: Any],
                  let invocation = Self.installedInvocation(in: hooks) else { return }

            for event in Self.events {
                guard var entries = Self.entries(in: hooks, event: event),
                      !entries.contains(where: Self.isManaged) else { continue }
                entries.append(Self.entry(for: event, invocation: invocation))
                hooks[event] = entries
                added.append(event)
            }
            guard !added.isEmpty else { return }
            root["hooks"] = hooks
        }
        return added
    }

    /// Installed only when every event has Airlock's entry. One line of
    /// Airlock's used to be enough to read "installed", whatever was missing.
    public func status() -> HookInstallStatus {
        guard let missing = missingEvents() else { return .notInstalled }
        guard !missing.isEmpty else { return .installed }
        return .partlyInstalled(Self.missingSentence(missing, path: configPath))
    }

    /// What the notch will not see, in words, and where.
    static func missingSentence(_ events: [String], path: String) -> String {
        let things = AgentsConnection.names(events.map(Self.plainName))
        let file = HomePath.tilde(path)
        return String(localized: "Airlock's lines for \(things) are missing from \(file). Connect again to add them.")
    }

    /// An event as what it lets the notch see.
    static func plainName(_ event: String) -> String {
        switch event {
        case "PreToolUse": return String(localized: "requests")
        case "PermissionRequest": return String(localized: "requests in auto and plan mode")
        case "SessionStart": return String(localized: "new sessions")
        case "UserPromptSubmit": return String(localized: "your prompts")
        case "PostToolUse": return String(localized: "finished steps")
        case "Stop": return String(localized: "the end of each turn")
        case "SessionEnd": return String(localized: "closed sessions")
        case "Notification": return String(localized: "Claude's notices")
        default: return event
        }
    }

    public func hookProgramPaths() -> [String] {
        guard let root = try? readSettings(),
              let hooks = root["hooks"] as? [String: Any] else { return [] }
        var paths: [String] = []
        for value in hooks.values {
            for entry in (value as? [[String: Any]]) ?? [] {
                for hook in (entry["hooks"] as? [[String: Any]]) ?? [] {
                    guard let command = hook["command"] as? String, Self.isOurCommand(command),
                          let path = HookProgram.path(in: command), !paths.contains(path) else { continue }
                    paths.append(path)
                }
            }
        }
        return paths.sorted()
    }

    /// Everything Connect put in Claude's settings comes out, in one write:
    /// the hook entries and the usage status line, giving back the person's
    /// own status line when ours had wrapped it. The status line used to stay
    /// behind, still running `~/.airlock/bin/airlock-hook` on every refresh,
    /// because nothing after a Disconnect ever took it out.
    ///
    /// Nothing of ours in it: nothing is written (`ClaudeSettingsFile.edit`).
    public func uninstall() throws {
        try ClaudeSettingsFile.edit(configURL) { root in
            if var hooks = root["hooks"] as? [String: Any] {
                var removed = false
                for (event, value) in hooks {
                    guard var entries = value as? [[String: Any]] else { continue }
                    let before = entries.count
                    entries.removeAll(where: Self.isManaged)
                    guard entries.count != before else { continue }
                    removed = true
                    if entries.isEmpty { hooks.removeValue(forKey: event) }
                    else { hooks[event] = entries }
                }
                if removed {
                    if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
                }
            }
            ClaudeStatusLineInstaller.removing(from: &root)
        }
    }

    // MARK: - Helpers

    /// POSIX single-quote quoting: safe under `/bin/sh -c` for any path.
    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The entries under `event`, or nil when what is there is not the shape
    /// Claude documents — an array of entry objects.
    ///
    /// **Nil means leave it alone.** This used to read
    /// `as? [[String: Any]] ?? []`, so anything else — an object, a string, a
    /// list with one odd item in it — became an empty list and was written
    /// back as our single entry, taking whatever the user had with it. That was
    /// survivable while it only happened when somebody clicked Install. It now
    /// runs at every launch, on every Mac with hooks, over a file nobody asked
    /// us to tidy up.
    private static func entries(in hooks: [String: Any], event: String) -> [[String: Any]]? {
        guard let value = hooks[event] else { return [] }   // nothing there: ours to add
        return value as? [[String: Any]]
    }

    /// One managed entry: every tool (`matcher` empty), our command, and the
    /// timeout its event needs.
    private static func entry(for event: String, invocation: String) -> [String: Any] {
        let timeout = blockingEvents.contains(event) ? Int(HookDirective.blockingWait) : 5
        return [
            "matcher": "",
            "hooks": [[
                "type": "command",
                "command": "\(invocation) --event \(event)",
                "timeout": timeout,
            ]],
        ]
    }

    /// What an existing install runs, up to the event: `'…/airlock-hook'
    /// --source claude-code`, exactly as written — or nil when no entry names
    /// the current binary.
    private static func installedInvocation(in hooks: [String: Any]) -> String? {
        let separator = " --event "
        for event in events {
            for entry in (hooks[event] as? [[String: Any]]) ?? [] {
                for hook in (entry["hooks"] as? [[String: Any]]) ?? [] {
                    guard let command = hook["command"] as? String,
                          ourBinaryName(in: command) == marker,
                          let range = command.range(of: separator, options: .backwards) else { continue }
                    return String(command[..<range.lowerBound])
                }
            }
        }
        return nil
    }

    private static func isManaged(_ entry: [String: Any]) -> Bool {
        guard let inner = entry["hooks"] as? [[String: Any]] else { return false }
        return inner.contains { ($0["command"] as? String).map(Self.isOurCommand) ?? false }
    }

    private func readSettings() throws -> [String: Any] {
        try ClaudeSettingsFile.read(configURL)
    }
}

/// Claude's settings file has an entry Airlock would have to add to, written
/// in a shape Claude does not document (an object or a string where a list of
/// entries belongs). Connect stops before writing anything and says which.
public struct ClaudeHooksUnusable: LocalizedError, Equatable, Sendable {
    public let path: String
    /// The events, as named in the file.
    public let events: [String]

    public var sentence: String {
        let names = events.joined(separator: ", ")
        let file = HomePath.tilde(path)
        return String(localized: "In \(file), the hooks for \(names) aren't a list, so Airlock changed nothing. Fix or remove them, then connect again.")
    }

    public var errorDescription: String? { sentence }
}

/// A path with the home folder written as `~`, for a sentence.
enum HomePath {
    static func tilde(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }
}
