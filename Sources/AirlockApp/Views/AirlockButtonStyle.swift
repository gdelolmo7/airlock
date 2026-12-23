import SwiftUI

/// How a button answers the pointer (review MOT-01).
///
/// Until 2026-12-21 almost every button in the app was `.buttonStyle(.plain)`,
/// and the only sign of a hover was the pointing hand from `.clickable()`,
/// which on the notch rests on a private window-server switch that can fail
/// silently (`BackgroundCursor`). Approve looked the same hovered and not,
/// and a press gave nothing back before the card went.
///
/// So one style for the app: on hover the button brightens a little (or, for
/// a bare word or glyph, a faint pill appears behind it), and while pressed
/// it dips to 97% and 80% opacity. Both follow the pointer with
/// `MotionEffect.pointer`, which is kept under Reduce Motion because it is
/// feedback rather than decoration; under Reduce Motion the press is the
/// dim alone, without the shrink.
///
/// The numbers live here so the tests read what the screen draws.
enum ButtonFeedback {
    /// How small a pressed button gets.
    static let pressedScale: CGFloat = 0.97
    /// How faint a pressed button gets.
    static let pressedOpacity: Double = 0.8
    /// How much a filled button brightens on hover: about 6% of white.
    static let hoverBrightness: Double = 0.06
    /// The pill behind a bare word or glyph on hover, as a wash of white
    /// (black on light grounds), and its Increase Contrast value.
    static let hoverWash: CGFloat = 0.08
    static let hoverWashHigh: CGFloat = 0.18

    /// The size of the label. Reduce Motion keeps it still: the press is
    /// then said by the dim alone.
    static func scale(pressed: Bool, enabled: Bool = true, reduceMotion: Bool) -> CGFloat {
        guard pressed, enabled, !reduceMotion else { return 1 }
        return pressedScale
    }

    static func opacity(pressed: Bool, enabled: Bool = true) -> Double {
        pressed && enabled ? pressedOpacity : 1
    }

    static func brightness(hovered: Bool, enabled: Bool = true) -> Double {
        hovered && enabled ? hoverBrightness : 0
    }
}

/// The app's button style. `.buttonStyle(.airlock)` for a button with its own
/// fill; `.buttonStyle(.airlock(.pill))` for a bare word or glyph, which has
/// no fill to brighten.
///
/// Hover and press only: a disabled button shows neither, and draws its own
/// disabled look as it always did.
struct AirlockButtonStyle: ButtonStyle {
    enum Hover: Equatable {
        /// The label, fill and all, brightens. For buttons drawn with a fill.
        case brighten
        /// The label dims a touch. For a button filled in white (Approve,
        /// "Get Pro"), which cannot get brighter.
        case soften
        /// A faint capsule behind the label, reaching `inset` points past it
        /// on each side. For bare words ("Deny", "Always") and glyphs.
        case pill(inset: CGFloat = 0)
        /// The same, with rounded corners, for a square glyph.
        case rounded(radius: CGFloat, inset: CGFloat = 0)
    }

    var hover: Hover = .brighten

    func makeBody(configuration: Configuration) -> some View {
        AirlockButtonBody(configuration: configuration, hover: hover)
    }
}

extension ButtonStyle where Self == AirlockButtonStyle {
    static var airlock: AirlockButtonStyle { AirlockButtonStyle() }
    static func airlock(_ hover: AirlockButtonStyle.Hover) -> AirlockButtonStyle {
        AirlockButtonStyle(hover: hover)
    }
}

private struct AirlockButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let hover: AirlockButtonStyle.Hover
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .modifier(HoverLook(hover: hover, hovered: hovered && isEnabled))
            .scaleEffect(ButtonFeedback.scale(pressed: pressed, enabled: isEnabled, reduceMotion: reduceMotion))
            .opacity(ButtonFeedback.opacity(pressed: pressed, enabled: isEnabled))
            .animation(MotionEffect.pointer, value: pressed)
            .animation(MotionEffect.pointer, value: hovered)
            .onHover { hovered = $0 }
    }
}

/// What a hover adds, by kind. Shared with `hoverFeedback`, for the things
/// that are not a `Button` (a `Menu`'s chip).
private struct HoverLook: ViewModifier {
    let hover: AirlockButtonStyle.Hover
    let hovered: Bool

    private var wash: Color { Theme.wash(ButtonFeedback.hoverWash, high: ButtonFeedback.hoverWashHigh) }

    func body(content: Content) -> some View {
        switch hover {
        case .brighten:
            content.brightness(ButtonFeedback.brightness(hovered: hovered))
        case .soften:
            content.brightness(-ButtonFeedback.brightness(hovered: hovered))
        case let .pill(inset):
            content.background {
                Capsule().fill(wash).padding(.horizontal, -inset).opacity(hovered ? 1 : 0)
            }
        case let .rounded(radius, inset):
            content.background {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(wash)
                    .padding(-inset).opacity(hovered ? 1 : 0)
            }
        }
    }
}

private struct HoverFeedback: ViewModifier {
    let hover: AirlockButtonStyle.Hover
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .modifier(HoverLook(hover: hover, hovered: hovered && isEnabled))
            .animation(MotionEffect.pointer, value: hovered)
            .onHover { hovered = $0 }
    }
}

extension View {
    /// The button style's hover, for something clickable that is not a
    /// `Button`: a `Menu` drawn as a chip, whose press is the menu opening.
    func hoverFeedback(_ hover: AirlockButtonStyle.Hover = .brighten) -> some View {
        modifier(HoverFeedback(hover: hover))
    }
}
