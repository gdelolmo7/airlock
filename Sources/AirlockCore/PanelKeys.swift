import Foundation

/// What the "Open Airlock" shortcut does to the panel.
///
/// One key in and out, like the clipboard's (`ClipboardHotkey`), with one
/// step between: a panel that is open but not holding the keyboard (it
/// peeked open under the pointer, or a click opened it and something else
/// took the keyboard back) is handed the keyboard rather than closed. The
/// person pressing the key wants to use the panel from the keyboard, and
/// closing it would make them press twice to get there.
///
/// **While setup holds the panel the key does nothing**, for the reason the
/// clipboard's gives: closing the panel during setup ends setup.
public enum PanelHotkey {
    public enum Action: Equatable, Sendable {
        /// Open the panel where it was, and give it the keyboard.
        case open
        /// It is open already: give it the keyboard.
        case takeKeyboard
        /// Close the panel.
        case close
        /// Leave the panel as it is.
        case nothing
    }

    public static func press(panelOpen: Bool, holdsKeyboard: Bool, setupRunning: Bool) -> Action {
        if setupRunning { return .nothing }
        guard panelOpen else { return .open }
        return holdsKeyboard ? .close : .takeKeyboard
    }
}

/// The keys the open panel answers while it holds the keyboard, whatever tab
/// it is on (review A11Y-02, WID-08).
///
/// Moving between tabs is ⌃Tab and ⌃⇧Tab, the Mac's own keys for tabs, with
/// ⇧⌘] and ⇧⌘[ beside them, and ⌃1 to ⌃9 to jump straight to one. Not ⌘1 to
/// ⌘9: Clipboard pastes with those and a request card answers with them, and
/// a key that means "switch tab" on one tab and "paste" on the next is a key
/// nobody can trust. Escape closes from any tab, except where the screen
/// already has its own Escape: the request card (it dismisses), Clipboard
/// (the first one empties the search) and a field with words in it.
///
/// On the Shelf the arrows move between files, Return opens the chosen one,
/// ⌘⌫ removes it and ⌘C copies it, as in the Finder.
///
/// Pure, so the rules can be pinned: the app turns an `NSEvent` into a `Key`
/// and an `Action` back into something done.
public enum PanelKeys {
    public enum Key: Equatable, Sendable {
        case nextTab
        case previousTab
        /// ⌃1 is the first tab in the strip, left to right.
        case tabNumber(Int)
        case escape
        case arrow(Direction)
        case returnKey
        /// ⌘⌫.
        case remove
        /// ⌘C.
        case copy
    }

    public enum Direction: Equatable, Sendable { case up, down, left, right }

    public enum Action: Equatable, Sendable {
        /// Not ours: the key goes on to whatever else would have had it.
        case pass
        /// Show the tab at this place in the strip.
        case selectTab(Int)
        case close
        /// Escape while arranging the tab: done arranging, panel stays open.
        case stopArranging
        case shelfMove(Direction)
        case shelfOpen
        case shelfRemove
        case shelfCopy
    }

    public struct Context: Equatable, Sendable {
        /// Tabs in the strip, left to right, and where the open one is.
        public var tabCount: Int
        public var selectedTab: Int
        /// Setup, a mode (dictating) or a card that replaces the tabs is on
        /// screen: the panel's own keys stand aside entirely.
        public var standsAside: Bool
        /// The screen answers Escape itself: the request card, Clipboard's
        /// two-step Escape, or a field with words in it.
        public var screenTakesEscape: Bool
        /// A text field has the cursor, so arrows, Return and ⌘C are its own.
        public var typing: Bool
        public var arranging: Bool
        /// On the Shelf, with at least one file on it.
        public var onShelfWithFiles: Bool
        /// A file on the shelf is chosen, for Return, ⌘⌫ and ⌘C.
        public var shelfHasSelection: Bool

        public init(tabCount: Int, selectedTab: Int, standsAside: Bool = false,
                    screenTakesEscape: Bool = false, typing: Bool = false, arranging: Bool = false,
                    onShelfWithFiles: Bool = false, shelfHasSelection: Bool = false) {
            self.tabCount = tabCount
            self.selectedTab = selectedTab
            self.standsAside = standsAside
            self.screenTakesEscape = screenTakesEscape
            self.typing = typing
            self.arranging = arranging
            self.onShelfWithFiles = onShelfWithFiles
            self.shelfHasSelection = shelfHasSelection
        }
    }

    public static func decide(_ key: Key, in context: Context) -> Action {
        if context.standsAside { return .pass }
        switch key {
        case .nextTab, .previousTab:
            guard context.tabCount > 1 else { return .pass }
            // Round, as tabs in a browser go: past the last is the first.
            let step = key == .nextTab ? 1 : -1
            let current = min(max(context.selectedTab, 0), context.tabCount - 1)
            return .selectTab((current + step + context.tabCount) % context.tabCount)
        case .tabNumber(let number):
            // A number past the last tab does nothing rather than landing
            // somewhere it does not name.
            guard number >= 1, number <= context.tabCount else { return .pass }
            return .selectTab(number - 1)
        case .escape:
            if context.screenTakesEscape { return .pass }
            return context.arranging ? .stopArranging : .close
        case .arrow(let direction):
            guard !context.typing, context.onShelfWithFiles else { return .pass }
            return .shelfMove(direction)
        case .returnKey:
            guard !context.typing, context.onShelfWithFiles, context.shelfHasSelection else { return .pass }
            return .shelfOpen
        case .remove:
            guard !context.typing, context.onShelfWithFiles, context.shelfHasSelection else { return .pass }
            return .shelfRemove
        case .copy:
            guard !context.typing, context.onShelfWithFiles, context.shelfHasSelection else { return .pass }
            return .shelfCopy
        }
    }
}

/// Moving through a grid of tiles with the arrow keys, as on the Finder
/// desktop: left and right step one, up and down a whole row, and nothing
/// wraps. From nothing chosen, any arrow lands on the first.
public enum GridCursor {
    public static func move(from current: Int?, count: Int, columns: Int,
                            _ direction: PanelKeys.Direction) -> Int? {
        guard count > 0 else { return nil }
        let columns = max(columns, 1)
        guard let current, current >= 0, current < count else { return 0 }
        switch direction {
        case .left: return max(current - 1, 0)
        case .right: return min(current + 1, count - 1)
        case .up: return current - columns >= 0 ? current - columns : current
        case .down:
            if current + columns < count { return current + columns }
            // A short last row: down from the row above it lands on the last
            // file rather than doing nothing, so every file can be reached.
            let lastRow = (count - 1) / columns
            return current / columns < lastRow ? count - 1 : current
        }
    }
}

/// Moving the selection of a list with the up and down arrows: Settings'
/// pages and the calls. One step, no wrap; from nothing chosen, down lands on
/// the first and up on the last.
public enum ListCursor {
    public static func step<ID: Equatable>(_ ids: [ID], from current: ID?, down: Bool) -> ID? {
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else {
            return down ? ids.first : ids.last
        }
        let next = down ? min(index + 1, ids.count - 1) : max(index - 1, 0)
        return ids[next]
    }
}
