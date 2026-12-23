import XCTest
@testable import AirlockApp

/// Numbers and names written by the app follow the Mac's region (SET-20).
final class RegionFormattingTests: XCTestCase {
    /// A region with a decimal comma gets one: "7,5", not "7.5".
    func testMemoryUsesTheRegionsDecimalMark() {
        XCTAssertEqual(SystemStatsContent.memoryInUse(used: 7.5, total: 16, locale: Locale(identifier: "es_ES")),
                       "7,5 of 16 GB in use")
        XCTAssertEqual(SystemStatsContent.memoryInUse(used: 7.5, total: 16, locale: Locale(identifier: "en_GB")),
                       "7.5 of 16 GB in use")
    }

    /// The screenshot's name is a sentence in the app's language (English
    /// here, with no catalogue in the test bundle); the digits never change.
    @MainActor func testScreenshotNameIsASentenceWithFixedDigits() throws {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) = (2026, 8, 18, 16, 42, 10)
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: parts))
        XCTAssertEqual(SystemControlsModel.fileName(.screenshot, at: date), "Screenshot 2026-08-18 at 16.42.10")
        XCTAssertEqual(SystemControlsModel.fileName(.recording, at: date), "Recording 2026-08-18 at 16.42.10")
    }
}
