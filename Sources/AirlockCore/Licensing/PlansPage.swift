import Foundation

/// What Settings › Plans says, worked out from the plan this Mac is on.
///
/// Pure, so every state it can be in is a test rather than a screenshot:
/// Free, Pro, Lifetime, an old trial, a subscription that ended and one whose
/// payment didn't go through. The view only lays it out.
///
/// **One offer.** Somebody not paying sees Pro, the one plan sold, as the big
/// card, with what it adds and its price. Somebody paying sees their own plan
/// as the big card instead, with what it gives them and "Manage
/// subscription".
///
/// **Somebody already paying never gets a second checkout.** A checkout is a
/// new subscription, billed beside the one they have; changing plan happens
/// on their subscription page in the shop (`PlanCatalog.manageURL`). That
/// includes a payment that didn't go through, where a second subscription is
/// the worst answer there is.
///
/// **Going down is on the page too, never only behind "Manage
/// subscription".** Somebody paying finds the plans below theirs under
/// "Change or cancel", with what happens if they choose it.
public struct PlansPage: Equatable, Sendable {
    /// The plan this Mac is on.
    public struct Current: Equatable, Sendable {
        public let plan: AirlockPlan
        /// The plan's name: "Free", "Pro", "Pro trial".
        public let title: String
        /// Not paying: what the plan is ("every part of Airlock, …", "5 days
        /// left, then Free. No card needed."). Paying: the renewal ("renews
        /// on 15 November"), how long a key issued by hand lasts, or what
        /// went wrong.
        public let summary: String
        /// "€7.99 a month", before the renewal. Only for a subscription in
        /// good standing: a key issued by hand has no price.
        public let price: String?
        /// The line under those on a paid plan's card, or nil.
        public let note: String?
        /// "Manage subscription", to the shop's page. Only for a key the
        /// shop sold: a key issued by hand has no subscription to manage.
        public let manages: Bool
        /// A payment that didn't go through: said, and never as a lock.
        public let needsAttention: Bool

        /// "You're on **Free**: every part of Airlock, …", the top line for
        /// somebody not paying. Markdown, for the plan's name.
        public var sentence: String {
            title == plan.label
                ? String(localized: "You're on **\(title)**: \(summary)")
                : String(localized: "You're on a **\(title)**: \(summary)")
        }
    }

    /// The big card: Pro on offer to somebody not paying, or the plan they
    /// pay for.
    public struct Hero: Equatable, Sendable {
        public let plan: AirlockPlan
        /// The plan they are on, its foot filled from `Current`, rather than
        /// one on offer.
        public let isYours: Bool
        /// "The whole call, written down", "You're on Pro".
        public let title: String
        /// "Everything in Free, and:".
        public let lead: String
        public let features: [PlanCatalog.Feature]
        /// On offer only: its price for the period the switch shows, and
        /// its button.
        public let offer: Offer?
    }

    public struct Offer: Equatable, Sendable {
        /// "€71.99".
        public let amount: String
        /// "a year".
        public let per: String
        /// "€6 a month, billed yearly · a set number of online notes each month".
        public let note: String
        public let button: Button
    }

    /// A plan below theirs, under "Change or cancel", and what choosing it
    /// does.
    public struct StepDown: Equatable, Sendable {
        public let plan: AirlockPlan
        /// "You keep Pro until 15 November, then you're on Free."
        public let sentence: String
        public let button: Button
    }

    public enum Button: Equatable, Sendable {
        /// A checkout for this plan and the period the switch shows.
        case get(AirlockPlan)
        /// Their subscription page in the shop, where it is cancelled. It
        /// runs to the end of what was paid for, then the Mac is on Free.
        case cancel
        /// A key issued by hand has no subscription: Free is taking the key
        /// off this Mac, asked first, and it can be pasted back.
        case removeKey

        public var title: String {
            switch self {
            case .get(let plan): String(localized: "Get \(plan.label)")
            case .cancel: String(localized: "Cancel subscription")
            case .removeKey: String(localized: "Switch to Free")
            }
        }

        /// Opens the shop in the browser rather than doing something here.
        public var opensBrowser: Bool {
            switch self {
            case .get, .cancel: true
            case .removeKey: false
            }
        }
    }

    public let current: Current
    public let hero: Hero
    /// Over the price on the page, beside the Monthly | Yearly switch:
    /// "Plans" for somebody not paying, nil for somebody paying, where
    /// nothing is priced.
    public let plansHeading: String?
    /// "Check my plan now": only for a key the shop sold, in a copy with a
    /// licence server to ask. A key issued by hand never changes plan, and
    /// Free with no key has nothing to ask about.
    public let canCheckNow: Bool
    /// The plan below theirs, Free, for somebody paying. Empty for somebody
    /// not paying, and beside a payment that didn't go through, which is
    /// fixed first.
    public let stepsDown: [StepDown]
    /// Over `stepsDown`: "Change or cancel", or "Other plans" for a key
    /// issued by hand, which has nothing to cancel.
    public let stepsDownHeading: String?
    /// Under `stepsDown`, when they open the shop.
    public let stepsDownNote: String?

    /// `stored` is the key on this Mac when it still checks out, whatever the
    /// entitlement says: a subscription that ended is on Free and still has
    /// a key worth asking about, because resubscribing on it is picked up by
    /// a check. `canAskServer` is whether this copy has a licence server.
    public init(entitlement: Entitlement, stored: License?, period: License.Period,
                canAskServer: Bool, now: Date = Date(),
                locale: Locale = .current, timeZone: TimeZone = .current) {
        let license = entitlement.license
        let sold = (license ?? stored)?.ref != nil
        current = Self.current(entitlement, now: now, locale: locale, timeZone: timeZone)
        canCheckNow = canAskServer && sold

        // A trial has paid for nothing, and nor has a key issued by hand that
        // ran out: both are offered Pro like Free is, with no subscription to
        // bill twice. Somebody paying, Lifetime included, is offered nothing:
        // Pro is the top, and a subscription's key would take the place of
        // the one Lifetime paid once for, and end on Free if it were ever
        // cancelled.
        let ranOut = if case .overdue(let key) = entitlement { key.ref == nil } else { false }
        let paying = license != nil && !ranOut
        let on = paying ? entitlement.plan : .free
        if paying {
            hero = Hero(plan: on, isYours: true, title: String(localized: "You're on \(on.label)"),
                        lead: PlanCatalog.lead, features: PlanCatalog.features(on),
                        offer: nil)
            plansHeading = nil
        } else {
            hero = Hero(plan: .pro, isYours: false, title: Self.proHeadline,
                        lead: PlanCatalog.lead, features: PlanCatalog.features(.pro),
                        offer: Offer(amount: PlanCatalog.amount(.pro, period), per: PlanCatalog.per(period),
                                     note: "\(PlanCatalog.note(.pro, period)) · \(PlanCatalog.monthlyNotes.lowercased())",
                                     button: .get(.pro)))
            plansHeading = String(localized: "Plans")
        }

        // Lifetime has no way down here: a refund is AppSumo's, and the
        // licence server hears of it there.
        if let license, !current.needsAttention, on != .lifetime {
            let steps = Self.stepsDown(from: on, license, now: now, locale: locale, timeZone: timeZone)
            stepsDown = steps
            stepsDownHeading = license.ref != nil ? String(localized: "Change or cancel") : String(localized: "Other plans")
            stepsDownNote = license.ref == nil ? nil
                : String(localized: "Opens your subscription page in your browser. Nothing you made is ever deleted.")
        } else {
            stepsDown = []
            stepsDownHeading = nil
            stepsDownNote = nil
        }
    }

    /// Pro steps down to Free by cancelling on the subscription page. A key
    /// issued by hand has none, so its way down is taking the key off this
    /// Mac.
    private static func stepsDown(from on: AirlockPlan, _ license: License, now: Date,
                                  locale: Locale, timeZone: TimeZone) -> [StepDown] {
        guard license.ref != nil else {
            return [StepDown(plan: .free, sentence: removeKeySentence, button: .removeKey)]
        }
        // In grace the renewal day has passed and the next one isn't known
        // yet: no date in the past.
        let withYear = license.renewsAt.timeIntervalSince(now) > 300 * 86_400
        let sentence = license.renewsAt > now
            ? String(localized: "You keep \(on.label) until \(date(license.renewsAt, withYear: withYear, locale: locale, timeZone: timeZone)), then you're on Free.")
            : String(localized: "You keep \(on.label) to the end of what you paid for, then you're on Free.")
        return [StepDown(plan: .free, sentence: sentence, button: .cancel)]
    }

    static let removeKeySentence = String(localized: "Takes your key off this Mac. Nothing you made is deleted, and you can paste the key back any time.")

    static let proHeadline = String(localized: "The whole call, written down")

    // MARK: - Your plan

    private static func current(_ entitlement: Entitlement, now: Date,
                                locale: Locale, timeZone: TimeZone) -> Current {
        switch entitlement {
        case .free:
            return Current(plan: .free, title: AirlockPlan.free.label, summary: freeSummary,
                           price: nil, note: nil, manages: false, needsAttention: false)
        case .trialing(let days):
            let summary = days == 1
                ? String(localized: "1 day left, then Free. No card needed.")
                : String(localized: "\(days) days left, then Free. No card needed.")
            return Current(plan: .pro, title: String(localized: "Pro trial"), summary: summary,
                           price: nil, note: nil, manages: false, needsAttention: false)
        case .licensed(let license), .grace(let license):
            let plan = AirlockPlan(license.plan)
            if plan == .lifetime {
                return Current(plan: plan, title: license.plan.label, summary: lifetimeSummary,
                               price: nil, note: nil, manages: false, needsAttention: false)
            }
            guard license.ref != nil else {
                // Issued by hand: no price, never renews, nothing to manage.
                let until = date(license.checkBy, withYear: true, locale: locale, timeZone: timeZone)
                return Current(plan: plan, title: license.plan.label, summary: String(localized: "Your key lasts until \(until)"),
                               price: nil, note: nil, manages: false, needsAttention: false)
            }
            return Current(plan: plan, title: license.plan.label,
                           summary: renewal(license, now: now, locale: locale, timeZone: timeZone),
                           price: PlanCatalog.price(plan, license.period),
                           note: String(localized: "Change your card, or cancel, in your browser"),
                           manages: true, needsAttention: false)
        case .overdue(let license) where license.plan == .lifetime:
            // The first key a code makes is checked once its refund window
            // closes; this Mac hasn't managed to ask since. Nothing is owed.
            return Current(plan: .lifetime, title: license.plan.label,
                           summary: String(localized: "Airlock couldn't check your lifetime deal yet. Everything keeps working; connect to the internet and it checks by itself."),
                           price: nil, note: nil, manages: false, needsAttention: true)
        case .overdue(let license):
            let summary = license.ref != nil
                ? String(localized: "The last payment didn't go through. Airlock keeps working while you update it.")
                : String(localized: "This key has run out. Airlock keeps working; write to hello@useairlock.app for a new one.")
            return Current(plan: AirlockPlan(license.plan), title: license.plan.label, summary: summary,
                           price: nil, note: nil, manages: license.ref != nil, needsAttention: true)
        }
    }

    /// Lifetime, under its name. Says what it leaves out, so nobody looks for
    /// online notes they never bought.
    static let lifetimeSummary = String(localized: "Paid once, through AppSumo. Whole calls, with notes and to-dos written on this Mac.")

    /// What Free keeps, from the table that enforces it.
    static var freeSummary: String {
        let minutes = PlanLimits.freeNotesListenMinutes
        return String(localized: "every part of Airlock, with call notes for the first \(minutes) minutes of a call: the transcript and a title.")
    }

    /// "renews on 15 November".
    private static func renewal(_ license: License, now: Date, locale: Locale, timeZone: TimeZone) -> String {
        // In grace the day has passed and the renewal is being fetched; a
        // date in the past beside "renews" reads like a mistake.
        guard license.renewsAt > now else { return String(localized: "renewing now") }
        let withYear = license.renewsAt.timeIntervalSince(now) > 300 * 86_400
        return String(localized: "renews on \(date(license.renewsAt, withYear: withYear, locale: locale, timeZone: timeZone))")
    }

    private static func date(_ date: Date, withYear: Bool, locale: Locale, timeZone: TimeZone) -> String {
        guard withYear else { return CloudNotesAllowance.day(date, locale: locale, timeZone: timeZone) }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("dMMMMy")
        return formatter.string(from: date)
    }
}

/// What "Check my plan now" found, in words.
public enum PlanCheck: Equatable, Sendable {
    /// The licence server sent a new key: this is the plan on it.
    case current(AirlockPlan)
    /// The shop says the subscription isn't active.
    case ended
    /// Nobody could be asked: offline, the server down, or a reply that
    /// didn't check out. Nothing changes.
    case unreachable

    public var sentence: String {
        switch self {
        case .current(let plan): String(localized: "Checked just now: you're on \(plan.label).")
        case .ended: String(localized: "The shop says this subscription isn't active any more. Nothing you made is gone.")
        case .unreachable: String(localized: "Couldn't reach the licence server. Nothing has changed; try again later.")
        }
    }
}
