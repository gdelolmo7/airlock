import XCTest
@testable import AirlockCore

/// The Mac's display settings, decided: which ground, how big the text.
final class DisplayPreferencesTests: XCTestCase {

    // MARK: - Glass

    func testGlassStaysWithEveryDisplaySettingOff() {
        XCTAssertFalse(DisplayPreferences.standard.wantsSolidGround)
    }

    func testReduceTransparencyAsksForTheSolidGround() {
        XCTAssertTrue(DisplayPreferences(reduceTransparency: true).wantsSolidGround)
    }

    /// Text over a blurred desktop has no contrast anybody can promise.
    func testIncreaseContrastAsksForTheSolidGroundToo() {
        XCTAssertTrue(DisplayPreferences(increaseContrast: true).wantsSolidGround)
    }

    func testColourAndMotionLeaveTheGroundAlone() {
        XCTAssertFalse(DisplayPreferences(differentiateWithoutColor: true, reduceMotion: true).wantsSolidGround)
    }

    // MARK: - The Mac's text size

    func testDefaultAndMissingAreOne() {
        XCTAssertEqual(SystemTextSize.multiplier(category: nil), 1)
        XCTAssertEqual(SystemTextSize.multiplier(category: "UICTContentSizeCategoryL"), 1)
    }

    func testLargerCategoriesGrowLikeTheSystemTextStyles() {
        XCTAssertEqual(SystemTextSize.multiplier(category: "UICTContentSizeCategoryXL"), 19.0 / 17, accuracy: 0.0001)
        XCTAssertEqual(SystemTextSize.multiplier(category: "UICTContentSizeCategoryXXXL"), 23.0 / 17, accuracy: 0.0001)
        XCTAssertEqual(SystemTextSize.multiplier(category: "UICTContentSizeCategoryAccessibilityXXXL"),
                       53.0 / 17, accuracy: 0.0001)
    }

    func testUIKitSpellingIsReadToo() {
        XCTAssertEqual(SystemTextSize.multiplier(category: "UIContentSizeCategoryXXL"), 21.0 / 17, accuracy: 0.0001)
    }

    /// An unknown name must never shrink or blow up the panel.
    func testUnknownNamesAreOne() {
        XCTAssertEqual(SystemTextSize.multiplier(category: "DEFAULT"), 1)
        XCTAssertEqual(SystemTextSize.multiplier(category: ""), 1)
        XCTAssertEqual(SystemTextSize.multiplier(category: "UICTContentSizeCategoryHuge"), 1)
    }

    func testSmallerCategoriesAreReadAsSmaller() {
        XCTAssertLessThan(SystemTextSize.multiplier(category: "UICTContentSizeCategoryXS"), 1)
    }

    // MARK: - Airlock's slider on top

    func testTheSliderMultipliesTheMacsSize() {
        XCTAssertEqual(TextScaleRule.effective(own: 1.1, system: 19.0 / 17), 1.1 * 19 / 17, accuracy: 0.0001)
    }

    func testNothingBelowAirlocksOwnSizes() {
        XCTAssertEqual(TextScaleRule.effective(own: 1, system: 14.0 / 17), 1)
    }

    func testHeldAtTheCeilingTheLayoutWasCheckedAt() {
        XCTAssertEqual(TextScaleRule.effective(own: 1.4, system: 53.0 / 17), 1.4)
        XCTAssertTrue(TextScaleRule.isHeldAtCeiling(own: 1, system: 53.0 / 17))
        XCTAssertFalse(TextScaleRule.isHeldAtCeiling(own: 1.4, system: 1))
        XCTAssertFalse(TextScaleRule.isHeldAtCeiling(own: 1, system: 1))
    }

    func testNonsenseFallsBackToOne() {
        XCTAssertEqual(TextScaleRule.effective(own: .nan, system: 1), 1)
        XCTAssertEqual(TextScaleRule.effective(own: 1, system: .infinity), 1)
    }
}
