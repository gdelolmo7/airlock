import Foundation

/// What "Remove Airlock from this Mac" takes away and what it leaves, as
/// paths, so the rule can be read and tested without touching a real home.
///
/// **It removes what Airlock put there for itself, and never the person's
/// own files.** `~/Airlock` holds the shelf (files dropped there are MOVED
/// in, so it may hold the only copy), call notes and recordings, and the
/// folder agents were opened in: it stays, and the question says where it is.
/// Everything else Airlock wrote is its own: the hook program and the rules
/// in `~/.airlock`, the clipboard and dictation history, the voices it
/// learned and the models it downloaded in Application Support, its caches,
/// and the same folders under the names from before the rename, which
/// `IdentityMigration` keeps on purpose and would otherwise copy back in on
/// a later reinstall.
public struct AirlockFootprint: Equatable, Sendable {
    public let home: URL
    public let library: URL
    public let bundleIdentifier: String

    public init(home: URL, library: URL? = nil, bundleIdentifier: String = "com.airlock.app") {
        self.home = home
        self.library = library ?? home.appendingPathComponent("Library", isDirectory: true)
        self.bundleIdentifier = bundleIdentifier
    }

    public static func thisMac(bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.airlock.app")
        -> AirlockFootprint {
        AirlockFootprint(home: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
                         bundleIdentifier: bundleIdentifier)
    }

    private var support: URL { library.appendingPathComponent("Application Support", isDirectory: true) }

    /// Airlock's own folders. Remove deletes those that exist.
    public var ownFolders: [URL] {
        let legacyID = IdentityMigration.Legacy.bundleIdentifier
        return [
            home.appendingPathComponent(".airlock", isDirectory: true),
            support.appendingPathComponent("Airlock", isDirectory: true),
            home.appendingPathComponent(IdentityMigration.Legacy.dotDirectory, isDirectory: true),
            support.appendingPathComponent(IdentityMigration.Legacy.supportDirectory, isDirectory: true),
        ] + [bundleIdentifier, legacyID].flatMap { id in [
            library.appendingPathComponent("Caches/\(id)", isDirectory: true),
            library.appendingPathComponent("HTTPStorages/\(id)", isDirectory: true),
            library.appendingPathComponent("WebKit/\(id)", isDirectory: true),
            library.appendingPathComponent("Saved Application State/\(id).savedState", isDirectory: true),
        ] }
    }

    /// The person's own files. Remove never touches them.
    public var keptFolders: [URL] {
        [home.appendingPathComponent("Airlock", isDirectory: true),
         home.appendingPathComponent(IdentityMigration.Legacy.workspaceDirectory, isDirectory: true)]
    }

    public struct Deletion: Equatable, Sendable {
        public var deleted: [URL] = []
        /// A folder that is there and couldn't be deleted, with why.
        public var failed: [URL: String] = [:]
    }

    /// Deletes `ownFolders`, one at a time, so one that can't go stops
    /// nothing after it. A link is removed as a link, never followed. Refuses
    /// any path that is not strictly inside `home`, or is a kept folder or
    /// inside one, whatever the list says: the guard is here, not in the
    /// list, so a later edit to the list cannot reach somebody's documents.
    public func deleteOwnFolders(fileManager: FileManager = .default) -> Deletion {
        var result = Deletion()
        for folder in ownFolders where Self.exists(folder, fileManager) {
            guard isSafeToDelete(folder) else {
                result.failed[folder] = "not one of Airlock's folders"
                continue
            }
            do {
                try fileManager.removeItem(at: folder)
                result.deleted.append(folder)
            } catch {
                result.failed[folder] = error.localizedDescription
            }
        }
        return result
    }

    /// Strictly inside `home`, and not a kept folder or anything in one.
    public func isSafeToDelete(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        guard path.hasPrefix(homePath + "/"), !path.contains("/../") else { return false }
        for kept in keptFolders {
            let keptPath = kept.standardizedFileURL.path
            if path == keptPath || path.hasPrefix(keptPath + "/") { return false }
        }
        return true
    }

    /// `fileExists` follows a link and says no for one whose target is
    /// gone; the link itself is still Airlock's to take away.
    private static func exists(_ url: URL, _ fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: url.path)) != nil
    }
}

/// Taking Airlock out of every agent's settings, the first thing Remove
/// does and the one that decides whether it goes on.
///
/// **If an agent can't be disconnected, nothing else is removed.** Its
/// settings would still run `~/.airlock/bin/airlock-hook`, and deleting that
/// program under them would leave the agent printing a hook error on every
/// step. So Remove stops, says which agent and why, and the person can fix
/// the file and try again with everything still in place.
public enum AgentDisconnect {
    public struct Outcome: Equatable, Sendable {
        public let agent: AgentKind
        /// Why this agent's settings couldn't be changed; nil when done.
        public let failure: String?
    }

    /// Every installer's `uninstall`, which writes nothing where nothing is
    /// Airlock's and gives Claude its own status line back. A settings file
    /// that can't be read only counts as a failure when Airlock's lines were
    /// seen in it: one Airlock never wrote to is not a reason to stay.
    public static func run(_ installers: [(agent: AgentKind, installer: any HookInstaller)]) -> [Outcome] {
        installers.map { entry in
            let hadOurs = entry.installer.status().hasOurEntries
            do {
                try entry.installer.uninstall()
                return Outcome(agent: entry.agent, failure: nil)
            } catch {
                return Outcome(agent: entry.agent, failure: hadOurs ? error.localizedDescription : nil)
            }
        }
    }

    /// The first agent that is still connected after `run`, if any.
    public static func firstFailure(_ outcomes: [Outcome]) -> Outcome? {
        outcomes.first { $0.failure != nil }
    }
}
