import Foundation

/// What Settings › Plans says under a subscription, beside the card: the
/// address the licence is under, and yearly for somebody paying monthly.
///
/// **The address is the support question.** "Manage subscription" and
/// "Cancel subscription" open the shop's page, which asks for the email the
/// subscription is under and sends a sign-in link there. The key carries
/// that address (`License.email`, from the shop's `customer_email`), so the
/// page shows it rather than leave somebody who bought with a work address a
/// year ago to guess.
///
/// **Yearly is where the money is**, and a monthly subscriber was never told
/// about it again once they paid. The switch happens on their subscription
/// page in the shop, never through a second checkout, which would be a
/// second subscription billed beside the first. What the shop does with the
/// month already paid is the shop's to say: nothing here promises a credit
/// or a charge.
///
/// Its own type, beside `PlansPage` rather than inside it, so each can
/// change without the other.
public struct SubscriptionDetails: Equatable, Sendable {
    /// The address the subscription is under, or nil when there is no shop
    /// page to sign in to (Free, a trial, Lifetime, a key issued by hand) or
    /// the key carries none.
    public let email: String?
    /// For a monthly subscriber in good standing: yearly, what it saves, and
    /// where to switch.
    public let yearly: Yearly?

    public struct Yearly: Equatable, Sendable {
        /// "Pay yearly: €71.99 a year".
        public let title: String
        /// "€23.89 less than 12 months at €7.99: almost 3 months free. You
        /// switch on your subscription page."
        public let detail: String
        /// "Switch to yearly", which opens the subscription page.
        public let button: String
    }

    /// "Subscribed as maria@example.com".
    public var emailLine: String? {
        email.map { String(localized: "Subscribed as \($0)") }
    }

    /// Under the address: why it matters.
    public var emailNote: String? {
        email == nil ? nil
            : String(localized: "Your subscription page asks for this address, then emails you a link to sign in.")
    }

    public init(entitlement: Entitlement) {
        let license: License?
        let inGoodStanding: Bool
        switch entitlement {
        case .licensed(let held), .grace(let held):
            license = held
            inGoodStanding = true
        case .overdue(let held):
            // The payment is fixed on the same page, so the address stays;
            // yearly waits until it has gone through.
            license = held
            inGoodStanding = false
        case .free:
            license = nil
            inGoodStanding = false
        }
        guard let license, license.ref != nil, AirlockPlan(license.plan) == .pro else {
            email = nil
            yearly = nil
            return
        }
        let address = license.email.trimmingCharacters(in: .whitespacesAndNewlines)
        email = address.isEmpty ? nil : address
        yearly = inGoodStanding && license.period == .monthly ? Self.yearlyOffer : nil
    }

    /// Twelve months at the monthly price, less a year: what yearly saves.
    public static var yearlySavingCents: Int {
        12 * PlanCatalog.cents(.pro, .monthly) - PlanCatalog.cents(.pro, .yearly)
    }

    private static var yearlyOffer: Yearly {
        let saving = PlanCatalog.euros(yearlySavingCents)
        let monthly = PlanCatalog.amount(.pro, .monthly)
        return Yearly(
            title: String(localized: "Pay yearly: \(PlanCatalog.price(.pro, .yearly))"),
            detail: String(localized: "\(saving) less than 12 months at \(monthly): \(PlanCatalog.yearlySaving). You switch on your subscription page."),
            button: String(localized: "Switch to yearly"))
    }
}

/// An AppSumo code (or a signed lifetime key) arriving on a Mac whose key is
/// a subscription's.
///
/// Any key that goes in replaces the one on the Mac. For a lifetime code
/// over Pro that means online notes stop, "Manage subscription" leaves the
/// page with the key, and the subscription goes on billing with no way to
/// it left in the app. So the app asks first, and says the subscription
/// keeps billing until it is cancelled.
public enum LifetimeOverSubscription {
    /// Whether this text is an AppSumo code rather than a shop key. Shop
    /// keys are UUIDs and never start with "airlock"; codes are
    /// `AIRLOCK-XXXX-XXXX-XXXX-XXXX`, often retyped with spaces or without
    /// the dashes.
    public static func looksLikeCode(_ candidate: String) -> Bool {
        candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("airlock")
    }

    /// Ask before `candidate` goes in? `incoming` is what it verified as on
    /// this Mac, when it is a signed key.
    public static func asksFirst(current: Entitlement, candidate: String, incoming: License? = nil) -> Bool {
        let held: License?
        switch current {
        case .licensed(let key), .grace(let key), .overdue(let key): held = key
        case .free: held = nil
        }
        // Only a key the shop sold bills; Lifetime over Lifetime, or over a
        // key issued by hand, has nothing to keep paying for.
        guard let held, held.ref != nil, AirlockPlan(held.plan) == .pro else { return false }
        if let incoming { return AirlockPlan(incoming.plan) == .lifetime }
        return looksLikeCode(candidate)
    }

    public static let question = String(localized: "You're on Pro. Use this lifetime code instead? Your Pro subscription keeps billing until you cancel it on your subscription page.")
}
