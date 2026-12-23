import Foundation

/// "Forget copies older than" in Settings › Clipboard (release F, row F3).
///
/// Never by default, so nobody loses history by updating. Otherwise every
/// unpinned copy last copied longer ago than the choice is let go, with its
/// saved picture or formatting, at launch and then about hourly
/// (`checkEvery`). Pinned copies are never forgotten: pinning is the person
/// saying "keep this", which outranks a rule about age.
public enum ClipboardForgetting: Int, CaseIterable, Identifiable, Sendable {
    case never = 0
    case afterOneDay = 1
    case afterSevenDays = 7
    case afterThirtyDays = 30

    /// The preference, in days (0 for never). A setting that travels.
    public static let key = "clipboard.forgetAfterDays"
    public static let `default`: ClipboardForgetting = .never
    /// How often a running Airlock looks again.
    public static let checkEvery: TimeInterval = 3_600

    public var id: Int { rawValue }

    /// The stored number of days. Missing, or a number no version offered,
    /// forgets nothing rather than guessing.
    public init(storedDays: Int?) {
        self = storedDays.flatMap(ClipboardForgetting.init(rawValue:)) ?? .default
    }

    public var title: String {
        switch self {
        case .never: String(localized: "Never")
        case .afterOneDay: String(localized: "1 day")
        case .afterSevenDays: String(localized: "7 days")
        case .afterThirtyDays: String(localized: "30 days")
        }
    }

    /// Copies last copied before this are forgotten; nil forgets nothing.
    public func cutoff(now: Date) -> Date? {
        guard self != .never else { return nil }
        return now.addingTimeInterval(-TimeInterval(rawValue) * 86_400)
    }
}

extension ClipboardHistory {
    /// What a forget took: how many copies, and the files (pictures,
    /// formatting) no copy points at any more, for the caller to delete off
    /// the main thread (`ClipboardStore.deleteFiles`).
    public struct Forgotten: Equatable, Sendable {
        public let count: Int
        public let files: Set<String>
    }

    /// Lets go of every unpinned copy last copied before `cutoff`, out of
    /// sight or not. The age is from the last copy, so a copy picked or
    /// copied again is young again.
    @discardableResult
    public mutating func forget(copiedBefore cutoff: Date) -> Forgotten {
        let filesBefore = referencedImageFiles
        let countBefore = items.count + outOfSight.count
        let isOld = { (item: ClipboardItem) in !item.pinned && item.copiedAt < cutoff }
        guard items.contains(where: isOld) || outOfSight.contains(where: isOld) else {
            return Forgotten(count: 0, files: [])
        }
        self = dropping(where: isOld)
        return Forgotten(count: countBefore - items.count - outOfSight.count,
                         files: filesBefore.subtracting(referencedImageFiles))
    }
}

extension ClipboardStore {
    /// Deletes these files from the pictures folder. Touches nothing but the
    /// files, so it is safe from any thread; one already gone is skipped.
    public func deleteFiles(_ names: Set<String>) {
        for name in names { deleteImage(name) }
    }
}
