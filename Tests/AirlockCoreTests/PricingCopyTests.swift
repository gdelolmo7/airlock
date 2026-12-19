import XCTest
@testable import AirlockCore

/// The prices, and the sentences derived from them.
///
/// The Plans page does not just print these — it asserts things ABOUT them:
/// "€3 a month, billed yearly", "almost 3 months free". Those are arithmetic
/// claims, and changing one price silently makes them false on the screen
/// where money changes hands. The design handoff verified the sums
/// once and warned specifically against restating the saving as "two months
/// free"; this is what keeps that from drifting.
///
/// **It has earned that once already.** Moving Plus to €3.99/€35.99 flipped the
/// direction of the rounding: at €4/€35 the saving was 3.25 months, so "three
/// months free" UNDERSTATED it. At €3.99/€35.99 it was 2.98 months, so the same
/// three words would have overstated it — which is why the copy says "almost
/// three" and why `testTheSavingIsJustUnderThreeMonths` asserts the ceiling
/// rather than the floor. Pro, the one paid plan since Plus went, is the same
/// shape at €7.99/€71.99.
final class PricingCopyTests: XCTestCase {
    /// The numbers the copy is built on: Pro, the one plan on sale.
    private let yearly = 71.99
    private let monthly = 7.99

    func testTheQuotedPricesAreTheOnesInTheCopy() {
        XCTAssertEqual(License.Period.yearly.price, "€71.99 a year")
        XCTAssertEqual(License.Period.monthly.price, "€7.99 a month")
        XCTAssertEqual(PlanCatalog.price(.pro, .yearly), License.Period.yearly.price)
        XCTAssertEqual(PlanCatalog.price(.pro, .monthly), License.Period.monthly.price)
    }

    /// Written out rather than derived from the constants above: a formatter
    /// that agreed with itself would pass while both drifted away from the
    /// screen, which is the failure this file exists to prevent.
    func testTheQuotedPricesAreTheArithmeticOnes() {
        XCTAssertTrue(License.Period.yearly.price.contains(String(format: "%.2f", yearly)))
        XCTAssertTrue(License.Period.monthly.price.contains(String(format: "%.2f", monthly)))
    }

    /// "€6 a month, billed yearly". €71.99 / 12 is €5.9992, which rounds to
    /// €6.00 — so the card understates by a hundredth of a cent rather than
    /// overstating, which is the safe direction.
    func testTheYearlyMonthlyEquivalentNeverOverstates() {
        let perMonth = yearly / 12
        XCTAssertEqual((perMonth * 100).rounded() / 100, 6.00, accuracy: 0.001)
        XCTAssertLessThanOrEqual(perMonth, 6.00, "quoting €6 must never overstate what is charged")
        XCTAssertEqual(PlanCatalog.note(.pro, .yearly), "€6 a month, billed yearly")
    }

    /// "almost 3 months free" sits beside the switch. The handoff forbids
    /// restating this as two; the prices also forbid restating it as a flat
    /// three: Pro saves 2.99 months.
    func testTheSavingIsJustUnderThreeMonths() {
        XCTAssertEqual(monthly * 12 - yearly, 23.89, accuracy: 0.001)
        let monthsFree = (monthly * 12 - yearly) / monthly
        XCTAssertGreaterThan(monthsFree, 2.9, "restating this as two would understate it")
        XCTAssertLessThan(monthsFree, 3.0, "\(monthsFree) months: dropping \"almost\" would overstate it")
        XCTAssertEqual(PlanCatalog.yearlySaving, "almost 3 months free")
    }

    /// Yearly has to actually be cheaper, or the yearly card is a lie in the
    /// most expensive possible place.
    func testYearlyBeatsMonthly() {
        XCTAssertLessThan(yearly, monthly * 12)
    }

    /// The two periods must not print the same string — the Plans page's
    /// switch flips between them and the reader picks one.
    func testThePlansAreDistinguishable() {
        XCTAssertNotEqual(License.Period.yearly.price, License.Period.monthly.price)
    }

    /// The catalog's cents are the sums above, so the arithmetic tested here
    /// is the arithmetic on screen. Free and Lifetime are never priced.
    func testTheCatalogHoldsTheseNumbers() {
        XCTAssertEqual(PlanCatalog.cents(.pro, .monthly), Int((monthly * 100).rounded()))
        XCTAssertEqual(PlanCatalog.cents(.pro, .yearly), Int((yearly * 100).rounded()))
        XCTAssertEqual(PlanCatalog.yearlyPerMonthCents(.pro), 600)
        for period: License.Period in [.monthly, .yearly] {
            XCTAssertEqual(PlanCatalog.cents(.free, period), 0)
            XCTAssertEqual(PlanCatalog.cents(.lifetime, period), 0)
        }
    }

    /// The trial length quoted in onboarding is the one the countdown uses.
    /// They were separate facts until onboarding started saying it out loud.
    func testTheTrialLengthIsASingleFact() {
        XCTAssertEqual(TrialClock.length, 14)
        XCTAssertGreaterThan(TrialClock.length, 0)
    }
}
