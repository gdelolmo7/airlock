import AirlockCore
import Carbon.HIToolbox
import Foundation

/// "Open Airlock": one shortcut that opens the panel where it was and gives
/// it the keyboard, from any app (review A11Y-02, WID-08). Before it, the
/// only key into the notch was the clipboard's, so somebody without a
/// pointer could not reach Home, the Shelf or the calendar at all.
///
/// **Off until switched on**, like keep awake's shortcut and for the same
/// reason as the owner's decision on the window keys (shortcuts are asked
/// for, not taken): a global shortcut takes its keys from every app on the
/// Mac. Three keys, ⌃⌥⌘N, the family keep awake's and dictation's own
/// optional keys already use, so switching it on takes nothing an app or
/// macOS uses by default.
///
/// A singleton like `WindowLayoutModel`: Settings and the notch both reach
/// it, and threading one more model through every window's initialiser
/// would be a dozen lines for a switch and a chord.
@MainActor
@Observable
final class OpenPanelHotkey {
    static let shared = OpenPanelHotkey()

    static let enabledKey = "panel.hotkeyEnabled"
    static let bindingKey = "panel.hotkey"
    static let defaultBinding = GlobalHotkey.Binding(
        keyCode: UInt32(kVK_ANSI_N), carbonModifiers: UInt32(cmdKey | optionKey | controlKey))

    var isEnabled: Bool = Defaults.bool(OpenPanelHotkey.enabledKey, default: false) {
        didSet {
            guard isEnabled != oldValue else { return }
            Defaults.set(isEnabled, Self.enabledKey)
            apply()
        }
    }

    var binding: GlobalHotkey.Binding = Defaults.binding(OpenPanelHotkey.bindingKey,
                                                        default: OpenPanelHotkey.defaultBinding) {
        didSet {
            guard binding != oldValue else { return }
            Defaults.setBinding(binding, Self.bindingKey)
            apply()
        }
    }

    /// Why the shortcut is not registered, for Settings — see `GlobalHotkey.lastError`.
    private(set) var error: String?

    /// Set by the notch, which is the one thing that can open itself.
    @ObservationIgnored var onPress: (() -> Void)? {
        didSet { apply() }
    }

    @ObservationIgnored private let registration = GlobalHotkey()

    private init() {}

    private func apply() {
        registration.unregister()
        error = nil
        // Nothing to call yet: registering now would swallow the keys for a
        // press that does nothing.
        guard isEnabled, onPress != nil else { return }
        registration.register(binding) { [weak self] in self?.onPress?() }
        error = registration.lastError
    }
}
