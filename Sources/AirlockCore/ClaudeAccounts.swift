import Foundation

/// Claude's usage figures, asked of Anthropic directly: one reading per Claude
/// account signed in on this Mac, so they update wherever the agent runs (the
/// status line only reaches a session in a plain terminal).
///
/// Airlock only ever READS a sign-in. Renewing one would replace the copy
/// Claude Code holds and sign it out, so an expired sign-in waits for Claude
/// to run again.
///
/// Everything here is pure; the keychain and the network are
/// `ClaudeUsageReader`'s.

/// One account's saved sign-in, as Claude Code writes it.
public struct ClaudeSignIn: Sendable {
    /// The default account's keychain service. Another config folder's is this
    /// plus a dash and a short hash of the folder.
    public static let servicePrefix = "Claude Code-credentials"

    public var accessToken: String
    public var expiresAt: Date?
    /// "max", "team", "pro" — as Claude wrote it.
    public var plan: String?
    /// The same person signed in from two config folders is one account.
    public var accountID: String?

    public static func parse(_ data: Data) -> ClaudeSignIn? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
        let expires = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return ClaudeSignIn(accessToken: token, expiresAt: expires,
                            plan: oauth["subscriptionType"] as? String,
                            accountID: oauth["accountUuid"] as? String)
    }

    public func hasExpired(at now: Date) -> Bool {
        expiresAt.map { $0 <= now } ?? false
    }
}

/// What an account is called on its row, from Claude's own profile file
/// (`.claude.json`, `oauthAccount`).
public struct ClaudeProfile: Sendable, Equatable {
    public var accountID: String
    public var name: String
    /// The address the account signs in with. Two people on one team share
    /// its name, so this is what tells their rows apart.
    public var email: String? = nil

    /// A team or company account goes by the organisation's name. A personal
    /// plan's organisation is only ever "<somebody>'s Organization", which
    /// says nothing, so it is "Personal".
    public static func parse(_ data: Data) -> ClaudeProfile? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = root["oauthAccount"] as? [String: Any],
              let id = account["accountUuid"] as? String else { return nil }
        let email = (account["emailAddress"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let kind = account["organizationType"] as? String ?? ""
        let shared = kind.contains("team") || kind.contains("enterprise")
        if shared, let organisation = account["organizationName"] as? String, !organisation.isEmpty {
            return ClaudeProfile(accountID: id, name: organisation, email: email)
        }
        return ClaudeProfile(accountID: id, name: String(localized: "Personal"), email: email)
    }
}

/// One account's row: who, on what plan, and the last figures read.
public struct AccountUsage: Codable, Sendable, Equatable, Identifiable {
    /// The account's own id when the sign-in carries one, else its keychain
    /// service.
    public var id: String
    public var name: String
    /// "Max", "Team" — nil when the sign-in does not say.
    public var plan: String?
    /// The account's sign-in address, when Claude's profile names it. Optional
    /// in the cache, so figures saved by an older build still load.
    public var email: String?
    public var snapshot: UsageSnapshot

    public init(id: String, name: String, plan: String?, email: String? = nil, snapshot: UsageSnapshot) {
        self.id = id
        self.name = name
        self.plan = plan
        self.email = email
        self.snapshot = snapshot
    }

    /// The row's name and plan for a sign-in. With no profile to name it, the
    /// plan is the only thing known, so it is the name.
    public static func label(signIn: ClaudeSignIn, profile: ClaudeProfile?) -> (name: String, plan: String?, email: String?) {
        let plan = signIn.plan.flatMap { $0.isEmpty ? nil : $0.prefix(1).uppercased() + $0.dropFirst() }
        if let profile { return (profile.name, plan, profile.email) }
        return (plan ?? "Claude", nil, nil)
    }

    /// The highest reading of each limit across the accounts, for the
    /// heads-up near the limit, which speaks of one. Per limit, so an account
    /// near its week is heard beside another near its 5 hours. Figures too old
    /// to show (`UsageReadout`) and limits that have reset are left out.
    public static func tightest(_ accounts: [AccountUsage], now: Date) -> UsageSnapshot? {
        let shown = accounts.map(\.snapshot)
            .filter { UsageReadout.freshness(capturedAt: $0.capturedAt, now: now) != .none }
        func highest(_ window: KeyPath<UsageSnapshot, RateLimitWindow?>) -> RateLimitWindow? {
            shown.compactMap { $0[keyPath: window] }.filter { !$0.hasRolled(at: now) }
                .max { $0.usedPercentage < $1.usedPercentage }
        }
        guard let newest = shown.map(\.capturedAt).max() else { return nil }
        return UsageSnapshot(fiveHour: highest(\.fiveHour), sevenDay: highest(\.sevenDay), capturedAt: newest)
    }

    // MARK: - Cache

    public static func defaultCacheURL() -> URL {
        UsageSnapshot.defaultCacheURL().deletingLastPathComponent()
            .appendingPathComponent("usage-accounts.json")
    }

    public static func load(from url: URL = defaultCacheURL()) -> [AccountUsage] {
        OwnerOnlyJSON.load([AccountUsage].self, from: url) ?? []
    }

    public static func save(_ accounts: [AccountUsage], to url: URL = defaultCacheURL()) throws {
        try OwnerOnlyJSON.save(accounts, to: url)
    }

    /// Removes the kept copy, names and figures alike: what "Use Claude
    /// Code's sign-in" switched off leaves behind is nothing it read.
    public static func forget(at url: URL = defaultCacheURL()) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Anthropic's answer, read into the snapshot the rest of the app already uses.
public enum ClaudeUsageAnswer {
    public static let url = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    /// Lenient, like the status line's parse: nil when neither window is
    /// there, so an answer in a shape nobody expected never wipes a good one.
    public static func parse(_ data: Data, at now: Date) -> UsageSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func window(_ key: String) -> RateLimitWindow? {
            guard let dict = root[key] as? [String: Any],
                  let used = (dict["utilization"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (dict["resets_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
            return RateLimitWindow(usedPercentage: min(100, max(0, used)), resetsAt: resets)
        }
        let five = window("five_hour"), seven = window("seven_day")
        guard five != nil || seven != nil else { return nil }
        return UsageSnapshot(fiveHour: five, sevenDay: seven, capturedAt: now)
    }
}

/// When to ask again.
///
/// The figures move only while Claude is answering somebody, so that is when
/// they are asked for: soon after any agent does something, and every few
/// minutes while one works. An idle Mac asks nothing.
public enum UsageRefresh {
    /// Never more often than this, however busy the agents are.
    public static let floor: TimeInterval = 60
    /// While an agent works with no new event to go by.
    public static let whileWorking: TimeInterval = 5 * 60

    public static func isDue(lastAsked: Date?, lastActivity: Date?, anyWorking: Bool, now: Date) -> Bool {
        guard let lastAsked else { return true }
        let since = now.timeIntervalSince(lastAsked)
        guard since >= floor else { return false }
        if let lastActivity, lastActivity > lastAsked { return true }
        return anyWorking && since >= whileWorking
    }
}

/// Where a window's use stands against spending it evenly.
public enum UsagePace {
    public static let fiveHours: TimeInterval = 5 * 3600
    public static let week: TimeInterval = 7 * 24 * 3600

    public struct Reading: Sendable {
        /// 0–100: what would be used by now at an even pace. The row's mark.
        public var expected: Double
        /// When the limit is reached at the pace so far — only when that is
        /// well before the window resets.
        public var runsOutAt: Date?
    }

    /// Nil without a reset time, or once the window has rolled.
    ///
    /// No forecast in a window's first tenth: two prompts in the first ten
    /// minutes would read as running out within the hour. And none that lands
    /// in its last tenth: anything ahead of the mark runs out before the reset
    /// by arithmetic, and "two minutes before it resets" is not a warning.
    public static func reading(_ window: RateLimitWindow, length: TimeInterval, now: Date) -> Reading? {
        guard let resetsAt = window.resetsAt, resetsAt > now else { return nil }
        let elapsed = max(0, length - resetsAt.timeIntervalSince(now))
        let expected = elapsed / length * 100
        let used = window.usedPercentage
        var runsOutAt: Date?
        if elapsed >= length / 10, used > expected, used < 100 {
            let out = now.addingTimeInterval(elapsed * (100 - used) / used)
            if resetsAt.timeIntervalSince(out) >= length / 10 { runsOutAt = out }
        }
        return Reading(expected: expected, runsOutAt: runsOutAt)
    }
}
