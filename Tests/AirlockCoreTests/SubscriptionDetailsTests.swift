import Foundation
import XCTest
@testable import AirlockCore

/// What Settings › Plans adds under a subscription: the address the licence
/// is under (the shop's page asks for it), yearly for a monthly subscriber,
/// and the question before a lifetime code takes a subscription's place.
final class SubscriptionDetailsTests: XCTestCase {
    private let renews = ISO8601DateFormatter().date(from: "2026-11-15T09:00:00Z")!

    private func license(_ plan: License.Plan = .pro, _ period: License.Period = .monthly,
                         email: String = "maria@example.com", sold: Bool = true) -> License {
        License(id: "lic_test", email: email, product: "airlock", period: period,
                issued: renews.addingTimeInterval(-30 * 86_400), renewsAt: renews,
                checkBy: renews.addingTimeInterval(14 * 86_400),
                ref: sold ? "ls-key" : nil, plan: plan)
    }

    // MARK: - The address

    /// The shop's subscription page asks for an email and sends a link
    /// there, so the page says which address that is.
    func testASubscriptionShowsTheAddressItIsUnder() {
        let details = SubscriptionDetails(entitlement: .licensed(license()))
        XCTAssertEqual(details.email, "maria@example.com")
        XCTAssertEqual(details.emailLine, "Subscribed as maria@example.com")
        XCTAssertEqual(details.emailNote,
                       "Your subscription page asks for this address, then emails you a link to sign in.")
    }

    /// A payment that didn't go through is fixed on that same page.
    func testTheAddressStaysWhileAPaymentIsLateOrInGrace() {
        XCTAssertEqual(SubscriptionDetails(entitlement: .grace(license())).email, "maria@example.com")
        XCTAssertEqual(SubscriptionDetails(entitlement: .overdue(license())).email, "maria@example.com")
    }

    /// No subscription page to sign in to: no address. AppSumo keys carry
    /// none, and a key issued by hand has no shop behind it.
    func testNoAddressWithoutASubscription() {
        XCTAssertNil(SubscriptionDetails(entitlement: .free).email)
        XCTAssertNil(SubscriptionDetails(entitlement: .licensed(license(.lifetime, .yearly, email: ""))).email)
        XCTAssertNil(SubscriptionDetails(entitlement: .licensed(license(sold: false))).email)
        XCTAssertNil(SubscriptionDetails(entitlement: .licensed(license(email: "  "))).email)
    }

    // MARK: - Yearly

    /// A monthly subscriber is told what a year costs, what it saves, and
    /// where switching happens. Nothing is said about what happens to the
    /// month already paid: the shop decides that, not the app.
    func testAMonthlySubscriberIsShownYearly() throws {
        let yearly = try XCTUnwrap(SubscriptionDetails(entitlement: .licensed(license())).yearly)
        XCTAssertEqual(yearly.title, "Pay yearly: €71.99 a year")
        XCTAssertEqual(yearly.detail,
                       "€23.89 less than 12 months at €7.99: almost 3 months free. "
                       + "You switch on your subscription page.")
        XCTAssertEqual(yearly.button, "Switch to yearly")
    }

    /// The saving is the real difference between twelve months and a year.
    func testTheSavingIsTheRealDifference() {
        let twelveMonths = 12 * PlanCatalog.cents(.pro, .monthly)
        XCTAssertEqual(SubscriptionDetails.yearlySavingCents, twelveMonths - PlanCatalog.cents(.pro, .yearly))
        XCTAssertGreaterThan(SubscriptionDetails.yearlySavingCents, 0)
    }

    func testYearlyIsOfferedOnlyToAMonthlySubscriptionInGoodStanding() {
        XCTAssertNotNil(SubscriptionDetails(entitlement: .grace(license())).yearly)
        XCTAssertNil(SubscriptionDetails(entitlement: .licensed(license(.pro, .yearly))).yearly, "already yearly")
        XCTAssertNil(SubscriptionDetails(entitlement: .overdue(license())).yearly, "the payment comes first")
        XCTAssertNil(SubscriptionDetails(entitlement: .licensed(license(sold: false))).yearly, "nothing to switch")
        XCTAssertNil(SubscriptionDetails(entitlement: .free).yearly)
    }

    // MARK: - A lifetime code over a subscription

    func testAnAppSumoCodeIsRecognisedHoweverItWasTyped() {
        for code in ["AIRLOCK-7K3M-Q9TX-2HVB-WP4D", "airlock-7k3m-q9tx-2hvb-wp4d",
                     "  AIRLOCK 7K3M Q9TX 2HVB WP4D ", "AIRLOCK7K3MQ9TX2HVBWP4D"] {
            XCTAssertTrue(LifetimeOverSubscription.looksLikeCode(code), code)
        }
        for key in ["38b1460a-5104-4067-a91d-77b872934d51", "", "hello-world-1234"] {
            XCTAssertFalse(LifetimeOverSubscription.looksLikeCode(key), key)
        }
    }

    /// The code would take the subscription key's place on this Mac, and
    /// the subscription would go on billing with no way to it in the app,
    /// so the app asks first.
    func testACodeOverASubscriptionIsAskedAboutFirst() {
        let code = "AIRLOCK-7K3M-Q9TX-2HVB-WP4D"
        XCTAssertTrue(LifetimeOverSubscription.asksFirst(current: .licensed(license()), candidate: code))
        XCTAssertTrue(LifetimeOverSubscription.asksFirst(current: .grace(license(.pro, .yearly)), candidate: code))
        XCTAssertTrue(LifetimeOverSubscription.asksFirst(current: .overdue(license()), candidate: code))
        // An old Plus key is Pro, and billed the same way.
        XCTAssertTrue(LifetimeOverSubscription.asksFirst(current: .licensed(license(.plus)), candidate: code))
    }

    func testNothingToAskWhenNothingBills() {
        let code = "AIRLOCK-7K3M-Q9TX-2HVB-WP4D"
        XCTAssertFalse(LifetimeOverSubscription.asksFirst(current: .free, candidate: code))
        XCTAssertFalse(LifetimeOverSubscription.asksFirst(current: .licensed(license(.lifetime, .yearly)),
                                                          candidate: code))
        XCTAssertFalse(LifetimeOverSubscription.asksFirst(current: .licensed(license(sold: false)),
                                                          candidate: code))
        XCTAssertFalse(LifetimeOverSubscription.asksFirst(current: .licensed(license()),
                                                          candidate: "38b1460a-5104-4067-a91d-77b872934d51"),
                       "a shop key over a shop key is the same subscription, or a newer one")
    }

    /// A signed lifetime key pasted over a subscription is the same case.
    func testASignedLifetimeKeyOverASubscriptionIsAskedAboutToo() {
        XCTAssertTrue(LifetimeOverSubscription.asksFirst(current: .licensed(license()), candidate: "x.y",
                                                         incoming: license(.lifetime, .yearly, email: "")))
        XCTAssertFalse(LifetimeOverSubscription.asksFirst(current: .licensed(license()), candidate: "x.y",
                                                          incoming: license(.pro, .yearly)))
    }

    func testTheQuestionSaysTheSubscriptionKeepsBilling() {
        XCTAssertEqual(LifetimeOverSubscription.question,
                       "You're on Pro. Use this lifetime code instead? Your Pro subscription keeps billing "
                       + "until you cancel it on your subscription page.")
    }
}
