import Foundation

/// The terminals the quick prompt can open a new window in, running Claude
/// with the person's words.
///
/// iTerm and Terminal take the command by AppleScript, typed into an ordinary
/// shell. The others are started with `open -na <app> --args …`, each with its
/// own documented flags for a folder and a command; the command is a login
/// shell that runs Claude and then stays, so the window is a normal terminal
/// afterwards. Warp is left out on purpose: it opens a folder from outside but
/// takes no command, so the prompt could not reach Claude.
public enum QuickTerminal: String, CaseIterable, Sendable, Identifiable {
    case iterm, terminal, ghostty, wezterm, kitty, alacritty

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .iterm: "iTerm"
        case .terminal: "Terminal"
        case .ghostty: "Ghostty"
        case .wezterm: "WezTerm"
        case .kitty: "kitty"
        case .alacritty: "Alacritty"
        }
    }

    public var bundleID: String {
        switch self {
        case .iterm: "com.googlecode.iterm2"
        case .terminal: "com.apple.Terminal"
        case .ghostty: "com.mitchellh.ghostty"
        case .wezterm: "com.github.wez.wezterm"
        case .kitty: "net.kovidgoyal.kitty"
        case .alacritty: "org.alacritty"
        }
    }

    /// Driven by AppleScript (`AppleScriptClient`), not by `open`.
    public var takesAppleScript: Bool { self == .iterm || self == .terminal }

    /// The arguments for `/usr/bin/open` that start a new window of this
    /// terminal in `folder`, running `shell -l -i -c script`. Nil for the two
    /// driven by AppleScript. Arguments, never one shell line, so a folder
    /// name with spaces or quotes arrives whole.
    public func openArguments(appPath: String, folder: String, shell: String, script: String) -> [String]? {
        let command = [shell, "-l", "-i", "-c", script]
        let start = ["-na", appPath, "--args"]
        switch self {
        case .iterm, .terminal:
            return nil
        case .ghostty:
            return start + ["--working-directory=\(folder)", "-e"] + command
        case .wezterm:
            return start + ["start", "--cwd", folder, "--"] + command
        case .kitty:
            return start + ["--directory", folder] + command
        case .alacritty:
            return start + ["--working-directory", folder, "-e"] + command
        }
    }

    /// The terminal to use: the one picked last, while it is still installed;
    /// else iTerm if it is there, as before; else Terminal, which every Mac has.
    public static func preferred(stored: String?, installed: Set<QuickTerminal>) -> QuickTerminal {
        if let stored, let picked = QuickTerminal(rawValue: stored), installed.contains(picked) { return picked }
        return installed.contains(.iterm) ? .iterm : .terminal
    }
}

/// Which folder the quick prompt starts Claude in.
public enum QuickPromptFolders {
    /// How many folders the menu offers.
    public static let menuLimit = 6
    /// How many picked folders are remembered.
    public static let rememberLimit = 8

    /// The folders to offer: the agents' own projects, most recently active
    /// first, then folders picked before, without repeats and without
    /// Airlock's own workspace (always offered on its own line).
    public static func recent(sessions: [AgentSession], remembered: [String], workspace: String,
                              limit: Int = menuLimit) -> [String] {
        let fromSessions = sessions.sorted { $0.lastActivity > $1.lastActivity }.compactMap(\.cwd)
        var seen: Set<String> = [standardized(workspace)]
        var folders: [String] = []
        for folder in fromSessions + remembered {
            let path = standardized(folder)
            guard !path.isEmpty, path != "/", seen.insert(path).inserted else { continue }
            folders.append(path)
            if folders.count == limit { break }
        }
        return folders
    }

    /// The remembered list with `folder` at its head.
    public static func remember(_ folder: String, in list: [String], limit: Int = rememberLimit) -> [String] {
        let path = standardized(folder)
        return Array(([path] + list.map(standardized).filter { $0 != path }).prefix(limit))
    }

    /// The folder picked last, while it still exists; else Airlock's own
    /// workspace, which is where the prompt always opened.
    public static func chosen(stored: String?, workspace: String, exists: (String) -> Bool) -> String {
        if let stored, !stored.isEmpty, exists(stored) { return standardized(stored) }
        return standardized(workspace)
    }

    /// The command that starts Claude with `prompt`. The prompt rides as
    /// base64, so quotes, `$` and backticks reach Claude as typed and are
    /// never read by the shell.
    public static func claudeCommand(prompt: String?) -> String {
        guard let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "claude" }
        let b64 = Data(prompt.utf8).base64EncodedString()
        return "claude \"$(echo '\(b64)' | base64 --decode)\""
    }

    /// The shell line: into the folder, then Claude. Airlock's own workspace
    /// is made first, since the person may have deleted it; a project folder
    /// is never made — a missing one is said before anything opens.
    public static func shellLine(folder: String, prompt: String?, makesFolder: Bool) -> String {
        let quoted = shellQuoted(folder)
        let into = makesFolder ? "mkdir -p \(quoted) && cd \(quoted)" : "cd \(quoted)"
        return "\(into) && \(claudeCommand(prompt: prompt))"
    }

    /// The same, for a terminal started with a command rather than a shell:
    /// once Claude ends, a login shell takes the window, as in any terminal.
    public static func windowScript(folder: String, prompt: String?, makesFolder: Bool, shell: String) -> String {
        "\(shellLine(folder: folder, prompt: prompt, makesFolder: makesFolder)); exec \(shellQuoted(shell)) -l"
    }

    /// A folder as the menu says it: its own name.
    public static func label(_ folder: String) -> String {
        let name = URL(fileURLWithPath: folder).lastPathComponent
        return name.isEmpty ? folder : name
    }

    /// Single quotes for `sh`, with any quote inside closed and reopened.
    public static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A path as compared: `..` and `~` resolved, no trailing slash.
    public static func standardized(_ path: String) -> String {
        guard !path.isEmpty else { return path }
        let standard = (path as NSString).standardizingPath
        return standard.count > 1 && standard.hasSuffix("/") ? String(standard.dropLast()) : standard
    }
}
