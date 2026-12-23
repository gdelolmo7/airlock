import Foundation
import XCTest
@testable import AirlockCore

/// Moving a licence to another Mac without writing to support: the key the
/// Mac it left is sent (`License.Status.moved`), what it says, and the Plans
/// page remembering a subscriber who took their key off ("Subscribed already?
/// Paste your key") instead of offering a brand-new checkout.
final class SeatMoveTests: XCTestCase {
    private let gb = Locale(identifier: "en_GB")
    private let utc = TimeZone(identifier: "UTC")!
    private let now = ISO8601DateFormatter().date(from: "2026-10-16T09:00:00Z")!

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso + "T09:00:00Z")! }

    private func license(renewsAt: String = "2026-11-15", status: License.Status? = nil,
                         plan: License.Plan = .pro) -> License {
        let renews = date(renewsAt)
        return License(id: "lic_test", email: "a@b.com", product: "airlock", period: .monthly,
                       issued: renews.addingTimeInterval(-30 * 86_400), renewsAt: renews,
                       checkBy: renews.addingTimeInterval(14 * 86_400), ref: "ls-key", machine: "MAC-A",
                       plan: plan, status: status)
    }

    private func page(_ entitlement: Entitlement, stored: License? = nil, subscribedBefore: Bool) -> PlansPage {
        PlansPage(entitlement: entitlement, stored: stored ?? entitlement.license, period: .yearly,
                  canAskServer: true, subscribedBefore: subscribedBefore, now: now, locale: gb, timeZone: utc)
    }

    // MARK: - The Mac it left

    /// The server's word for it, read from a hand-written payload.
    func testMovedIsReadFromTheServersWords() throws {
        let json = #"{"checkBy":"2026-10-16T09:00:00Z","email":"a@b.com","id":"lic_1","issued":"2026-10-16T09:00:00Z","#
            + #""machine":"MAC-A","period":"monthly","plan":"pro","product":"airlock","ref":"k","#
            + #""renewsAt":"2026-10-16T09:00:00Z","status":"moved"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(License.self, from: Data(json.utf8)).status, .moved)
        XCTAssertTrue(License.Status.moved.hasEnded)
    }

    /// The Mac a licence moved from is on Free as soon as it hears, whatever
    /// the dates on the key it held.
    func testAMovedKeyIsFree() {
        let moved = license(renewsAt: "2026-11-15", status: .moved)
        XCTAssertEqual(Entitlement.resolve(verdict: .valid(moved), now: now), .free)
    }

    /// "You're on Free now" says where the licence went, not that a
    /// subscription ended: it is still being paid for, on the other Mac.
    func testTheFreeCardSaysTheLicenceMoved() {
        let before = PlanBefore(endedLicense: license(renewsAt: "2026-10-16", status: .moved))
        XCTAssertEqual(FreeCard(before: before, changes: []).message(now: now, locale: gb, timeZone: utc),
                       "Your Pro licence moved to another Mac on 16 October. "
                       + "Airlock keeps working, and nothing you made is gone.")
    }

    // MARK: - Subscribed already? Paste your key

    /// Took their key off this Mac (Remove, or moved it away): the big card's
    /// button pastes the key back rather than starting a second subscription,
    /// and a new checkout is still there for somebody who wants one.
    func testASubscriberWithoutTheirKeyIsAskedForItFirst() throws {
        let shown = page(.free, subscribedBefore: true)
        XCTAssertTrue(shown.returning)
        let offer = try XCTUnwrap(shown.hero.offer)
        XCTAssertEqual(offer.button, .enterKey)
        XCTAssertEqual(offer.button.title, "Paste your key")
        XCTAssertFalse(offer.button.opensBrowser)
        XCTAssertEqual(offer.secondary, .get(.pro))
    }

    /// The Mac a licence moved away from is a subscriber without their key
    /// too: the subscription is paid, just on another Mac.
    func testTheMacItMovedFromIsAskedForTheKeyToo() throws {
        let moved = license(renewsAt: "2026-10-16", status: .moved)
        let shown = page(.free, stored: moved, subscribedBefore: true)
        XCTAssertTrue(shown.returning)
        XCTAssertEqual(shown.hero.offer?.button, .enterKey)
    }

    /// Nobody else: somebody who never subscribed is offered Pro as before;
    /// a subscription that ended and still has its key here gets "Check my
    /// plan now" and Get Pro, as before; and somebody paying is sold nothing.
    func testEverybodyElseSeesThePageAsBefore() {
        let stranger = page(.free, subscribedBefore: false)
        XCTAssertFalse(stranger.returning)
        XCTAssertEqual(stranger.hero.offer?.button, .get(.pro))
        XCTAssertNil(stranger.hero.offer?.secondary)

        let ended = license(renewsAt: "2026-10-01", status: .refunded)
        let refunded = page(.free, stored: ended, subscribedBefore: true)
        XCTAssertFalse(refunded.returning)
        XCTAssertEqual(refunded.hero.offer?.button, .get(.pro))

        let paying = page(.licensed(license()), subscribedBefore: true)
        XCTAssertFalse(paying.returning)
        XCTAssertNil(paying.hero.offer)
    }
}
