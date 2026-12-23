import CryptoKit
import Foundation

/// Loads and edits policy files.
///
/// Global: `~/.airlock/policy.yaml` (override the directory with
/// `AIRLOCK_POLICY_HOME` — used by tests and demos).
/// Project, yours: `~/.airlock/projects/<folder>-<id>/policy.yaml`. What
/// Always and the Rules pane write for one project. Allow and deny both count.
/// Project, the repository's: `<project root>/.airlock/policy.yaml`. Only its
/// deny rules count.
///
/// Why the split: a repository is something you download. If a file inside it
/// could allow commands, cloning a stranger's project could pre-approve
/// whatever its author liked, and an agent could approve itself by writing
/// one. A file in the repository can still make Airlock stricter, never
/// looser. Rules that loosen live in your home folder, where a clone cannot
/// put them.
///
/// "Always allow" appends rules **textually** (insert after the `allow:` line)
/// so user comments and formatting survive — a parse→serialize round-trip
/// would destroy them.
public struct PolicyStore: Sendable {
    public let globalFileURL: URL

    public init(globalFileURL: URL = PolicyStore.defaultGlobalFileURL()) {
        self.globalFileURL = globalFileURL
    }

    public static func defaultGlobalFileURL() -> URL {
        let home = ProcessInfo.processInfo.environment["AIRLOCK_POLICY_HOME"]
            ?? (NSHomeDirectory() as NSString).appendingPathComponent(".airlock")
        return URL(fileURLWithPath: home).appendingPathComponent("policy.yaml")
    }

    /// Your own rules for one project: the file Always and the Rules pane
    /// write. Beside the global file, never inside the project.
    ///
    /// Named after the folder for whoever opens it by hand, plus a short hash of
    /// the full path, so two projects both called `web` stay apart.
    public func projectFileURL(projectRoot: String) -> URL {
        let path = URL(fileURLWithPath: projectRoot).standardizedFileURL.path
        let digest = SHA256.hash(data: Data(path.utf8))
            .prefix(6).map { String(format: "%02x", $0) }.joined()
        var name = URL(fileURLWithPath: path).lastPathComponent
            .replacingOccurrences(of: ":", with: "-")
        if name.isEmpty || name == "/" || name.hasPrefix(".") { name = "project" }
        return globalFileURL.deletingLastPathComponent()
            .appendingPathComponent("projects")
            .appendingPathComponent("\(name)-\(digest)")
            .appendingPathComponent("policy.yaml")
    }

    /// The rule file a project carries in its own folder. Read for its deny
    /// rules only.
    public func repositoryFileURL(projectRoot: String) -> URL {
        URL(fileURLWithPath: projectRoot)
            .appendingPathComponent(".airlock/policy.yaml")
    }

    /// One of the files a project's rules are read from, in the order the
    /// engine reads them: the Everywhere file, your own file for the project,
    /// then the one the project carries in its own folder.
    public enum RuleFile: Sendable, Equatable {
        case everywhere(URL)
        case yoursForProject(URL)
        /// `<project>/.airlock/policy.yaml`: only its deny rules count.
        case projectFolder(URL)

        public var url: URL {
            switch self {
            case .everywhere(let url), .yoursForProject(let url), .projectFolder(let url): return url
            }
        }
    }

    /// Every file `load(projectRoot:)` reads, in its order.
    public func ruleFiles(projectRoot: String?) -> [RuleFile] {
        var files: [RuleFile] = [.everywhere(globalFileURL)]
        guard let projectRoot else { return files }
        files.append(.yoursForProject(projectFileURL(projectRoot: projectRoot)))
        let repositoryFile = repositoryFileURL(projectRoot: projectRoot)
        if repositoryFile.standardizedFileURL != globalFileURL.standardizedFileURL {
            files.append(.projectFolder(repositoryFile))
        }
        return files
    }

    /// The file whose deny rule refuses this request: the first one in the
    /// engine's order, so it names the same rule `PolicyEngine` reports. Nil
    /// when nothing denies it.
    public func denyingFile(for request: PermissionRequest, projectRoot: String?) -> RuleFile? {
        ruleFiles(projectRoot: projectRoot).first { file in
            load(fileAt: file.url).policy.deny.contains { $0.denies(request) }
        }
    }

    /// What a project's own folder says, as the Rules pane shows it.
    public struct ProjectFolderRules: Sendable, Equatable {
        public var path: String
        /// In force: they are merged in after everything else.
        public var deny: [PolicyRule]
        /// Written in the file and ignored, so the pane can say so rather
        /// than leave somebody wondering why they don't run.
        public var ignoredAllow: [PolicyRule]
        /// The file didn't parse, so none of it is in force.
        public var problems: [String]
    }

    /// The rules a project carries in its own folder, or nil when it carries
    /// none (no file, or the folder is the one the Everywhere file is in).
    public func projectFolderRules(projectRoot: String) -> ProjectFolderRules? {
        guard let file = ruleFiles(projectRoot: projectRoot).last,
              case .projectFolder(let url) = file,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        let result = load(fileAt: url)
        return ProjectFolderRules(path: url.path, deny: result.policy.deny,
                                  ignoredAllow: result.policy.allow, problems: result.problems)
    }

    // MARK: - Load

    public struct LoadResult: Sendable {
        public var policy: Policy
        /// Human-readable problems (unreadable / unparseable files). Surfaced,
        /// never swallowed — a broken policy file must not look like "no rules".
        public var problems: [String]
    }

    public func load(projectRoot: String?) -> LoadResult {
        var problems: [String] = []
        let global = read(globalFileURL, problems: &problems)
        guard let projectRoot else { return LoadResult(policy: global, problems: problems) }
        // An agent started in the policy directory itself — `cd ~ && claude`, or
        // `AIRLOCK_POLICY_HOME` pointing at the same folder — resolves to the
        // global file, which was then read TWICE and merged with itself: every
        // rule counted twice, every parse problem reported twice. A correctness
        // fix for the engine, not only for the pane.
        var policy = global.merging(project: read(projectFileURL(projectRoot: projectRoot),
                                                  problems: &problems))
        let repositoryFile = repositoryFileURL(projectRoot: projectRoot)
        if repositoryFile.standardizedFileURL != globalFileURL.standardizedFileURL {
            // Deny rules only. Its allow rules, its timeout and its version are
            // ignored: a timeout of 1 second would hand every question straight
            // back to the agent's own prompt.
            let repository = read(repositoryFile, problems: &problems)
            policy = policy.merging(project: Policy(deny: repository.deny))
        }
        return LoadResult(policy: policy, problems: problems)
    }

    /// The rules in ONE file, unmerged.
    ///
    /// The pane edits a named file, and a merged view cannot answer "which file
    /// is this rule in" — which is the whole reason the scope switch exists.
    ///
    /// Deliberately NOT derived by subtracting the global list from the merged
    /// one. That would depend on `Policy.merging`'s concatenation order, which
    /// nothing declares as a contract, and it fails exactly where the pane
    /// matters most: a file that does not parse yields an empty `Policy`, so the
    /// subtraction is empty and the project segment would render "no rules"
    /// beside a warning instead of an explanation.
    public func load(fileAt url: URL) -> LoadResult {
        var problems: [String] = []
        let policy = read(url, problems: &problems)
        return LoadResult(policy: policy, problems: problems)
    }

    private func read(_ url: URL, problems: inout [String]) -> Policy {
        guard FileManager.default.fileExists(atPath: url.path) else { return Policy() }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            return try PolicyParser.parse(text)
        } catch {
            problems.append("\(url.path), \(error)")
            return Policy()
        }
    }

    // MARK: - Write

    /// Append an allow rule ("Always" click). Creates the file if missing.
    /// Returns false if the rule was already present.
    @discardableResult
    public func appendAllowRule(_ ruleText: String, projectRoot: String?) throws -> Bool {
        try add(ruleText, kind: .allow, projectRoot: projectRoot)
    }

    /// Add a rule to either list. Creates the file if missing, documented but
    /// holding no rules, so the first rule you write lands in a file that
    /// explains itself rather than a bare fragment.
    ///
    /// **Only the rule you added.** The new Everywhere file used to be the
    /// starter file, so whoever added one rule — from Settings, or "Always" in
    /// a session with no folder — also got `Read`, `Glob`, `Grep` and four
    /// git rules running without asking, unseen. The starter rules are now
    /// only what "Create starter rules" writes, and that button lists them.
    @discardableResult
    public func add(_ ruleText: String, kind: PolicyRuleKind, projectRoot: String? = nil) throws -> Bool {
        let url = projectRoot.map { projectFileURL(projectRoot: $0) } ?? globalFileURL
        try ensureFile(at: url, template: projectRoot == nil ? Self.globalEmptyTemplate : Self.projectTemplate)

        var document = PolicyDocument(try String(contentsOf: url, encoding: .utf8))
        guard document.insert(ruleText, into: kind) else { return false }
        try document.text.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    /// Remove a rule. Returns false when the file or the rule is absent — a
    /// no-op, never an error, because the settings list can always be a moment
    /// behind a file someone edited by hand.
    @discardableResult
    public func remove(_ ruleText: String, kind: PolicyRuleKind, projectRoot: String? = nil) throws -> Bool {
        let url = projectRoot.map { projectFileURL(projectRoot: $0) } ?? globalFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return false }

        var document = PolicyDocument(try String(contentsOf: url, encoding: .utf8))
        guard document.remove(ruleText, from: kind) else { return false }
        try document.text.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    /// Write the commented starter template to the global path if absent.
    /// Returns true if it was created.
    @discardableResult
    public func writeGlobalTemplateIfMissing() throws -> Bool {
        try writeTemplateIfMissing(projectRoot: nil)
    }

    /// The same, for whichever file a scope points at.
    ///
    /// The Settings pane's most prominent button used to be the global one
    /// unconditionally, so under a project scope it would write `~/.airlock` and
    /// then still report the project file as missing.
    @discardableResult
    public func writeTemplateIfMissing(projectRoot: String?) throws -> Bool {
        let url = projectRoot.map { projectFileURL(projectRoot: $0) } ?? globalFileURL
        guard !FileManager.default.fileExists(atPath: url.path) else { return false }
        try ensureFile(at: url, template: projectRoot == nil ? Self.globalTemplate : Self.projectTemplate)
        return true
    }

    private func ensureFile(at url: URL, template: String) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try template.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Templates

    public static let globalTemplate = """
    # Airlock policy
    #
    # The notch consults this file before interrupting you:
    #   deny rules   → auto-denied (the agent is told which rule)
    #   risk floor   → always asks, even if allowed (rm -rf, sudo, force push, …)
    #   allow rules  → auto-approved silently
    #   no match     → the notch asks you
    #
    # Rule syntax:  Tool            any use of the tool
    #               Tool(pattern)   glob on the command (Bash) or file path
    version: 1

    # Auto-defer to the agent's own prompt after this many seconds (0 = never).
    ask_timeout: 300

    allow:
      # Read-only tools.
      - Read
      - Glob
      - Grep
      # Git introspection.
      - Bash(git status)
      - Bash(git diff)
      - Bash(git diff *)
      - Bash(git log *)

    deny:
      # Hard bans — uncomment or add your own.
      # - Bash(*rm -rf /*)
      # - Bash(*production*)

    """

    /// The Everywhere file with its explanations and none of the starter
    /// rules: what adding the first rule creates. See `add`.
    public static let globalEmptyTemplate = """
    # Airlock policy
    #
    # The notch consults this file before interrupting you:
    #   deny rules   → auto-denied (the agent is told which rule)
    #   risk floor   → always asks, even if allowed (rm -rf, sudo, force push, …)
    #   allow rules  → auto-approved silently
    #   no match     → the notch asks you
    #
    # Rule syntax:  Tool            any use of the tool
    #               Tool(pattern)   glob on the command (Bash) or file path
    version: 1

    # Auto-defer to the agent's own prompt after this many seconds (0 = never).
    ask_timeout: 300

    allow:

    deny:

    """

    /// The allow rules "Create starter rules" adds to the Everywhere file,
    /// read from the template itself so the list Settings shows cannot drift
    /// from what is written.
    public static var starterAllowRules: [String] {
        ((try? PolicyParser.parse(globalTemplate))?.allow ?? []).map(\.text)
    }

    public static let projectTemplate = """
    # Your Airlock rules for one project, merged over ~/.airlock/policy.yaml.
    # Kept in your home folder, not in the project, so nothing you download
    # can add to them. A project's own .airlock/policy.yaml is still read,
    # but only its deny rules count. Deny rules always beat allow rules.
    version: 1

    allow:

    """
}
