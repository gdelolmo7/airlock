import Foundation

/// What the Mac's System Settings › Accessibility › Display ask of Airlock's
/// drawing, read once in the app (`DisplaySettings`) and decided here, pure,
/// so each rule can be asserted without a window.
///
/// Until review D5 (2026-12-21) Airlock read Reduce Motion and nothing else:
/// Increase Contrast, Reduce Transparency, Differentiate Without Colour and
/// the Mac's own Text size changed nothing it drew.
public struct DisplayPreferences: Equatable, Sendable {
    public var increaseContrast: Bool
    public var reduceTransparency: Bool
    public var differentiateWithoutColor: Bool
    public var reduceMotion: Bool

    public init(increaseContrast: Bool = false, reduceTransparency: Bool = false,
                differentiateWithoutColor: Bool = false, reduceMotion: Bool = false) {
        self.increaseContrast = increaseContrast
        self.reduceTransparency = reduceTransparency
        self.differentiateWithoutColor = differentiateWithoutColor
        self.reduceMotion = reduceMotion
    }

    public static let standard = DisplayPreferences()

    /// The two glass grounds (the panel's and the desktop widgets') fall back
    /// to the solid one. Reduce Transparency asks for exactly that; Increase
    /// Contrast too, because text over a blurred desktop has no contrast
    /// anyone can promise: it depends on the wallpaper.
    public var wantsSolidGround: Bool { reduceTransparency || increaseContrast }
}

/// The Mac's own Text size (System Settings › Accessibility › Display › Text
/// size), as a multiplier on Airlock's sizes.
///
/// macOS writes the global choice as a content size category name under
/// `UIPreferredContentSizeCategoryName` and posts
/// `ApplePreferredContentSizeCategoryChangedNotification`; it is the same
/// value SwiftUI's text styles follow. The names are CoreText's. Each step is
/// the body size of that category over the default's (17 points at Large),
/// which is how the system's own text styles grow.
public enum SystemTextSize {
    /// The preference macOS writes the global Text size to.
    public static let defaultsKey = "UIPreferredContentSizeCategoryName"
    /// Posted (distributed) when it changes.
    public static let changeNotification = "ApplePreferredContentSizeCategoryChangedNotification"

    private static let bodySizes: [String: Double] = [
        "XS": 14, "S": 15, "M": 16, "L": 17, "XL": 19, "XXL": 21, "XXXL": 23,
        "AccessibilityM": 28, "AccessibilityL": 33, "AccessibilityXL": 40,
        "AccessibilityXXL": 47, "AccessibilityXXXL": 53,
    ]

    /// 1 for the default, a missing value or anything unrecognised: an unknown
    /// name must never shrink or blow up the panel.
    public static func multiplier(category: String?) -> Double {
        guard let category else { return 1 }
        let prefixes = ["UICTContentSizeCategory", "UIContentSizeCategory"]
        var short = category
        for prefix in prefixes where short.hasPrefix(prefix) {
            short = String(short.dropFirst(prefix.count))
        }
        guard let size = bodySizes[short] else { return 1 }
        return size / 17
    }
}

/// How big Airlock's text is drawn: the Mac's Text size times Airlock's own
/// slider (Settings › Notch › Text size), held to the range the layout was
/// checked at.
///
/// The owner's call (review decision 11, 2026-12-20): text follows the Mac's
/// setting. Airlock's slider stays, as a nudge on top of it.
public enum TextScaleRule {
    /// 1.0 to 1.4. Not smaller than Airlock's own sizes, which already sit at
    /// the macOS 10 pt floor in places; not larger than 1.4, where frames that
    /// do not scale (artwork, calendar cells) start to clip. See
    /// `Theme.maxTextScale` in the app.
    public static let range: ClosedRange<Double> = 1.0...1.4

    public static func effective(own: Double, system: Double) -> Double {
        let product = own * system
        guard product.isFinite else { return range.lowerBound }
        return min(max(product, range.lowerBound), range.upperBound)
    }

    /// Whether the Mac's setting asks for more than Airlock can show, so
    /// Settings can say so beside the slider instead of in a note further
    /// down the page.
    public static func isHeldAtCeiling(own: Double, system: Double) -> Bool {
        own * system > range.upperBound + 0.0001
    }
}
