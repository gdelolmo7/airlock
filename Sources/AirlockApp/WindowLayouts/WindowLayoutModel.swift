import AirlockCore
import AppKit
import Carbon.HIToolbox
import Observation

/// Window layouts: the switch, the keyboard shortcuts, and putting a window
/// where it was asked to go.
///
/// One for the app (`shared`), because the drag watcher, the shortcuts and
/// Settings all mean the same switch, and none of them owns the others.
@MainActor
@Observable
final class WindowLayoutModel {
    static let shared = WindowLayoutModel()

    /// Named so the add-on list (`AddOnSwitches`) reads the same key this does.
    static let enabledKey = "windowLayouts.enabled"

    /// Everything off: no strip under the notch, no shortcuts.
    var isEnabled: Bool = Defaults.bool(WindowLayoutModel.enabledKey, default: true) {
        didSet {
            guard isEnabled != oldValue else { return }
            Defaults.set(isEnabled, WindowLayoutModel.enabledKey)
            applyShortcuts()
        }
    }

    /// Named so the add-ons seed (`AddOnSwitches.seedAtLaunch`) writes the
    /// key this reads.
    static let shortcutsKey = "windowLayouts.shortcuts"

    /// Off on a new Mac until the person turns the keys on, in setup's keys
    /// step or here (the owner's call, 2026-12-21, review WID-06): they are
    /// about seventeen ⌃⌥ chords taken from every app, the same ones other
    /// window tools use. The seed writes that off once, for a fresh install
    /// only, so an install from before keeps its keys: nothing stored still
    /// reads as on. A chord another app already holds fails to register and
    /// says so under its row (`shortcutErrors`).
    var shortcutsEnabled: Bool = Defaults.bool(WindowLayoutModel.shortcutsKey, default: true) {
        didSet {
            guard shortcutsEnabled != oldValue else { return }
            Defaults.set(shortcutsEnabled, WindowLayoutModel.shortcutsKey)
            applyShortcuts()
        }
    }

    /// The grid beside a window's green button (`WindowButtonHover`). On to
    /// begin with; off for anybody whose own window tool opens there.
    var greenButtonEnabled: Bool = Defaults.bool("windowLayouts.greenButton", default: true) {
        didSet {
            guard greenButtonEnabled != oldValue else { return }
            Defaults.set(greenButtonEnabled, "windowLayouts.greenButton")
        }
    }

    private(set) var shortcuts: [WindowLayoutAction: GlobalHotkey.Binding] = [:]
    /// Why a shortcut is not registered, by action — see `GlobalHotkey.lastError`.
    private(set) var shortcutErrors: [WindowLayoutAction: String] = [:]

    @ObservationIgnored private var registrations: [WindowLayoutAction: GlobalHotkey] = [:]

    /// Where each window was before Airlock first moved it, for "Put it
    /// back". Newest last, a handful kept: this is for the window you just
    /// tiled by mistake, not a history.
    @ObservationIgnored private var before: [(window: AXUIElement, frame: CGRect, placed: CGRect)] = []
    private static let remembered = 20

    private init() {
        for action in WindowLayoutAction.allCases {
            shortcuts[action] = Defaults.binding(action.defaultsKey, default: action.defaultShortcut)
        }
    }

    func start() {
        applyShortcuts()
    }

    func setShortcut(_ binding: GlobalHotkey.Binding, for action: WindowLayoutAction) {
        guard shortcuts[action] != binding else { return }
        shortcuts[action] = binding
        Defaults.setBinding(binding, action.defaultsKey)
        applyShortcuts()
    }

    /// Another layout already on this chord, said while the key is fresh.
    func conflict(_ binding: GlobalHotkey.Binding, for action: WindowLayoutAction) -> String? {
        guard let other = WindowLayoutAction.allCases.first(where: { $0 != action && shortcuts[$0] == binding })
        else { return nil }
        return String(localized: "\(binding.displayName) is already used for \(other.name).")
    }

    private func applyShortcuts() {
        registrations.values.forEach { $0.unregister() }
        shortcutErrors = [:]
        guard isEnabled, shortcutsEnabled else { return }
        for action in WindowLayoutAction.allCases {
            guard let binding = shortcuts[action] else { continue }
            let registration = registrations[action] ?? GlobalHotkey()
            registrations[action] = registration
            registration.register(binding) { [weak self] in self?.pressed(action) }
            if let error = registration.lastError { shortcutErrors[action] = error }
        }
    }

    // MARK: - Moving windows

    /// The run of presses of one shortcut, for telling a quick second press
    /// of an arrow from a new one.
    @ObservationIgnored private var presses = RepeatPress<WindowLayoutAction>()

    /// A keyboard shortcut. The first press of an arrow puts the window in
    /// that half; pressed again quickly, the same arrow sends it to the
    /// screen that way, in the same half — a left half stays a left half —
    /// and once more, one screen further. With no screen that way it stays
    /// where it is.
    ///
    /// Only the keys count presses: a menu row chosen twice is two choices.
    private func pressed(_ action: WindowLayoutAction) {
        // The repeat press moves a window without going through `perform`.
        guard isEnabled else { return }
        // Without Accessibility nothing can move, and the keys are still
        // Airlock's: said every time, or the shortcut reads as broken. The
        // one identifier keeps it to a single notification, never a pile.
        guard WindowMover.canMove else {
            Notifications.post(title: String(localized: "Airlock can't move windows yet"),
                               body: String(localized: "Window layouts need Accessibility. Click to allow it in Settings."),
                               identifier: Notifications.ID.windowLayoutsNeedAccess,
                               opens: SettingsAnchor.windowLayouts)
            return
        }
        let run = presses.press(action, at: ProcessInfo.processInfo.systemUptime)
        guard run > 1, case .layout(let layout) = action, let direction = layout.direction else {
            return perform(action)
        }
        guard let window = WindowMover.frontWindow(),
              let frame = WindowMover.frame(of: window),
              let screen = WindowMover.screen(of: frame) else { return say(.noWindow) }
        say(send(window, toward: direction, as: layout, from: screen))
    }

    /// A layout that did nothing says why (`WindowLayoutProblem`), as one
    /// Mac notification that the next one replaces. The keys and the menu
    /// only: a window dragged to the notch or placed from its green button
    /// is under the pointer, where staying put is seen.
    private func say(_ problem: WindowLayoutProblem?) {
        guard let problem else { return }
        Notifications.post(title: problem.title, body: problem.body,
                           identifier: Notifications.ID.windowLayoutDidNothing,
                           opens: SettingsAnchor.windowLayouts)
    }

    /// A shortcut or a menu row: the front window, on the screen it is on.
    func perform(_ action: WindowLayoutAction) {
        // Off means stopped, not hidden. The shortcuts and the menu rows are
        // already gone when the switch is off, but this is the one door every
        // way in shares, so a path that forgot to check cannot move a window
        // for someone who said no.
        guard isEnabled else { return }
        // Without Accessibility there is no window to find, and that has its
        // own words: the shortcut says them in `pressed`, the menu shows the
        // row that allows it.
        guard WindowMover.canMove else { return }
        if case .tileAll = action { return say(tileAll()) }
        guard let window = WindowMover.frontWindow() else { return say(.noWindow) }
        switch action {
        case .layout(let layout):
            guard let frame = WindowMover.frame(of: window),
                  let screen = WindowMover.screen(of: frame) else { return say(.noWindow) }
            say(apply(layout, to: window, on: screen))
        case .centre:
            guard let frame = WindowMover.frame(of: window),
                  let screen = WindowMover.screen(of: frame) else { return say(.noWindow) }
            say(centre(window, on: screen))
        case .restore:
            if !restore(window) { say(.nothingToPutBack) }
        case .tileAll:
            break
        }
    }

    /// `window` in `layout` on the display on the `direction` side of
    /// `screen`. Nothing that way, nothing moves. Returns why nothing moved,
    /// when that is worth saying.
    @discardableResult
    func send(_ window: AXUIElement, toward direction: ScreenDirection, as layout: WindowLayout,
              from screen: NSScreen) -> WindowLayoutProblem? {
        let screens = NSScreen.screens
        guard let index = ScreenNeighbour.index(toward: direction, of: screen.frame,
                                                among: screens.map(\.frame)) else {
            return WindowLayoutProblem.noScreen(displays: screens.count)
        }
        return apply(layout, to: window, on: screens[index])
    }

    /// The windows of the last "tile all", so "Put it back" on any of them
    /// puts them all back: a tiling done by mistake is undone in one go.
    @ObservationIgnored private var lastTiling: [AXUIElement] = []

    /// Every ordinary window showing on the front window's screen (the
    /// pointer's when no window is in front), sharing it with no gaps
    /// (`WindowTiling`). The window in front gets the first, biggest place;
    /// the rest follow front to back. Minimised and hidden windows stay
    /// where they are.
    /// Returns why nothing was arranged, when nothing was.
    @discardableResult
    func tileAll() -> WindowLayoutProblem? {
        guard WindowMover.canMove else { return nil }
        let front = WindowMover.frontWindow()
        let mouse = NSEvent.mouseLocation
        guard let screen = front.flatMap(WindowMover.frame(of:)).flatMap(WindowMover.screen(of:))
                ?? NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return .noWindowsToArrange }
        var windows = WindowMover.visibleWindows(on: screen)
        if let front, let index = windows.firstIndex(where: { CFEqual($0, front) }), index > 0 {
            windows.insert(windows.remove(at: index), at: 0)
        }
        guard !windows.isEmpty else { return .noWindowsToArrange }
        let visible = screen.visibleFrame
        for (window, target) in zip(windows, WindowTiling.frames(count: windows.count, in: visible)) {
            guard let current = WindowMover.frame(of: window),
                  let placed = WindowMover.move(window, to: target, within: visible) else { continue }
            remember(window, was: current, now: placed)
        }
        lastTiling = windows
        return nil
    }

    /// Puts `window` in `layout` on `screen`, keeping the menu bar and the
    /// Dock in view. Returns why it did not move, when it did not.
    @discardableResult
    func apply(_ layout: WindowLayout, to window: AXUIElement, on screen: NSScreen) -> WindowLayoutProblem? {
        let visible = screen.visibleFrame
        return place(window, at: { _ in layout.frame(in: visible) }, within: visible)
    }

    /// The middle of `screen`, at the size the window already is.
    @discardableResult
    func centre(_ window: AXUIElement, on screen: NSScreen) -> WindowLayoutProblem? {
        let visible = screen.visibleFrame
        return place(window, at: { WindowLayout.centred($0.size, in: visible) }, within: visible)
    }

    /// Move `window` to the frame `target` gives for where it is now, and
    /// remember where it was. A full-screen window is left alone.
    private func place(_ window: AXUIElement, at target: (CGRect) -> CGRect,
                       within visible: CGRect) -> WindowLayoutProblem? {
        guard !WindowMover.isFullScreen(window) else { return .fullScreen }
        guard let current = WindowMover.frame(of: window) else { return .wontMove }
        let wanted = target(current)
        let placed = WindowMover.move(window, to: wanted, within: visible)
        if let placed { remember(window, was: current, now: placed) }
        return WindowLayoutProblem.afterMove(from: current, to: wanted, endedAt: placed, within: visible)
    }

    /// Back to where it was before Airlock moved it. Nothing to go back to,
    /// nothing happens, and the answer is false.
    @discardableResult
    func restore(_ window: AXUIElement) -> Bool {
        if lastTiling.contains(where: { CFEqual($0, window) }) {
            let tiled = lastTiling
            lastTiling = []
            // The others only while they are still where tiling put them:
            // one moved by hand since stays where it was put.
            var any = false
            for other in tiled where CFEqual(other, window) || stillPlaced(other) {
                if restoreOne(other) { any = true }
            }
            return any
        }
        return restoreOne(window)
    }

    private func stillPlaced(_ window: AXUIElement) -> Bool {
        guard let entry = before.last(where: { CFEqual($0.window, window) }),
              let now = WindowMover.frame(of: window) else { return false }
        return Self.same(entry.placed, now)
    }

    @discardableResult
    private func restoreOne(_ window: AXUIElement) -> Bool {
        guard let index = before.lastIndex(where: { CFEqual($0.window, window) }) else { return false }
        let entry = before.remove(at: index)
        let visible = (WindowMover.screen(of: entry.frame) ?? NSScreen.main)?.visibleFrame ?? entry.frame
        WindowMover.move(window, to: entry.frame, within: visible)
        return true
    }

    /// The first move remembers where the window was. A second move keeps
    /// that first frame — "back" means back to how you had it, not to the
    /// left half you tried on the way — unless the window was moved by hand
    /// since, which makes where it is now the new "how you had it".
    private func remember(_ window: AXUIElement, was current: CGRect, now placed: CGRect) {
        var original = current
        if let index = before.lastIndex(where: { CFEqual($0.window, window) }) {
            let entry = before.remove(at: index)
            if Self.same(entry.placed, current) { original = entry.frame }
        }
        before.append((window, original, placed))
        if before.count > Self.remembered { before.removeFirst(before.count - Self.remembered) }
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2
            && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }
}

/// What a shortcut can do: a layout, every window on the screen at once,
/// the middle of the screen at the size the window is, or put the window
/// back.
enum WindowLayoutAction: Hashable, Identifiable, Sendable {
    case layout(WindowLayout)
    case tileAll
    case centre
    case restore

    static let allCases: [WindowLayoutAction] = WindowLayout.pickerOrder.map(Self.layout)
        + [.tileAll, .centre, .restore]

    var id: String { defaultsKey }

    var defaultsKey: String {
        switch self {
        case .layout(let layout): return "windowLayouts.shortcut.\(layout.rawValue)"
        case .tileAll: return "windowLayouts.shortcut.tileAll"
        case .centre: return "windowLayouts.shortcut.centre"
        case .restore: return "windowLayouts.shortcut.restore"
        }
    }

    var name: String {
        switch self {
        case .layout(let layout): return layout.name
        case .tileAll: return String(localized: "Tile all windows")
        case .centre: return String(localized: "Centre")
        case .restore: return String(localized: "Put it back")
        }
    }

    /// Control-Option and a key that looks like the place: the arrows for the
    /// halves, Return for all of it, C for the centre, Delete to undo, and the
    /// D-F-G row for the thirds with E and T above them for two thirds, and
    /// A for all the windows at once (free: ⌃⌥A is no other shortcut's).
    /// Pressing an arrow twice needs no key of its own.
    var defaultShortcut: GlobalHotkey.Binding {
        let key: Int
        switch self {
        case .layout(.leftHalf): key = kVK_LeftArrow
        case .layout(.rightHalf): key = kVK_RightArrow
        case .layout(.topHalf): key = kVK_UpArrow
        case .layout(.bottomHalf): key = kVK_DownArrow
        case .layout(.topLeftQuarter): key = kVK_ANSI_U
        case .layout(.topRightQuarter): key = kVK_ANSI_I
        case .layout(.bottomLeftQuarter): key = kVK_ANSI_J
        case .layout(.bottomRightQuarter): key = kVK_ANSI_K
        case .layout(.leftThird): key = kVK_ANSI_D
        case .layout(.centerThird): key = kVK_ANSI_F
        case .layout(.rightThird): key = kVK_ANSI_G
        case .layout(.leftTwoThirds): key = kVK_ANSI_E
        case .layout(.rightTwoThirds): key = kVK_ANSI_T
        case .layout(.fullScreen): key = kVK_Return
        case .tileAll: key = kVK_ANSI_A
        case .centre: key = kVK_ANSI_C
        case .restore: key = kVK_Delete
        }
        return GlobalHotkey.Binding(keyCode: UInt32(key), carbonModifiers: UInt32(controlKey | optionKey))
    }
}

extension WindowLayout {
    var name: String {
        switch self {
        case .leftHalf: return String(localized: "Left half")
        case .rightHalf: return String(localized: "Right half")
        case .topHalf: return String(localized: "Top half")
        case .bottomHalf: return String(localized: "Bottom half")
        case .topLeftQuarter: return String(localized: "Top left quarter")
        case .topRightQuarter: return String(localized: "Top right quarter")
        case .bottomLeftQuarter: return String(localized: "Bottom left quarter")
        case .bottomRightQuarter: return String(localized: "Bottom right quarter")
        case .leftThird: return String(localized: "Left third")
        case .centerThird: return String(localized: "Middle third")
        case .rightThird: return String(localized: "Right third")
        case .leftTwoThirds: return String(localized: "Left two thirds")
        case .rightTwoThirds: return String(localized: "Right two thirds")
        case .fullScreen: return String(localized: "Whole screen")
        }
    }
}
