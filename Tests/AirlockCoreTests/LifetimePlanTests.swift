import CryptoKit
import Foundation
import XCTest
@testable import AirlockCore

/// Lifetime: paid once, through AppSumo. Everything Pro has on the Mac, no
/// online notes, nothing to buy, change or be late paying.
final class LifetimePlanTests: XCTestCase {
    private let issuer = Curve25519.Signing.PrivateKey()
    private let gb = Locale(identifier: "en_GB")
    private let utc = TimeZone(identifier: "UTC")!
    private let now = ISO8601DateFormatter().date(from: "2026-11-16T09:00:00Z")!

    private func sign(_ payload: String) -> String {
        let bytes = Data(payload.utf8)
        let signature = try! issuer.signature(for: bytes)
        return "\(LicenseVerifier.encode(bytes)).\(LicenseVerifier.encode(signature))"
    }

    private func lifetime(renewsIn days: Double = 75) -> License {
        let renews = now.addingTimeInterval(days * 86_400)
        return License(id: "appsumo-0123456789abcdef01234567", email: "", product: "airlock", period: .yearly,
                       issued: now, renewsAt: renews, checkBy: renews.addingTimeInterval(14 * 86_400),
                       ref: "appsumo:appsumo-0123456789abcdef01234567", plan: .lifetime)
    }

    /// Written out by hand, as the Worker's appsumo code mints it.
    func testTheServersLifetimeKeyReadsAsLifetime() {
        let payload = #"{"checkBy":"2027-02-13T09:00:00Z","email":"","id":"appsumo-0123456789abcdef01234567","issued":"2026-11-16T09:00:00Z","machine":null,"period":"yearly","plan":"lifetime","product":"airlock","ref":"appsumo:appsumo-0123456789abcdef01234567","renewsAt":"2027-01-30T09:00:00Z"}"#
        let license = LicenseVerifier.verify(sign(payload), publicKey: issuer.publicKey.rawRepresentation).license
        XCTAssertEqual(license?.plan, .lifetime)
        XCTAssertEqual(AirlockPlan(license!.plan), .lifetime)
        XCTAssertEqual(AirlockPlan.lifetime.label, "Lifetime")
    }

    /// Whole calls like Pro, but never online notes, paid or not: its Mac
    /// writes them. It ranks under Pro, so Lifetime to Pro is going up.
    func testLimitsAreProWithoutOnlineNotes() {
        let lifetime = PlanSnapshot(plan: .lifetime, isPaid: true).limits
        let pro = PlanSnapshot(plan: .pro, isPaid: true).limits
        XCTAssertFalse(lifetime.writesNotesOnline)
        XCTAssertTrue(pro.writesNotesOnline)
        XCTAssertEqual(lifetime.notesListenFor, pro.notesListenFor)
        XCTAssertTrue(lifetime.writesNotesOnMac)
        XCTAssertLessThan(AirlockPlan.free.rank, AirlockPlan.lifetime.rank)
        XCTAssertLessThan(AirlockPlan.lifetime.rank, AirlockPlan.pro.rank)
    }

    /// Sold only on AppSumo: the app's plan tiles and plans page never show it.
    func testTheAppNeverOffersIt() {
        XCTAssertFalse(AirlockPlan.offered.contains(.lifetime))
    }

    /// The app never prices it or links to a shop for it.
    func testTheCatalogSellsNothing() {
        XCTAssertNil(PlanCatalog.checkoutURL(.lifetime, .yearly))
        XCTAssertNil(PlanCatalog.checkoutURL(.lifetime, .monthly))
        // What it has over Free, and nothing written online: no redo, and
        // no line that says "online".
        let features = PlanCatalog.features(.lifetime)
        XCTAssertFalse(features.isEmpty)
        XCTAssertFalse(features.map(\.symbol).contains("arrow.clockwise"))
        XCTAssertFalse(features.contains { ($0.title + $0.detail + $0.line).lowercased().contains("online") })
    }

    /// Settings › Plans: what it is, and no offer: any subscription key
    /// pasted would take the lifetime key's place.
    func testThePlansPageOffersNothing() {
        let page = PlansPage(entitlement: .licensed(lifetime()), stored: lifetime(), period: .yearly,
                             canAskServer: true, now: now, locale: gb, timeZone: utc)
        XCTAssertEqual(page.current.title, "Lifetime")
        XCTAssertEqual(page.current.summary, PlansPage.lifetimeSummary)
        XCTAssertNil(page.current.price)
        XCTAssertFalse(page.current.manages)
        XCTAssertTrue(page.stepsDown.isEmpty)
    }

    /// Couldn't check yet is never "your payment is late".
    func testOverdueNeverTalksAboutPayment() {
        XCTAssertEqual(LicenseNotice.forIsland(.overdue(lifetime(renewsIn: -40))), .none)
        XCTAssertEqual(LicenseNotice.forIsland(.licensed(lifetime())), .none)
        let page = PlansPage(entitlement: .overdue(lifetime(renewsIn: -40)), stored: lifetime(renewsIn: -40),
                             period: .yearly, canAskServer: true, now: now, locale: gb, timeZone: utc)
        XCTAssertFalse(page.current.manages)
        XCTAssertTrue(page.current.summary.contains("lifetime deal"))
    }

    /// Free to Lifetime says welcome; Pro to Lifetime is going down, so it
    /// says nothing.
    func testWelcome() {
        let card = WelcomeCard.due(before: .free, after: .licensed(lifetime()))
        XCTAssertEqual(card?.label, "Welcome to Lifetime")
        XCTAssertFalse(card!.rows.isEmpty)
        let pro = License(id: "lic_1", email: "a@b.com", product: "airlock", period: .yearly,
                          issued: now, renewsAt: now.addingTimeInterval(300 * 86_400),
                          checkBy: now.addingTimeInterval(314 * 86_400), ref: "ls-key", plan: .pro)
        XCTAssertNil(WelcomeCard.due(before: .licensed(pro), after: .licensed(lifetime())))
    }

    /// The notes window never sends Lifetime to a Plans page with nothing on it.
    func testNotesOffersNoPro() {
        var record = NotesComparisonSample.record
        record.notesWriter = .mac(at: record.endedAt!, why: .plan, plan: PlanSnapshot(plan: .lifetime, isPaid: true))
        let page = MeetingFiles.notesPage(for: record, notes: MeetingNotes(summary: "x", todos: []),
                                          writer: record.notesWriter, noModel: nil, locale: gb, timeZone: utc)
        let offered = CallNotesOffers.of(record, page: page, plan: PlanSnapshot(plan: .lifetime, isPaid: true),
                                         online: .init(exists: true, settingOn: true, blocked: false))
        XCTAssertFalse(offered.seePro)
        XCTAssertNotEqual(offered.redo, .opensPlans)
    }
}
