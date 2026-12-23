import AppKit
import SwiftUI
import XCTest
import AirlockCore
import AirlockTestSupport
@testable import AirlockApp

/// Airlock follows the Mac's display settings (review D5): the ground,
/// the greys and the text size.
@MainActor
final class DisplaySettingsTests: XCTestCase {

    override func tearDown() async throws {
        Theme.setTextScale(1)
    }

    // MARK: - Reduce Transparency and Increase Contrast take the glass away

    func testGlassIsDrawnAsChosenWithTheSettingsOff() {
        for surface in NotchSurface.allCases {
            XCTAssertEqual(surface.shown(under: .standard), surface)
        }
    }

    func testGlassBecomesBlackWhenTheMacAsksForASolidGround() {
        for display in [DisplayPreferences(reduceTransparency: true), DisplayPreferences(increaseContrast: true)] {
            XCTAssertEqual(NotchSurface.darkGlass.shown(under: display), .black)
            XCTAssertEqual(NotchSurface.lightGlass.shown(under: display), .black)
            XCTAssertEqual(NotchSurface.black.shown(under: display), .black)
        }
    }

    /// The choice is kept: the Mac's setting changes what is drawn, never
    /// what Settings says was chosen.
    func testTheChoiceIsKeptWhileTheGroundFallsBack() {
        let store = TestDefaults("com.airlock.test.display.surface")
        let model = NotchAppearanceModel(defaults: store.defaults)
        model.surface = .darkGlass
        model.display = DisplayPreferences(reduceTransparency: true)
        XCTAssertEqual(model.surface, .darkGlass)
        XCTAssertEqual(model.shownSurface, .black)
        model.display = .standard
        XCTAssertEqual(model.shownSurface, .darkGlass)
    }

    // MARK: - Increase Contrast lifts the faint greys

    private func resolved(_ color: Color, dark: Bool = true) -> NSColor {
        var out = NSColor.clear
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            out = NSColor(color).usingColorSpace(.sRGB) ?? .clear
        }
        return out
    }

    func testTertiaryTakesTheSecondaryGreyWithIncreaseContrast() {
        for dark in [true, false] {
            let standardSecondary = DisplaySettings.drawGallery(increasedContrast: false) {
                resolved(Theme.textSecondary, dark: dark)
            }
            let tertiary = DisplaySettings.drawGallery(increasedContrast: true) {
                resolved(Theme.textTertiary, dark: dark)
            }
            XCTAssertEqual(tertiary, standardSecondary, "dark: \(dark)")
        }
    }

    func testEdgesStepUpWithIncreaseContrast() {
        let standard = DisplaySettings.drawGallery(increasedContrast: false) { resolved(Theme.rowStroke) }
        let high = DisplaySettings.drawGallery(increasedContrast: true) { resolved(Theme.rowStroke) }
        XCTAssertGreaterThan(high.alphaComponent, standard.alphaComponent * 4)
    }

    /// The brand colours are the brand: they do not move.
    func testAccentsStayPut() {
        let standard = DisplaySettings.drawGallery(increasedContrast: false) { resolved(Theme.done) }
        let high = DisplaySettings.drawGallery(increasedContrast: true) { resolved(Theme.done) }
        XCTAssertEqual(standard, high)
    }

    // MARK: - Text follows the Mac's Text size

    func testTheMacsTextSizeReachesTheType() {
        let store = TestDefaults("com.airlock.test.display.text")
        let model = NotchAppearanceModel(defaults: store.defaults)
        model.systemTextScale = 1.2
        XCTAssertEqual(Theme.textScale, 1.2, accuracy: 0.001)
        XCTAssertEqual(Theme.chrome(10), .system(size: 12, weight: .regular, design: .default))
    }

    func testTheSliderIsAMultiplierOnTheMacsSize() {
        let store = TestDefaults("com.airlock.test.display.multiplier")
        let model = NotchAppearanceModel(defaults: store.defaults)
        model.systemTextScale = 1.1
        model.textScale = 1.2
        XCTAssertEqual(model.effectiveTextScale, 1.32, accuracy: 0.001)
        XCTAssertEqual(Theme.textScale, 1.32, accuracy: 0.001)
        XCTAssertFalse(model.textScaleIsHeldAtCeiling)
    }

    func testHeldAtTheCeilingAndSaysSo() {
        let store = TestDefaults("com.airlock.test.display.ceiling")
        let model = NotchAppearanceModel(defaults: store.defaults)
        model.systemTextScale = 2
        XCTAssertEqual(Theme.textScale, Theme.maxTextScale)
        XCTAssertTrue(model.textScaleIsHeldAtCeiling)
    }

    /// The slider's own value is what is stored, never the product: the
    /// Mac's size is the Mac's, and storing it would double it next launch.
    func testOnlyTheSlidersValueIsStored() {
        let store = TestDefaults("com.airlock.test.display.store")
        let model = NotchAppearanceModel(defaults: store.defaults)
        model.systemTextScale = 1.2
        model.textScale = 1.1
        XCTAssertEqual(store.defaults.double(forKey: "notch.textScale"), 1.1, accuracy: 0.001)
    }

    func testTheMacsSizeIsReadFromItsPreference() {
        let store = TestDefaults("com.airlock.test.display.category")
        store.defaults.set("UICTContentSizeCategoryXL", forKey: SystemTextSize.defaultsKey)
        XCTAssertEqual(DisplaySettings.systemTextMultiplier(store.defaults), 19.0 / 17, accuracy: 0.0001)
    }
}
