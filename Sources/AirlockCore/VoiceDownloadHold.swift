import Foundation

/// Why a voice model's download is waiting rather than broken.
///
/// The download keeps off a network that charges for data and off one in
/// Low Data Mode unless somebody asks for it. On such a network every try
/// ended the same way, and Settings said "didn't download, tries again by
/// itself within the hour": true of a server fault, false here, where the
/// next try ends the same and the model never comes. The reason was only in
/// the log. Kept with the download's state now, so Settings can say what it
/// is waiting for and that "Download now" gets it anyway.
public enum VoiceDownloadHold: Equatable, Sendable {
    /// A network that may charge for what it carries: a phone's hotspot,
    /// mobile data.
    case chargedNetwork
    /// Low Data Mode is on for this network.
    case lowDataMode

    /// Read off what the network said. Nil for every other failure, which is
    /// a real one and does try again by itself.
    public init?(_ error: Error) {
        guard let reason = (error as? URLError)?.networkUnavailableReason else { return nil }
        switch reason {
        case .expensive: self = .chargedNetwork
        case .constrained: self = .lowDataMode
        default: return nil
        }
    }

    /// What Settings says under the row.
    public var sentence: String {
        switch self {
        case .chargedNetwork:
            String(localized: "The voice model is waiting for Wi-Fi, because this network may charge for data. Download now gets it anyway.")
        case .lowDataMode:
            String(localized: "The voice model is waiting for a network that isn't in Low Data Mode. Download now gets it anyway.")
        }
    }

    /// The row's button: pressing it is the asking that lets the download
    /// use this network.
    public static let button = String(localized: "Download now")
}
