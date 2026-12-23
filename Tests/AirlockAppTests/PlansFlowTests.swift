import AirlockTestSupport
import CryptoKit
import XCTest
@testable import AirlockApp
@testable import AirlockCore

/// Getting from a button to a paid plan, and what greets it: every "See
/// plans" opens Settings › Plans on the price that was pressed, a key from
/// anywhere ends the browser hand-off, and "Welcome to Pro" is raised once,
/// for a bigger plan only.
///
/// The first two were the purchase window's tests. Each was wrong once: the
/// monthly button opened on yearly, and a key pasted in Settings left the
/// window waiting for a browser that had nothing more to say.
@MainActor
final class PlansFlowTests: XCTestCase {
    private var store: TestDefaults!
    private var defaults: UserDefaults!
    private var scratch: TestScratch!
    private let issuer = Curve25519.Signing.PrivateKey()

    override func setUp() {
        super.setUp()
        store = TestDefaults("PlansFlowTests")
        defaults = store.defaults
        scratch = TestScratch("plans")
    }

    override func tearDown() {
        store.remove()
        store = nil
        scratch.remove()
        super.tearDown()
    }

    // MARK: - The page it opens on

    func testAskingForPlansPassesThePeriodThroughAndKeepsIt() {
        let license = LicenseModel(previewing: .free)
        var opened: [Bool] = []
        license.onShowPlans = { opened.append($0) }
        XCTAssertEqual(license.plansPeriod, .yearly, "yearly unless a button says otherwise")

        license.showPlans(period: .monthly)
        XCTAssertEqual(license.plansPeriod, .monthly)

        // A way in that names nothing leaves the switch where it was.
        license.showPlans()
        XCTAssertEqual(license.plansPeriod, .monthly)

        license.showPlans(keyField: true)
        XCTAssertEqual(opened, [false, false, true], "only \"I have a key\" lands on the key field")
    }

    // MARK: - A key from anywhere

    /// Pasted in Settings, arrived from the browser: whichever way, a key
    /// that goes in ends the waiting, and one that is refused leaves it.
    func testAKeyThatGoesInEndsTheWaitingAndARefusedOneDoesNot() async {
        for stalled in [false, true] {
            let license = LicenseModel(previewing: .free,
                                       checkingWith: issuer.publicKey.rawRepresentation,
                                       keepingIn: defaults)
            license.purchase.begin(.pro, .yearly)
            if stalled { license.purchase.setStalled() }
            let waiting = license.purchase.stage

            let refused = await license.apply(token(signedBy: Curve25519.Signing.PrivateKey()))
            XCTAssertFalse(refused)
            XCTAssertEqual(license.purchase.stage, waiting, "a key that did not verify changes nothing")

            let accepted = await license.apply(token(signedBy: issuer))
            XCTAssertTrue(accepted)
            XCTAssertEqual(license.purchase.stage, .activated)
        }
    }

    // MARK: - A lifetime code over a subscription

    /// An AppSumo code arriving over a Pro subscription (the link from
    /// useairlock.app/appsumo, say) is asked about first, because the
    /// subscription would keep billing with nothing in the app pointing to
    /// it. "Keep Pro" changes nothing.
    func testAnAppSumoCodeOverASubscriptionAsksFirstAndKeepProChangesNothing() async {
        let model = launch()
        await model.apply(token(signedBy: issuer, plan: .pro, ref: "ls-key"))
        let subscription = model.token
        XCTAssertEqual(model.entitlement.plan, .pro)

        let applied = await model.apply("AIRLOCK-7K3M-Q9TX-2HVB-WP4D")
        XCTAssertFalse(applied)
        XCTAssertEqual(model.pendingLifetimeCode, "AIRLOCK-7K3M-Q9TX-2HVB-WP4D")
        XCTAssertNil(model.activationError, "a question, not a refusal")
        XCTAssertEqual(model.token, subscription, "nothing replaced yet")

        model.keepSubscription()
        XCTAssertNil(model.pendingLifetimeCode)
        XCTAssertEqual(model.token, subscription)
        XCTAssertEqual(model.entitlement.plan, .pro)
    }

    /// "Use the lifetime code" goes ahead; the key goes in in place of the
    /// subscription's.
    func testUsingTheLifetimeCodeReplacesTheSubscriptionKey() async {
        let model = launch()
        await model.apply(token(signedBy: issuer, plan: .pro, ref: "ls-key"))

        let lifetime = token(signedBy: issuer, plan: .lifetime)
        let asked = await model.apply(lifetime)
        XCTAssertFalse(asked)
        XCTAssertEqual(model.pendingLifetimeCode, lifetime)
        XCTAssertEqual(model.entitlement.plan, .pro)

        let used = await model.useLifetimeCode()
        XCTAssertTrue(used)
        XCTAssertNil(model.pendingLifetimeCode)
        XCTAssertEqual(model.entitlement.plan, .lifetime)
    }

    /// Nothing bills on Free: a code goes straight in, no question.
    func testACodeOnFreeIsNotAskedAbout() async {
        let model = launch()
        await model.apply(token(signedBy: issuer, plan: .lifetime))
        XCTAssertNil(model.pendingLifetimeCode)
        XCTAssertEqual(model.entitlement.plan, .lifetime)
    }

    // MARK: - Welcome to Pro

    func testAProKeyOnFreeIsWelcomedOnceAndTheCardOutlivesAQuit() async {
        let model = launch()
        XCTAssertNil(model.welcomeCard)

        await model.apply(token(signedBy: issuer, plan: .pro))
        XCTAssertEqual(model.entitlement.plan, .pro)
        XCTAssertEqual(model.welcomeCard?.plan, .pro)

        XCTAssertEqual(launch().welcomeCard?.plan, .pro, "still there after a quit, until read")

        model.dismissWelcome()
        XCTAssertNil(model.welcomeCard)
        XCTAssertNil(launch().welcomeCard, "\"Got it\" is remembered")

        await model.apply(token(signedBy: issuer, plan: .pro))
        XCTAssertNil(model.welcomeCard, "the same plan pasted again announces nothing")
    }

    /// A key from before Plus went away reads as Pro, so it is the same plan
    /// again and announces nothing.
    func testAnOldPlusKeyAfterProAnnouncesNothing() async {
        let model = launch()
        await model.apply(token(signedBy: issuer, plan: .pro))
        model.dismissWelcome()

        await model.apply(token(signedBy: issuer, plan: .plus))
        XCTAssertNil(model.welcomeCard)
        XCTAssertEqual(model.entitlement.plan, .pro)
    }

    func testGoingUpToProIsWelcomedAndGoingDownIsNot() async {
        let model = launch()
        await model.apply(token(signedBy: issuer, plan: .lifetime))
        XCTAssertEqual(model.welcomeCard?.plan, .lifetime)
        model.dismissWelcome()

        await model.apply(token(signedBy: issuer, plan: .pro))
        XCTAssertEqual(model.welcomeCard?.plan, .pro)
        model.dismissWelcome()

        await model.apply(token(signedBy: issuer, plan: .lifetime))
        XCTAssertNil(model.welcomeCard)
        XCTAssertEqual(model.entitlement.plan, .lifetime)
    }

    /// A welcome to Pro, still unread on a Mac that is back on Lifetime,
    /// would thank somebody for something they no longer have.
    func testAWelcomeForAPlanThisMacIsNoLongerOnGoes() async {
        let model = launch()
        await model.apply(token(signedBy: issuer, plan: .pro))
        XCTAssertEqual(model.welcomeCard?.plan, .pro)

        defaults.set(token(signedBy: issuer, plan: .lifetime), forKey: "license.token")
        XCTAssertNil(launch().welcomeCard)
    }

    // MARK: - Fixtures

    private var marker: URL { scratch.root.appendingPathComponent("Airlock/.trial") }

    /// A fresh model each time, as a launch makes one.
    private func launch() -> LicenseModel {
        LicenseModel(defaults: defaults, trialMarker: marker, publicKey: issuer.publicKey.rawRepresentation)
    }

    /// Signed the way the licence server signs, with no machine named, so it
    /// is good on any Mac.
    private func token(signedBy key: Curve25519.Signing.PrivateKey, plan: License.Plan = .pro,
                       ref: String? = nil) -> String {
        let now = Date()
        let license = License(id: "lic_test", email: "someone@example.com", product: "airlock",
                              period: .monthly, issued: now,
                              renewsAt: now.addingTimeInterval(30 * 86_400),
                              checkBy: now.addingTimeInterval(44 * 86_400), ref: ref, plan: plan)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let payload = try! encoder.encode(license)
        let signature = try! key.signature(for: payload)
        return "\(LicenseVerifier.encode(payload)).\(LicenseVerifier.encode(signature))"
    }
}
