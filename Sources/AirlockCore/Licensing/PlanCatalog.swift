import Foundation

/// Every plan's price, promise and shop link, in one place.
///
/// The prices were written out at four call sites before `License.Period.price`
/// gathered them, and the store links had the same history, so they all live
/// here now, with what each plan adds: the Plans page, the notch's cards and first-run setup read them
/// from this table and from nowhere else.
///
/// **A build-time fact, never in a key.** A signed key is forever and prices
/// are not, so a key says which plan was paid for and this says what that plan
/// costs today. If this ever disagrees with Lemon Squeezy, Lemon Squeezy wins:
/// the customer is charged there, not here.
public enum PlanCatalog {
    /// What a plan costs for one period, in euro cents. Free costs nothing
    /// either way, and neither does Lifetime here: it is paid once, at
    /// AppSumo, in dollars, and the app never sells it or prices it.
    public static func cents(_ plan: AirlockPlan, _ period: License.Period) -> Int {
        switch (plan, period) {
        case (.free, _), (.lifetime, _): 0
        case (.pro, .monthly): 799
        case (.pro, .yearly): 7199
        }
    }

    /// "€7.99", "€71.99", "€0".
    public static func amount(_ plan: AirlockPlan, _ period: License.Period) -> String {
        euros(cents(plan, period))
    }

    /// "€7.99 a month", "€71.99 a year". Free is "€0".
    public static func price(_ plan: AirlockPlan, _ period: License.Period) -> String {
        guard plan != .free else { return euros(0) }
        switch period {
        case .monthly: return String(localized: "\(amount(plan, period)) a month")
        case .yearly: return String(localized: "\(amount(plan, period)) a year")
        }
    }

    /// The line under a price: what a year works out to a month, that a month
    /// can be stopped, or that Free needs no card.
    ///
    /// The month a year works out to is rounded to the cent and printed in
    /// whole euros when it is one: €71.99 / 12 is €5.9992, which is €6.00, so
    /// "€6 a month" understates by a hundredth of a cent and never overstates
    /// (`PricingCopyTests`).
    public static func note(_ plan: AirlockPlan, _ period: License.Period) -> String {
        guard plan != .free else { return String(localized: "No card needed") }
        switch period {
        case .monthly: return String(localized: "Stop any time")
        case .yearly: return String(localized: "\(euros(yearlyPerMonthCents(plan))) a month, billed yearly")
        }
    }

    /// What a year costs a month, to the nearest cent.
    public static func yearlyPerMonthCents(_ plan: AirlockPlan) -> Int {
        Int((Double(cents(plan, .yearly)) / 12).rounded())
    }

    /// Beside the yearly switch. A year of Pro saves 2.99 months, so
    /// "almost" is the word that keeps it from overstating
    /// (`PricingCopyTests`).
    public static let yearlySaving = String(localized: "almost 3 months free")

    /// Above a paid plan's list: both say what they add to Free.
    public static let lead = String(localized: "Everything in Free, and:")

    /// Said wherever Pro is priced or held: online notes have a monthly
    /// allowance, the same $3 for every Pro subscriber (the licence server's
    /// `PRO_MONTHLY_MICRO_USD`), said in hours a person can plan with. 40
    /// assumes about 7¢ an hour of call; check it against the server's
    /// record of what calls really cost before changing it.
    public static let monthlyNotes = String(localized: "About 40 hours of calls a month")

    /// Beside it on a subscriber's card: the allowance is a month's, and
    /// what isn't used goes.
    public static let noCarryOver = String(localized: "Unused hours don't carry over.")

    /// The Pro card's tile: one key, one Mac (`License.machine`), said
    /// before paying rather than only when a second Mac refuses the key;
    /// and Apple Intelligence not needed.
    static let oneMacDetail = String(localized: "One subscription covers one Mac, with or without Apple Intelligence")

    /// One thing a plan adds, as the Plans page draws it: a symbol, a few
    /// words, and a line under them saying what they mean.
    public struct Feature: Equatable, Sendable {
        /// An SF Symbol.
        public let symbol: String
        public let title: String
        public let detail: String
        /// The same thing as one line of a list ("The whole call, written
        /// down").
        public let line: String
    }

    /// What a plan adds to the one below it, in the order the Plans page
    /// shows it. Free adds nothing: it is where the others start.
    public static func features(_ plan: AirlockPlan) -> [Feature] {
        switch plan {
        case .free:
            return []
        case .lifetime:
            // What Pro has without anything written online.
            return [Feature(symbol: "waveform", title: String(localized: "The whole call"),
                            detail: String(localized: "Calls of any length, start to end"),
                            line: String(localized: "The whole call, however long")),
                    Feature(symbol: "list.bullet.clipboard", title: String(localized: "Notes and to-dos"),
                            detail: String(localized: "Written on this Mac"),
                            line: String(localized: "Notes and to-dos, written on this Mac"))]
        case .pro:
            return [Feature(symbol: "waveform", title: String(localized: "The whole call"),
                            detail: String(localized: "Calls of any length, start to end"),
                            line: String(localized: "The whole call, however long")),
                    Feature(symbol: "wand.and.stars", title: String(localized: "The best notes"),
                            detail: String(localized: "Notes and to-dos, by the best model we've tested"),
                            line: String(localized: "Notes and to-dos written by the best model we've tested")),
                    Feature(symbol: "arrow.clockwise", title: String(localized: "Redo past calls"),
                            detail: String(localized: "Write a past call's notes again"),
                            line: String(localized: "Redo the notes of past calls")),
                    // "Any Mac" read as "all your Macs"; it meant Macs
                    // without Apple Intelligence too. A key is for one Mac,
                    // and this is the one place that says so before paying.
                    Feature(symbol: "laptopcomputer", title: String(localized: "One Mac"),
                            detail: oneMacDetail, line: oneMacDetail)]
        }
    }

    // MARK: - The shop

    /// Where paying for `plan` starts, or nil for Free, which nobody pays for.
    ///
    /// The path segment is the VARIANT's uuid, not the product's and not the
    /// numeric variant id: `/checkout/buy/2124315` is a 404, checked. They come
    /// from the live store (`worker/scripts/ls-ids.sh` prints them), and the
    /// website's plan cards carry the same two.
    ///
    /// **Each lands on one picker listing every price, with its own already
    /// selected**, so the link chooses the default and not the outcome. And
    /// **nothing local can tell that the two are the right way round**: swap
    /// them and every test still passes, while everyone choosing a year is
    /// offered a month. The only check is opening each and reading which
    /// price is picked. Both were checked that way on 2026-10-16 (Pro Monthly
    /// €7.99, Pro Yearly €71.99, in the order below; `CheckoutURLTests`). Do
    /// it again after any change here or to the variants in the Lemon
    /// Squeezy dashboard. The shop's two Plus prices, from before Pro was the
    /// only plan, are switched off there once no app links to them.
    public static func checkoutURL(_ plan: AirlockPlan, _ period: License.Period) -> URL? {
        let variant: String
        switch (plan, period) {
        case (.free, _), (.lifetime, _): return nil
        case (.pro, .monthly): variant = "af3006f2-d7d9-4201-a23f-bc5f68179bb2"
        case (.pro, .yearly): variant = "91f82508-6676-4c7d-a80e-936223f9c9e3"
        }
        return URL(string: "https://useairlock.lemonsqueezy.com/checkout/buy/\(variant)")
    }

    /// Lemon Squeezy's own page for a subscription: change the card, change
    /// plan, cancel. Somebody already paying changes plan THERE, never through
    /// a second checkout, which would be a second subscription billed beside
    /// the first. It asks for their email and sends a link, so it needs
    /// nothing from the key.
    public static let manageURL = URL(string: "https://useairlock.lemonsqueezy.com/billing")!

    // MARK: -

    /// "a month", "a year".
    static func per(_ period: License.Period) -> String {
        switch period {
        case .monthly: String(localized: "a month")
        case .yearly: String(localized: "a year")
        }
    }

    /// "1,000" in English and "1000" in Spanish, whatever the Mac's region:
    /// the number follows the sentence around it, not the region.
    static func thousands(_ number: Int) -> String {
        number.formatted(.number.locale(Locale(identifier: appIsSpanish ? "es_ES" : "en_GB")))
    }

    /// Whether the app is showing Spanish, which is what the sentences
    /// around a figure are in. Not the Mac's region.
    static var appIsSpanish: Bool { Bundle.main.preferredLocalizations.first == "es" }

    /// "€7.99", or "€7" when it is a whole euro, and "7,99 €" in Spanish
    /// (review SET-14): the same figure, written the way the sentence around
    /// it writes money. Follows the app's language rather than the Mac's
    /// region, like `thousands`, and always in euros, which is what the shop
    /// charges. The space before "€" doesn't break.
    static func euros(_ cents: Int, spanish: Bool = appIsSpanish) -> String {
        let whole = cents / 100, rest = cents % 100
        let digits = rest == 0 ? "\(whole)" : "\(whole)\(spanish ? "," : ".")\(rest < 10 ? "0" : "")\(rest)"
        return spanish ? "\(digits)\u{00A0}€" : "€\(digits)"
    }
}
