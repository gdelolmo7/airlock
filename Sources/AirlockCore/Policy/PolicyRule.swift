import Foundation
import Darwin

/// One policy rule: `Tool` (any use of the tool) or `Tool(pattern)` where the
/// pattern glob-matches the rule's subject — the shell command for Bash, the
/// file path for file tools.
public struct PolicyRule: Sendable, Equatable, Hashable {
    /// The rule as written in the policy file, kept for reporting
    /// ("Auto-approved by policy: Bash(git status)").
    public let text: String
    public let tool: String
    public let pattern: String?

    public enum ParseError: Error, Equatable, Sendable {
        case empty
        case missingClosingParen(String)
        case emptyPattern(String)
        case malformedTool(String)
    }

    public init(parsing text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw ParseError.empty }

        guard let open = trimmed.firstIndex(of: "(") else {
            guard Self.isValidToolName(trimmed) else { throw ParseError.malformedTool(text) }
            self.text = trimmed
            self.tool = trimmed
            self.pattern = nil
            return
        }
        guard trimmed.hasSuffix(")") else { throw ParseError.missingClosingParen(text) }

        let tool = String(trimmed[..<open]).trimmingCharacters(in: .whitespaces)
        guard Self.isValidToolName(tool) else { throw ParseError.malformedTool(text) }

        // First "(" to last ")": inner parentheses stay part of the pattern.
        let inner = String(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
        let pattern = Self.normalize(inner)
        guard !pattern.isEmpty else { throw ParseError.emptyPattern(text) }

        self.text = trimmed
        self.tool = tool
        self.pattern = pattern
    }

    /// Identity for comparison, as opposed to `text`, which deliberately keeps
    /// the rule exactly as written so reports can quote it back. Two rules that
    /// differ only in whitespace inside the pattern behave identically at the
    /// gate, so anything deciding "is this the same rule" has to compare this.
    public var canonicalText: String {
        guard let pattern else { return tool }
        return "\(tool)(\(pattern))"
    }

    /// Whether this rule, as an ALLOW rule, covers the request.
    public func matches(_ request: PermissionRequest) -> Bool {
        covers(request, stretching: false)
    }

    /// Whether this rule, as a DENY rule, covers the request.
    ///
    /// Not `matches`. That one refuses to let a wildcard reach over a chained
    /// command or a path with `..` in it, because approving more than was
    /// written is the dangerous direction. For a deny rule the dangerous
    /// direction is the other one, and the same refusal meant
    /// `Bash(*npm publish*)` stopped nothing once the command read
    /// `cd pkg && npm publish`: the rule was skipped, and a broad allow rule
    /// below it then approved the command without asking.
    public func denies(_ request: PermissionRequest) -> Bool {
        covers(request, stretching: true)
    }

    private func covers(_ request: PermissionRequest, stretching: Bool) -> Bool {
        guard tool == request.toolName else { return false }
        guard let pattern else { return true } // tool-only rule
        guard let subject = Self.subject(of: request) else { return false }
        if !stretching, Self.isWildcard(pattern), Self.escapesWildcard(request) { return false }
        if fnmatch(pattern, subject, 0) == 0 { return true }
        guard stretching else { return false }
        // A deny rule is a text match, and the shell runs `npm pu''blish`,
        // `n\pm publish` and `"npm" publish` all the same: it is also tried
        // against the line with its quotes and backslashes taken out. And
        // without regard to case, because macOS file names ignore it, so
        // `NPM` runs `npm` and `/proj/.ENV` is `/proj/.env`. Both only ever
        // refuse more, which is the safe direction for a deny rule.
        let raw = request.target ?? request.command ?? ""
        let readings = [subject, Self.normalize(Self.unquoted(raw))]
        return readings.contains { fnmatch(pattern, $0, FNM_CASEFOLD) == 0 }
    }

    /// `text` with the shell's quoting taken out: quote marks dropped, a
    /// backslash before a character dropped, a backslash before a newline
    /// dropped with the newline (the shell joins the two lines), and the `$`
    /// of `$'…'` dropped. What is left is close to the words the shell would
    /// run. Not a shell parser: inside single quotes a backslash is kept by
    /// the shell and dropped here, which can only make a deny rule or the
    /// risk floor catch more.
    static func unquoted(_ text: String) -> String {
        var result = ""
        var characters = text.makeIterator()
        var previous: Character?
        while let character = characters.next() {
            defer { previous = character }
            switch character {
            case "\\":
                guard let next = characters.next() else { continue }
                if next != "\n" { result.append(next) }
            case "'", "\"":
                if previous == "$", result.last == "$" { result.removeLast() }
            default:
                result.append(character)
            }
        }
        return result
    }

    /// Whether a pattern can match more than one subject. A character with a
    /// backslash before it is that character and nothing more, as `fnmatch`
    /// reads it, so `ls \*.txt` is not a wildcard.
    static func isWildcard(_ pattern: String) -> Bool {
        var escaped = false
        for character in pattern {
            if escaped { escaped = false; continue }
            if character == "\\" { escaped = true; continue }
            if "*?[".contains(character) { return true }
        }
        return false
    }

    /// `text` as a pattern that matches only itself: a backslash before each
    /// character `fnmatch` would read as something else.
    ///
    /// A rule written from a real command or path used to carry it verbatim,
    /// so "Always" on `app/[slug]/page.tsx` wrote a rule for a file named
    /// `s`, `l`, `u` or `g`, and one on `ls *.txt | wc -l` wrote a wildcard
    /// that could never approve a piped command. Both asked again every time.
    static func literal(_ text: String) -> String {
        var result = ""
        for character in text {
            if "*?[\\".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// A subject no wildcard rule may approve, so it falls through to asking.
    ///
    /// `fnmatch` with no flags lets `*` match anything, `;` and `/` included,
    /// so `Bash(git log *)` would also approve `git log; anything` (or
    /// `git log & anything`), and
    /// `Write(/proj/*)` would approve `/proj/../../elsewhere`. A command that
    /// chains, pipes, redirects or substitutes, or a path that climbs with
    /// `..`, is only ever approved by a rule that names it exactly. Read from
    /// the raw request, before `normalize` turns a newline (which also ends a
    /// shell command) into a space.
    static func escapesWildcard(_ request: PermissionRequest) -> Bool {
        let isCommand = request.toolName == "Bash" || request.target == nil
        if isCommand {
            let lines = [request.command, request.target].compactMap { $0 }
            return lines.contains { line in RuleGeneralizer.compoundMarkers.contains(where: line.contains) }
        }
        return request.target?.split(separator: "/").contains("..") ?? false
    }

    /// The string a pattern is matched against.
    public static func subject(of request: PermissionRequest) -> String? {
        (request.target ?? request.command).map(normalize)
    }

    /// The exact-match rule an "Always allow" click should persist, e.g.
    /// `Bash(git status)` or `Read`.
    public static func exactRuleText(for request: PermissionRequest) -> String {
        guard let subject = subject(of: request) else { return request.toolName }
        return "\(request.toolName)(\(literal(subject)))"
    }

    /// Collapse whitespace runs (including newlines) so patterns and subjects
    /// compare on content, not incidental spacing.
    static func normalize(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func isValidToolName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains(where: \.isWhitespace)
    }
}
