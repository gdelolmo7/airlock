import Foundation

/// One rule you could write for a request, and what it would cover.
public struct RuleCandidate: Equatable, Sendable, Identifiable {
    /// Full rule text, e.g. `Bash(git log *)`.
    public let text: String
    /// Plain language, for a button label or a picker row.
    public let summary: String
    /// True for the literal, one-command-only rule.
    public let isExact: Bool
    /// How far it reaches, in a form a sentence can be built from — see
    /// `RuleGeneralizer.sentence`.
    public let reach: Reach

    /// What a rule covers.
    public enum Reach: Equatable, Sendable {
        /// This one command, or this one file.
        case exact
        /// Every use of the tool: it has nothing to narrow by.
        case anyUse
        /// Every command starting with these words, `git log`.
        case command(prefix: String)
        /// Every file in this folder and every folder under it (`*` crosses
        /// `/`). `name` is the folder's own name, `path` the whole of it.
        case folder(name: String, path: String)
        /// Every file with this extension, in any folder.
        case fileType(String)
        /// Built elsewhere (a suggestion's literal rule, a deny): no sentence
        /// beyond its summary.
        case other
    }

    public var id: String { text }

    public init(text: String, summary: String, isExact: Bool, reach: Reach? = nil) {
        self.text = text
        self.summary = summary
        self.isExact = isExact
        self.reach = reach ?? (isExact ? .exact : .other)
    }
}

/// Turns "allow this exact thing" into "allow this kind of thing".
///
/// `PolicyRule.exactRuleText` writes the command verbatim, which for anything
/// longer than `npm test` produces a rule that can never match again. Real
/// evidence, from this repo's own policy file:
///
///     - Bash(echo "=== ~/.codex/hooks.json (pre-existing, failing to parse) ===" && ls -la …)
///
/// One Always click, one permanently dead rule, and you get asked the same kind
/// of question forever. A policy file that only accumulates is a policy file
/// nobody trusts.
///
/// Pure, and the invariant under test is simple and absolute: **every candidate
/// must match the request it was derived from.** A "generalisation" that fails
/// to cover the very command you just approved is worse than the literal rule,
/// because it looks like it worked.
public enum RuleGeneralizer {
    /// Narrowest first. Element 0 is always the exact rule, so there is always
    /// something to write.
    public static func candidates(for request: PermissionRequest) -> [RuleCandidate] {
        let hasSubject = !(PolicyRule.subject(of: request) ?? "").isEmpty
        let exact = RuleCandidate(text: PolicyRule.exactRuleText(for: request),
                                  summary: exactSummary(for: request),
                                  isExact: true, reach: hasSubject ? .exact : .anyUse)
        guard let subject = PolicyRule.subject(of: request), !subject.isEmpty else {
            return [exact] // tool-only rule; there is nothing to widen
        }

        // Asked of the request as it arrived. `subject` has had its newlines
        // turned into spaces, and a newline ends a shell command as surely as
        // `;` does: a two-line command read as one line was widened into
        // `Bash(git status # now the diff git *)`, a rule for nothing.
        let wider = request.toolName == "Bash"
            ? (PolicyRule.escapesWildcard(request) ? [] : commandCandidates(tool: request.toolName, command: subject))
            : pathCandidates(tool: request.toolName, path: subject)
        return [exact] + wider
    }

    /// What "Always" offers first, before anyone picks narrower or wider.
    ///
    /// **It used to be the first widening, whatever it was**, so one click on
    /// `rm build/tmp.txt` saved `Bash(rm *)`, on `npm install` every npm
    /// command (publish included), and on a file in the home folder every
    /// file in it. Now it is a widening only where the widening is still
    /// narrow:
    ///
    /// - a command family of two words or more (`git log *`, `npm test *`),
    ///   never a bare program (`npm *`);
    /// - a folder inside the session's project, below its top folder, with
    ///   nothing hidden on the way (`.git`, `.claude`);
    ///
    /// and the exact rule otherwise. The card shows what it will save, in
    /// words, and offers the wider ones as a choice.
    public static func recommended(for request: PermissionRequest, projectRoot: String? = nil) -> RuleCandidate {
        let all = candidates(for: request)
        return all[preferredIndex(in: all, projectRoot: projectRoot)]
    }

    /// The index `recommended` picks among `candidates`, for a list built
    /// elsewhere (a suggestion's) or a picker that starts on it.
    public static func preferredIndex(in candidates: [RuleCandidate], projectRoot: String?) -> Int {
        for (index, candidate) in candidates.enumerated() where index > 0 {
            switch candidate.reach {
            case let .command(prefix) where prefix.split(separator: " ").count >= 2:
                return index
            case let .folder(_, path) where isWellInside(path, projectRoot: projectRoot):
                return index
            default:
                continue
            }
        }
        return 0
    }

    /// A folder strictly below the project's top folder, with no hidden
    /// folder between the two.
    static func isWellInside(_ folder: String, projectRoot: String?) -> Bool {
        guard let projectRoot else { return false }
        let root = URL(fileURLWithPath: projectRoot).standardized.path
        let folder = URL(fileURLWithPath: folder).standardized.path
        guard root != "/", folder.hasPrefix(root + "/") else { return false }
        return !folder.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") }
    }

    // MARK: - Shell commands

    /// Anything that chains, pipes, redirects or substitutes.
    ///
    /// These get no generalisation at all, and the reason is safety rather than
    /// difficulty. The rule's subject is the *whole* line, so widening the first
    /// token of `echo hi && rm -rf /` to `echo *` would produce a rule that
    /// auto-approves every command anyone ever appends to an echo. The honest
    /// answer for a compound command is that only the literal rule is safe —
    /// which also means it will rarely match, and that is the correct trade.
    ///
    /// A lone `&` is here too: it sends the command before it to the
    /// background and starts the next one, so `git log & rm -f -r ~/Documents`
    /// is two commands, and `Bash(git log *)` used to approve both. (It also
    /// covers `&&`, `|&` and `2>&1`.)
    static let compoundMarkers = ["&&", "&", "||", ";", "|", "$(", "`", ">", "<", "\n"]

    /// Programs that run, delete or fetch whatever they are handed. A rule
    /// for "any `sh` command" or "any `rm` command" is a rule for anything at
    /// all, so these are never widened: the exact command is the only rule
    /// offered.
    static let neverWidened: Set<String> = [
        "sh", "bash", "zsh", "fish", "dash", "ksh", "env", "xargs", "sudo", "doas", "su",
        "eval", "exec", "command", "nohup", "time", "watch", "osascript",
        "rm", "rmdir", "mv", "dd", "shred", "truncate", "chmod", "chown", "find",
        "python", "python3", "python2", "node", "deno", "bun", "ruby", "perl", "php", "lua",
        "npx", "bunx", "pnpx", "uvx", "pipx",
        "docker", "podman", "kubectl", "ssh", "scp", "rsync",
        "curl", "wget", "open", "launchctl", "defaults", "security", "crontab",
    ]

    private static func commandCandidates(tool: String, command: String) -> [RuleCandidate] {
        guard !compoundMarkers.contains(where: command.contains) else { return [] }

        let tokens = command.split(separator: " ").map(String.init)
        guard tokens.count > 1 else { return [] } // `ls` is already as general as it gets
        let program = (tokens[0] as NSString).lastPathComponent
        guard !neverWidened.contains(program) else { return [] }

        // Prefixes stop at the first flag: `git log --oneline -5` widens through
        // `git log`, never through `--oneline`, which describes this invocation
        // rather than a family of them.
        var prefixes: [[String]] = []
        for (index, token) in tokens.enumerated() {
            if token.hasPrefix("-") { break }
            guard index < tokens.count - 1 else { break } // a full-length prefix is the exact rule
            prefixes.append(Array(tokens[0...index]))
        }

        // Widest last, so a picker reads narrow → broad.
        return prefixes.reversed().map { prefix in
            let joined = prefix.joined(separator: " ")
            return RuleCandidate(text: "\(tool)(\(PolicyRule.literal(joined)) *)",
                                 summary: String(localized: "Any `\(joined)` command"),
                                 isExact: false, reach: .command(prefix: joined))
        }
    }

    // MARK: - File paths

    private static func pathCandidates(tool: String, path: String) -> [RuleCandidate] {
        guard path.hasPrefix("/") else { return [] }
        let url = URL(fileURLWithPath: path)
        var result: [RuleCandidate] = []

        // Not the home folder or anything above it (`Write(/Users/me/*)` is
        // every file you have), and not a hidden folder or one inside it
        // (`Write(/Users/me/.claude/*)` lets the agent rewrite its own
        // settings).
        let folder = url.deletingLastPathComponent()
        let directory = folder.path
        let parts = folder.standardized.pathComponents
        if parts.count > 3, !parts.contains(where: { $0.hasPrefix(".") && $0 != "." && $0 != ".." }) {
            let name = folder.lastPathComponent
            result.append(RuleCandidate(
                text: "\(tool)(\(PolicyRule.literal(directory))/*)",
                summary: String(localized: "Any file in \(name)/ and its subfolders"),
                isExact: false, reach: .folder(name: name, path: directory)))
        }

        let ext = url.pathExtension
        if !ext.isEmpty {
            result.append(RuleCandidate(text: "\(tool)(*.\(PolicyRule.literal(ext)))",
                                        summary: String(localized: "Any .\(ext) file, anywhere"),
                                        isExact: false, reach: .fileType(ext)))
        }
        return result
    }

    // MARK: - What "Always" says

    /// What saving `candidate` will allow, as one plain sentence: "Always
    /// allow any `git log` command, in this project".
    ///
    /// **The rule itself stays out of it.** `Bash(npm *)` is what the file
    /// needs and nobody reads; it used to be the whole line under the
    /// buttons. The sentence names the action (running, editing, writing),
    /// how far it reaches ("and its subfolders" where `*` crosses folders),
    /// and where it counts: the session's project, or every project when the
    /// session has no folder and the rule goes in the Everywhere file.
    public static func sentence(for candidate: RuleCandidate, toolName: String, inProject: Bool) -> String {
        let reach = reachWords(candidate, toolName: toolName)
        return inProject ? String(localized: "Always allow \(reach), in this project")
                         : String(localized: "Always allow \(reach), in every project")
    }

    private static func reachWords(_ candidate: RuleCandidate, toolName: String) -> String {
        let verb = fileVerb(toolName)
        switch candidate.reach {
        case .exact:
            if toolName == "Bash" { return String(localized: "this exact command") }
            switch verb {
            case .editing: return String(localized: "editing this file")
            case .writing: return String(localized: "writing this file")
            case nil: return lowercasedFirst(candidate.summary)
            }
        case .anyUse:
            switch toolName {
            case "Read", "NotebookRead": return String(localized: "reading any file on this Mac")
            case "Glob", "Grep", "LS": return String(localized: "searching any folder on this Mac")
            case "WebFetch": return String(localized: "opening any web page")
            case "WebSearch": return String(localized: "any web search")
            case "Edit", "MultiEdit", "NotebookEdit": return String(localized: "editing any file on this Mac")
            case "Write": return String(localized: "writing any file on this Mac")
            default: return lowercasedFirst(candidate.summary)
            }
        case let .command(prefix):
            return String(localized: "any `\(prefix)` command")
        case let .folder(name, _):
            switch verb {
            case .editing: return String(localized: "editing any file in \(name)/ and its subfolders")
            case .writing: return String(localized: "writing any file in \(name)/ and its subfolders")
            case nil: return String(localized: "any file in \(name)/ and its subfolders")
            }
        case let .fileType(ext):
            switch verb {
            case .editing: return String(localized: "editing any .\(ext) file, in any folder")
            case .writing: return String(localized: "writing any .\(ext) file, in any folder")
            case nil: return String(localized: "any .\(ext) file, in any folder")
            }
        case .other:
            return lowercasedFirst(candidate.summary.isEmpty ? candidate.text : candidate.summary)
        }
    }

    private enum FileVerb { case editing, writing }

    private static func fileVerb(_ tool: String) -> FileVerb? {
        switch tool {
        case "Edit", "MultiEdit", "NotebookEdit": .editing
        case "Write": .writing
        default: nil
        }
    }

    private static func lowercasedFirst(_ text: String) -> String {
        text.prefix(1).lowercased() + text.dropFirst()
    }

    // MARK: - Wording

    /// What the Always button promises.
    ///
    /// The `else` used to be a bare "Only this file", which was true for as long
    /// as every non-`Bash` tool was a file tool. `Voice.*` ended that: a rule
    /// written from a spoken request covers a device or a source app, and each
    /// action says so in its own words — `Voice.Clipboard(Figma)` allows
    /// anything from Figma, not one clip. A button that describes the wrong
    /// scope is worse than one with no description, because it is read and
    /// believed.
    private static func exactSummary(for request: PermissionRequest) -> String {
        guard let subject = PolicyRule.subject(of: request), !subject.isEmpty else {
            // The rule is written with the raw name; the promise is read by a
            // person. An MCP tool's raw name is `mcp__<uuid>__trelloWriteCard`.
            return String(localized: "Any use of \(ToolPhrase.name(request.toolName))")
        }
        return request.toolName == "Bash" ? String(localized: "Only this exact command") : String(localized: "Only this file")
    }
}
