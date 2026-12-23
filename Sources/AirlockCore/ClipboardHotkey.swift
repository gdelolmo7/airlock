import Foundation

/// What the clipboard shortcut does to the panel.
///
/// One key is both the way in and the way out: it lands on the clipboard tab
/// from anywhere, and pressed again while you are already there it closes up.
/// Arriving from another tab switches rather than closing, or the key would
/// seem to do nothing whenever the panel happened to be open on Home.
///
/// **While setup holds the panel the key does nothing.** Setup replaces the
/// widget stack, so switching tabs under it showed nothing but a highlight, and
/// the second press read as "close" — and closing the panel during setup ends
/// setup. Step 3 teaches this very shortcut, so a person trying it twice was
/// thrown out of setup for good, before the permissions step (review SET-04).
public enum ClipboardHotkey {
    public enum Action: Equatable, Sendable {
        /// Open the panel, or switch it, to the clipboard tab.
        case open
        /// Close the panel.
        case close
        /// Leave the panel as it is.
        case nothing
    }

    public static func press(panelOpen: Bool, onClipboard: Bool, setupRunning: Bool) -> Action {
        if setupRunning { return .nothing }
        return panelOpen && onClipboard ? .close : .open
    }
}
