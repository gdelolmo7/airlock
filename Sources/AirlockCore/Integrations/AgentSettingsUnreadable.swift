import Foundation

/// An agent's settings file is there but Airlock can't read it: no permission,
/// bytes that aren't UTF-8 text, or (for Claude) not a JSON object. Connect and
/// Disconnect stop here and change nothing.
///
/// **It used to be read as an empty file.** `(try? String(contentsOf:)) ?? ""`
/// turned one stray Latin-1 byte in `~/.codex/config.toml` into "no file", so
/// Connect wrote its own block over the person's model, approval and sandbox
/// settings and said it had worked. The one backup beside it was from an
/// earlier connect, so the settings were in neither file.
public struct AgentSettingsUnreadable: LocalizedError, Equatable, Sendable {
    public let agent: AgentKind
    /// The file, for the log; never shown.
    public let path: String

    public init(agent: AgentKind, path: String) {
        self.agent = agent
        self.path = path
    }

    /// What the person reads, after "Codex couldn't be connected." or on its own.
    public var sentence: String {
        String(localized: "Airlock couldn't read your \(agent.displayName) settings file, so it changed nothing.")
    }

    public var errorDescription: String? { sentence }
}

extension ConfigFileWriter {
    /// What is in an agent's settings file now: nil when there is no file yet
    /// (the ordinary first connect), and a refusal, never an empty file, when
    /// one is there and can't be read. A link is followed: a dangling one is a
    /// file not made yet, which the write then creates through the link.
    static func contents(of url: URL, agent: AgentKind) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw AgentSettingsUnreadable(agent: agent, path: url.path)
        }
    }

    /// The same, as UTF-8 text: a file that isn't text is refused, not
    /// emptied.
    static func text(of url: URL, agent: AgentKind) throws -> String? {
        guard let data = try contents(of: url, agent: agent) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else {
            throw AgentSettingsUnreadable(agent: agent, path: url.path)
        }
        return text
    }
}
