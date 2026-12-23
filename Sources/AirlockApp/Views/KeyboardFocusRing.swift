import AppKit
import SwiftUI

/// Whether the last thing the person did in Airlock was a key or a click.
///
/// A list that takes keyboard focus (Settings' pages, the calls, a line of
/// notes) is also clicked, and a click on a focusable view focuses it. The
/// system's ring would then sit around the whole sidebar after every click,
/// which reads as something gone wrong. So the ring is drawn here, and only
/// while the keyboard is what is moving around: the way Finder and Safari
/// show it, without asking the person to turn on macOS "Keyboard navigation".
@MainActor
@Observable
final class KeyboardUse {
    static let shared = KeyboardUse()

    private(set) var lastWasKeyboard = false
    @ObservationIgnored private var monitor: Any?

    private init() {}

    /// Started by the first ring drawn; one monitor for the app's lifetime.
    func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            let typed = event.type == .keyDown
            MainActor.assumeIsolated {
                let use = KeyboardUse.shared
                if use.lastWasKeyboard != typed { use.lastWasKeyboard = typed }
            }
            return event
        }
    }
}

extension View {
    /// The focus ring for a view that takes keyboard focus on its own: the
    /// system's is turned off and this one is drawn while `focused` and the
    /// keyboard is in use. Accent blue, as the system's is.
    func keyboardFocusRing(_ focused: Bool, cornerRadius: CGFloat = 8, inset: CGFloat = 0) -> some View {
        modifier(KeyboardFocusRing(focused: focused, cornerRadius: cornerRadius, inset: inset))
    }
}

private struct KeyboardFocusRing: ViewModifier {
    let focused: Bool
    let cornerRadius: CGFloat
    let inset: CGFloat

    func body(content: Content) -> some View {
        content
            .focusEffectDisabled()
            .overlay {
                if focused && KeyboardUse.shared.lastWasKeyboard {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                        .padding(-inset)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { KeyboardUse.shared.watch() }
    }
}

extension View {
    /// A tap target drawn as a shape rather than a `Button` (a calendar day,
    /// an event, an agent's line, the cover of what is playing), made
    /// reachable by Tab, with Return or Space doing what the click does
    /// (review A11Y-02). Without macOS "Keyboard navigation" a button is
    /// never a Tab stop, and these were not even buttons: they had a
    /// VoiceOver action and no key at all.
    func keyPressable(cornerRadius: CGFloat = 8, inset: CGFloat = 2, perform action: @escaping () -> Void) -> some View {
        modifier(KeyPressable(cornerRadius: cornerRadius, inset: inset, action: action))
    }
}

private struct KeyPressable: ViewModifier {
    let cornerRadius: CGFloat
    let inset: CGFloat
    let action: () -> Void
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .keyboardFocusRing(focused, cornerRadius: cornerRadius, inset: inset)
            .onKeyPress(keys: [.return, .space]) { _ in
                action()
                return .handled
            }
    }
}
