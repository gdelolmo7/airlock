import XCTest
@testable import AirlockCore

final class LicenseNoticeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func license(renewsIn days: Double) -> License {
        let renews = now.addingTimeInterval(days * 86_400)
        return License(id: "lic_1", email: "a@b.com", product: "airlock", period: .monthly,
                       issued: now, renewsAt: renews,
                       checkBy: renews.addingTimeInterval(14 * 86_400))
    }

    // MARK: - Silence

    /// The island is where you glance at a build or a meeting. A paid-up
    /// subscription must never put anything billing-shaped in front of that.
    func testAPaidSubscriptionSaysNothing() {
        XCTAssertEqual(LicenseNotice.forIsland(.licensed(license(renewsIn: 20))), .none)
    }

    /// The grace window's entire purpose, restated here so it cannot be lost by
    /// a change in the view: a refresh that could not happen is invisible.
    func testGraceSaysNothing() {
        XCTAssertEqual(LicenseNotice.forIsland(.grace(license(renewsIn: -3))), .none)
    }

    // MARK: - Speaking up

    func testOverdueAsksAboveTheWidgets() {
        XCTAssertEqual(LicenseNotice.forIsland(.overdue(license(renewsIn: -40))), .overdue)
    }

    /// Free is a plan, not a problem: the island says nothing about it. The
    /// one-time "You're on Free now" card is the app's, not this notice's.
    func testFreeSaysNothing() {
        XCTAssertEqual(LicenseNotice.forIsland(.free), .none)
    }
}
