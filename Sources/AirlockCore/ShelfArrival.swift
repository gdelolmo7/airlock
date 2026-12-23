import Foundation

/// What a file still on its way onto the shelf is doing, for its tile
/// (review WID-04). It used to be three dots and "Adding…" for everything,
/// a 4 GB copy and a film being converted alike, with no way to tell how far
/// it had got and no way to stop it.
public struct ShelfArrival: Equatable, Sendable {
    public enum Verb: Equatable, Sendable {
        /// A drop that takes the file from its folder.
        case moving
        /// A drop that leaves the original where it was, or a move the
        /// source wouldn't let go of.
        case copying
        /// A drop box choice, or a format from the format row: a new file.
        case making
    }

    public var verb: Verb
    /// How far, from 0 to 1, once the work knows. Nil while it doesn't, and
    /// for work that can't say (written-out words, a PDF being joined).
    public var fraction: Double?

    public init(verb: Verb, fraction: Double? = nil) {
        self.verb = verb
        self.fraction = fraction
    }

    /// The line under the tile's name: "Copying · 42 %", "Making…".
    /// A move or a copy always has a number, starting at nought: its size is
    /// known the moment it starts.
    public var words: String {
        switch verb {
        case .moving: String(localized: "Moving · \(Self.percent(fraction ?? 0))")
        case .copying: String(localized: "Copying · \(Self.percent(fraction ?? 0))")
        case .making:
            fraction.map { String(localized: "Making · \(Self.percent($0))") } ?? String(localized: "Making…")
        }
    }

    /// Whole percent in the Mac's own way of writing them ("42%", "42 %").
    public static func percent(_ fraction: Double) -> String {
        min(max(fraction, 0), 1).formatted(.percent.precision(.fractionLength(0)))
    }

    /// The shelf follows the work at most this often (Motion's rule for a
    /// determinate ring: ten times a second, never more).
    public static let refresh: Duration = .milliseconds(100)
}

/// Whether the shelf's disk can hold what is about to be copied onto it,
/// asked before a byte is written (review WID-04): a film written most of
/// the way and then refused for space is minutes lost and a full disk.
public enum ShelfRoom {
    /// Nil when it fits, or when the disk won't say how much is free; the
    /// sentence otherwise, said after "X couldn't go on the Shelf."
    public static func refusal(needed: Int64, free: Int64?) -> String? {
        guard let free, needed > free else { return nil }
        let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: max(bytes, 0), countStyle: .file) }
        return String(localized: "There isn't room for it on this Mac: it needs \(size(needed)) and \(size(free)) is free.")
    }
}
