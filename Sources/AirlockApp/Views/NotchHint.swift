import SwiftUI
import AirlockCore

// MARK: - Hints in the notch (review WID-03)
//
// `.help` in the notch is a tooltip macOS does not show: the panel never
// makes Airlock the app in front, and a tooltip shows only in the app in
// front. Setting `allowsToolTipsWhenApplicationIsInactive` on the panel was
// the one-line alternative; it could not be checked from here (a picture has
// no pointer, and the finding was never confirmed on a real Mac), and if it
// half-worked the notch would show the system's tooltip on some days and
// nothing on others. So the notch draws its own words, inside the panel,
// where they always show: `notchHint` instead of `.help`, and
// `notchHintHost` once, on the panel. `NotchHintScanTests` keeps `.help` out
// of the panel's views.
//
// VoiceOver hears the same words as before: `.help` set the accessibility
// hint, and so does `notchHint`. Outside the panel (a view the Settings
// window or the live transcript draws too) there is no host, and the view
// falls back to `.help`, whose tooltip shows there.

extension View {
    /// What this control says when the pointer rests on it: drawn in the
    /// panel under it, and VoiceOver's hint. Replaces `.help` in the notch.
    func notchHint(_ key: LocalizedStringKey) -> some View {
        modifier(NotchHintModifier(text: Text(key)))
    }

    /// Drawn as written, like `Text(verbatim:)`: give a sentence
    /// `String(localized:)` where it is made. Empty says nothing.
    @_disfavoredOverload
    func notchHint<S: StringProtocol>(_ text: S) -> some View {
        modifier(NotchHintModifier(text: text.isEmpty ? nil : Text(text)))
    }

    /// Nil says nothing.
    func notchHint(_ text: Text?) -> some View {
        modifier(NotchHintModifier(text: text))
    }

    /// Draws the hints of everything inside it. Once, on the notch panel.
    /// `topInset` is the band beside the camera, where no hint goes.
    func notchHintHost(topInset: CGFloat = 0) -> some View {
        modifier(NotchHintHost(topInset: topInset))
    }

    /// The state gallery's: the hint drawn as if the pointer had rested here,
    /// through the same host and placement. A picture has no pointer.
    func notchHintShown(_ text: Text?) -> some View {
        anchorPreference(key: NotchHintKey.self, value: .bounds) { bounds in
            text.map { NotchHintRequest(text: $0, control: bounds) }
        }
    }
}

/// The one hint on screen: its words and the control they belong to.
struct NotchHintRequest {
    let text: Text
    let control: Anchor<CGRect>
}

struct NotchHintKey: PreferenceKey {
    static let defaultValue: NotchHintRequest? = nil
    static func reduce(value: inout NotchHintRequest?, nextValue: () -> NotchHintRequest?) {
        if let next = nextValue() { value = next }
    }
}

private struct NotchHintsDrawnKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside the notch panel, whose host draws the hints.
    var notchHintsDrawn: Bool {
        get { self[NotchHintsDrawnKey.self] }
        set { self[NotchHintsDrawnKey.self] = newValue }
    }
}

/// When the last hint went, so the next one along a row comes at once
/// (`HintTiming`). One for the whole panel: only one hint shows at a time.
@MainActor
private enum NotchHintClock {
    static var lastEnded: Date?
}

private struct NotchHintModifier: ViewModifier {
    let text: Text?
    @Environment(\.notchHintsDrawn) private var drawn
    @State private var resting = false
    @State private var wait: Task<Void, Never>?

    func body(content: Content) -> some View {
        // Branches on `drawn` only, which is fixed for a view's whole life;
        // a hint that comes and goes (`text` nil) never changes the view's
        // identity, so a text field under it keeps what was typed.
        if drawn {
            content
                .accessibilityHint(text ?? Text(verbatim: ""))
                .onHover { inside in inside ? arm() : end() }
                .onDisappear { end() }
                .onChange(of: text == nil) { _, gone in if gone { end() } }
                .anchorPreference(key: NotchHintKey.self, value: .bounds) { bounds in
                    guard resting, let text else { return nil }
                    return NotchHintRequest(text: text, control: bounds)
                }
        } else {
            content.help(text ?? Text(verbatim: ""))
        }
    }

    private func arm() {
        wait?.cancel()
        guard text != nil else { return }
        let delay = HintTiming.delay(sinceLastHintEnded: NotchHintClock.lastEnded.map { Date().timeIntervalSince($0) })
        wait = Task { @MainActor in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            resting = true
        }
    }

    private func end() {
        wait?.cancel()
        wait = nil
        if resting { NotchHintClock.lastEnded = Date() }
        resting = false
    }
}

private struct NotchHintHost: ViewModifier {
    let topInset: CGFloat

    func body(content: Content) -> some View {
        content
            .environment(\.notchHintsDrawn, true)
            .overlayPreferenceValue(NotchHintKey.self) { request in
                GeometryReader { proxy in
                    NotchHintLayout(control: request.map { proxy[$0.control] } ?? .zero,
                                    topInset: topInset) {
                        if let request {
                            NotchHintLabel(text: request.text)
                                .transition(.opacity)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .animation(MotionEffect.pointer, value: request.map { proxy[$0.control] })
                }
                // Words to read, never a target: the pointer stays on the
                // control under them.
                .allowsHitTesting(false)
            }
    }
}

/// Puts the label where `HintPlacement` says, at the size its words want.
private struct NotchHintLayout: Layout {
    let control: CGRect
    let topInset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let panel = CGRect(origin: .zero, size: bounds.size)
        let offered = ProposedViewSize(width: HintPlacement.widthOffered(in: panel), height: nil)
        for subview in subviews {
            let size = subview.sizeThatFits(offered)
            let frame = HintPlacement.frame(of: size, for: control, in: panel, topInset: topInset)
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(size))
        }
    }
}

/// The label: the drag hint's dark pill, as a rounded box so a long hint
/// can wrap. Dark in both appearances, like that one, so it reads over
/// black glass and light glass alike. Its type follows the text size.
struct NotchHintLabel: View {
    let text: Text

    var body: some View {
        text
            .font(Theme.chrome(11, .medium))
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.leading)
            .lineLimit(8)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(white: 0.17)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            // VoiceOver already has these words as the control's hint.
            .accessibilityHidden(true)
    }
}
