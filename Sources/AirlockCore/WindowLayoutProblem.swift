import CoreGraphics
import Foundation

/// Why a window layout did nothing, for the person who pressed its keys or
/// chose it from the menu. Each of these used to be silent: the shortcut was
/// pressed, the window stayed, and nothing said which of six reasons it was.
///
/// Said as one Mac notification, the newest replacing the last: the keys
/// work with any app in front, so the notch is not where anyone is looking.
public enum WindowLayoutProblem: Equatable, Sendable {
    /// No window in front to move.
    case noWindow
    /// Full screen has a space of its own; moving the window would pull it
    /// half out of there.
    case fullScreen
    /// Asked to move and stayed exactly where it was: its app refuses.
    case wontMove
    /// A second press sends the window to the display that way, and there
    /// is none.
    case noScreenThatWay
    /// "Put it back" on a window Airlock has not moved.
    case nothingToPutBack
    /// "Tile all windows" with no windows showing on the screen.
    case noWindowsToArrange

    public var title: String {
        switch self {
        case .noWindow: return String(localized: "No window to place")
        case .fullScreen: return String(localized: "This window is full screen")
        case .wontMove: return String(localized: "This window can't be placed")
        case .noScreenThatWay: return String(localized: "No screen on that side")
        case .nothingToPutBack: return String(localized: "Nothing to put back")
        case .noWindowsToArrange: return String(localized: "No windows to arrange")
        }
    }

    public var body: String {
        switch self {
        case .noWindow: return String(localized: "Click the window you want to move, then try again.")
        case .fullScreen: return String(localized: "It can't be placed until it leaves full screen.")
        case .wontMove: return String(localized: "Its app doesn't let it be moved or resized.")
        case .noScreenThatWay: return String(localized: "There's no display that way, so the window stayed where it is.")
        case .nothingToPutBack: return String(localized: "Airlock hasn't moved this window.")
        case .noWindowsToArrange: return String(localized: "There are no open windows on this screen.")
        }
    }

    /// What to say after asking a window to go to `target`, from where it
    /// was and where it ended up. Nil when it moved, and when it had nowhere
    /// to go: already in that layout, or (a window that keeps its own size)
    /// already as close to it as it gets.
    public static func afterMove(from before: CGRect, to target: CGRect, endedAt after: CGRect?,
                                 within visible: CGRect) -> WindowLayoutProblem? {
        guard let after else { return .wontMove }
        guard same(after, before) else { return nil }
        if same(before, target) { return nil }
        if same(before, WindowLayout.placement(of: before.size, toward: target, within: visible)) { return nil }
        return .wontMove
    }

    /// A quick second press of an arrow with no display that way. Only worth
    /// saying where there is another display at all: on a Mac with one
    /// screen the window is already in the half that was asked for, and a
    /// double tap of the arrow is not a request to send it anywhere.
    public static func noScreen(displays: Int) -> WindowLayoutProblem? {
        displays > 1 ? .noScreenThatWay : nil
    }

    /// Within two points: windows land on whole points and some round their
    /// own way.
    static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2
            && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }
}
