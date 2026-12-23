import Foundation
import CoreGraphics

/// The island growing into a "drop here" box while a file the shelf keeps
/// comes close to the top of the screen.
///
/// `FileInHand` widened the catch to a strip along the menu bar, and nothing on
/// screen said so: the island swapped one small glyph and stayed its size, so
/// a person dragging a file up towards it saw no target. Close to the top, the
/// island now drops down into a box that says what letting go there does: keep
/// it on the shelf, send it with AirDrop, or for pictures, a copy in another
/// format (`DropPocketLayout`). Lower on the screen it stays as it was, so a
/// file moved between two Finder windows changes nothing up here.
///
/// What the box is, `Phase`:
/// - `open`: up, because the file is near.
/// - `over`: the file is on the box, and the place under it is lit.
/// - `landed`: a drop landed. The box says what it did (`DropPocketNote`) for
///   `landedFor`, or `refusedFor` when it could not, then goes.
///
/// "Near" has two widths so a pointer sitting on the line does not make the
/// box flicker: it opens within `opensWithin` of the top and over the panel's
/// column, and closes only past `closesBeyond`, or `sideSlack` either side of
/// the column.
///
/// The rule; the controller feeds it the pointer, the file in hand and the two
/// deadlines.
public struct DropPocket: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case open
        case over
        case landed
    }

    /// Nil while the island is anything but the box.
    public private(set) var phase: Phase?
    /// The drag reached the island somewhere other than the box, and the full
    /// tray has it. Shut until the tray lets go of it, so the two are never
    /// drawn at once.
    private var trayHasIt = false

    /// How close to the top, in points, the file has to come for the box to
    /// open: the menu bar and a little over a hundred points below it. Close
    /// enough that a drag across the middle of the screen never opens it, far
    /// enough that the box is up before the pointer reaches the menu bar.
    public static let opensWithin: CGFloat = 200
    /// How far it may then wander down before the box goes: past the bottom
    /// of the tallest box (both rows, about 270 points on a tall notch), with
    /// room to spare, so reaching for the actions never shuts it.
    public static let closesBeyond: CGFloat = 380
    /// How far it may wander past either side of the panel's column, once the
    /// box is up.
    public static let sideSlack: CGFloat = 60
    /// How long the box says what a drop did. Long enough to read "Making 3
    /// PNG copies on the shelf", short enough not to be in the way.
    public static let landedFor: TimeInterval = 1.2
    /// How long it says why a drop did nothing: a reason takes longer to read,
    /// and it is the only place the reason shows before the tray next opens.
    public static let refusedFor: TimeInterval = 2.5
    /// How long it may wait on a chip's work (copies, words read off a
    /// picture, a background taken away) before it goes anyway. It says
    /// "Done" as soon as the work ends; this only bounds work that runs long,
    /// a long film, which the tray then reports.
    public static let workingFor: TimeInterval = 10

    public init() {}

    /// The box is waiting for the drop, or has the file over it — the two
    /// phases the catcher shapes itself to. `landed` is the drop already made.
    public var isCatching: Bool { phase == .open || phase == .over }

    /// Whether `pointer` is near the top of `screen`, over `column`. AppKit
    /// coordinates: y grows upward, so the top is `screen.maxY`, and a pointer
    /// pressed against the top edge reads exactly that.
    ///
    /// `wasNear` picks the width: the box closes further out than it opens.
    public static func isNear(pointer: CGPoint, screen: CGRect, column: CGRect,
                              wasNear: Bool) -> Bool {
        let fromTop = screen.maxY - pointer.y
        guard fromTop >= 0, fromTop <= (wasNear ? closesBeyond : opensWithin) else { return false }
        let slack = wasNear ? sideSlack : 0
        return pointer.x >= column.minX - slack && pointer.x <= column.maxX + slack
    }

    /// The file in hand moved. `mayOpen` is false while the island is open for
    /// something else, or cannot rest where it is: then the box does not take
    /// it over. One already up stays up.
    ///
    /// Returns true when `phase` changed.
    @discardableResult
    public mutating func follow(pointer: CGPoint, screen: CGRect, column: CGRect,
                                mayOpen: Bool) -> Bool {
        let was = phase
        let near = Self.isNear(pointer: pointer, screen: screen, column: column, wasNear: isCatching)
        switch phase {
        case .landed:
            break // what the drop did runs its course
        case .open, .over:
            if !near { phase = nil }
        case nil:
            if near, mayOpen, !trayHasIt { phase = .open }
        }
        return phase != was
    }

    /// The drag arrived on the box.
    @discardableResult
    public mutating func entered() -> Bool {
        guard phase == .open else { return false }
        phase = .over
        return true
    }

    /// The drag left the box, still in hand.
    @discardableResult
    public mutating func exited() -> Bool {
        guard phase == .over else { return false }
        phase = .open
        return true
    }

    /// The drag reached the island somewhere other than the box: the full
    /// tray takes over.
    @discardableResult
    public mutating func handToTray() -> Bool {
        guard isCatching else { return false }
        phase = nil
        trayHasIt = true
        return true
    }

    /// The full tray's drag is over, dropped or wandered off. The box may come
    /// back if the file is still near.
    public mutating func trayLetGo() {
        trayHasIt = false
    }

    /// A drop landed on the box, whatever came of it.
    @discardableResult
    public mutating func landed() -> Bool {
        guard isCatching else { return false }
        phase = .landed
        return true
    }

    /// `landedFor` or `refusedFor` is up.
    @discardableResult
    public mutating func expire() -> Bool {
        guard phase == .landed else { return false }
        phase = nil
        return true
    }

    /// Nothing is in hand any more. What a drop did outlives it, and so does
    /// a box the file was let go over: the mouse-up often arrives before the
    /// drop does, and the drop has to find the box still there, or it falls
    /// through to the shelf. `dropMissed` takes that box down if no drop
    /// comes after all.
    @discardableResult
    public mutating func released() -> Bool {
        trayHasIt = false
        guard phase == .open else { return false }
        phase = nil
        return true
    }

    /// How long a box let go over waits for its drop. A drop follows its
    /// mouse-up within a few frames; this is far more, and still too short to
    /// see.
    public static let dropWait: TimeInterval = 0.5

    /// `dropWait` is up and no drop came. Open counts too: the drag can
    /// say it left the box on its way to ending.
    @discardableResult
    public mutating func dropMissed() -> Bool {
        guard isCatching else { return false }
        phase = nil
        return true
    }
}

/// Where a drop on the box goes.
public enum DropPocketTarget: Hashable, Sendable {
    /// Onto the shelf, as a drop on the shelf itself would be: moved or
    /// copied as Settings › Shelf says (`ShelfDropMode`).
    case shelf
    /// Sent with AirDrop and not kept; the file stays where it was.
    case airDrop
    /// One of the chips: a copy in another format, or something done to it.
    /// What was dragged stays where it was.
    case choice(DropChoice)

    /// What a drop here does, said beside the cloud before it lands. `count`
    /// is how many items are on the drag.
    public func caption(count: Int) -> String {
        let many = count > 1
        switch self {
        case .shelf:
            return many ? String(localized: "Drop to keep them here") : String(localized: "Drop to keep it here")
        case .airDrop:
            return many ? String(localized: "Send them with AirDrop") : String(localized: "Send it with AirDrop")
        case .choice(let choice):
            return choice.caption(count: count)
        }
    }
}

extension DropOffer {
    /// The last row, left to right: AirDrop, then the actions. The view draws
    /// this list and the drop is routed by it.
    public var boxes: [DropPocketTarget] { [.airDrop] + actions.map(DropPocketTarget.choice) }
}

/// The box's arithmetic, in the order of the Shelf tab: the shelf across the
/// top, under it the formats, and last a row of equal boxes, AirDrop first and
/// then the actions (`DropOffer`). The view draws from this and the drop is
/// routed by it, so the place that lights up is the place a drop lands.
///
/// Rectangles in the box's top-left space, the content inside the island's
/// black. `top` is room under the notch's own black, which the box hangs from.
public struct DropPocketLayout: Equatable, Sendable {
    public static let width: CGFloat = 540
    public static let top: CGFloat = 8
    public static let shelfHeight: CGFloat = 84
    /// Between the rows, and between the boxes of the last one.
    public static let gap: CGFloat = 8
    /// The formats are one joined strip: a ground `stripHeight` high, its
    /// choices inset in it and `stripSpacing` apart.
    public static let stripHeight: CGFloat = 46
    public static let stripInset: CGFloat = 4
    public static let stripSpacing: CGFloat = 4
    /// The boxes of the last row: icon over words, or, when AirDrop has the
    /// row to itself, one low box with the two side by side.
    public static let boxHeight: CGFloat = 62
    public static let aloneHeight: CGFloat = 40

    /// How many chips each row carries.
    public let formats: Int
    public let actions: Int

    public init(formats: Int, actions: Int) {
        self.formats = max(0, formats)
        self.actions = max(0, actions)
    }

    public init(offer: DropOffer) {
        self.init(formats: offer.formats.count, actions: offer.actions.count)
    }

    /// The box's content inside the island. With the kit's insets round it the
    /// black is about 570 by 188 points on a 32-point notch, 54 more with the
    /// strip of formats and 22 more again with actions beside AirDrop.
    public var size: CGSize { CGSize(width: Self.width, height: boxRow.maxY) }

    public var shelf: CGRect {
        CGRect(x: 0, y: Self.top, width: Self.width, height: Self.shelfHeight)
    }

    /// The formats' strip, its ground included.
    public var formatRow: CGRect? {
        guard formats > 0 else { return nil }
        return CGRect(x: 0, y: shelf.maxY + Self.gap, width: Self.width, height: Self.stripHeight)
    }

    /// Where the format choices sit inside the strip, laid out across it by
    /// `PictureRowLayout` with `stripSpacing`.
    public var formatChips: CGRect? {
        formatRow?.insetBy(dx: Self.stripInset, dy: Self.stripInset)
    }

    /// No actions: AirDrop has the last row to itself.
    public var airDropIsAlone: Bool { actions == 0 }

    /// The last row: AirDrop and the actions, sharing the width equally by
    /// `PictureRowLayout` with `gap`.
    public var boxRow: CGRect {
        CGRect(x: 0, y: (formatRow ?? shelf).maxY + Self.gap,
               width: Self.width, height: airDropIsAlone ? Self.aloneHeight : Self.boxHeight)
    }

    /// Where a drop at `point`, in the box's top-left space, goes. AirDrop and
    /// the chips are where they are drawn. Everything else is the shelf, the
    /// gaps and the margin round the box included: it is the harmless place,
    /// and all the box was before it had anything else.
    public func target(at point: CGPoint, offer: DropOffer) -> DropPocketTarget {
        let rows: [(CGRect?, [DropPocketTarget], CGFloat)] = [
            (formatChips, offer.formats.map(DropPocketTarget.choice), Self.stripSpacing),
            (boxRow, offer.boxes, Self.gap),
        ]
        for (row, places, spacing) in rows {
            guard let row, point.y >= row.minY, point.y <= row.maxY,
                  let index = PictureRowLayout.index(atX: point.x - row.minX, rowWidth: row.width,
                                                     count: places.count, spacing: spacing) else { continue }
            return places[index]
        }
        return .shelf
    }
}

/// What the box says once a drop has landed.
public struct DropPocketNote: Equatable, Sendable {
    public let line: String
    /// False when nothing came of the drop, and `line` says why.
    public let ok: Bool
    /// Where a chip's work is, which the little cloud beside the line acts
    /// out. `.none` for everything that isn't work: the shelf, AirDrop, a
    /// refusal.
    public let work: Work

    public enum Work: Equatable, Sendable {
        case none, going, finished, failed
    }

    public init(line: String, ok: Bool, work: Work = .none) {
        self.line = line
        self.ok = ok
        self.work = work
    }

    /// `count` is how many items were dragged, for a chip's line. `moved` is
    /// whether a drop on the shelf took the file from its folder: the line
    /// says which, because a moved file may be the only copy (review WID-02).
    /// A picture with no file behind it is written out, so it was copied.
    public static func done(_ target: DropPocketTarget, count: Int, moved: Bool = false) -> DropPocketNote {
        switch target {
        case .shelf:
            return DropPocketNote(line: moved ? String(localized: "Moved to the shelf")
                                              : String(localized: "Copied to the shelf"), ok: true)
        case .airDrop:
            return DropPocketNote(line: String(localized: "Opening AirDrop"), ok: true)
        case .choice(.notesFromIt):
            // Handed to call notes, which say when they're ready: nothing
            // here hears back, so no cloud waits on it.
            return DropPocketNote(line: DropChoice.notesFromIt.note(count: count), ok: true)
        case .choice(let choice):
            return DropPocketNote(line: choice.note(count: count), ok: true, work: .going)
        }
    }

    /// Files let go over the shelf, while they are still being moved or
    /// copied onto it. "Kept on the shelf" used to be said here, before the
    /// copy had happened, and stayed said when the copy then failed.
    public static func keeping(count: Int) -> DropPocketNote {
        DropPocketNote(line: count > 1 ? String(localized: "Putting them on the shelf")
                                       : String(localized: "Putting it on the shelf"),
                       ok: true, work: .going)
    }

    /// The move or copy onto the shelf ended: which it was, or why not, in
    /// the shelf's own words. Some kept and some not is still a reason to
    /// read. Some moved and some copied (a source that wouldn't give its file
    /// up) says moved: what matters is that an original may have left.
    public static func shelfEnded(_ result: TrayIngestResult) -> DropPocketNote {
        if let message = result.message { return .failed(message) }
        // Stopped with the x before anything arrived: nothing was moved or
        // copied, so neither is said.
        if result.added == 0, result.stopped > 0 { return .stopped }
        return done(.shelf, count: result.added, moved: result.moved > 0)
    }

    /// Work or a copy the person stopped with the x on its tile.
    public static var stopped: DropPocketNote {
        DropPocketNote(line: String(localized: "Stopped"), ok: true)
    }

    /// A chip's work ended well. Copied words go to the clipboard, where
    /// nothing shows them, so that line says where they are, and where
    /// written-out words are kept as well.
    /// Words that went into the clipboard history only (something else was
    /// copied meanwhile, and stays on the clipboard) say so.
    public static func finished(_ result: DropWorkResult) -> DropPocketNote {
        let line = result.keptInHistoryOnly
            ? (result.made > 0 ? String(localized: "Done, it's in your clipboard history and on the shelf")
                               : String(localized: "Done, it's in your clipboard history"))
            : result.text != nil
            ? (result.made > 0 ? String(localized: "Copied, and kept on the shelf") : String(localized: "Copied, ready to paste"))
            : result.made > 1 ? String(localized: "Done, they're on the shelf")
            : String(localized: "Done, it's on the shelf")
        return DropPocketNote(line: line, ok: true, work: .finished)
    }

    /// A chip's work failed, and `reason` says why.
    public static func failed(_ reason: String) -> DropPocketNote {
        DropPocketNote(line: reason, ok: false, work: .failed)
    }

    /// `reason` is why THIS drop was refused, when its place gave one. With
    /// none, the line still names the place: an AirDrop that didn't start is
    /// not something that "couldn't go on the shelf".
    public static func refused(_ reason: String?, on target: DropPocketTarget = .shelf) -> DropPocketNote {
        if let reason { return DropPocketNote(line: reason, ok: false) }
        switch target {
        case .shelf:
            return DropPocketNote(line: String(localized: "That couldn't go on the shelf."), ok: false)
        case .airDrop:
            return DropPocketNote(line: String(localized: "That couldn't be sent with AirDrop."), ok: false)
        case .choice:
            return DropPocketNote(line: String(localized: "Nothing could be made from that."), ok: false)
        }
    }
}

/// Why the shelf refused a drop before anything was copied, each in its own
/// words. The drop box used to show whatever the shelf had last complained
/// about, which could be an earlier drop's problem, or nothing.
public enum ShelfRefusal {
    /// Everything dragged is on the shelf already (a tile dragged out and
    /// let go over the shelf again).
    public static func alreadyThere(count: Int) -> String {
        count > 1 ? String(localized: "Those are already on the shelf.")
                  : String(localized: "That's already on the shelf.")
    }

    /// A drag that is not a file or a picture: what it is, and what to drag
    /// instead (`TrayDropKind.explanation`). Nil for the kinds the shelf takes.
    public static func notAFile(_ kind: TrayDropKind) -> String? {
        kind.isSupported ? nil : kind.explanation
    }

    /// The Mac notification for a copy that failed after the drop box had
    /// gone: by then nothing on screen says the file never arrived.
    public static var lateTitle: String { String(localized: "A file didn't reach the shelf") }
}

