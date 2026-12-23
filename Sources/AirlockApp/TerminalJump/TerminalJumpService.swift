import AppKit
import AirlockCore

/// Executes a `JumpStrategy` — activating the terminal and, where possible,
/// selecting the exact tab/pane the session lives in.
///
/// iTerm2 / Terminal.app use AppleScript (first use prompts for Automation
/// permission — expected, and user-initiated). tmux uses its CLI. External
/// processes run off the main thread so a slow terminal never stalls the UI.
///
/// **Every path reports how it went** (`TerminalTrouble`). They were fired
/// and forgotten: a refused Automation permission closed the panel as if the
/// jump had worked, a jump into tmux ran with no tmux on its PATH and said
/// nothing, and a session in Cursor fronted VS Code. Now a jump either lands
/// on the session's window or says plainly that it couldn't (AGT-10, AGT-11).
@MainActor
struct TerminalJumpService {
    func jump(to session: AgentSession) async -> TerminalTrouble? {
        switch TerminalJumpPlanner.plan(for: session) {
        case let .iterm(tty, _):
            return await runJumpScript(itermScript(tty: tty), app: Self.iTermName)
        case let .terminalApp(tty):
            return await runJumpScript(terminalScript(tty: tty), app: Self.terminalName)
        case let .tmux(pane, socket):
            return await jumpIntoTmux(pane: pane, socket: socket)
        case let .activate(app):
            return await bringForward(session, recordedApp: app)
        case .none:
            return await bringForward(session, recordedApp: nil)
        }
    }

    // MARK: - tmux

    /// Select the session's pane, in the terminal window that shows its tmux
    /// server, and bring that window forward — on its own tab in iTerm and
    /// Terminal.
    ///
    /// A tmux pane lives inside a terminal Airlock never heard of: the tmux
    /// server is a daemon, so nothing above the agent names an app. The
    /// window is the tmux CLIENT, and `list-clients` gives its process and
    /// tty, which do.
    private func jumpIntoTmux(pane: String, socket: String?) async -> TerminalTrouble? {
        guard TmuxJump.isPane(pane) else { return .windowNotFound(app: "tmux") }
        let server = TmuxJump.serverArguments(socket: socket)
        guard let named = await tmux(server + ["display-message", "-p", "-t", pane, "#{session_name}"]) else {
            // No such pane any more: closed, or the server is gone.
            return .windowNotFound(app: "tmux")
        }
        let sessionName = named.trimmingCharacters(in: .whitespacesAndNewlines)
        let clients = TmuxJump.clients(from: await tmux(server + ["list-clients", "-F", TmuxJump.clientFormat]) ?? "")
        guard let (client, switches) = TmuxJump.pickClient(clients, forSession: sessionName) else {
            return .tmuxNotAttached
        }
        if switches, await tmux(server + ["switch-client", "-c", client.tty, "-t", pane]) == nil {
            return .windowNotFound(app: "tmux")
        }
        guard await tmux(server + ["select-window", "-t", pane]) != nil,
              await tmux(server + ["select-pane", "-t", pane]) != nil else {
            return .windowNotFound(app: "tmux")
        }
        let clientPID = client.pid
        let host = await BlockingWork.run(qos: .userInitiated) {
            ProcessSnapshot.capture().flatMap { HostApp.name(above: clientPID, in: $0) }
        }
        switch host {
        case "iTerm":
            return await runJumpScript(itermScript(tty: client.tty), app: Self.iTermName)
        case "Terminal":
            return await runJumpScript(terminalScript(tty: client.tty), app: Self.terminalName)
        case let name?:
            guard let app = Self.runningApp(named: name), app.activate() else {
                return .windowNotFound(app: TerminalName.pretty(name) ?? name)
            }
            return await pickWindow(of: app, name: TerminalName.pretty(name) ?? name,
                                    folder: nil, conversation: nil)
        case nil:
            return .windowNotFound(app: "tmux")
        }
    }

    /// Run tmux with the folders Homebrew puts it in: an app started from
    /// Finder has no `/opt/homebrew/bin` on its PATH. As arguments, never
    /// through a shell line, so nothing in them is read as shell. Nil when
    /// tmux failed or could not be found.
    private func tmux(_ arguments: [String]) async -> String? {
        let script = #"PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"; exec tmux "$@""#
        return await BlockingWork.run(qos: .userInitiated) {
            BoundedProcess.output(executable: "/bin/sh", arguments: ["-c", script, "sh"] + arguments, timeout: 5)
                .map { String(decoding: $0, as: UTF8.self) }
        }
    }

    // MARK: - Any other app

    /// Bring the app the session runs in forward, then its window when it can
    /// be told apart from the others.
    ///
    /// The app is found the surest way first: the agent's own process when it
    /// is an app (Claude.app, Codex.app), then the app above the agent in the
    /// process tree NOW (which tells Cursor from VS Code, and finds Warp,
    /// whatever `TERM_PROGRAM` said when the session started), then the name
    /// the hook recorded. It is never launched: the agent runs in it, so an app
    /// that isn't running is a window that isn't there.
    private func bringForward(_ session: AgentSession, recordedApp: String?) async -> TerminalTrouble? {
        let shownName = TerminalName.pretty(recordedApp) ?? String(localized: "its terminal")
        guard let (app, name) = await hostApplication(of: session, recordedApp: recordedApp) else {
            return .windowNotFound(app: shownName)
        }
        guard app.activate() else { return .windowNotFound(app: name) }
        let folder = session.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        let conversation = session.titleExplicit == true ? session.title : nil
        return await pickWindow(of: app, name: name, folder: folder, conversation: conversation)
    }

    private func hostApplication(of session: AgentSession,
                                 recordedApp: String?) async -> (NSRunningApplication, String)? {
        if let pid = session.jumpTarget?.agentPID {
            if let own = NSRunningApplication(processIdentifier: pid), own.activationPolicy == .regular {
                return (own, own.localizedName ?? TerminalName.pretty(recordedApp) ?? "")
            }
            let host = await BlockingWork.run(qos: .userInitiated) {
                ProcessSnapshot.capture().flatMap { HostApp.name(above: pid, in: $0) }
            }
            if let host, let app = Self.runningApp(named: host) {
                return (app, TerminalName.pretty(host) ?? host)
            }
        }
        if let recordedApp, recordedApp != HostApp.unknown, let app = Self.runningApp(named: recordedApp) {
            return (app, TerminalName.pretty(recordedApp) ?? recordedApp)
        }
        return nil
    }

    /// A running app by the name a session carries: its bundle's name
    /// ("Cursor", "Warp"), its shown name ("Code" for VS Code), or what a
    /// `TERM_PROGRAM` value stands for.
    static func runningApp(named name: String) -> NSRunningApplication? {
        let names = Set([name, TerminalDetection.appName(forTermProgram: name)])
        return NSWorkspace.shared.runningApplications.first { app in
            guard app.activationPolicy == .regular else { return false }
            if let shown = app.localizedName, names.contains(shown) { return true }
            if let bundle = app.bundleURL?.deletingPathExtension().lastPathComponent, names.contains(bundle) { return true }
            return false
        }
    }

    /// The app is in front; now its window. One window: done. Several, and
    /// one title names the conversation or the folder (`WindowPick`): raise
    /// it. Several and no telling: say so, rather than claim the jump landed.
    ///
    /// Titles need Accessibility (window layouts and typing already ask for
    /// it). Without it the window list still counts the app's windows on
    /// screen, so one window is still a sure landing.
    private func pickWindow(of app: NSRunningApplication, name: String,
                            folder: String?, conversation: String?) async -> TerminalTrouble? {
        let pid = app.processIdentifier
        guard AXIsProcessTrusted() else {
            return Self.onScreenWindowCount(of: pid) > 1 ? .pickWindow(app: name) : nil
        }
        let windows = Self.titledWindows(of: pid)
        if windows.count <= 1 { return nil }
        guard let index = WindowPick.pick(titles: windows.map(\.title), folder: folder,
                                          conversation: conversation) else {
            return .pickWindow(app: name)
        }
        AXUIElementPerformAction(windows[index].window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(windows[index].window, kAXMainAttribute as CFString, kCFBooleanTrue)
        return nil
    }

    private static func titledWindows(of pid: pid_t) -> [(window: AXUIElement, title: String)] {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return [] }
        return windows.compactMap { window in
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &role)
            guard (role as? String) == (kAXStandardWindowSubrole as String) else { return nil }
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
            return (window, (title as? String) ?? "")
        }
    }

    private static func onScreenWindowCount(of pid: pid_t) -> Int {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return 0 }
        return list.filter {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
        }.count
    }

    /// Type a reply into the session's own tab or pane and send it. Only the
    /// routes `ReplyRoute` names: the terminals that take text for one exact
    /// place. The line and the Return go separately, because a terminal app
    /// that gets both at once can read them as a paste and leave it unsent.
    func send(_ line: String, by route: ReplyRoute) async -> TerminalTrouble? {
        let line = ReplyRoute.oneLine(line)
        guard !line.isEmpty else { return nil }
        let quoted = line.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        switch route {
        case let .iterm(tty):
            return await runAppleScript("""
            tell application "iTerm2"
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with s in sessions of t
                    if (tty of s) is "\(sanitize(tty))" then
                      tell s to write text "\(quoted)" newline NO
                      delay 0.15
                      tell s to write text ""
                      return
                    end if
                  end repeat
                end repeat
              end repeat
              error "no such session" number -1728
            end tell
            """, app: Self.iTermName)
        case let .terminalApp(tty):
            return await runAppleScript("""
            tell application "Terminal"
              repeat with w in windows
                repeat with t in tabs of w
                  if (tty of t) is "\(sanitize(tty))" then
                    do script "\(quoted)" in t
                    return
                  end if
                end repeat
              end repeat
              error "no such tab" number -1728
            end tell
            """, app: Self.terminalName)
        case let .tmux(pane, socket):
            // As arguments, never through a shell, so the words arrive as
            // typed. tmux reads a trailing ";" as the end of a command.
            let words = line.hasSuffix(";") ? String(line.dropLast()) + "\\;" : line
            let server = TmuxJump.serverArguments(socket: socket)
            guard await tmux(server + ["send-keys", "-t", pane, "-l", "--", words]) != nil,
                  await tmux(server + ["send-keys", "-t", pane, "Enter"]) != nil else {
                return .didNotSend(app: "tmux")
            }
            return nil
        }
    }

    /// The terminals as a person names them, for `TerminalTrouble`'s sentence.
    private static let iTermName = "iTerm"
    private static let terminalName = "Terminal"

    /// Open a NEW terminal window running `claude` in `folder`, optionally
    /// seeded with a prompt (the AI-first quick-prompt), in the terminal the
    /// person picked under it (`QuickPromptChoices`). A new window on purpose:
    /// never inject into a session the user already owns. The prompt is
    /// base64-wrapped (`QuickPromptFolders.claudeCommand`) so any text —
    /// quotes, `$`, backticks — reaches `claude` verbatim with no shell or
    /// AppleScript escaping hazards.
    ///
    /// Airlock's own folder is made first, since the person may have deleted
    /// it; a project folder that has gone is said, never made.
    func openTerminalRunningClaude(prompt: String? = nil, folder: String, isWorkspace: Bool,
                                   terminal: QuickTerminal, appPath: String?) async -> TerminalTrouble? {
        if isWorkspace {
            try? WorkspaceLayout.resolve().ensureExists()
        } else if !QuickPromptChoices.isFolder(folder) {
            return .folderMissing(folder: folder)
        }
        if terminal.takesAppleScript {
            let line = QuickPromptFolders.shellLine(folder: folder, prompt: prompt, makesFolder: isWorkspace)
            return await openTerminal(running: line, in: terminal == .iterm ? .iterm : .terminal)
        }
        let shell = Self.loginShell
        let script = QuickPromptFolders.windowScript(folder: folder, prompt: prompt,
                                                     makesFolder: isWorkspace, shell: shell)
        guard let appPath,
              let arguments = terminal.openArguments(appPath: appPath, folder: folder, shell: shell, script: script)
        else { return .didNotOpen(app: terminal.name) }
        let ran = await BlockingWork.run {
            BoundedProcess.output(executable: "/usr/bin/open", arguments: arguments, timeout: 10)
        }
        if ran == nil {
            Log.app.error("quick prompt: \(terminal.name, privacy: .public) did not open")
            return .didNotOpen(app: terminal.name)
        }
        return nil
    }

    /// The person's own shell, as their terminal would start it.
    private static var loginShell: String {
        if let shell = ProcessInfo.processInfo.environment["SHELL"], shell.hasPrefix("/") { return shell }
        return "/bin/zsh"
    }

    /// Open a NEW terminal window running a shell command, in whichever terminal
    /// the user has.
    ///
    /// A new window, always. Injecting into a session someone already owns would
    /// interleave with whatever is running in it — and the command is visible in
    /// their own shell, which is the point: nothing here installs anything
    /// behind the user's back, it hands them the command already typed.
    @discardableResult
    func openTerminal(running command: String, in terminal: QuickTerminal? = nil) async -> TerminalTrouble? {
        // Only `"` and `\` need escaping for the AppleScript string.
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let useITerm = terminal.map { $0 == .iterm } ?? (NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: QuickTerminal.iterm.bundleID) != nil)
        if useITerm {
            return await runAppleScript("""
            tell application "iTerm2"
              activate
              set w to (create window with default profile)
              tell current session of w to write text "\(escaped)"
            end tell
            """, app: Self.iTermName)
        } else {
            return await runAppleScript("""
            tell application "Terminal"
              activate
              do script "\(escaped)"
            end tell
            """, app: Self.terminalName)
        }
    }

    // MARK: - Scripts

    private func itermScript(tty: String?) -> String {
        guard let tty = sanitizeOrNil(tty) else {
            return #"tell application "iTerm2" to activate"#
        }
        return """
        tell application "iTerm2"
          activate
          repeat with w in windows
            repeat with t in tabs of w
              repeat with s in sessions of t
                try
                  if (tty of s) is "\(tty)" then
                    select w
                    tell t to select
                    tell s to select
                    return
                  end if
                end try
              end repeat
            end repeat
          end repeat
          error "no such session" number -1728
        end tell
        """
    }

    private func terminalScript(tty: String?) -> String {
        guard let tty = sanitizeOrNil(tty) else {
            return #"tell application "Terminal" to activate"#
        }
        return """
        tell application "Terminal"
          activate
          repeat with w in windows
            repeat with t in tabs of w
              try
                if (tty of t) is "\(tty)" then
                  set selected tab of w to t
                  set frontmost of w to true
                  return
                end if
              end try
            end repeat
          end repeat
          error "no such tab" number -1728
        end tell
        """
    }

    // MARK: - Execution

    /// In-process (NOT osascript subprocess) so the Apple event is sent by our
    /// entitled app and TCC grants "control iTerm/Terminal" to us — the same
    /// fix that unbroke Spotify. A subprocess is auto-denied under hardened
    /// runtime, which is why jump-back silently did nothing.
    ///
    /// The code goes to the log, never the script: it carries the command.
    private func runAppleScript(_ source: String, app: String) async -> TerminalTrouble? {
        switch await AppleScriptClient.perform(source) {
        case .ok:
            return nil
        case .failed(let code):
            Log.app.error("terminal script failed — code \(code, privacy: .private)")
            return TerminalTrouble(appleScriptCode: code, app: app)
        }
    }

    /// A jump's script: a tab that isn't there is a window not found, not a
    /// terminal that didn't answer.
    private func runJumpScript(_ source: String, app: String) async -> TerminalTrouble? {
        switch await AppleScriptClient.perform(source) {
        case .ok:
            return nil
        case .failed(let code):
            Log.app.error("jump script failed — code \(code, privacy: .private)")
            return TerminalTrouble(jumpScriptCode: code, app: app)
        }
    }

    // MARK: - Helpers

    /// Strip characters that could break out of the single-quoted shell / script
    /// context. tty and tmux-pane values are well-formed, but never trust input.
    private func sanitize(_ value: String) -> String {
        value.filter { !"'\"\n\r\\`$".contains($0) }
    }

    private func sanitizeOrNil(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        let cleaned = sanitize(value)
        return cleaned.isEmpty ? nil : cleaned
    }
}
