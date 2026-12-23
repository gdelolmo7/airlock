import Foundation
import XCTest
@testable import AirlockCore

/// The subscription's state a key carries (`License.status`), and what the app
/// says with it: "ends on" after cancelling, the card being retried, and a
/// subscription that ended because a payment was refunded or didn't go
/// through. And `.overdue`, where the app knows only that it couldn't check.
final class SubscriptionStateTests: XCTestCase {
    private let gb = Locale(identifier: "en_GB")
    private let utc = TimeZone(identifier: "UTC")!
    private let now = ISO8601DateFormatter().date(from: "2026-10-16T09:00:00Z")!

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso + "T09:00:00Z")! }

    private func license(renewsAt: String = "2026-11-15", issued: String? = nil,
                         status: License.Status? = nil) -> License {
        let renews = date(renewsAt)
        return License(id: "lic_test", email: "a@b.com", product: "airlock", period: .monthly,
                       issued: issued.map(date) ?? renews.addingTimeInterval(-30 * 86_400), renewsAt: renews,
                       checkBy: renews.addingTimeInterval(14 * 86_400), ref: "ls-key", plan: .pro,
                       status: status)
    }

    private func page(_ entitlement: Entitlement) -> PlansPage {
        PlansPage(entitlement: entitlement, stored: entitlement.license, period: .yearly, canAskServer: true,
                  now: now, locale: gb, timeZone: utc)
    }

    // MARK: - The key

    /// Read from hand-written payloads, as the licence server writes them:
    /// a state this build doesn't know reads as none, never as a broken key.
    func testTheStateIsReadFromTheServersWords() throws {
        func decoded(_ status: String?) throws -> License {
            let field = status.map { #","status":"\#($0)""# } ?? ""
            let json = #"{"checkBy":"2026-11-29T09:00:00Z","email":"a@b.com","id":"lic_1","issued":"2026-10-16T09:00:00Z","#
                + #""period":"monthly","plan":"pro","product":"airlock","ref":"k","renewsAt":"2026-11-15T09:00:00Z""#
                + field + "}"
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(License.self, from: Data(json.utf8))
        }
        XCTAssertNil(try decoded(nil).status)
        XCTAssertEqual(try decoded("cancelled").status, .cancelled)
        XCTAssertEqual(try decoded("past_due").status, .pastDue)
        XCTAssertEqual(try decoded("refunded").status, .refunded)
        XCTAssertEqual(try decoded("unpaid").status, .unpaid)
        XCTAssertNil(try decoded("something_new").status, "a newer key must never fail in an older app")
    }

    /// A key with no state writes none, so it is what it always was.
    func testNoStateWritesNothing() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        XCTAssertFalse(String(decoding: try encoder.encode(license()), as: UTF8.self).contains("status"))
        XCTAssertTrue(String(decoding: try encoder.encode(license(status: .pastDue)), as: UTF8.self)
            .contains(#""status":"past_due""#))
    }

    // MARK: - What it is worth

    /// A key that says the subscription ENDED is Free, whatever its dates: a
    /// refund takes effect when it is heard of, not when the period it no
    /// longer pays for would have run out.
    func testAnEndedKeyIsFree() {
        for status: License.Status in [.refunded, .unpaid] {
            XCTAssertEqual(Entitlement.resolve(verdict: .valid(license(status: status)), now: now),
                           .free, "\(status)")
        }
    }

    /// Cancelled and still paid up, or a card being retried: the plan it paid
    /// for, as before. A payment problem is never a downgrade.
    func testCancelledAndRetriedKeepTheirPlan() {
        let cancelled = license(status: .cancelled)
        XCTAssertEqual(Entitlement.resolve(verdict: .valid(cancelled), now: now),
                       .licensed(cancelled))
        let retried = license(renewsAt: "2026-10-10", status: .pastDue)
        XCTAssertEqual(Entitlement.resolve(verdict: .valid(retried), now: now), .grace(retried))
    }

    // MARK: - Cancelled

    /// "Ends on 15 November", never "renews on"; no "Cancel subscription"
    /// for something already cancelled, and a way to keep Pro instead.
    func testACancelledSubscriptionSaysWhenItEnds() {
        let cancelled = page(.licensed(license(status: .cancelled)))
        XCTAssertEqual(cancelled.current.summary, "Ends on 15 November, then you're on Free. You won't be charged again.")
        XCTAssertFalse(cancelled.current.summary.contains("renews"))
        XCTAssertFalse(cancelled.current.needsAttention)
        XCTAssertTrue(cancelled.current.manages)
        XCTAssertEqual(cancelled.stepsDown.map(\.button), [.keep(.pro)])
        XCTAssertFalse(cancelled.stepsDown.contains { $0.button == .cancel })
        XCTAssertEqual(cancelled.stepsDownHeading, "Changed your mind?")
        XCTAssertEqual(cancelled.stepsDown.first?.sentence,
                       "Start it again on your subscription page before 15 November and nothing changes.")
        XCTAssertEqual(PlansPage.Button.keep(.pro).title, "Keep Pro")
        XCTAssertTrue(PlansPage.Button.keep(.pro).opensBrowser)
    }

    /// Past its end and waiting for the shop's answer: no date in the future.
    func testACancelledSubscriptionPastItsEnd() {
        let ended = page(.grace(license(renewsAt: "2026-10-12", status: .cancelled)))
        XCTAssertEqual(ended.current.summary, "Ended on 12 October. You're moving to Free.")
    }

    // MARK: - A card being retried

    /// Said in Settings, amber, with the way to fix it; the island stays
    /// quiet, as it does for all of grace.
    func testACardBeingRetriedIsSaidInSettingsOnly() {
        for entitlement in [Entitlement.licensed(license(status: .pastDue)),
                            .grace(license(renewsAt: "2026-10-10", status: .pastDue))] {
            let retried = page(entitlement)
            XCTAssertTrue(retried.current.needsAttention)
            XCTAssertTrue(retried.current.manages)
            XCTAssertEqual(retried.current.summary,
                           "Your card didn't go through, and the shop is trying it again. Update it under Manage subscription.")
            XCTAssertNil(retried.current.price)
            XCTAssertEqual(retried.stepsDown, [], "the card is fixed first")
            XCTAssertEqual(LicenseNotice.forIsland(entitlement), .none)
        }
    }

    // MARK: - Couldn't check

    /// Past `checkBy` the Mac only knows it couldn't ask: it says that, since
    /// when, and puts "Check now" first. Never "the last payment didn't go
    /// through" when nobody said so.
    func testOverdueSaysItCouldntCheck() {
        let overdue = page(.overdue(license(renewsAt: "2026-09-01", issued: "2026-08-02")))
        XCTAssertEqual(overdue.current.summary, "Airlock couldn't check your subscription since 2 August.")
        XCTAssertFalse(overdue.current.summary.contains("didn't go through"))
        XCTAssertTrue(overdue.current.checksFirst)
        XCTAssertTrue(overdue.current.needsAttention)
        XCTAssertTrue(overdue.current.manages)
        XCTAssertEqual(overdue.current.note, "If your card changed, update it under Manage subscription.")
    }

    /// When the last answer was that the card was being retried, both are
    /// said: that is all that is known.
    func testOverdueAfterARetriedCard() {
        let overdue = page(.overdue(license(renewsAt: "2026-09-01", issued: "2026-09-03", status: .pastDue)))
        XCTAssertEqual(overdue.current.summary,
                       "Your card didn't go through, and Airlock couldn't check again since 3 September.")
        XCTAssertTrue(overdue.current.checksFirst)
    }

    /// Only an overdue subscription asks to be checked first.
    func testNothingElseChecksFirst() {
        for entitlement in [Entitlement.free, .licensed(license()), .grace(license(renewsAt: "2026-10-10")),
                            .licensed(license(status: .pastDue))] {
            XCTAssertFalse(page(entitlement).current.checksFirst, "\(entitlement)")
        }
    }

    // MARK: - You're on Free now

    func testTheFreeCardSaysWhyItEnded() {
        func message(_ status: License.Status?, endedOn: String) -> String {
            let before = PlanBefore(endedLicense: license(renewsAt: endedOn, status: status))
            let card = FreeCard(before: before, changes: [])
            return card.message(now: now, locale: gb, timeZone: utc)
        }
        XCTAssertEqual(message(.unpaid, endedOn: "2026-10-01"),
                       "Your Pro subscription ended on 1 October because the payment didn't go through. "
                       + "Airlock keeps working, and nothing you made is gone.")
        XCTAssertEqual(message(.refunded, endedOn: "2026-10-14"),
                       "Your Pro payment was refunded, so your subscription ended on 14 October. "
                       + "Airlock keeps working, and nothing you made is gone.")
        XCTAssertEqual(message(nil, endedOn: "2026-10-01"),
                       "Your Pro subscription ended on 1 October. Airlock keeps working, and nothing you made is gone.")
    }

    /// A Free card remembered by an earlier version, with no state, reads as
    /// it did.
    func testAnEarlierPlanBeforeStillReads() throws {
        let earlier = #"{"plan":{"plan":"pro","isPaid":true},"ending":"subscription","endedOn":0}"#
        let before = try JSONDecoder().decode(PlanBefore.self, from: Data(earlier.utf8))
        XCTAssertNil(before.status)
    }
}
