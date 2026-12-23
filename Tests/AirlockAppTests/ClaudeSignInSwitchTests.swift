import AirlockTestSupport
import XCTest
@testable import AirlockApp
@testable import AirlockCore

/// "Use Claude Code's sign-in" (AGT-17): on by default, as before; off, Airlock
/// reads no sign-in and asks Anthropic nothing, and the figures are the status
/// line's alone. The reader here is a stand-in, so no test reads a real
/// sign-in or reaches the network, and the cache is a temporary file.
@MainActor
final class ClaudeSignInSwitchTests: XCTestCase {
    private var stores: [TestDefaults] = []
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("signin-switch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        stores.forEach { $0.remove() }
        stores.removeAll()
        try? FileManager.default.removeItem(at: folder)
    }

    private actor Asked {
        var count = 0
        func note() { count += 1 }
    }

    nonisolated private static let account = AccountUsage(
        id: "acct", name: "Work", plan: "Max",
        snapshot: UsageSnapshot(fiveHour: RateLimitWindow(usedPercentage: 40, resetsAt: nil),
                                sevenDay: nil, capturedAt: Date()))

    private func model(signIn: Bool, asked: Asked, answer: [AccountUsage] = []) -> AppModel {
        let model = AppModel()
        model.wantsUsage = { true }
        model.readsClaudeSignIn = { signIn }
        model.accountsCacheURL = folder.appendingPathComponent("usage-accounts.json")
        model.readAccounts = { _, _ in
            await asked.note()
            return answer
        }
        return model
    }

    /// Settle the task `askForUsageIfDue` starts.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    func testSwitchedOffNothingIsReadOrAsked() async {
        let asked = Asked()
        let model = model(signIn: false, asked: asked)
        model.askForUsageIfDue(force: true)
        await settle()
        let count = await asked.count
        XCTAssertEqual(count, 0, "with the switch off no sign-in may be read and Anthropic asked nothing")
    }

    func testSwitchedOnItAsksAsBefore() async {
        let asked = Asked()
        let model = model(signIn: true, asked: asked, answer: [Self.account])
        model.askForUsageIfDue(force: true)
        await settle()
        let count = await asked.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(model.usageAccounts, [Self.account])
    }

    func testSwitchingOffTakesTheAccountsRowsAway() {
        var allowed = true
        let model = AppModel()
        model.readsClaudeSignIn = { allowed }
        model.usageAccounts = [Self.account]
        model.dropAccountsUnlessSignInAllowed()
        XCTAssertEqual(model.usageAccounts, [Self.account], "on, the rows stay")
        allowed = false
        model.dropAccountsUnlessSignInAllowed()
        XCTAssertTrue(model.usageAccounts.isEmpty, "off, the figures come from the status line only")
    }

    /// An answer that lands after the switch went off is neither shown nor
    /// written to disk.
    func testAnAnswerArrivingAfterSwitchingOffIsDropped() async {
        var allowed = true
        let model = AppModel()
        let cache = folder.appendingPathComponent("usage-accounts.json")
        model.wantsUsage = { true }
        model.readsClaudeSignIn = { allowed }
        model.accountsCacheURL = cache
        model.readAccounts = { _, _ in
            try? await Task.sleep(nanoseconds: 100_000_000)
            return [Self.account]
        }
        model.askForUsageIfDue(force: true)
        allowed = false
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(model.usageAccounts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
    }

    func testForgetRemovesTheKeptCopy() throws {
        let cache = folder.appendingPathComponent("usage-accounts.json")
        try AccountUsage.save([Self.account], to: cache)
        XCTAssertFalse(AccountUsage.load(from: cache).isEmpty)
        AccountUsage.forget(at: cache)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
    }

    /// On unless switched off, and remembered.
    func testTheSwitchIsOnByDefaultAndRemembered() {
        let store = TestDefaults("com.airlock.test.signin-switch")
        stores.append(store)
        let first = NotchAppearanceModel(defaults: store.defaults)
        XCTAssertTrue(first.readsClaudeSignIn)
        first.readsClaudeSignIn = false
        XCTAssertFalse(NotchAppearanceModel(defaults: store.defaults).readsClaudeSignIn)
    }
}
