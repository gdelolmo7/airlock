import Foundation
import XCTest
@testable import AirlockCore

/// Pro's online notes are a flat allowance a calendar month (the licence
/// server's $3, sold as "about 40 hours of calls a month"). Every notes answer
/// says how much of the month is used; the Mac keeps the last one with its
/// month, and Settings › Plans shows it on a Pro subscriber's card.
final class NotesMeterTests: XCTestCase {
    private let gb = Locale(identifier: "en_GB")
    private let utc = TimeZone(identifier: "UTC")!
    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    private var now: Date { at("2026-12-21T09:00:00Z") }

    private func license(sold: Bool = true, plan: License.Plan = .pro) -> License {
        let renews = at("2027-01-15T09:00:00Z")
        return License(id: "lic_test", email: "a@b.com", product: "airlock", period: .monthly,
                       issued: renews.addingTimeInterval(-30 * 86_400), renewsAt: renews,
                       checkBy: renews.addingTimeInterval(14 * 86_400),
                       ref: sold ? "ls-key" : nil, plan: plan)
    }

    private func page(_ entitlement: Entitlement, use: NotesMeter? = nil,
                      allowanceUntil: Date? = nil) -> PlansPage {
        PlansPage(entitlement: entitlement, stored: nil, period: .yearly, canAskServer: true,
                  notesUse: use, allowanceUntil: allowanceUntil, now: now, locale: gb, timeZone: utc)
    }

    // MARK: - The reading

    /// The server's months are calendar months in UTC, so the reading is
    /// kept with the UTC month it was taken in.
    func testAReadingIsKeptWithItsUTCMonth() {
        XCTAssertEqual(NotesMeter(fraction: 0.62, at: at("2026-12-31T23:30:00Z")).month, "2026-12")
        XCTAssertEqual(NotesMeter(fraction: 0.62, at: at("2027-01-01T00:00:00Z")).month, "2027-01")
    }

    func testAReadingCountsOnlyInItsOwnMonth() {
        let december = NotesMeter(fraction: 0.62, at: at("2026-12-03T10:00:00Z"))
        XCTAssertEqual(december.used(now: now), 0.62)
        XCTAssertNil(december.used(now: at("2027-01-01T00:00:01Z")),
                     "a new month starts again, and nothing is known of it yet")
    }

    func testAReadingIsHeldBetweenNothingAndAll() {
        XCTAssertEqual(NotesMeter(fraction: 1.7, month: "2026-12").fraction, 1)
        XCTAssertEqual(NotesMeter(fraction: -0.2, month: "2026-12").fraction, 0)
        XCTAssertEqual(NotesMeter(fraction: .nan, month: "2026-12").fraction, 0)
    }

    func testTheMonthComesBackOnTheFirstOfTheNextInUTC() {
        XCTAssertEqual(NotesMeter.backOn(now: now), at("2027-01-01T00:00:00Z"))
        XCTAssertEqual(NotesMeter.backOn(now: at("2026-10-31T23:59:59Z")), at("2026-11-01T00:00:00Z"))
    }

    // MARK: - On the Plans page

    func testAProSubscriberSeesHowMuchOfTheMonthIsUsed() throws {
        let use = NotesMeter(fraction: 0.62, at: at("2026-12-20T10:00:00Z"))
        let allowance = try XCTUnwrap(page(.licensed(license()), use: use).allowance)
        XCTAssertEqual(allowance.used, 0.62)
        XCTAssertEqual(allowance.usedLine, "Online notes this month: 62% used · back on 1 January")
        XCTAssertEqual(allowance.promise, "About 40 hours of calls a month. Unused hours don't carry over.")
    }

    /// Nothing known yet (no notes this month, or a Mac that has never had
    /// any): no meter, and never a made-up 0%. What the plan gives is still
    /// said.
    func testNoReadingShowsNoMeter() throws {
        let fresh = try XCTUnwrap(page(.licensed(license())).allowance)
        XCTAssertNil(fresh.used)
        XCTAssertNil(fresh.usedLine)
        XCTAssertEqual(fresh.promise, "About 40 hours of calls a month. Unused hours don't carry over.")

        let lastMonth = NotesMeter(fraction: 0.9, at: at("2026-11-28T10:00:00Z"))
        XCTAssertNil(page(.licensed(license()), use: lastMonth).allowance?.usedLine)
    }

    /// A refusal for the month (a 402) is the surest reading there is, and
    /// its date is the server's: a day after the next payment when it is
    /// the all-time cap that ran out.
    func testAMonthUsedUpSaysAllUsedAndTheServersDate() throws {
        let use = NotesMeter(fraction: 0.97, at: at("2026-12-20T10:00:00Z"))
        let allowance = try XCTUnwrap(page(.licensed(license()), use: use,
                                           allowanceUntil: at("2027-01-16T09:00:00Z")).allowance)
        XCTAssertEqual(allowance.used, 1)
        XCTAssertEqual(allowance.usedLine, "Online notes this month: all used · back on 16 January")

        let past = page(.licensed(license()), use: use, allowanceUntil: at("2026-12-01T00:00:00Z"))
        XCTAssertEqual(past.allowance?.usedLine, "Online notes this month: 97% used · back on 1 January",
                       "a refusal that has lifted is not the month being used up")
    }

    func testThePercentNeverRoundsToNothingOrToAll() {
        let line = { (fraction: Double) in
            self.page(.licensed(self.license()), use: NotesMeter(fraction: fraction, month: "2026-12"))
                .allowance?.usedLine
        }
        XCTAssertEqual(line(0), "Online notes this month: 0% used · back on 1 January")
        XCTAssertEqual(line(0.003), "Online notes this month: under 1% used · back on 1 January")
        XCTAssertEqual(line(0.996), "Online notes this month: 99% used · back on 1 January")
        XCTAssertEqual(line(1), "Online notes this month: all used · back on 1 January")
    }

    func testOnlyAProSubscriberInGoodStandingGetsIt() {
        let use = NotesMeter(fraction: 0.5, month: "2026-12")
        XCTAssertNil(page(.free, use: use).allowance, "Free is sold Pro, not shown a meter")
        XCTAssertNil(page(.licensed(license(plan: .lifetime)), use: use).allowance,
                     "Lifetime never has online notes")
        XCTAssertNil(page(.overdue(license()), use: use).allowance,
                     "a late payment says what is wrong, and online notes wait for it")
        XCTAssertNotNil(page(.grace(license()), use: use).allowance)
        XCTAssertNotNil(page(.licensed(license(sold: false)), use: use).allowance,
                        "a Pro key issued by hand has an allowance too")
    }

    // MARK: - The offer

    func testTheOfferSaysHoursOfCallsNotASetNumber() {
        XCTAssertEqual(PlanCatalog.monthlyNotes, "About 40 hours of calls a month")
        XCTAssertEqual(PlanCatalog.noCarryOver, "Unused hours don't carry over.")
        XCTAssertFalse(page(.free).hero.offer?.note.contains("set number") ?? true)
    }
}
