import XCTest
@testable import AirlockApp
@testable import AirlockCore

/// The dead air between "Get Pro" and a working app.
///
/// The property that matters is that **closing the window cancels nothing**. A
/// purchase abandoned by the app while the browser is still open is a payment
/// that lands with nowhere to go, and the person is left holding a receipt for
/// software that still says trial.
@MainActor
final class PurchaseFlowTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testItStartsIdle() {
        let flow = PurchaseFlow()
        XCTAssertEqual(flow.stage, .idle)
        XCTAssertFalse(flow.isWaiting)
    }

    /// Each checkout sent to the browser is heard, with its plan and period,
    /// for usage counts.
    func testEachBeginningIsHeardWithItsPlanAndPeriod() {
        let flow = PurchaseFlow()
        var heard: [String] = []
        flow.onBegin = { plan, period in heard.append("\(plan.rawValue) \(period.rawValue)") }
        flow.begin(.pro, .yearly, now: t0)
        flow.cancel()
        flow.begin(.pro, .monthly, now: t0)
        XCTAssertEqual(heard, ["pro yearly", "pro monthly"])
    }

    func testBeginningRemembersWhichPlanTheyLeftToBuy() {
        let flow = PurchaseFlow()
        flow.begin(.pro, .monthly, now: t0)
        XCTAssertEqual(flow.stage, .waiting(since: t0))
        XCTAssertEqual(flow.plan, .pro)
        XCTAssertEqual(flow.period, .monthly)
        XCTAssertTrue(flow.isWaiting)
    }

    /// THE one. Only finishing or an explicit "Not now" stops the listening —
    /// and neither of those is the window closing.
    func testOnlySuccessOrCancelStopsTheWaiting() {
        let succeeded = PurchaseFlow()
        succeeded.begin(.pro, .yearly, now: t0)
        succeeded.succeed()
        XCTAssertEqual(succeeded.stage, .activated)
        XCTAssertFalse(succeeded.isWaiting)

        let cancelled = PurchaseFlow()
        cancelled.begin(.pro, .yearly, now: t0)
        cancelled.cancel()
        XCTAssertEqual(cancelled.stage, .idle)
        XCTAssertFalse(cancelled.isWaiting)
    }

    /// A stalled purchase is still a live one: the page may simply still be
    /// open, so the app goes on listening rather than giving up at three
    /// minutes.
    func testStalledIsStillWaiting() {
        let flow = PurchaseFlow()
        flow.begin(.pro, .yearly, now: t0)
        flow.stallForTesting()
        XCTAssertEqual(flow.stage, .stalled)
        XCTAssertTrue(flow.isWaiting, "three minutes is a fork, not an ending")
    }

    /// A key can arrive after the fork appears — that is the "paid already"
    /// exit — and it must still land.
    func testAKeyArrivingAfterTheForkStillSucceeds() {
        let flow = PurchaseFlow()
        flow.begin(.pro, .yearly, now: t0)
        flow.stallForTesting()
        flow.succeed()
        XCTAssertEqual(flow.stage, .activated)
    }

    /// Three minutes, not thirty seconds: a card form, a 3-D Secure challenge
    /// and a bank app is a normal three minutes, and a fork offered early would
    /// interrupt a purchase that was going fine.
    func testTheStallWindowIsLongEnoughForARealCheckout() {
        XCTAssertGreaterThanOrEqual(PurchaseFlow.stallAfter, 120)
    }

    /// A page that never opened is not something to wait for: the window says
    /// so, remembers the plan for "Try again", and never reaches the fork.
    func testAPageThatDidNotOpenStopsTheWaiting() {
        let flow = PurchaseFlow()
        flow.begin(.pro, .monthly, now: t0)
        flow.failToOpen(.pro, .monthly)
        XCTAssertEqual(flow.stage, .couldNotOpen)
        XCTAssertEqual(flow.plan, .pro)
        XCTAssertEqual(flow.period, .monthly)
        XCTAssertFalse(flow.isWaiting)
        flow.setStalled()
        XCTAssertEqual(flow.stage, .couldNotOpen, "a stall timer must not turn it into 'still waiting'")
        flow.begin(.pro, .yearly, now: t0)
        XCTAssertEqual(flow.stage, .waiting(since: t0), "Try again starts over cleanly")
    }

    // MARK: - An abandoned checkout

    /// A closed tab is not a purchase. Half an hour after "Get Pro" the box
    /// stops saying "still waiting", with dots that claim activity when
    /// there is none, and settles to the plain offer with a quiet line.
    func testAnAbandonedCheckoutSettlesByItself() {
        let flow = PurchaseFlow()
        flow.begin(.pro, .yearly, now: t0)
        flow.stallForTesting()
        flow.setLapsed()
        XCTAssertEqual(flow.stage, .lapsed)
        XCTAssertFalse(flow.isWaiting, "nothing is waited for any more")
    }

    /// The link back from the checkout still works after the box settled:
    /// somebody who paid on their phone an hour later still lands on Pro.
    func testAKeyArrivingAfterItSettledStillSucceeds() {
        let flow = PurchaseFlow()
        flow.begin(.pro, .yearly, now: t0)
        flow.setLapsed()
        flow.succeed()
        XCTAssertEqual(flow.stage, .activated)
    }

    /// Only a checkout in progress can lapse: a page that never opened, a
    /// finished one and one put away with "Not now" stay as they are.
    func testOnlyAWaitCanLapse() {
        let idle = PurchaseFlow()
        idle.setLapsed()
        XCTAssertEqual(idle.stage, .idle)

        let unopened = PurchaseFlow()
        unopened.failToOpen(.pro, .monthly)
        unopened.setLapsed()
        XCTAssertEqual(unopened.stage, .couldNotOpen)

        let done = PurchaseFlow()
        done.begin(.pro, .yearly, now: t0)
        done.succeed()
        done.setLapsed()
        XCTAssertEqual(done.stage, .activated)
    }

    /// Long after any real checkout, well before the end of the day: a card
    /// form and a bank app is minutes, and the box once said "still waiting"
    /// for days.
    func testTheWaitEndsWithinTheHour() {
        XCTAssertGreaterThan(PurchaseFlow.giveUpAfter, PurchaseFlow.stallAfter * 5)
        XCTAssertLessThanOrEqual(PurchaseFlow.giveUpAfter, 3_600)
    }

    /// "Not now" after it settled puts the quiet line away too.
    func testNotNowClearsTheSettledLine() {
        let flow = PurchaseFlow()
        flow.begin(.pro, .yearly, now: t0)
        flow.setLapsed()
        flow.cancel()
        XCTAssertEqual(flow.stage, .idle)
    }
}

private extension PurchaseFlow {
    /// The timer's effect without its three minutes. Testing the sleep itself
    /// would be testing `Task.sleep`.
    func stallForTesting() {
        guard case .waiting = stage else { return }
        setStalled()
    }
}
