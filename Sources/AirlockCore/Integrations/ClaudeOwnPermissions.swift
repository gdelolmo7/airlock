import Foundation

/// What an agent's own permission settings would do with a call if Airlock
/// were not in front of it.
public enum OwnPermissionVerdict: Sendable, Equatable {
    /// It would run without asking anybody: one of the person's own allow
    /// rules, or something the agent never asks about (reading a file in the
    /// project, a to-do list, an edit in "accept edits" mode).
    case runsUnasked(reason: String)
    /// One of the agent's own deny rules refuses it, whatever a hook says.
    case refused(rule: String)
    /// It would ask, or Airlock cannot be sure it would not.
    case wouldAsk
}

/// Where the agents keep their settings on this Mac. A value, so tests can
/// point it at a temporary folder and never read the real ones.
public struct AgentSettingsLocations: Sendable, Equatable {
    /// The person's home folder: Claude's own settings are in `.claude` there.
    public var home: URL
    /// Where an organisation's settings live, if anywhere.
    public var managedFolder: URL?

    public init(home: URL, managedFolder: URL? = nil) {
        self.home = home
        self.managedFolder = managedFolder
    }

    public static func onThisMac() -> AgentSettingsLocations {
        AgentSettingsLocations(home: URL(fileURLWithPath: NSHomeDirectory()),
                               managedFolder: URL(fileURLWithPath: "/Library/Application Support/ClaudeCode"))
    }
}

/// Claude Code's own permission settings, read the way Claude reads them, so
/// the notch asks no more than Claude would.
///
/// **Wrong in one direction only.** Saying "Claude would ask" when it would
/// not costs a card, which is what every call got before this existed.
/// Saying "Claude would not ask" when it would lets the call through to a
/// prompt in the terminal, so every judgement here leans towards asking:
/// allow rules and Claude's built-in exceptions are matched strictly, deny and
/// ask rules generously, and a settings file that cannot be read means no
/// call is let through on Claude's say-so at all. The bridge also turns a
/// call it let through into a card if Claude does ask about it after all
/// (`BridgeServer`'s quiet passes).
///
/// What counts, from Claude Code's permissions documentation:
/// - Rules come from the organisation's settings, `~/.claude/settings.json`,
///   the project's `.claude/settings.json` and the repository's
///   `.claude/settings.local.json`. Deny is checked first, then ask, then
///   allow, across every file.
/// - Reads and searches inside the working folders (the project, plus
///   `additionalDirectories`) never ask; nor do the bookkeeping tools (to-do
///   lists, tasks, starting a helper).
/// - A built-in set of read-only shell commands never asks inside the working
///   folders, and in "accept edits" mode neither do edits, or `mkdir`,
///   `touch`, `mv` and `cp`, inside them.
/// - A compound command runs unasked only when every part of it would.
public enum ClaudeOwnPermissions {
    public static func verdict(for request: PermissionRequest, settings: AgentSettingsLocations) -> OwnPermissionVerdict {
        guard let cwd = request.context?.workingDirectory, cwd.hasPrefix("/"),
              let rules = Rules.load(cwd: cwd, settings: settings) else { return .wouldAsk }
        return evaluate(request, rules: rules, home: settings.home.path)
    }

    // MARK: - Rules

    struct Rule: Equatable {
        /// As written, for the line that names it.
        let text: String
        let tool: String
        let specifier: String?
        /// The folder a `/path` pattern starts from: the project for project
        /// settings, nil where that is not clear.
        let root: String?

        init?(_ text: String, root: String?) {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            self.text = trimmed
            self.root = root
            if let open = trimmed.firstIndex(of: "("), trimmed.hasSuffix(")") {
                tool = String(trimmed[..<open]).trimmingCharacters(in: .whitespaces)
                let inner = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)]
                specifier = String(inner)
            } else {
                tool = trimmed
                specifier = nil
            }
            guard !tool.isEmpty else { return nil }
        }
    }

    struct Rules {
        var allow: [Rule] = []
        var deny: [Rule] = []
        var ask: [Rule] = []
        /// `additionalDirectories`, as written.
        var directories: [(path: String, root: String?)] = []

        /// Every settings file Claude would read for a session in `cwd`. Nil
        /// when one exists and cannot be read: its deny rules are unknown.
        static func load(cwd: String, settings: AgentSettingsLocations) -> Rules? {
            let home = settings.home.path
            let repository = gitRoot(from: cwd) ?? cwd
            var files: [(url: URL, root: String?)] = []
            if let managed = settings.managedFolder {
                files.append((managed.appendingPathComponent("managed-settings.json"), nil))
            }
            files.append((URL(fileURLWithPath: home).appendingPathComponent(".claude/settings.json"), nil))
            files.append((URL(fileURLWithPath: cwd).appendingPathComponent(".claude/settings.json"), cwd))
            files.append((URL(fileURLWithPath: repository).appendingPathComponent(".claude/settings.local.json"), repository))

            var rules = Rules()
            var seen: Set<String> = []
            for file in files {
                let path = file.url.standardizedFileURL.path
                guard seen.insert(path).inserted, FileManager.default.fileExists(atPath: path) else { continue }
                guard let data = FileManager.default.contents(atPath: path),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return nil
                }
                guard let permissions = object["permissions"] as? [String: Any] else { continue }
                func list(_ key: String) -> [Rule] {
                    ((permissions[key] as? [Any]) ?? []).compactMap { ($0 as? String).flatMap { Rule($0, root: file.root) } }
                }
                rules.allow += list("allow")
                rules.deny += list("deny")
                rules.ask += list("ask")
                for case let directory as String in (permissions["additionalDirectories"] as? [Any]) ?? [] {
                    rules.directories.append((directory, file.root))
                }
            }
            return rules
        }

        /// The repository root above `cwd`, where Claude reads the local
        /// settings file from.
        static func gitRoot(from cwd: String) -> String? {
            var url = URL(fileURLWithPath: cwd).standardizedFileURL
            while true {
                if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) { return url.path }
                let parent = url.deletingLastPathComponent()
                if parent.path == url.path { return nil }
                url = parent
            }
        }
    }

    // MARK: - Deciding

    /// The call as the rules see it.
    struct Call {
        let tool: String
        let mode: String?
        let cwd: String
        let home: String
        /// The file or folder, made absolute and real. The working folder for
        /// a search that names none.
        let path: String?
        let command: String?
        let url: String?
        let subagent: String?
        /// The working folders, made real.
        let folders: [String]
    }

    static let readers: Set<String> = ["Read", "Glob", "Grep", "LSP", "NotebookRead", "LS"]
    static let editors: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit"]
    /// Tools Claude never asks about: bookkeeping, and starting a helper
    /// (whose own calls are asked about one by one).
    static let neverAsks: Set<String> = [
        "Agent", "Task", "TodoWrite", "TaskCreate", "TaskGet", "TaskList", "TaskUpdate", "TaskStop",
        "KillShell", "BashOutput", "TaskOutput", "ToolSearch", "CronCreate", "CronDelete", "CronList",
        "ListMcpResourcesTool", "ReadMcpResourceTool", "WaitForMcpServers",
    ]
    /// Modes in which Claude asks before most things. The others never reach
    /// a card at PreToolUse (`ClaudeStyleHookDecoder.nonGatingModes`).
    static let askingModes: Set<String> = ["default", "manual", "acceptEdits"]

    static func evaluate(_ request: PermissionRequest, rules: Rules, home: String) -> OwnPermissionVerdict {
        guard let context = request.context, let cwd = context.workingDirectory else { return .wouldAsk }
        let tool = request.toolName
        // A question is a question in every mode, and a plan is approved
        // where it can be read.
        if tool == ClaudeStyleHookDecoder.questionTool || tool == ClaudeStyleHookDecoder.planTool { return .wouldAsk }

        var folders = [real(cwd)]
        for (directory, root) in rules.directories {
            if let absolute = absolutePath(directory, cwd: root ?? cwd, home: home) { folders.append(real(absolute)) }
        }
        var path = context.path.flatMap { absolutePath($0, cwd: cwd, home: home) }.map(real)
        if path == nil, readers.contains(tool) { path = real(cwd) }
        let call = Call(tool: tool, mode: context.permissionMode, cwd: real(cwd), home: home, path: path,
                        command: request.command, url: context.url, subagent: context.subagent,
                        folders: folders)

        if let rule = rules.deny.first(where: { covers($0, call) }) { return .refused(rule: rule.text) }
        if rules.ask.contains(where: { covers($0, call) }) { return .wouldAsk }
        guard let mode = call.mode, askingModes.contains(mode) else { return .wouldAsk }
        return runsUnasked(call, allow: rules.allow).map { .runsUnasked(reason: $0) } ?? .wouldAsk
    }

    /// Why the call would run without a prompt, or nil when it would ask.
    static func runsUnasked(_ call: Call, allow: [Rule]) -> String? {
        let tool = call.tool
        if tool == "Bash" { return bashRunsUnasked(call, allow: allow) }
        if let rule = allow.first(where: { allows($0, call) }) { return "allow rule \(rule.text)" }
        if neverAsks.contains(tool) { return "never asks" }
        if readers.contains(tool), let path = call.path, inside(path, call.folders) { return "read in the working folder" }
        if editors.contains(tool), call.mode == "acceptEdits", let path = call.path,
           inside(path, call.folders), !isProtected(path, call) {
            return "edit in accept-edits mode"
        }
        return nil
    }

    // MARK: Allow rules (strict)

    static func allows(_ rule: Rule, _ call: Call) -> Bool {
        let tool = call.tool
        if tool.hasPrefix("mcp__") {
            guard rule.specifier == nil else { return false }
            return mcpAllowMatches(rule.tool, tool)
        }
        guard rule.tool == tool || (editors.contains(tool) && rule.tool == "Edit") else { return false }
        guard let spec = rule.specifier else {
            // A bare file tool reaches everywhere, but never a protected path.
            if editors.contains(tool), let path = call.path { return !isProtected(path, call) }
            return true
        }
        switch tool {
        case "WebFetch":
            guard spec.hasPrefix("domain:"), let host = host(of: call.url) else { return false }
            return hostMatches(String(spec.dropFirst("domain:".count)), host)
        case _ where readers.contains(tool) || editors.contains(tool):
            guard let path = call.path else { return false }
            if editors.contains(tool), isProtected(path, call) { return false }
            if spec == "*" || spec == "**" { return inside(path, call.folders) }
            guard let pattern = anchoredPatterns(spec, rule: rule, call: call, strict: true).first else { return false }
            return globMatches(pattern, path)
        default:
            return false
        }
    }

    /// Allow globs count only after a literal `mcp__<server>__`.
    static func mcpAllowMatches(_ ruleTool: String, _ tool: String) -> Bool {
        if ruleTool == tool { return true }
        let parts = ruleTool.components(separatedBy: "__")
        if parts.count == 2, parts[0] == "mcp", !parts[1].contains("*") { return tool.hasPrefix(ruleTool + "__") }
        guard parts.count >= 3, parts[0] == "mcp", !parts[1].isEmpty, !parts[1].contains("*") else { return false }
        return globMatches(ruleTool, tool, slashes: false)
    }

    // MARK: Deny and ask rules (generous)

    /// Whether a deny or ask rule could cover the call. In doubt, yes.
    static func covers(_ rule: Rule, _ call: Call) -> Bool {
        let tool = call.tool
        let named = globMatches(rule.tool, tool, slashes: false, caseInsensitive: false)
            || (rule.tool.hasPrefix("mcp__") && tool.hasPrefix(rule.tool))
        let family: Set<String>
        switch rule.tool {
        case "Read": family = readers.union(editors)
        case "Edit", "Write", "MultiEdit", "NotebookEdit": family = editors
        case "Bash": family = ["Bash", "Monitor"]
        case "Agent", "Task": family = ["Agent", "Task"]
        default: family = [rule.tool]
        }
        guard named || (rule.specifier != nil && family.contains(tool)) else { return false }
        guard let spec = rule.specifier?.trimmingCharacters(in: .whitespaces), spec != "*", !spec.isEmpty else { return true }
        switch rule.tool {
        case "Read", "Edit":
            guard let path = call.path else { return true }
            return anchoredPatterns(spec, rule: rule, call: call, strict: false).contains { pattern in
                pathOrFolderMatches(pattern, path, basenameOnly: !spec.contains("/"))
            }
        case "Bash":
            guard let command = call.command else { return true }
            return bashCovers(spec, command)
        case "WebFetch":
            guard spec.hasPrefix("domain:"), let host = host(of: call.url) else { return true }
            return hostMatches(String(spec.dropFirst("domain:".count)), host)
        case "Agent", "Task":
            guard !spec.contains(":"), let subagent = call.subagent else { return true }
            return subagent == spec
        default:
            return true
        }
    }

    // MARK: - Shell commands

    /// The parts of a command, split where Claude splits them. Nil when the
    /// command does anything this cannot follow: substitutions, subshells,
    /// redirects to files, comments, or a dangling operator.
    static func strictParts(_ command: String) -> [String]? {
        guard command.count <= 10_000 else { return nil }
        var parts: [String] = []
        var current = ""
        var quote: Character?
        /// The operator that ended the last part, while nothing follows it.
        var pending: String?
        let chars = Array(command)
        var i = 0
        func finish(_ op: String) -> Bool {
            let part = current.trimmingCharacters(in: .whitespaces)
            current = ""
            guard !part.isEmpty else { return false }
            parts.append(part)
            pending = op
            return true
        }
        while i < chars.count {
            let c = chars[i]
            if c != " " && c != "\t" && !(quote == nil && ";\n&|".contains(c)) { pending = nil }
            if let open = quote {
                if c == open {
                    quote = nil
                } else if open == "\"" {
                    if c == "`" || (c == "$" && i + 1 < chars.count && chars[i + 1] == "(") { return nil }
                    if c == "\\", i + 1 < chars.count {
                        current.append(c)
                        current.append(chars[i + 1])
                        i += 2
                        continue
                    }
                }
                current.append(c)
                i += 1
                continue
            }
            switch c {
            case "'", "\"":
                quote = c
                current.append(c)
            case "\\":
                guard i + 1 < chars.count, chars[i + 1] != "\n" else { return nil }
                current.append(c)
                i += 1
                current.append(chars[i])
            case "`", "(", ")", "{", "}", "<":
                return nil
            case "$":
                if i + 1 < chars.count, chars[i + 1] == "(" { return nil }
                current.append(c)
            case "#":
                if current.isEmpty || current.last == " " { return nil }
                current.append(c)
            case ">":
                // Only a redirect that writes no file: `2>&1`, `>/dev/null`.
                if let last = current.last, last.isNumber || last == "&" { current.removeLast() }
                var j = i + 1
                if j < chars.count, chars[j] == ">" { j += 1 }
                if j < chars.count, chars[j] == "&" {
                    j += 1
                    guard j < chars.count, chars[j].isNumber else { return nil }
                    i = j + 1
                    continue
                }
                while j < chars.count, chars[j] == " " { j += 1 }
                let target = Array("/dev/null")
                guard j + target.count <= chars.count, Array(chars[j..<(j + target.count)]) == target else { return nil }
                j += target.count
                guard j == chars.count || " ;&|\n".contains(chars[j]) else { return nil }
                i = j
                continue
            case ";", "\n":
                guard finish(String(c)) else { return nil }
            case "&", "|":
                var op = String(c)
                if i + 1 < chars.count, chars[i + 1] == "&" || chars[i + 1] == "|" {
                    op.append(chars[i + 1])
                    i += 1
                }
                guard finish(op) else { return nil }
            default:
                current.append(c)
            }
            i += 1
        }
        guard quote == nil else { return nil }
        let last = current.trimmingCharacters(in: .whitespaces)
        if last.isEmpty {
            // `cmd &` runs one command in the background, and `cmd;` ends one;
            // `npm test &&` with nothing after is a command Claude cannot split.
            guard let op = pending, op == "&" || op == ";" || op == "\n" else { return nil }
        } else {
            parts.append(last)
        }
        return parts
    }

    /// Words of one part, quotes taken off. Nil if a word holds an expansion.
    static func words(_ part: String) -> [(text: String, quoted: Bool)] {
        var result: [(String, Bool)] = []
        var current = ""
        var quoted = false
        var quote: Character?
        var started = false
        var iterator = Array(part).makeIterator()
        while let c = iterator.next() {
            if let open = quote {
                if c == open { quote = nil } else { current.append(c) }
                continue
            }
            switch c {
            case "'", "\"":
                quote = c
                quoted = true
                started = true
            case "\\":
                if let next = iterator.next() { current.append(next) }
                started = true
            case " ", "\t":
                if started { result.append((current, quoted)) }
                current = ""
                quoted = false
                started = false
            default:
                current.append(c)
                started = true
            }
        }
        if started { result.append((current, quoted)) }
        return result
    }

    static func bashRunsUnasked(_ call: Call, allow: [Rule]) -> String? {
        guard let command = call.command, let parts = strictParts(command), !parts.isEmpty else { return nil }
        var reasons: [String] = []
        for part in parts {
            if let rule = allow.first(where: { $0.tool == "Bash" && bashAllows($0.specifier, part) }) {
                reasons.append("allow rule \(rule.text)")
            } else if readOnlyCommand(part, call) {
                reasons.append("read-only command")
            } else {
                return nil
            }
        }
        return Array(NSOrderedSet(array: reasons)).compactMap { $0 as? String }.joined(separator: ", ")
    }

    /// A Bash allow rule against one part, matched as Claude matches it and
    /// no wider: the text as written, `*` for any text, a trailing ` *` (or
    /// `:*`) also matching the bare command.
    static func bashAllows(_ specifier: String?, _ part: String) -> Bool {
        guard var spec = specifier else { return true }
        if spec == "*" { return true }
        if spec.hasSuffix(":*") { spec = String(spec.dropLast(2)) + " *" }
        let first = words(part).first?.text ?? ""
        let exactOnly = ["watch", "setsid", "ionice", "flock", "env", "sudo", "xargs", "sh", "bash", "zsh", "eval", "exec"]
            .contains(first)
            || first.contains("=")
            || (first == "find" && part.range(of: #"-(exec|execdir|ok|okdir|delete|fprint|fprintf|fls|files0-from)\b"#,
                                              options: .regularExpression) != nil)
        if exactOnly { return spec == part }
        let pieces = spec.components(separatedBy: "*")
        if pieces.count == 2, pieces[1].isEmpty, pieces[0].hasSuffix(" ") {
            let prefix = String(pieces[0].dropLast())
            return part == prefix || part.hasPrefix(prefix + " ")
        }
        let pattern = "^" + pieces.map(NSRegularExpression.escapedPattern(for:)).joined(separator: ".*") + "$"
        return part.range(of: pattern, options: .regularExpression) != nil
    }

    /// Claude's built-in read-only commands, on paths inside the working
    /// folders — a cautious subset. In "accept edits" mode, also the simple
    /// file commands it accepts there.
    static func readOnlyCommand(_ part: String, _ call: Call) -> Bool {
        let all = words(part)
        guard let first = all.first?.text else { return false }
        let args = Array(all.dropFirst())
        func pathsInside(_ list: [(text: String, quoted: Bool)], hiddenAllowed: Bool = true) -> Bool {
            list.allSatisfy { word in
                if word.text.hasPrefix("-") { return true }
                guard !word.text.contains("$"), !word.text.hasPrefix("~"),
                      let absolute = absolutePath(word.text, cwd: call.cwd, home: call.home) else { return false }
                let path = real(absolute)
                return inside(path, call.folders) && (hiddenAllowed || !isProtected(path, call))
            }
        }
        switch first {
        case "pwd":
            return args.isEmpty
        case "echo":
            return !args.contains { $0.text.contains("$") }
        case "ls", "cat", "head", "tail", "wc", "stat", "du", "diff":
            return pathsInside(args)
        case "which":
            return args.allSatisfy { !$0.text.hasPrefix("-") || $0.text == "-a" }
        case "grep":
            // An unquoted glob could expand into a flag.
            guard !args.contains(where: { !$0.quoted && $0.text.contains(where: { "*?[".contains($0) }) }) else { return false }
            return pathsInside(args)
        case "git":
            guard let sub = args.first?.text, ["status", "diff", "log", "show"].contains(sub) else { return false }
            return args.dropFirst().allSatisfy { word in
                !word.text.contains("--output") && !word.text.contains("--ext-diff") && !word.text.hasPrefix("-c")
                    && !word.text.hasPrefix("/") && !word.text.hasPrefix("~") && !word.text.contains("..")
                    && !word.text.contains("$")
            }
        case "mkdir", "touch", "mv", "cp":
            return call.mode == "acceptEdits" && !args.isEmpty && pathsInside(args, hiddenAllowed: false)
        default:
            return false
        }
    }

    /// Whether a deny or ask rule's command pattern could match any part of
    /// the command, wherever it hides: split on every operator and bracket,
    /// with leading variables and wrappers taken off.
    static func bashCovers(_ specifier: String, _ command: String) -> Bool {
        var spec = specifier
        if spec.hasSuffix(":*") { spec = String(spec.dropLast(2)) + " *" }
        let pieces = spec.components(separatedBy: "*").map(NSRegularExpression.escapedPattern(for:))
        var pattern = pieces.joined(separator: ".*")
        if pieces.count == 2, pieces[1].isEmpty, spec.hasSuffix(" *") {
            pattern = String(pieces[0].dropLast()) + "(?:\\s.*)?"
        }
        let anchored = "^" + pattern + "$"
        let separators = CharacterSet(charactersIn: ";&|\n()`{}")
        let wrappers: Set<String> = ["timeout", "time", "nice", "nohup", "stdbuf", "command", "builtin",
                                     "noglob", "xargs", "env", "sudo", "exec"]
        var candidates = [command]
        for raw in command.components(separatedBy: separators) {
            // Leading assignments and wrappers come off, then what they run
            // is tried too; a wrapper's own options and numbers go with it.
            var tokens = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            var afterWrapper = false
            candidates.append(tokens.joined(separator: " "))
            while let head = tokens.first {
                if wrappers.contains(head) {
                    afterWrapper = true
                } else if head.contains("="), !head.hasPrefix("-") {
                    // An assignment.
                } else if afterWrapper, head.hasPrefix("-") || head.allSatisfy({ $0.isNumber || $0 == "." }) {
                    // `timeout 30`, `nice -n 5`.
                } else {
                    break
                }
                tokens.removeFirst()
                candidates.append(tokens.joined(separator: " "))
            }
        }
        return candidates.contains { $0.range(of: anchored, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    // MARK: - Paths

    /// `path` as an absolute path: `~/` from home, relative from `cwd`.
    static func absolutePath(_ path: String, cwd: String, home: String) -> String? {
        if path.hasPrefix("/") { return path }
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        if path.hasPrefix("~") { return nil }
        return (cwd as NSString).appendingPathComponent(path)
    }

    /// The path with `.`/`..` and symlinks resolved, as far as it exists.
    static func real(_ path: String) -> String {
        let standard = URL(fileURLWithPath: path).standardizedFileURL
        var existing = standard
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" {
            rest.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in rest { resolved.appendPathComponent(component) }
        return resolved.standardizedFileURL.path
    }

    static func inside(_ path: String, _ folders: [String]) -> Bool {
        folders.contains { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }

    /// A path Claude asks about even when edits are otherwise accepted:
    /// read cautiously as anything with a hidden part (`.git`, `.claude`,
    /// `.env`, a shell profile) below the working folder it is in, or
    /// anywhere outside them.
    static func isProtected(_ path: String, _ call: Call) -> Bool {
        let base = call.folders.filter { path.hasPrefix($0 + "/") }.max(by: { $0.count < $1.count })
        let relative = base.map { String(path.dropFirst($0.count + 1)) } ?? path
        return relative.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    /// The absolute patterns a `Read(…)`/`Edit(…)` specifier stands for.
    /// Strict: the one Claude documents. Generous: every folder it could
    /// mean, for a deny or ask rule.
    static func anchoredPatterns(_ spec: String, rule: Rule, call: Call, strict: Bool) -> [String] {
        var bases: [(base: String, rest: String)] = []
        if spec.hasPrefix("//") {
            bases = [("", String(spec.dropFirst(1)))]
        } else if spec.hasPrefix("~/") {
            bases = [(call.home, String(spec.dropFirst(1)))]
        } else if spec.hasPrefix("/") {
            let roots = strict ? [rule.root].compactMap { $0 } : [rule.root, call.cwd, call.home].compactMap { $0 }
            bases = roots.map { ($0, spec) }
        } else {
            let rest = spec.hasPrefix("./") ? String(spec.dropFirst(1)) : "/" + spec
            // gitignore: a pattern with no slash matches at any depth.
            bases = [(call.cwd, spec.contains("/") || !strict ? rest : "/**" + rest)]
        }
        return bases.map { real($0.base.isEmpty ? "/" : $0.base) + $0.rest }
            .map { $0.replacingOccurrences(of: "//", with: "/") }
    }

    /// Generous: the path, or any folder it is in, matches; or for a pattern
    /// with no slash, any one part of the path does.
    static func pathOrFolderMatches(_ pattern: String, _ path: String, basenameOnly: Bool) -> Bool {
        // `folder/**` also stands for the folder itself, so a search of it counts.
        if pattern.hasSuffix("/**"), globMatches(String(pattern.dropLast(3)), path, caseInsensitive: true) { return true }
        var candidate = path
        while true {
            if globMatches(pattern, candidate, caseInsensitive: true) { return true }
            let parent = (candidate as NSString).deletingLastPathComponent
            if parent == candidate || parent.isEmpty { break }
            candidate = parent
        }
        if basenameOnly {
            let name = (pattern as NSString).lastPathComponent
            return path.split(separator: "/").contains { globMatches(name, String($0), slashes: false, caseInsensitive: true) }
        }
        return false
    }

    /// gitignore-style: `**` crosses folders, `*` and `?` do not.
    static func globMatches(_ pattern: String, _ text: String, slashes: Bool = true, caseInsensitive: Bool = false) -> Bool {
        var regex = "^"
        let chars = Array(pattern)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "*" {
                if i + 1 < chars.count, chars[i + 1] == "*" {
                    if i + 2 < chars.count, chars[i + 2] == "/" { regex += "(?:.*/)?"; i += 3 } else { regex += ".*"; i += 2 }
                    continue
                }
                regex += slashes ? "[^/]*" : ".*"
            } else if c == "?" {
                regex += slashes ? "[^/]" : "."
            } else {
                regex += NSRegularExpression.escapedPattern(for: String(c))
            }
            i += 1
        }
        regex += "$"
        var options: String.CompareOptions = [.regularExpression]
        if caseInsensitive { options.insert(.caseInsensitive) }
        return text.range(of: regex, options: options) != nil
    }

    // MARK: - Addresses

    static func host(of url: String?) -> String? {
        url.flatMap { URL(string: $0)?.host?.lowercased() }
    }

    /// `WebFetch(domain:…)`: `*` alone is every host, a leading `*.` any
    /// subdomain, and elsewhere `*` one label.
    static func hostMatches(_ pattern: String, _ host: String) -> Bool {
        func clean(_ text: String) -> String {
            var text = text.lowercased()
            while text.hasSuffix(".") { text.removeLast() }
            return text
        }
        let pattern = clean(pattern.trimmingCharacters(in: .whitespaces))
        let host = clean(host)
        if pattern == "*" { return true }
        if pattern.hasPrefix("*.") { return host.hasSuffix(String(pattern.dropFirst(1))) }
        let wanted = pattern.split(separator: ".")
        let labels = host.split(separator: ".")
        guard wanted.count == labels.count else { return false }
        return zip(wanted, labels).allSatisfy { $0 == "*" || $0 == $1 }
    }
}
