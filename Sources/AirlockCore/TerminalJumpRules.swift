import Foundation

/// Where a session lives, read by the hook from its environment and the
/// processes above it. Pure, so every terminal's quirks are pinned by tests
/// rather than by a live Mac.
public enum TerminalDetection {
    /// The terminals whose own name is the most precise thing known: Airlock
    /// can pick their exact tab by tty.
    static let precise: Set<String> = ["iTerm.app", "Apple_Terminal"]

    /// - Parameters:
    ///   - environment: the hook's environment.
    ///   - tty: the agent's controlling terminal, when the process table had it.
    ///   - hostApp: the app above the agent in the process tree (`HostApp`).
    ///
    /// **Inside tmux, tmux is the place** (AGT-10): `$TMUX` is set, and the
    /// pane is `$TMUX_PANE`. tmux started from iTerm keeps iTerm's
    /// `ITERM_SESSION_ID`, which used to be recorded instead of the pane, and
    /// tmux older than 3.2 does not set `TERM_PROGRAM` at all.
    ///
    /// **Otherwise the app above the agent wins over `TERM_PROGRAM`**, except
    /// for iTerm and Terminal (AGT-11): Cursor and Windsurf say `vscode`, which
    /// fronted VS Code; Warp says `WarpTerminal`, which is no app's name.
    public static func detect(environment env: [String: String], tty: String?,
                              hostApp: String?) -> TerminalInfo {
        let tty = tty ?? nonEmpty(env["TTY"])
        if nonEmpty(env["TMUX"]) != nil, let pane = nonEmpty(env["TMUX_PANE"]) {
            return TerminalInfo(app: "tmux", tty: tty, sessionID: pane,
                                tmuxSocket: TmuxJump.socket(fromTMUX: env["TMUX"]))
        }
        let program = nonEmpty(env["TERM_PROGRAM"])
        if let program, precise.contains(program) {
            return TerminalInfo(app: program, tty: tty,
                                sessionID: program == "iTerm.app" ? nonEmpty(env["ITERM_SESSION_ID"]) : nil)
        }
        let app = nonEmpty(hostApp) ?? program.map(appName(forTermProgram:)) ?? HostApp.unknown
        return TerminalInfo(app: app, tty: tty)
    }

    /// The app a `TERM_PROGRAM` value belongs to, when nothing better is known.
    public static func appName(forTermProgram program: String) -> String {
        switch program {
        case "vscode": return "Code"
        case "WarpTerminal": return "Warp"
        case "ghostty": return "Ghostty"
        default: return program.replacingOccurrences(of: ".app", with: "")
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }
}

/// The pieces of a jump into tmux that can be decided without running tmux.
public enum TmuxJump {
    /// `$TMUX` is "socket,server-pid,session": the socket is the first part.
    public static func socket(fromTMUX value: String?) -> String? {
        guard let value, let first = value.split(separator: ",", omittingEmptySubsequences: false).first,
              first.hasPrefix("/") else { return nil }
        return String(first)
    }

    /// A pane id as tmux writes it: `%` and digits. Anything else is not
    /// handed to tmux at all.
    public static func isPane(_ value: String) -> Bool {
        guard value.hasPrefix("%"), value.count > 1 else { return false }
        return value.dropFirst().allSatisfy(\.isASCII) && value.dropFirst().allSatisfy(\.isNumber)
    }

    /// The arguments every tmux command starts with: the server's socket when
    /// it is not the default one.
    public static func serverArguments(socket: String?) -> [String] {
        guard let socket, socket.hasPrefix("/"), !socket.contains("\n") else { return [] }
        return ["-S", socket]
    }

    /// What `list-clients` is asked to print, one client a line.
    public static let clientFormat = "#{client_pid}\t#{client_tty}\t#{client_session}\t#{client_activity}"

    /// A terminal window showing a tmux session.
    public struct Client: Equatable, Sendable {
        public let pid: Int32
        public let tty: String
        public let session: String
        public let activity: Int

        public init(pid: Int32, tty: String, session: String, activity: Int) {
            self.pid = pid
            self.tty = tty
            self.session = session
            self.activity = activity
        }
    }

    public static func clients(from output: String) -> [Client] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 4, let pid = Int32(fields[0]), !fields[1].isEmpty else { return nil }
            return Client(pid: pid, tty: fields[1], session: fields[2], activity: Int(fields[3]) ?? 0)
        }
    }

    /// Which window to bring the pane up in: the latest used one already
    /// showing its session; else the latest used one of any session, which
    /// is then switched to it (`switches`). Nil when no terminal is attached
    /// to the server at all.
    public static func pickClient(_ clients: [Client], forSession session: String) -> (client: Client, switches: Bool)? {
        if let showing = clients.filter({ $0.session == session }).max(by: { $0.activity < $1.activity }) {
            return (showing, false)
        }
        if let any = clients.max(by: { $0.activity < $1.activity }) { return (any, true) }
        return nil
    }
}

/// Which of an app's windows a session is in, from the windows' titles.
///
/// For the terminals and editors Airlock cannot ask for a tab by tty (Ghostty,
/// VS Code, Cursor, Warp, Orca…): an editor's title ends with its folder, and
/// Claude Code titles its terminal after the conversation.
public enum WindowPick {
    /// The index of the one window that is the session's, or nil when none is
    /// or more than one could be. The conversation's name is tried first, as
    /// the more particular; the folder second.
    public static func pick(titles: [String], folder: String?, conversation: String?) -> Int? {
        for needle in [conversation, folder] {
            guard let needle = needle?.trimmingCharacters(in: .whitespaces), needle.count >= 3 else { continue }
            let matches = titles.indices.filter { titles[$0].localizedCaseInsensitiveContains(needle) }
            if matches.count == 1 { return matches[0] }
            if matches.count > 1 { return nil }
        }
        return nil
    }
}
