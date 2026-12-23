import XCTest
@testable import AirlockCore

final class ClaudeAccountsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Sign-in and profile

    func testReadsASignIn() throws {
        let json = #"{"claudeAiOauth":{"accessToken":"t","expiresAt":1800000060000,"subscriptionType":"max","accountUuid":"a1"},"mcpOAuth":{}}"#
        let signIn = try XCTUnwrap(ClaudeSignIn.parse(Data(json.utf8)))
        XCTAssertEqual(signIn.accessToken, "t")
        XCTAssertEqual(signIn.plan, "max")
        XCTAssertEqual(signIn.accountID, "a1")
        XCTAssertFalse(signIn.hasExpired(at: now))
        XCTAssertTrue(signIn.hasExpired(at: now.addingTimeInterval(61)))
    }

    func testAnythingElseIsNotASignIn() {
        XCTAssertNil(ClaudeSignIn.parse(Data("{}".utf8)))
        XCTAssertNil(ClaudeSignIn.parse(Data(#"{"claudeAiOauth":{"accessToken":""}}"#.utf8)))
        XCTAssertNil(ClaudeSignIn.parse(Data("not json".utf8)))
    }

    func testATeamAccountGoesByItsOrganisation() {
        let json = #"{"oauthAccount":{"accountUuid":"a1","organizationType":"claude_team","organizationName":"Acme"}}"#
        XCTAssertEqual(ClaudeProfile.parse(Data(json.utf8)), ClaudeProfile(accountID: "a1", name: "Acme"))
    }

    func testAPersonalPlanIsPersonal() {
        let json = #"{"oauthAccount":{"accountUuid":"a2","organizationType":"claude_max","organizationName":"Sam's Organization"}}"#
        XCTAssertEqual(ClaudeProfile.parse(Data(json.utf8))?.name, "Personal")
    }

    func testAProfileCarriesItsSignInAddress() {
        let json = #"{"oauthAccount":{"accountUuid":"a1","organizationType":"claude_team","organizationName":"Acme","emailAddress":"sam@acme.co"}}"#
        let profile = ClaudeProfile.parse(Data(json.utf8))
        XCTAssertEqual(profile?.email, "sam@acme.co")
        let signIn = ClaudeSignIn(accessToken: "t", expiresAt: nil, plan: "team", accountID: "a1")
        XCTAssertEqual(AccountUsage.label(signIn: signIn, profile: profile).email, "sam@acme.co")
        let blank = #"{"oauthAccount":{"accountUuid":"a1","emailAddress":""}}"#
        XCTAssertNil(ClaudeProfile.parse(Data(blank.utf8))?.email)
    }

    func testFiguresSavedBeforeAddressesStillLoad() throws {
        let old = #"[{"id":"a","name":"Acme","plan":"Team","snapshot":{"capturedAt":0}}]"#
        let decoded = try JSONDecoder().decode([AccountUsage].self, from: Data(old.utf8))
        XCTAssertEqual(decoded.first?.name, "Acme")
        XCTAssertNil(decoded.first?.email)
    }

    func testLabelFallsBackToThePlan() {
        let signIn = ClaudeSignIn(accessToken: "t", expiresAt: nil, plan: "max", accountID: nil)
        XCTAssertEqual(AccountUsage.label(signIn: signIn, profile: nil).name, "Max")
        XCTAssertNil(AccountUsage.label(signIn: signIn, profile: nil).plan)
        let named = AccountUsage.label(signIn: signIn, profile: ClaudeProfile(accountID: "a", name: "Personal"))
        XCTAssertEqual(named.name, "Personal")
        XCTAssertEqual(named.plan, "Max")
    }

    // MARK: The answer

    /// The shape Anthropic sent on 2026-12-17, trimmed.
    func testReadsTheAnswer() throws {
        let json = #"{"five_hour":{"utilization":11.0,"resets_at":"2026-12-17T16:30:00+00:00"},"seven_day":{"utilization":25,"resets_at":"2026-12-22T12:00:00+00:00"},"seven_day_opus":null}"#
        let snapshot = try XCTUnwrap(ClaudeUsageAnswer.parse(Data(json.utf8), at: now))
        XCTAssertEqual(snapshot.fiveHour?.usedPercentage, 11)
        XCTAssertEqual(snapshot.sevenDay?.usedPercentage, 25)
        XCTAssertEqual(snapshot.fiveHour?.resetsAt, ISO8601DateFormatter().date(from: "2026-12-17T16:30:00Z"))
        XCTAssertEqual(snapshot.capturedAt, now)
    }

    func testAnAnswerWithNoWindowsIsNoReading() {
        XCTAssertNil(ClaudeUsageAnswer.parse(Data(#"{"five_hour":null,"seven_day":null}"#.utf8), at: now))
        XCTAssertNil(ClaudeUsageAnswer.parse(Data(#"{"error":"nope"}"#.utf8), at: now))
    }

    // MARK: When to ask

    func testAsksStraightAwayThenNotWithinTheFloor() {
        XCTAssertTrue(UsageRefresh.isDue(lastAsked: nil, lastActivity: nil, anyWorking: false, now: now))
        XCTAssertFalse(UsageRefresh.isDue(lastAsked: now.addingTimeInterval(-30), lastActivity: now,
                                          anyWorking: true, now: now))
    }

    func testAsksAfterAnAgentDidSomething() {
        let asked = now.addingTimeInterval(-90)
        XCTAssertTrue(UsageRefresh.isDue(lastAsked: asked, lastActivity: now.addingTimeInterval(-10),
                                         anyWorking: false, now: now))
        XCTAssertFalse(UsageRefresh.isDue(lastAsked: asked, lastActivity: now.addingTimeInterval(-200),
                                          anyWorking: false, now: now))
    }

    func testAsksEveryFewMinutesWhileOneWorksAndNeverWhenIdle() {
        let asked = now.addingTimeInterval(-301)
        XCTAssertTrue(UsageRefresh.isDue(lastAsked: asked, lastActivity: nil, anyWorking: true, now: now))
        XCTAssertFalse(UsageRefresh.isDue(lastAsked: now.addingTimeInterval(-86_400), lastActivity: nil,
                                          anyWorking: false, now: now))
    }

    // MARK: Pace

    private func window(_ used: Double, resetsIn: TimeInterval) -> RateLimitWindow {
        RateLimitWindow(usedPercentage: used, resetsAt: now.addingTimeInterval(resetsIn))
    }

    func testTheMarkIsWhereEvenSpendingWouldBe() throws {
        // Three of five hours gone.
        let reading = try XCTUnwrap(UsagePace.reading(window(40, resetsIn: 2 * 3600),
                                                      length: UsagePace.fiveHours, now: now))
        XCTAssertEqual(reading.expected, 60, accuracy: 0.001)
        XCTAssertNil(reading.runsOutAt)
    }

    func testBurningFastSaysWhenItRunsOut() throws {
        // 90% used three hours in: 30% an hour, so 20 minutes left of two hours.
        let reading = try XCTUnwrap(UsagePace.reading(window(90, resetsIn: 2 * 3600),
                                                      length: UsagePace.fiveHours, now: now))
        XCTAssertEqual(try XCTUnwrap(reading.runsOutAt).timeIntervalSince(now), 1200, accuracy: 1)
    }

    func testNoForecastThatLandsJustBeforeTheReset() throws {
        // Just ahead of pace: it would run out minutes before the reset.
        let reading = try XCTUnwrap(UsagePace.reading(window(61, resetsIn: 2 * 3600),
                                                      length: UsagePace.fiveHours, now: now))
        XCTAssertNil(reading.runsOutAt)
    }

    func testNoForecastInTheFirstTenth() throws {
        let reading = try XCTUnwrap(UsagePace.reading(window(20, resetsIn: UsagePace.fiveHours - 600),
                                                      length: UsagePace.fiveHours, now: now))
        XCTAssertNil(reading.runsOutAt)
    }

    func testARolledWindowHasNoPace() {
        XCTAssertNil(UsagePace.reading(window(50, resetsIn: -60), length: UsagePace.fiveHours, now: now))
        XCTAssertNil(UsagePace.reading(RateLimitWindow(usedPercentage: 50, resetsAt: nil),
                                       length: UsagePace.fiveHours, now: now))
    }

    // MARK: One reading for the rest of the app

    func testTheHighestOfEachLimitSpeaksForAll() {
        func account(_ id: String, five: Double, week: Double, fiveResetsIn: TimeInterval = 3600,
                     read: TimeInterval = -60) -> AccountUsage {
            AccountUsage(id: id, name: id, plan: nil, snapshot: UsageSnapshot(
                fiveHour: window(five, resetsIn: fiveResetsIn), sevenDay: window(week, resetsIn: 86_400),
                capturedAt: now.addingTimeInterval(read)))
        }
        let accounts = [account("a", five: 20, week: 95), account("b", five: 88, week: 10),
                        account("rolled", five: 99, week: 5, fiveResetsIn: -10),
                        account("days old", five: 100, week: 100, read: -86_400)]
        let tightest = AccountUsage.tightest(accounts, now: now)
        XCTAssertEqual(tightest?.fiveHour?.usedPercentage, 88)
        XCTAssertEqual(tightest?.sevenDay?.usedPercentage, 95)
        XCTAssertNil(AccountUsage.tightest([], now: now))
    }

    func testAnAnsweringAccountMeansNothingHasStopped() {
        XCTAssertTrue(UsageReadout.showsStopped(wanted: true, connection: .replaced, accountsAnswer: false))
        XCTAssertFalse(UsageReadout.showsStopped(wanted: true, connection: .replaced, accountsAnswer: true))
    }

    func testAccountsSurviveARoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let accounts = [AccountUsage(id: "a", name: "Acme", plan: "Team", snapshot: UsageSnapshot(
            fiveHour: window(11, resetsIn: 600), sevenDay: nil, capturedAt: now))]
        try AccountUsage.save(accounts, to: url)
        XCTAssertEqual(AccountUsage.load(from: url), accounts)
        XCTAssertEqual(AccountUsage.load(from: url.appendingPathExtension("missing")), [])
    }
}
