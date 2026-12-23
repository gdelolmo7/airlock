import Foundation

/// What Settings › Plans says, worked out from the plan this Mac is on.
///
/// Pure, so every state it can be in is a test rather than a screenshot:
/// Free, Pro, Lifetime, a key issued by hand, a subscription that ended and one whose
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
        /// The plan's name: "Free", "Pro", "Lifetime".
        public let title: String
        /// Not paying: what the plan is ("every part of Airlock, …"). Paying:
        /// the renewal ("renews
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
        /// A payment that didn't go through, or a subscription Airlock
        /// couldn't check: said in amber, and never as a lock.
        public let needsAttention: Bool
        /// "Check now" goes first: a subscription past its check date, where
        /// Airlock only knows it couldn't ask (`.overdue`). The card advice
        /// comes second, in `note`.
        public var checksFirst = false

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
        /// "€6 a month, billed yearly · about 40 hours of calls a month".
        public let note: String
        public let button: Button
        /// A smaller button beside it: "Get Pro" when the big one is "Paste
        /// your key" for somebody who subscribed before.
        public var secondary: Button? = nil
    }

    /// A Pro subscriber's online notes this month, on their card: what the
    /// plan gives, and how much of it is used when the Mac knows.
    public struct Allowance: Equatable, Sendable {
        /// 0 to 1, for the bar; nil when nothing is known of this month yet.
        public let used: Double?
        /// "Online notes this month: 62% used · back on 1 January", or nil
        /// with `used`.
        public let usedLine: String?
        /// "About 40 hours of calls a month. Unused hours don't carry over."
        public let promise: String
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
        /// A cancelled subscription, still paid up: their subscription page,
        /// where it is started again before it ends.
        case keep(AirlockPlan)
        /// "Paste your key": the key field, for somebody who subscribed
        /// before and whose key isn't on this Mac any more.
        case enterKey

        public var title: String {
            switch self {
            case .get(let plan): String(localized: "Get \(plan.label)")
            case .cancel: String(localized: "Cancel subscription")
            case .removeKey: String(localized: "Switch to Free")
            case .keep(let plan): String(localized: "Keep \(plan.label)")
            case .enterKey: String(localized: "Paste your key")
            }
        }

        /// Opens the shop in the browser rather than doing something here.
        public var opensBrowser: Bool {
            switch self {
            case .get, .cancel, .keep: true
            case .removeKey, .enterKey: false
            }
        }
    }

    public let current: Current
    public let hero: Hero
    /// Pro's online notes this month, for a Pro subscriber in good standing;
    /// nil for anybody else.
    public let allowance: Allowance?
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
    /// "Subscribed already? Paste your key": somebody who subscribed on this
    /// Mac before, on Free with no key here, or with one that moved to
    /// another Mac. The big card's button is the key field and "Get Pro" is
    /// the smaller one, so a returning subscriber isn't led into a second
    /// subscription beside the one they still pay for.
    public let returning: Bool

    /// Beside "See what each plan writes", under a plan on offer: the last
    /// words before the checkout, which say a subscription is for one Mac.
    /// Nil for somebody paying, who is sold nothing.
    public var checkoutAside: String? {
        hero.offer == nil ? nil : String(localized: "Paying opens in your browser.\nOne subscription covers one Mac.")
    }

    /// `stored` is the key on this Mac when it still checks out, whatever the
    /// entitlement says: a subscription that ended is on Free and still has
    /// a key worth asking about, because resubscribing on it is picked up by
    /// a check. `canAskServer` is whether this copy has a licence server.
    /// `subscribedBefore` is whether a working key was ever on this Mac
    /// (`LicenseModel.hasSubscribedBefore`). `notesUse` is the last reading
    /// of this month's online notes, and `allowanceUntil` the date a refusal
    /// for the month said they come back (`CloudNotesService` keeps both).
    public init(entitlement: Entitlement, stored: License?, period: License.Period,
                canAskServer: Bool, subscribedBefore: Bool = false,
                notesUse: NotesMeter? = nil, allowanceUntil: Date? = nil,
                now: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) {
        let license = entitlement.license
        let sold = (license ?? stored)?.ref != nil
        current = Self.current(entitlement, now: now, locale: locale, timeZone: timeZone)
        canCheckNow = canAskServer && sold

        // A key issued by hand that ran out has paid for nothing: it is
        // offered Pro like Free is, with no subscription to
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
            let returning = Self.isReturning(entitlement, stored: stored, subscribedBefore: subscribedBefore)
            hero = Hero(plan: .pro, isYours: false, title: Self.proHeadline,
                        lead: PlanCatalog.lead, features: PlanCatalog.features(.pro),
                        offer: Offer(amount: PlanCatalog.amount(.pro, period), per: PlanCatalog.per(period),
                                     note: "\(PlanCatalog.note(.pro, period)) · \(PlanCatalog.monthlyNotes.lowercased())",
                                     button: returning ? .enterKey : .get(.pro),
                                     secondary: returning ? .get(.pro) : nil))
            plansHeading = String(localized: "Plans")
        }
        returning = !paying && Self.isReturning(entitlement, stored: stored, subscribedBefore: subscribedBefore)

        allowance = paying && on == .pro && !current.needsAttention
            ? Self.allowance(notesUse, allowanceUntil: allowanceUntil, now: now, locale: locale, timeZone: timeZone)
            : nil

        // Lifetime has no way down here: a refund is AppSumo's, and the
        // licence server hears of it there.
        if let license, license.status == .cancelled, on != .lifetime {
            // Already cancelled: nothing to cancel, and a way back while it
            // is still paid up.
            stepsDown = license.renewsAt > now
                ? [StepDown(plan: on, sentence: String(localized: "Start it again on your subscription page before \(Self.date(license.renewsAt, withYear: license.renewsAt.timeIntervalSince(now) > 300 * 86_400, locale: locale, timeZone: timeZone)) and nothing changes."),
                            button: .keep(on))]
                : []
            stepsDownHeading = stepsDown.isEmpty ? nil : String(localized: "Changed your mind?")
            stepsDownNote = stepsDown.isEmpty ? nil
                : String(localized: "Opens your subscription page in your browser. Nothing you made is ever deleted.")
        } else if let license, !current.needsAttention, on != .lifetime {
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

    /// The month's use, from the surest thing known: a refusal for the
    /// month still standing is all of it, until the date the server gave
    /// (the next payment, when it is the all-time cap that ran out);
    /// otherwise the last reading, when it is this month's; otherwise
    /// nothing, never a made-up 0%.
    private static func allowance(_ reading: NotesMeter?, allowanceUntil: Date?, now: Date,
                                  locale: Locale, timeZone: TimeZone) -> Allowance {
        let promise = "\(PlanCatalog.monthlyNotes). \(PlanCatalog.noCarryOver)"
        let used: Double?
        let backOn: Date
        if let until = allowanceUntil, until > now {
            used = 1
            backOn = until
        } else {
            used = reading?.used(now: now)
            backOn = NotesMeter.backOn(now: now)
        }
        guard let used else { return Allowance(used: nil, usedLine: nil, promise: promise) }
        let day = CloudNotesAllowance.day(backOn, locale: locale, timeZone: timeZone)
        let amount = usedAmount(used, locale: locale)
        return Allowance(used: used, usedLine: String(localized: "Online notes this month: \(amount) · back on \(day)"),
                         promise: promise)
    }

    /// "62% used". Never rounded to nothing when something was used, nor
    /// to all of it when some is left.
    private static func usedAmount(_ fraction: Double, locale: Locale) -> String {
        if fraction >= 1 { return String(localized: "all used") }
        let percent = NumberFormatter()
        percent.numberStyle = .percent
        percent.maximumFractionDigits = 0
        percent.locale = locale
        let text = { (value: Double) in percent.string(from: NSNumber(value: value)) ?? "\(Int(value * 100))%" }
        if fraction > 0, fraction < 0.01 { return String(localized: "under \(text(0.01)) used") }
        return String(localized: "\(text(min(fraction, 0.99))) used")
    }

    /// On Free, having subscribed here before, with no key on this Mac or
    /// only one that moved away. A key that ended some other way is still
    /// here to ask about ("Check my plan now"), so it isn't asked for again.
    private static func isReturning(_ entitlement: Entitlement, stored: License?, subscribedBefore: Bool) -> Bool {
        guard subscribedBefore, case .free = entitlement else { return false }
        return stored == nil || stored?.status == .moved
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
            switch license.status {
            case .cancelled:
                // Cancelled in the shop: what is left of it, never "renews".
                let withYear = license.renewsAt.timeIntervalSince(now) > 300 * 86_400
                let day = date(license.renewsAt, withYear: withYear, locale: locale, timeZone: timeZone)
                let summary = license.renewsAt > now
                    ? String(localized: "Ends on \(day), then you're on Free. You won't be charged again.")
                    : String(localized: "Ended on \(day). You're moving to Free.")
                return Current(plan: plan, title: license.plan.label, summary: summary,
                               price: nil, note: nil, manages: true, needsAttention: false)
            case .pastDue:
                // The shop told the server the card failed and is retrying.
                // Settings says so; the island stays quiet, as in all of grace.
                return Current(plan: plan, title: license.plan.label, summary: cardRetried,
                               price: nil, note: nil, manages: true, needsAttention: true)
            case nil, .refunded, .unpaid, .moved:
                break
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
        case .overdue(let license) where license.ref == nil:
            return Current(plan: AirlockPlan(license.plan), title: license.plan.label,
                           summary: String(localized: "This key has run out. Airlock keeps working; write to hello@useairlock.app for a new one."),
                           price: nil, note: nil, manages: false, needsAttention: true)
        case .overdue(let license):
            // Past the check date with no newer key: all the Mac knows is that
            // it couldn't ask, since the last key was issued. Most of the
            // time the card is fine (offline, a blocked host, a clock set
            // forward), so "Check now" comes first and the card second.
            let since = date(license.issued, withYear: now.timeIntervalSince(license.issued) > 300 * 86_400,
                             locale: locale, timeZone: timeZone)
            let summary = license.status == .pastDue
                ? String(localized: "Your card didn't go through, and Airlock couldn't check again since \(since).")
                : String(localized: "Airlock couldn't check your subscription since \(since).")
            var current = Current(plan: AirlockPlan(license.plan), title: license.plan.label, summary: summary,
                                  price: nil,
                                  note: String(localized: "If your card changed, update it under Manage subscription."),
                                  manages: true, needsAttention: true)
            current.checksFirst = true
            return current
        }
    }

    /// The card being retried, in Settings.
    static let cardRetried = String(localized: "Your card didn't go through, and the shop is trying it again. Update it under Manage subscription.")

    /// Lifetime, under its name. Says what it leaves out, so nobody looks for
    /// online notes they never bought.
    static let lifetimeSummary = String(localized: "Paid once, through AppSumo. Whole calls, with notes and to-dos written on this Mac.")

    /// What Free keeps, from the table that enforces it, and what happens to
    /// the rest of a longer call (review PLAN-14): somebody deciding on Free
    /// should know a long call is not lost at once, before it happens to them.
    static var freeSummary: String {
        let minutes = PlanLimits.freeNotesListenMinutes
        let kept = String(localized: "every part of Airlock, with call notes for the first \(minutes) minutes of a call: the transcript and a title.")
        return "\(kept) \(freeKeepsTheRest)"
    }

    /// The days come from `CallLock`, which removes the rest when they are up.
    static var freeKeepsTheRest: String {
        String(localized: "The rest of a longer call is kept on this Mac for \(CallLock.keptDays) days, and Pro opens it.")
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
