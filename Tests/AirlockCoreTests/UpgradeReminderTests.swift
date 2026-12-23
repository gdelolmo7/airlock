import XCTest
@testable import AirlockCore

/// Free's reminders: at most one a day across every kind, never during a call
/// or while an agent is asking, "Not now" quiets a kind for 14 days, and one
/// shown stays until it is answered.
final class UpgradeReminderTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func day(_ month: Int, _ day: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func due(_ reminders: UpgradeReminders, at now: Date, onFree: Bool = true,
                     callOn: Bool = false, agentAsking: Bool = false,
                     uses: Set<UpgradeReminder.Use> = []) -> UpgradeReminder? {
        reminders.due(onFree: onFree, callOn: callOn, agentAsking: agentAsking, uses: uses,
                      now: now, calendar: calendar)
    }

    /// October with one call stopped at the limit: the recap is due in November.
    private func afterOctober() -> UpgradeReminders {
        var reminders = UpgradeReminders()
        reminders.notesStopped(now: day(10, 3), calendar: calendar)
        return reminders
    }

    private var october: UpgradeReminder {
        .monthlyRecap(FreeMonth(month: day(10, 1, 0), callsStopped: 1))
    }

    // MARK: - One a day

    func testNothingHappenedMeansNothingToSay() {
        XCTAssertNil(due(UpgradeReminders(), at: day(10, 16)))
    }

    func testAtMostOneADayAcrossEveryKind() {
        var reminders = afterOctober()
        reminders.openedOnFree(now: day(10, 1))
        let first = due(reminders, at: day(11, 1, 11), uses: [.callNotes])
        XCTAssertEqual(first, october, "the month's news goes before the week's card")
        reminders.shown(first!, now: day(11, 1, 11))
        reminders.answered()

        XCTAssertNil(due(reminders, at: day(11, 1, 16), uses: [.callNotes]), "one a day, whatever kind")
        XCTAssertNil(due(reminders, at: day(11, 1, 23), uses: [.callNotes]))
    }

    func testTheFreeCardIsTheDaysOne() {
        var reminders = afterOctober()
        reminders.anotherCardShown(now: day(11, 1, 9))
        XCTAssertNil(due(reminders, at: day(11, 1, 12)))
        XCTAssertEqual(due(reminders, at: day(11, 2, 9)), october)
    }

    func testOnlyOnFree() {
        XCTAssertNil(due(afterOctober(), at: day(11, 1, 12), onFree: false))
    }

    // MARK: - Never in the way

    func testQuietDuringACallAndWhileAnAgentAsks() {
        let reminders = afterOctober()
        XCTAssertNil(due(reminders, at: day(11, 1, 12), callOn: true))
        XCTAssertNil(due(reminders, at: day(11, 1, 12), agentAsking: true))
        XCTAssertEqual(due(reminders, at: day(11, 1, 12)), october,
                       "waits for the call or the question to be over, then shows")
    }

    // MARK: - Not now

    func testNotNowQuietsThatKindForFourteenDays() {
        var reminders = afterOctober()
        let card = due(reminders, at: day(11, 1, 11))
        XCTAssertEqual(card, october)
        reminders.shown(card!, now: day(11, 1, 11))
        reminders.notNow(.recap, now: day(11, 1, 11), calendar: calendar)

        XCTAssertTrue(reminders.isQuiet(.recap, now: day(11, 9)))
        XCTAssertTrue(reminders.isQuiet(.recap, now: day(11, 15, 9)))
        XCTAssertFalse(reminders.isQuiet(.recap, now: day(11, 15, 12)), "back after 14 days")
        for date in [day(11, 9), day(11, 14), day(11, 15, 9)] {
            XCTAssertNil(due(reminders, at: date), "quiet on \(date)")
        }
    }

    /// Quiet for the recap at the turn of a month: nothing on the first,
    /// the recap once the 14 days are over.
    func testAQuietKindComesBackWhenItsDaysAreOver() {
        var reminders = afterOctober()
        reminders.notNow(.recap, now: day(10, 25), calendar: calendar)
        XCTAssertNil(due(reminders, at: day(11, 1)))
        XCTAssertNil(due(reminders, at: day(11, 7)))
        XCTAssertEqual(due(reminders, at: day(11, 8, 12)), october)
    }

    func testNotNowQuietsOnlyItsOwnKind() {
        var reminders = afterOctober()
        reminders.notNow(.week, now: day(11, 1, 8), calendar: calendar)
        XCTAssertEqual(due(reminders, at: day(11, 1, 10)), october)
    }

    // MARK: - Until it is answered

    func testAShownCardComesBackUntilItIsAnswered() {
        var reminders = afterOctober()
        reminders.shown(october, now: day(11, 1, 11))
        XCTAssertEqual(due(reminders, at: day(11, 1, 12)), october, "the same one, later that day")
        XCTAssertEqual(due(reminders, at: day(11, 5, 9)), october, "and days later")
        XCTAssertNil(due(reminders, at: day(11, 5, 9), callOn: true), "still never in the way")
        XCTAssertNil(due(reminders, at: day(11, 5, 9), agentAsking: true))
        XCTAssertNil(due(reminders, at: day(11, 5, 9), onFree: false))

        reminders.answered()
        XCTAssertNil(reminders.unanswered)
        XCTAssertNil(due(reminders, at: day(11, 6, 9)), "See Pro answered it")
    }

    func testNotNowAnswersItAndOnlyItsOwnKind() {
        var reminders = afterOctober()
        reminders.shown(october, now: day(11, 1, 11))
        reminders.notNow(.week, now: day(11, 1, 11), calendar: calendar)
        XCTAssertEqual(reminders.unanswered, .recap)
        reminders.notNow(.recap, now: day(11, 1, 12), calendar: calendar)
        XCTAssertNil(reminders.unanswered)
        XCTAssertNil(due(reminders, at: day(11, 2, 9)))
    }

    /// It comes back as it reads now, and waits while there is nothing true
    /// to say with it.
    func testABackCardReadsAsItDoesNow() {
        var week = UpgradeReminders()
        week.openedOnFree(now: day(10, 1))
        week.shown(.firstWeek(uses: [.callNotes]), now: day(10, 9))
        XCTAssertNil(due(week, at: day(10, 10)), "nothing in use, nothing true to say")
        XCTAssertEqual(due(week, at: day(10, 11), uses: [.callNotes]), .firstWeek(uses: [.callNotes]))

        var recap = afterOctober()
        recap.shown(october, now: day(11, 1, 11))
        XCTAssertNil(due(recap, at: day(12, 2)), "October is no longer last month, and November let nothing go")
    }

    func testLeavingFreeDropsIt() {
        var reminders = afterOctober()
        reminders.shown(october, now: day(11, 1, 11))
        reminders.leftFree()
        XCTAssertNil(reminders.unanswered)
        XCTAssertNil(due(reminders, at: day(11, 20)), "back on Free later, this month's recap is spent")
    }

    // MARK: - Each kind's own rule

    func testTheRecapIsLastMonthsAndShowsOnceInTheNext() {
        var reminders = UpgradeReminders()
        reminders.notesStopped(now: day(10, 3), calendar: calendar)
        reminders.notesStopped(now: day(10, 20), calendar: calendar)
        XCTAssertNil(due(reminders, at: day(10, 31, 10)), "not before the month is over")

        guard case let .monthlyRecap(month) = due(reminders, at: day(11, 1, 9)) else {
            return XCTFail("a recap on the first")
        }
        XCTAssertEqual(month.title(timeZone: calendar.timeZone), "Your October on Free")
        XCTAssertEqual(month.lines.map(\.count), [2])
        XCTAssertEqual(month.lines.map(\.label), ["calls went past Free's 60 minutes"])
        XCTAssertEqual(FreeMonth(month: day(10, 1, 0), callsStopped: 1).lines.map(\.label),
                       ["call went past Free's 60 minutes"])
        reminders.shown(.monthlyRecap(month), now: day(11, 1, 9))
        reminders.answered()
        XCTAssertNil(due(reminders, at: day(11, 2, 9)), "once a month")
        XCTAssertNil(due(reminders, at: day(11, 30, 9)))
    }

    func testTheRecapStillCountsOnceTheNewMonthHasStarted() {
        var reminders = UpgradeReminders()
        reminders.notesStopped(now: day(10, 20), calendar: calendar)
        reminders.notesStopped(now: day(10, 21), calendar: calendar)
        reminders.notesStopped(now: day(11, 1, 8), calendar: calendar)
        guard case let .monthlyRecap(month) = due(reminders, at: day(11, 1, 9)) else {
            return XCTFail("October's recap, with November already counting")
        }
        XCTAssertEqual(month.callsStopped, 2)
    }

    func testNoRecapForAMonthThatLetNothingGoOrIsLongPast() {
        var reminders = UpgradeReminders()
        XCTAssertNil(due(reminders, at: day(11, 1)))
        reminders.notesStopped(now: day(8, 20), calendar: calendar)
        XCTAssertNil(due(reminders, at: day(10, 1)), "August is not last month in October")
    }

    /// A month counted by an older version, when Free also limited the
    /// clipboard and the agents: those figures say nothing now.
    func testAMonthWithOnlyClipboardOrAgentFiguresIsNotWorthShowing() throws {
        let month = day(10, 1, 0).timeIntervalSinceReferenceDate
        let json = #"{"month": \#(month), "callsStopped": 0, "copiesLetGo": 214, "agentsInTerminal": 6}"#
        let back = try JSONDecoder().decode(FreeMonth.self, from: Data(json.utf8))
        XCTAssertFalse(back.isWorthShowing)
        XCTAssertTrue(back.lines.isEmpty)

        let stored = #"{"shownAt": {}, "quietUntil": {}, "lastMonth": \#(json)}"#
        let reminders = try JSONDecoder().decode(UpgradeReminders.self, from: Data(stored.utf8))
        XCTAssertNil(due(reminders, at: day(11, 1)), "no recap of it")
    }

    // MARK: - A week in

    func testTheWeeksCardComesAWeekAfterTheFirstOpenOnFree() {
        var reminders = UpgradeReminders()
        reminders.openedOnFree(now: day(10, 1, 9))
        reminders.openedOnFree(now: day(10, 5, 9))
        XCTAssertNil(due(reminders, at: day(10, 8, 8), uses: [.callNotes]), "not yet a week")
        XCTAssertEqual(due(reminders, at: day(10, 8, 9), uses: [.callNotes]), .firstWeek(uses: [.callNotes]),
                       "a week from the first open, not the last")
        XCTAssertNil(due(reminders, at: day(10, 8, 9)), "nothing in use, nothing true to say")
        XCTAssertNil(due(reminders, at: day(10, 8, 9), onFree: false, uses: [.callNotes]))
        XCTAssertNil(due(reminders, at: day(10, 8, 9), callOn: true, uses: [.callNotes]))
    }

    func testTheWeeksCardShowsOnceEver() {
        var reminders = UpgradeReminders()
        reminders.openedOnFree(now: day(10, 1))
        let card = due(reminders, at: day(10, 9), uses: [.callNotes])
        XCTAssertEqual(card, .firstWeek(uses: [.callNotes]))
        reminders.shown(card!, now: day(10, 9))
        reminders.notNow(.week, now: day(10, 9), calendar: calendar)
        XCTAssertNil(due(reminders, at: day(10, 10), uses: [.callNotes]))
        XCTAssertNil(due(reminders, at: day(12, 1), uses: [.callNotes]), "not after Not now runs out either")
        XCTAssertNil(UpgradeReminder.firstWeek(uses: [.callNotes]).notNowHint, "it never comes back anyway")
    }

    /// Only for somebody nothing has said Pro to: a limit's reminder, or
    /// "You're on Free now", already did.
    func testNoWeeksCardAfterAnyOtherCard() {
        var reminders = afterOctober()
        reminders.openedOnFree(now: day(10, 28))
        reminders.shown(october, now: day(11, 1))
        reminders.answered()
        XCTAssertNil(due(reminders, at: day(11, 9), uses: [.callNotes]))

        var dropped = UpgradeReminders()
        dropped.openedOnFree(now: day(10, 1))
        dropped.anotherCardShown(now: day(10, 1))
        XCTAssertNil(due(dropped, at: day(10, 9), uses: [.callNotes]))
    }

    /// A limit that was met is news, so its card goes before the week's.
    func testALimitsCardGoesFirst() {
        var reminders = afterOctober()
        reminders.openedOnFree(now: day(10, 1))
        XCTAssertEqual(due(reminders, at: day(11, 1, 10), uses: [.callNotes]), october)
    }

    func testTheWeeksCardSaysWhatProAddsToWhatIsUsed() {
        XCTAssertEqual(UpgradeReminder.firstWeek(uses: [.callNotes]).message,
                       "On Pro, call notes would cover whole calls, with notes and to-dos written for you.")
        XCTAssertEqual(UpgradeReminder.firstWeek(uses: [.callNotes]).title, "A week with Airlock")
    }

    /// Preferences written before the week's card read back with no first
    /// open, so a copy already on Free starts its week now.
    func testOlderPreferencesStartTheWeekNow() throws {
        var reminders = UpgradeReminders()
        reminders.notesStopped(now: day(10, 16), calendar: calendar)
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(reminders))
            as? [String: Any])
        stored["firstOpenOnFree"] = nil
        var back = try JSONDecoder().decode(UpgradeReminders.self,
                                            from: JSONSerialization.data(withJSONObject: stored))
        XCTAssertNil(back.firstOpenOnFree)
        back.openedOnFree(now: day(10, 20))
        XCTAssertEqual(back.firstOpenOnFree, day(10, 20))
    }

    /// Preferences from before 2026-12-18, when Free also limited the
    /// clipboard and the agents: a card of a kind that is gone was left
    /// unanswered. The card goes; everything else is kept.
    func testPreferencesWithACardOfAKindThatIsGoneReadBackWithoutIt() throws {
        let shown = day(10, 16, 11).timeIntervalSinceReferenceDate
        let quiet = day(10, 30).timeIntervalSinceReferenceDate
        let october = day(10, 1, 0).timeIntervalSinceReferenceDate
        for kind in ["clipboard", "agents"] {
            let json = #"""
            {"lastShown": \#(shown),
             "shownAt": {"\#(kind)": \#(shown), "recap": \#(shown)},
             "quietUntil": {"agents": \#(quiet), "recap": \#(quiet)},
             "clipboardFilled": \#(shown),
             "lastInTerminal": {"asking": "api-server", "answering": "storefront", "at": \#(shown)},
             "thisMonth": {"month": \#(october), "callsStopped": 2, "copiesLetGo": 63, "agentsInTerminal": 4},
             "firstOpenOnFree": \#(shown),
             "unanswered": "\#(kind)"}
            """#
            let back = try JSONDecoder().decode(UpgradeReminders.self, from: Data(json.utf8))
            XCTAssertNil(back.unanswered, "the \(kind) card is gone")
            XCTAssertEqual(back.lastShown, day(10, 16, 11))
            XCTAssertEqual(back.shownAt["recap"], day(10, 16, 11))
            XCTAssertEqual(back.shownAt[kind], day(10, 16, 11))
            XCTAssertEqual(back.quietUntil["recap"], day(10, 30))
            XCTAssertTrue(back.isQuiet(.recap, now: day(10, 29)))
            XCTAssertEqual(back.thisMonth?.callsStopped, 2)
            XCTAssertEqual(back.firstOpenOnFree, day(10, 16, 11))
            XCTAssertNil(due(back, at: day(10, 20), uses: [.callNotes]), "nothing comes back in its place")
        }
    }

    // MARK: - Words

    func testNotNowIsOnlyExplainedWhereTheCardComesBack() {
        XCTAssertEqual(october.notNowHint, "“Not now” hides this for 14 days")
        XCTAssertNil(UpgradeReminder.firstWeek(uses: [.callNotes]).notNowHint, "it never comes back anyway")
        XCTAssertNil(october.message, "the recap is its lines")
    }

    /// The recap shows the month after, and a kept rest lasts a week, so it
    /// says what Pro can still open, if anything (review PLAN-15).
    func testTheRecapSaysWhatProCanStillOpen() {
        let gb = Locale(identifier: "en_GB")
        let tz = calendar.timeZone
        func closing(_ month: FreeMonth, at now: Date) -> String {
            month.closing(now: now, locale: gb, timeZone: tz)
        }
        let nov1 = day(11, 1, 11)
        XCTAssertEqual(closing(FreeMonth(month: day(10, 1), callsStopped: 3), at: nov1),
                       "Next time, Pro keeps the whole call.", "nothing kept, or months counted before")
        XCTAssertEqual(closing(FreeMonth(month: day(10, 1), callsStopped: 3, keptUntil: [day(10, 10), day(10, 20)]),
                               at: nov1),
                       "Next time, Pro keeps the whole call.", "all gone by now")
        XCTAssertEqual(closing(FreeMonth(month: day(10, 1), callsStopped: 1, keptUntil: [day(11, 3)]), at: nov1),
                       "Pro can still open the rest of it, until Tuesday 3 November.")
        XCTAssertEqual(closing(FreeMonth(month: day(10, 1), callsStopped: 3,
                                         keptUntil: [day(10, 10), day(11, 4)]), at: nov1),
                       "Pro can still open the rest of one of them, until Wednesday 4 November.")
        XCTAssertEqual(closing(FreeMonth(month: day(10, 1), callsStopped: 3,
                                         keptUntil: [day(11, 6), day(11, 3)]), at: nov1),
                       "Pro can still open the rest of 2 of them. The first goes on Tuesday 3 November.")
    }

    func testAKeptRestIsCountedWithItsMonth() {
        var reminders = UpgradeReminders()
        reminders.notesStopped(now: day(10, 28), keptUntil: day(11, 4), calendar: calendar)
        reminders.notesStopped(now: day(10, 29), calendar: calendar)
        XCTAssertEqual(reminders.thisMonth?.callsStopped, 2)
        XCTAssertEqual(reminders.thisMonth?.keptUntil, [day(11, 4)])
    }

    func testKeptAcrossALaunch() throws {
        var reminders = afterOctober()
        reminders.notNow(.week, now: day(10, 16), calendar: calendar)
        reminders.shown(october, now: day(11, 1, 11))
        let back = try JSONDecoder().decode(UpgradeReminders.self, from: JSONEncoder().encode(reminders))
        XCTAssertEqual(back, reminders)
        XCTAssertEqual(back.unanswered, .recap, "still waiting for an answer after a relaunch")
    }
}
