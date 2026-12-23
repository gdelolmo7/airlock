import Foundation

/// What, if anything, the island says about the licence.
///
/// Separate from `Entitlement` because they answer different questions:
/// entitlement is what you are owed, this is how loudly to mention it. Keeping
/// the second one here rather than in a view is what stops "should we nag"
/// being decided slightly differently in the panel and in the compact island.
///
/// **Almost always `.none`.** Only a payment past its cutoff says anything,
/// and the whole grace window says nothing — the island is somewhere you glance at a
/// build or a meeting, and turning it into a billing surface would poison the
/// one thing it is for.
public enum LicenseNotice: Equatable, Sendable {
    case none
    /// Past the cutoff. A banner above the widgets, which still work.
    case overdue

    public static func forIsland(_ entitlement: Entitlement) -> LicenseNotice {
        switch entitlement {
        case .overdue(let license) where license.plan == .lifetime:
            // Paid once: nothing is owed, so the island never says a payment
            // is late. Its key only waits for a check after the refund
            // window, and Settings › Plans says that.
            return .none
        case .overdue:
            return .overdue
        case .free, .licensed, .grace:
            return .none
        }
    }
}
