import AppKit
import Synchronization
import AirlockCore

/// The Mac's display settings (System Settings › Accessibility › Display), as
/// Airlock reads them: Increase Contrast, Reduce Transparency, Differentiate
/// Without Colour, Reduce Motion, and the Mac's Text size.
///
/// Views read the first four from the SwiftUI environment
/// (`colorSchemeContrast`, `accessibilityReduceTransparency`,
/// `accessibilityDifferentiateWithoutColor`, `accessibilityReduceMotion`).
/// This is for the places that have no environment: `Theme`'s colours, which
/// are static values resolved by AppKit; the panel's ground, chosen by the
/// controller; and the desktop widgets' snapshots, written by the app.
///
/// **Why `Theme` reads `NSWorkspace` and not the appearance it is handed.**
/// Measured 2026-12-21: SwiftUI resolves a `Color(nsColor:)` against plain
/// Dark or Light Aqua even when the window is High Contrast Dark Aqua and the
/// environment says `.increased`. So the colour provider asks the Mac
/// directly. A change still redraws, because the environment's contrast
/// changes at the same moment and SwiftUI re-resolves every colour under it
/// (also measured).
enum DisplaySettings {
    /// The state gallery's stand-in for the Mac's Increase Contrast, so a
    /// picture looks the same on every Mac and "Increase Contrast on" can be
    /// drawn without touching System Settings. 0: none (the app), 1: off,
    /// 2: on.
    private static let galleryContrast = Atomic<Int>(0)

    /// Whether the Mac asks for more contrast. Safe from any thread: colour
    /// providers may run wherever AppKit draws.
    static var increaseContrast: Bool {
        switch galleryContrast.load(ordering: .relaxed) {
        case 1: false
        case 2: true
        default: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        }
    }

    /// Only the state gallery calls this, around one picture.
    @MainActor static func drawGallery<T>(increasedContrast: Bool, _ body: () -> T) -> T {
        let before = galleryContrast.load(ordering: .relaxed)
        galleryContrast.store(increasedContrast ? 2 : 1, ordering: .relaxed)
        defer { galleryContrast.store(before, ordering: .relaxed) }
        return body()
    }

    /// All four switches, read now.
    static func current() -> DisplayPreferences {
        let workspace = NSWorkspace.shared
        return DisplayPreferences(
            increaseContrast: increaseContrast,
            reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
            differentiateWithoutColor: workspace.accessibilityDisplayShouldDifferentiateWithoutColor,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion)
    }

    /// The Mac's Text size, as a multiplier (`SystemTextSize`). macOS writes
    /// it to the global domain, which every app's standard defaults read.
    static func systemTextMultiplier(_ defaults: UserDefaults = .standard) -> Double {
        SystemTextSize.multiplier(category: defaults.string(forKey: SystemTextSize.defaultsKey))
    }
}
