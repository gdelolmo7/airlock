import Foundation
import Security
import AirlockCore

/// The two things `ClaudeAccounts` (Core) cannot do itself: find the sign-ins
/// Claude Code saved on this Mac, and ask Anthropic for each one's figures.
///
/// **The sign-in is read through `/usr/bin/security`, not the keychain API.**
/// Claude Code saves it with that tool, so the tool is already trusted to read
/// it back and macOS asks nothing. The same read made by Airlock itself would
/// put up a password prompt, once for every account.
///
/// Nothing is ever written to the keychain, and a sign-in never leaves this
/// file except as the one request to Anthropic.
enum ClaudeUsageReader {
    /// The accounts signed in right now, each with the freshest figures there
    /// are: just asked for, or the ones already known when its sign-in has
    /// expired or the request failed. An account never read is left out.
    static func read(configFolders: Set<String>, known: [AccountUsage]) async -> [AccountUsage] {
        let now = Date()
        let found = await BlockingWork.run { signIns(configFolders: configFolders) }
        var accounts: [AccountUsage] = []
        for (id, signIn, profile) in found {
            var snapshot = known.first { $0.id == id }?.snapshot
            if !signIn.hasExpired(at: now), let fresh = await ask(signIn, now: now) { snapshot = fresh }
            guard let snapshot else { continue }
            let label = AccountUsage.label(signIn: signIn, profile: profile)
            accounts.append(AccountUsage(id: id, name: label.name, plan: label.plan, email: label.email,
                                         snapshot: snapshot))
        }
        return accounts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The folder Claude keeps an account's files in, from a session's
    /// transcript, which lives under `<folder>/projects/`.
    static func configFolder(ofTranscript path: String?) -> String? {
        guard let path, let projects = path.range(of: "/projects/") else { return nil }
        return String(path[..<projects.lowerBound])
    }

    // MARK: - This Mac

    /// One entry per account: the same person signed in from two folders
    /// counts once. Blocking.
    private static func signIns(configFolders: Set<String>) -> [(id: String, signIn: ClaudeSignIn, profile: ClaudeProfile?)] {
        // Before the profiles: that file runs to megabytes, and a Mac with no
        // sign-in has no use for it.
        let services = services()
        guard !services.isEmpty else { return [] }
        let profiles = profiles(configFolders: configFolders)
        var seen: Set<String> = []
        var found: [(String, ClaudeSignIn, ClaudeProfile?)] = []
        for service in services {
            guard let data = secret(service: service), let signIn = ClaudeSignIn.parse(data) else { continue }
            let id = signIn.accountID ?? service
            guard seen.insert(id).inserted else { continue }
            found.append((id, signIn, profiles.first { $0.accountID == signIn.accountID }))
        }
        return found
    }

    /// Names only: asking for attributes shows nobody a prompt.
    private static func services() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        let prefix = ClaudeSignIn.servicePrefix
        return Set(items.compactMap { $0[kSecAttrService as String] as? String })
            .filter { ($0 == prefix || $0.hasPrefix(prefix + "-")) && !$0.hasSuffix("-write-check") }
            .sorted()
    }

    private static func secret(service: String) -> Data? {
        BoundedProcess.output(executable: "/usr/bin/security",
                              arguments: ["find-generic-password", "-s", service, "-w"], timeout: 5)
    }

    /// The default folder keeps its profile beside it, in the home folder;
    /// any other keeps it inside.
    private static func profiles(configFolders: Set<String>) -> [ClaudeProfile] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let files = [home + "/.claude.json"] + configFolders
            .filter { $0 != home + "/.claude" }
            .map { $0 + "/.claude.json" }
        return files.compactMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
            .compactMap(ClaudeProfile.parse)
    }

    // MARK: - Anthropic

    private static func ask(_ signIn: ClaudeSignIn, now: Date) async -> UsageSnapshot? {
        var request = URLRequest(url: ClaudeUsageAnswer.url, timeoutInterval: 10)
        request.setValue("Bearer \(signIn.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("Airlock", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return ClaudeUsageAnswer.parse(data, at: now)
    }
}
