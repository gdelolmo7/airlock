import Foundation

/// The Apple Intelligence row in first-run setup: what it says and whether it
/// offers a way to fix it.
///
/// On Free it names each call from what was said, on the Mac. That is all it
/// does there (notes and to-dos are Pro's, written online), so the row says
/// exactly that, and being off is told plainly rather than in the warning
/// colour: nothing important waits on it, and the call is named by the app
/// and the time instead (review SET-03). It used to promise call notes and
/// to-dos on the Mac, which Free stopped writing on 2026-12-18.
///
/// **Apple has no separate reason for a Mac whose language or region is not
/// supported yet.** Such a Mac reports Apple Intelligence as switched off, and
/// System Settings then has no switch to offer. So the switched-off line says
/// what to do when the switch is not there, rather than sending somebody to
/// look for something that does not exist.
public struct AppleIntelligenceSetup: Equatable, Sendable {
    /// Leads with the state ("On.", "Off.", …) and then what it is for.
    public let detail: String
    /// The row's button, when there is something the person can do.
    public let button: Button?
    /// Drawn ticked, like a granted permission.
    public let isOn: Bool

    public enum Button: Equatable, Sendable {
        /// Apple Intelligence & Siri in System Settings.
        case openSystemSettings

        public var title: String {
            switch self {
            case .openSystemSettings: String(localized: "Open System Settings")
            }
        }

        /// Apple Intelligence & Siri, the pane with the switch.
        public var url: URL? {
            switch self {
            case .openSystemSettings: URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")
            }
        }
    }

    /// What it does here, said once so each line can carry it.
    public static let purpose = String(localized: "Names each call from what was said, on this Mac.")

    public static func row(_ availability: ModelAvailability) -> AppleIntelligenceSetup {
        switch availability {
        case .ready:
            return AppleIntelligenceSetup(detail: String(localized: "On. \(purpose)"), button: nil, isOn: true)
        case .needsAppleIntelligence:
            return AppleIntelligenceSetup(
                detail: String(localized: "Off. \(purpose) Turn it on in System Settings. If it isn't there, your Mac's language or region doesn't have it yet."),
                button: .openSystemSettings, isOn: false)
        case .deviceNotEligible:
            return AppleIntelligenceSetup(
                detail: String(localized: "This Mac can't run it, so each call is named by the app and the time. Pro writes notes and to-dos online without it."),
                button: nil, isOn: false)
        case .modelNotReady:
            return AppleIntelligenceSetup(
                detail: String(localized: "\(purpose) macOS is still downloading it, and calls are named once it finishes."),
                button: nil, isOn: false)
        case .unknown:
            // A reason this build doesn't know: say what it is for and where
            // it lives, without guessing what is wrong.
            return AppleIntelligenceSetup(
                detail: String(localized: "\(purpose) It's in System Settings, under Apple Intelligence & Siri."),
                button: .openSystemSettings, isOn: false)
        }
    }
}
