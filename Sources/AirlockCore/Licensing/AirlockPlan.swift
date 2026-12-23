import Foundation

/// Which plan this copy of Airlock is on: Free, Pro or Lifetime.
///
/// **Free is a plan, not a lock.** Until plans existed, a trial that ran out
/// stopped the app. Now nobody is stopped: a new install starts on Free, and a
/// trial that runs out, a subscription that ends and a key that no longer
/// checks out all land there too. What Free leaves out is `PlanLimits`, and
/// nothing else in the app gets to decide it.
///
/// **One plan is sold: Pro** (the owner's call, 2026-12-19). There was a
/// cheaper Plus beside it until then; a key or a saved record that still
/// says "plus" reads as Pro (`init(rawValue:)`, `init(_:)`), since Pro is
/// everything Plus was and more.
public enum AirlockPlan: String, Codable, Sendable, CaseIterable {
    case free
    case pro
    /// Paid once, sold only through AppSumo: everything Pro does on the Mac,
    /// with the call's notes written on the Mac rather than online, because
    /// online notes cost money every month and this was paid for once. The
    /// app never sells it or shows it to anybody not on it.
    case lifetime

    /// "plus", from before Pro was the only plan, is Pro.
    public init?(rawValue: String) {
        switch rawValue {
        case "free": self = .free
        case "pro", "plus": self = .pro
        case "lifetime": self = .lifetime
        default: return nil
        }
    }

    /// The plan a licence paid for. A Plus key, from before Pro was the only
    /// plan, is Pro.
    public init(_ paid: License.Plan) {
        switch paid {
        case .plus, .pro: self = .pro
        case .lifetime: self = .lifetime
        }
    }

    /// For people: a name, never a price.
    public var label: String {
        switch self {
        case .free: "Free"
        case .pro: "Pro"
        case .lifetime: "Lifetime"
        }
    }

    /// The plans the app sells or starts on, in the order it shows them.
    /// Lifetime is left out: AppSumo sells it, and nobody is offered it here.
    public static let offered: [AirlockPlan] = [.free, .pro]

    /// Smallest first. Lifetime sits below Pro: the same on the Mac, without
    /// online notes.
    var rank: Int {
        switch self {
        case .free: 0
        case .lifetime: 1
        case .pro: 2
        }
    }

    /// Whether this plan's call notes may be written online, money flowing.
    public var notesOnline: Bool { self == .pro }
}

/// What a plan may do. **The one table every feature asks, at the moment it
/// is used**, never when a setting is saved: a setting saved on Pro has to
/// stop doing its Pro part on Free without anybody touching it.
///
/// Only what is enforced belongs here. A row that described a limit nothing
/// applies would let the "You're on Free now" card promise a change that never
/// happens, and the card is built from this table.
public struct PlanLimits: Equatable, Sendable {
    /// Whether a call's notes are written online, by the licence server's
    /// model, rather than on this Mac.
    ///
    /// Only for money known to be flowing (`PlanSnapshot.isPaid`): a trial has
    /// everything Pro has but no token to ask with, and an overdue licence is
    /// refused by the server anyway.
    public let writesNotesOnline: Bool

    /// Whether a call's notes and to-dos are written on this Mac, by Apple's
    /// model, whenever they aren't written online. Lifetime only: every
    /// other plan gets notes online or a title alone, because Apple's model
    /// writes notes too poor to give (the owner's call, 2026-12-18).
    public let writesNotesOnMac: Bool

    /// How long call notes listen to one call; nil is the whole call. Counted
    /// in time actually listened, so a clock change cannot stretch it.
    public let notesListenFor: TimeInterval?

    /// How long Free's call notes listen.
    public static let freeNotesListen: TimeInterval = 60 * 60
    /// The same, in whole minutes, as the app says it.
    public static var freeNotesListenMinutes: Int { Int(freeNotesListen / 60) }

    public init(writesNotesOnline: Bool, writesNotesOnMac: Bool = false, notesListenFor: TimeInterval? = nil) {
        self.writesNotesOnline = writesNotesOnline
        self.writesNotesOnMac = writesNotesOnMac
        self.notesListenFor = notesListenFor
    }

    /// One thing a plan does that another does not, in words for people.
    public enum Difference: Equatable, Sendable {
        /// Notes listened to the whole call; now to its first part.
        case shorterCallNotes
        /// Calls had notes and to-dos written; now they keep their
        /// transcript and a title.
        case transcriptOnly

        /// What changes, said from the side of somebody who just lost it.
        public var sentence: String {
            switch self {
            case .shorterCallNotes:
                String(localized: "The transcript covers the first \(PlanLimits.freeNotesListenMinutes) minutes of each call.")
            case .transcriptOnly:
                String(localized: "Calls keep their transcript and a title. Notes and to-dos come with Pro.")
            }
        }

        /// An SF Symbol for the row.
        public var symbol: String {
            switch self {
            case .shorterCallNotes: "timer"
            case .transcriptOnly: "text.bubble"
            }
        }
    }

    /// Whether a call's notes and to-dos are written at all, online or on
    /// the Mac.
    public var writesNotes: Bool { writesNotesOnline || writesNotesOnMac }

    /// Everything `self` does that `smaller` does not, in a fixed order, so a
    /// card built from it reads the same way every time.
    public func lost(goingTo smaller: PlanLimits) -> [Difference] {
        var lost: [Difference] = []
        if let listens = smaller.notesListenFor, notesListenFor.map({ $0 > listens }) ?? true {
            lost.append(.shorterCallNotes)
        }
        if writesNotes, !smaller.writesNotes { lost.append(.transcriptOnly) }
        return lost
    }
}

/// The plan at one moment, kept with whatever started then.
///
/// **A plan change never lands in the middle of a task.** A call keeps the
/// plan it started on (`MeetingRecord.startedOn`), so a subscription that ends
/// during a call still gets that call's notes written the way it began.
public struct PlanSnapshot: Codable, Equatable, Sendable {
    public let plan: AirlockPlan
    /// Money known to be flowing: a licence in date or in its silent grace.
    public let isPaid: Bool
    /// A subscription past its grace whose payment is late
    /// (`Entitlement.overdue`), told apart from a trial from before plans,
    /// which is just as unpaid. Its pages and panel say notes are paused
    /// until the payment goes through, never that they are on Pro, which is
    /// the plan it is on. Written only when true, so every snapshot kept
    /// before it reads as false.
    public let paymentLate: Bool

    public init(plan: AirlockPlan, isPaid: Bool, paymentLate: Bool = false) {
        self.plan = plan
        self.isPaid = isPaid
        self.paymentLate = paymentLate
    }

    private enum CodingKeys: String, CodingKey {
        case plan, isPaid, paymentLate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        plan = try container.decode(AirlockPlan.self, forKey: .plan)
        isPaid = try container.decode(Bool.self, forKey: .isPaid)
        paymentLate = try container.decodeIfPresent(Bool.self, forKey: .paymentLate) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(plan, forKey: .plan)
        try container.encode(isPaid, forKey: .isPaid)
        if paymentLate { try container.encode(paymentLate, forKey: .paymentLate) }
    }

    public static let free = PlanSnapshot(plan: .free, isPaid: false)
    /// A trial from before plans: everything Pro has, never paid.
    public static let trial = PlanSnapshot(plan: .pro, isPaid: false)

    /// Free's limits go by the plan alone: a trial from before plans and an
    /// overdue licence keep everything their plan has, bar online notes, which
    /// need money known to be flowing.
    public var limits: PlanLimits {
        let free = plan == .free
        return PlanLimits(writesNotesOnline: plan.notesOnline && isPaid,
                          writesNotesOnMac: plan == .lifetime,
                          notesListenFor: free ? PlanLimits.freeNotesListen : nil)
    }

    /// The plan a task that started on `startedOn` runs under now: never less
    /// than it started with, so nothing is taken away halfway through, and
    /// more if a bigger plan was bought since, because whoever just paid
    /// expects it to count. Nil `startedOn` (a task from before plans) is
    /// `now`.
    public static func kept(startedOn: PlanSnapshot?, now: PlanSnapshot) -> PlanSnapshot {
        guard let startedOn else { return now }
        return startedOn.rank >= now.rank ? startedOn : now
    }

    /// Bigger plan first, and between the same plan, the one being paid for.
    private var rank: Int { plan.rank * 2 + (isPaid ? 1 : 0) }
}

/// What first-run setup says about money, in both wizards: there is no trial
/// to start, what Free keeps and what Pro adds. Only what `PlanLimits`
/// enforces is named, with its own numbers, for the reason the Free card's
/// rows come from that table: somebody who meets a limit a week in should
/// remember having read it here, not feel caught out.
public enum PlanSetupNote {
    public static let title = String(localized: "You start on Free")
    public static var detail: String {
        String(localized: "No trial and no card. \(free) \(pro) See Settings › Plans whenever you like.")
    }

    /// Free's two limits, in the order the Free card lists them.
    static var free: String {
        String(localized: "On Free, every part of Airlock works. Call notes cover the first \(PlanLimits.freeNotesListenMinutes) minutes of each call, as a transcript and a title.")
    }

    /// What Pro adds over them, and its price.
    static var pro: String {
        String(localized: "Pro covers whole calls and writes their notes and to-dos, from \(License.Period.monthly.price).")
    }
}
