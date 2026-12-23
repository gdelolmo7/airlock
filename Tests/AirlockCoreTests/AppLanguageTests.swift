import XCTest
@testable import AirlockCore

final class AppLanguageTests: XCTestCase {
    func testAutomaticIsSpanishOnlyWhenTheMacIsInSpanish() {
        XCTAssertEqual(AppLanguage.automatic.resolved(macLanguages: ["es-ES", "en-US"]), "es")
        XCTAssertEqual(AppLanguage.automatic.resolved(macLanguages: ["es"]), "es")
        XCTAssertEqual(AppLanguage.automatic.resolved(macLanguages: ["es-419"]), "es")
        XCTAssertEqual(AppLanguage.automatic.resolved(macLanguages: ["en-US", "es-ES"]), "en")
    }

    /// macOS alone would pick Spanish here, the first language the bundle
    /// has. The rule is the Mac's first language or English.
    func testAnotherFirstLanguageIsEnglishEvenWithSpanishFurtherDown() {
        XCTAssertEqual(AppLanguage.automatic.resolved(macLanguages: ["fr-FR", "es-ES"]), "en")
        XCTAssertEqual(AppLanguage.automatic.resolved(macLanguages: []), "en")
    }

    /// There is no Catalan yet, and somebody whose Mac is in Catalan reads
    /// Spanish far more readily than English (the owner's call, 2026-12-20),
    /// whatever else is on their list.
    func testACatalanMacGetsSpanish() {
        for mac in [["ca"], ["ca-ES"], ["ca_ES"], ["CA-es"], ["ca-ES-valencia"], ["ca-AD", "en-GB"], ["ca-ES", "es-ES"]] {
            XCTAssertEqual(AppLanguage.automatic.resolved(macLanguages: mac), "es", "\(mac)")
        }
    }

    /// Only Catalan itself: languages whose codes merely start with the
    /// same letters stay English.
    func testOnlyCatalanIsReadAsCatalan() {
        for mac in [["cat"], ["car"], ["ckb-IQ"], ["en-CA"], ["fr-CA", "ca-ES"]] {
            XCTAssertEqual(AppLanguage.automatic.resolved(macLanguages: mac), "en", "\(mac)")
        }
    }

    func testEnglishPinnedOnACatalanMacStaysEnglish() {
        XCTAssertEqual(AppLanguage.english.resolved(macLanguages: ["ca-ES"]), "en")
    }

    func testAPinnedChoiceIgnoresTheMac() {
        XCTAssertEqual(AppLanguage.spanish.resolved(macLanguages: ["en-US"]), "es")
        XCTAssertEqual(AppLanguage.english.resolved(macLanguages: ["es-ES"]), "en")
    }

    func testAMissingOrUnknownSettingIsAutomatic() {
        XCTAssertEqual(AppLanguage(storedValue: nil), .automatic)
        XCTAssertEqual(AppLanguage(storedValue: "klingon"), .automatic)
        XCTAssertEqual(AppLanguage(storedValue: "spanish"), .spanish)
    }
}
