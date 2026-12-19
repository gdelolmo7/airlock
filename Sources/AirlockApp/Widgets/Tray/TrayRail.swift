import AirlockCore
import AppKit
import Foundation

/// Where a shelf item can be aimed.
///
/// An enum and a switch in two places, rather than a protocol or a registry.
/// The three have three DIFFERENT safety contracts — AirDrop touches nothing on
/// disk, Trash recycles, Downloads moves — and a uniform `(NSPasteboard) -> Bool`
/// would hide exactly the differences that matter. Making the rail configurable
/// is a separate design item; this is not it.
enum TrayRailDestination: String, Hashable, CaseIterable {
    case airDrop, downloads, trash

    var label: String {
        switch self {
        case .airDrop: return "AirDrop"
        case .downloads: return String(localized: "Downloads")
        case .trash: return String(localized: "Trash")

        }
    }

    var symbol: String {
        switch self {
        case .airDrop: return "dot.radiowaves.up.forward"
        case .downloads: return "arrow.down.circle"
        case .trash: return "trash"
        }
    }

    /// Whether a drag arriving from OUTSIDE the app may land here.
    ///
    /// Only AirDrop. Downloads and Trash act on files the shelf owns, so making
    /// them unreachable from an inbound drag is a structural guarantee rather
    /// than a guarded one: a file the shelf never held cannot be moved or
    /// recycled by dropping it on the notch, whatever the drag-out flag says.
    var acceptsInbound: Bool { self == .airDrop }

    /// True where a wrong drop touches the user's files. Only used to decide how
    /// loudly the card draws while armed.
    var isDestructive: Bool { self != .airDrop }
}

/// The rail's measurements. The VIEW and the DROP ROUTER both read `spacing`:
/// two transcriptions of a gap is how a drop aimed at Trash starts landing on
/// Downloads, silently and only sometimes.
@MainActor
enum TrayRailMetrics {
    static var height: CGFloat { (40 * Theme.textScale).rounded() }
    static let spacing: CGFloat = 8
}

/// Which destination a point lands on. Pure, so `swift test` can see the one
/// part of this feature that a drag-and-drop path otherwise hides.
@MainActor
enum TrayRailLayout {
    /// The cards drawn, left to right. An empty shelf has nothing to send
    /// anywhere, so it is AirDrop alone, across the whole row.
    static func shown(hasDestinations: Bool) -> [TrayRailDestination] {
        hasDestinations ? TrayRailDestination.allCases : [.airDrop]
    }

    /// `point` is rail-local with a TOP-LEFT origin. The cards share the width
    /// equally, as the view lays them out, and the two must agree or a drop
    /// lands on the wrong card.
    ///
    /// A point in a GAP between cards returns nil rather than the nearest card:
    /// aiming between Downloads and Trash is not a vote for either, and falling
    /// through to the shelf is the harmless answer.
    static func destination(atRailLocal point: CGPoint,
                            size: CGSize,
                            hasDestinations: Bool) -> TrayRailDestination? {
        guard point.x >= 0, point.x <= size.width,
              point.y >= 0, point.y <= size.height else { return nil }
        let cards = shown(hasDestinations: hasDestinations)
        return PictureRowLayout.index(atX: point.x, rowWidth: size.width, count: cards.count,
                                      spacing: TrayRailMetrics.spacing).map { cards[$0] }
    }

    /// `point` and `rail` are both in the panel's top-left space.
    static func destination(atPanelPoint point: CGPoint,
                            rail: CGRect,
                            hasDestinations: Bool) -> TrayRailDestination? {
        destination(atRailLocal: CGPoint(x: point.x - rail.minX, y: point.y - rail.minY),
                    size: rail.size,
                    hasDestinations: hasDestinations)
    }
}

/// The action boxes under the rail while files are dragged out of the shelf:
/// a line saying what a drop would make, then the formats in one row and the
/// actions in the next, as in the drop box. The view draws from these
/// numbers and the drop router hit-tests with them.
enum ShelfActionsLayout {
    /// From the rail's bottom to the line: the shelf's own spacing.
    static let gap: CGFloat = 8
    static let lineHeight: CGFloat = 14
    static let lineGap: CGFloat = 6
    /// From the rail's bottom to the first row's top.
    static let boxesTop = gap + lineHeight + lineGap
    /// Between the two rows.
    static let rowGap = PictureRowLayout.spacing

    /// The rows drawn: formats, then actions, a missing one leaving no hole.
    static func rows(_ offer: DropOffer) -> [[DropChoice]] {
        [offer.formats, offer.actions].filter { !$0.isEmpty }
    }

    /// Everything under the rail: nothing when there is nothing to offer.
    static func height(_ offer: DropOffer) -> CGFloat {
        let count = CGFloat(rows(offer).count)
        guard count > 0 else { return 0 }
        return boxesTop + count * PictureRowLayout.height + (count - 1) * rowGap
    }

    /// The choice under `point`, in the rail's top-left space, the rows as
    /// wide as the rail.
    static func choice(atRailLocal point: CGPoint, rail: CGSize, offer: DropOffer) -> DropChoice? {
        let pitch = PictureRowLayout.height + rowGap
        let y = point.y - rail.height - boxesTop
        let rows = rows(offer)
        guard y >= 0 else { return nil }
        let index = Int(y / pitch)
        guard index < rows.count, y - CGFloat(index) * pitch <= PictureRowLayout.height else { return nil }
        let row = rows[index]
        return PictureRowLayout.index(atX: point.x, rowWidth: rail.width, count: row.count).map { row[$0] }
    }
}
