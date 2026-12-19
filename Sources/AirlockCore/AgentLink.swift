import Foundation

/// Airlock's own end of the link to the coding agents: the socket their hooks
/// talk to. When it cannot be opened, every hook fails open, so agents ask in
/// their terminals and no session shows, while each agent's settings still
/// read "connected". This is how that gets said.
public enum AgentLink {
    /// How long to wait before each further try at opening it, in seconds.
    /// A socket that would not open at launch usually opens a moment later
    /// (another copy of Airlock still letting go of it), so a few quiet tries
    /// come before anything is said.
    public static let retryDelays: [TimeInterval] = [1, 3, 9]

    public static var downSentence: String {
        String(localized: "Airlock can't hear from your coding agents right now, so they ask in their terminals. Try again, or quit Airlock and open it again.")
    }

    public static var tryAgain: String { String(localized: "Try again") }
}

/// The program an agent's settings run for Airlock, read out of the command
/// the installer wrote.
public enum HookProgram {
    /// The program's path in one of our commands: everything before
    /// ` --source `, without the shell quoting Claude's installer adds. Nil
    /// when the command is not shaped like ours.
    public static func path(in command: String) -> String? {
        guard let range = command.range(of: " --source ") else { return nil }
        let program = command[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !program.isEmpty else { return nil }
        guard program.hasPrefix("'"), program.hasSuffix("'"), program.count >= 2 else { return program }
        return String(program.dropFirst().dropLast()).replacingOccurrences(of: "'\\''", with: "'")
    }
}

extension HookInstaller {
    /// `status()`, corrected for a hook program that is no longer on disk.
    ///
    /// `status()` reads the agent's settings file and nothing else, so with
    /// the program those settings run deleted (a cleaner app, a tidied home
    /// folder) it went on saying "connected" while every hook failed open and
    /// no session ever showed. That is not connected, and saying so is what
    /// puts "Connect" back on the row, which stages the program again.
    ///
    /// Settings whose program cannot be read out are left as `status()` has
    /// them: a guess must never turn a working install into a broken one.
    public func connectionStatus(
        programExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> HookInstallStatus {
        let status = status()
        guard status == .installed else { return status }
        return hookProgramPaths().allSatisfy(programExists) ? .installed : .notInstalled
    }
}
