import Foundation

/// The built-in safety floor: patterns that can never be auto-approved, no
/// matter what allow rules say. A match downgrades the verdict to "ask" so a
/// human always sees it. (Explicit deny rules still win outright.)
///
/// This is also the single source of truth for the red risk badge in the
/// permission card — one definition of "risky", not two drifting copies.
public enum RiskAssessor {
    public struct Risk: Sendable, Equatable {
        public let reason: String

        /// The card's own line about it, in full view rather than a tooltip on
        /// a six-point dot: the reason, and why there is no "Always" — this
        /// floor is asked before any allow rule is read, so one would never be
        /// honoured.
        public var cardLine: String {
            String(localized: "Risky: \(reason). Airlock asks about this every time.")
        }
    }

    // Pieces the patterns share. Where a pattern reads one command's own
    // arguments it stops at `|`, `;`, `&` or a newline, so a flag in the next
    // command is not taken for this one's.

    /// `git`, then any global options (`-C repo`, `--no-pager`) before the
    /// subcommand.
    private static let git = #"\bgit(?:\s+-[^\s]+(?:\s+[^\s-][^\s]*)?)*\s+"#
    /// A program that runs whatever text it is given: every shell, and the
    /// usual script languages.
    private static let interpreter =
        #"(?:\S*/)?(?:\w*sh|python[0-9.]*|pypy[0-9.]*|node(?:js)?|perl|ruby|php|deno|bun|lua|osascript)\b"#
    private static let fetcher = #"\b(?:curl|wget)\b"#

    /// (regex, human reason). Case-insensitive.
    private static let patterns: [(String, String)] = [
        // Flags in any order and either spelling: `-rf`, `-f -r`, `build -rf`,
        // `--recursive --force` (GNU rm takes any shortening of a long flag).
        (#"\brm\s(?:[^|;&\n]*\s)?(?:-[a-z]*r|--r)"#, String(localized: "recursive delete")),
        (#"\bfind\b[^|;&\n]*\s-(?:delete\b|(?:exec|execdir|ok|okdir)\s+(?:\S*/)?rm\b)"#,
         String(localized: "recursive delete")),
        (#"\bsudo\b"#, String(localized: "elevated privileges")),
        // `--force`, `--force-with-lease` (the owner's call: it asks like any
        // force push), any shortening git accepts (`--forc`), `-f` alone or
        // among other short flags (`-uf`), and a `+` refspec (`+main`).
        (git + #"push\b[^|;&\n]*\s(?:--for|-[a-z]*f\b|\+\S)"#, String(localized: "force push")),
        (#"git\s+reset\s+--hard"#, String(localized: "hard reset")),
        (#"git\s+clean\s+-\w*f"#, String(localized: "deletes untracked files")),
        // `git diff --output=<file>` writes the diff over that file, so a
        // rule for "git diff" is not a rule for something that only reads.
        // Git takes any unambiguous shortening of the flag.
        (#"\bgit\b[^|;&\n]*\s--o(?:u(?:t(?:p(?:ut?)?)?)?)?(?:=|\s|$)"#, String(localized: "writes to a file")),
        (#"\bdd\s+if="#, String(localized: "raw disk write")),
        (#"\bmkfs"#, String(localized: "filesystem format")),
        // Web content handed to anything that runs it: through a pipe (any
        // number of them), `<(curl …)` or `$(curl …)`.
        (fetcher + #"[^;&\n]*\|\s*(?:sudo\s+(?:-\S+\s+)*)?(?:env\s+(?:\S+=\S*\s+)*)?"# + interpreter,
         String(localized: "runs code from the web")),
        (#"(?:"# + interpreter + #"|\bsource\b|\beval\b)[^|;&\n]*(?:<|\$)\(\s*"# + fetcher,
         String(localized: "runs code from the web")),
        (#"chmod\s+(-\w+\s+)*777"#, String(localized: "world-writable permissions")),
        (#"drop\s+(table|database)"#, String(localized: "destructive SQL")),
        (#"(deploy[^;|&]*prod|prod[^;|&]*deploy)"#, String(localized: "production deploy")),
        // Airlock's own rule files. An agent that could approve its own edit
        // to one could write itself an allow-everything rule.
        (#"\.airlock/(projects/[^\s'"]*/)?policy\.ya?ml"#, String(localized: "changes Airlock's approval rules")),
        // The agent's own settings, which hold its hooks (Airlock's way in)
        // and its permissions. Any mention, across the whole line, so
        // `cd ~/.claude && echo … > settings.json` counts too.
        (#"\.claude\b[\s\S]*\bsettings(?:\.local)?\.json\b|\.codex\b[\s\S]*\b(?:config\.toml|hooks\.json)\b"#,
         String(localized: "may change the coding agent's own settings")),
        // Shell start-up files run in every new terminal: a line added there
        // runs again and again, long after this session.
        (#"(?:^|[\s/'"=:~])\.(?:zshrc|zshenv|zprofile|zlogin|zlogout|bashrc|bash_profile|bash_login|bash_logout|profile|kshrc|cshrc|tcshrc)\b|\.config/fish/config\.fish\b"#,
         String(localized: "may change your shell's start-up files")),
    ]

    public static func assess(_ request: PermissionRequest) -> Risk? {
        guard let subject = request.target ?? request.command else { return nil }
        // As written and as the shell reads it: `s\udo`, `sud''o` and
        // `r"m" -rf` are `sudo` and `rm -rf` once the shell has run.
        let unquoted = PolicyRule.unquoted(subject)
        let readings = unquoted == subject ? [subject] : [subject, unquoted]
        for (pattern, reason) in patterns {
            if readings.contains(where: { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }) {
                return Risk(reason: reason)
            }
        }
        return nil
    }
}
