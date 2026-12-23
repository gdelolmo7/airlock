import XCTest
import AirlockCore
@testable import AirlockApp

@MainActor
final class SettingsAnchorTests: XCTestCase {
    /// The card's own examples.
    func testTheCardsExamplesFindTheirSettings() {
        XCTAssertTrue(SettingsAnchor.search("sleep").contains(.keepAwakeScreen))
        XCTAssertTrue(SettingsAnchor.search("shortcut").contains(.clipboardShortcut))
        XCTAssertTrue(SettingsAnchor.search("shortcut").contains(.keepAwakeShortcut))
        XCTAssertEqual(SettingsAnchor.search("history").first, .clipboardHistory)
    }

    /// The call languages show on the Meeting notes page only while call notes are on,
    /// and search follows the page.
    func testCallLanguagesOnlyWhileCallNotesAreOn() {
        XCTAssertFalse(SettingsAnchor.search("calls", callNotesOn: false).contains(.callLanguages))
        XCTAssertEqual(SettingsAnchor.search("language on calls", callNotesOn: true).first,
                       .callLanguages)
        XCTAssertEqual(SettingsAnchor.callLanguages.pane, .callNotes)
    }

    /// The Meeting notes switch itself is there on or off: off, it is the
    /// only way back.
    func testTheCallNotesSwitchIsAlwaysThere() {
        XCTAssertEqual(SettingsAnchor.search("call notes", callNotesOn: false).first, .callNotes)
        XCTAssertEqual(SettingsAnchor.search("call notes", callNotesOn: true).first, .callNotes)
        XCTAssertEqual(SettingsAnchor.callNotes.pane, .callNotes)
    }

    /// The way to past calls shows beside the call languages, so it follows
    /// the same switch.
    func testPastCallsOnlyWhileCallNotesAreOn() {
        XCTAssertFalse(SettingsAnchor.search("past calls", callNotesOn: false).contains(.pastCalls))
        XCTAssertEqual(SettingsAnchor.search("past calls", callNotesOn: true).first, .pastCalls)
        XCTAssertEqual(SettingsAnchor.pastCalls.pane, .callNotes)
    }

    /// The words dictation and calls spell their way have a page of their
    /// own, found with call notes on or off.
    func testWordsToKnowAreOnTheWordsPage() {
        XCTAssertEqual(SettingsAnchor.search("words to know", callNotesOn: false).first, .knownWords)
        XCTAssertEqual(SettingsAnchor.search("words to know", callNotesOn: true).first, .knownWords)
        XCTAssertEqual(SettingsAnchor.search("spelling", callNotesOn: true).first, .knownWords)
        XCTAssertEqual(SettingsAnchor.knownWords.pane, .words)
    }

    /// "Write notes online" sits with the other call rows, and only while
    /// notes online are switched on by hand for a subscriber.
    func testNotesOnlineOnlyWhileCallNotesAndNotesOnlineAreOn() {
        XCTAssertFalse(SettingsAnchor.search("notes online", callNotesOn: true, notesOnlineOn: false)
            .contains(.notesOnline))
        XCTAssertFalse(SettingsAnchor.search("notes online", callNotesOn: false, notesOnlineOn: true)
            .contains(.notesOnline))
        XCTAssertEqual(SettingsAnchor.search("write notes online", callNotesOn: true,
                                             notesOnlineOn: true).first, .notesOnline)
        XCTAssertTrue(SettingsAnchor.search("gemini", callNotesOn: true, notesOnlineOn: true)
            .contains(.notesOnline))
        XCTAssertEqual(SettingsAnchor.notesOnline.pane, .callNotes)
    }

    /// Every row a search can return lands on a page the sidebar offers.
    func testEveryAnchorLandsOnASidebarPage() {
        for anchor in SettingsAnchor.allCases where anchor.isAvailable() {
            XCTAssertTrue(SettingsPane.sidebarCases.contains(anchor.pane), "\(anchor) → \(anchor.pane)")
        }
    }

    /// A row with no words to find it by is a row search cannot reach.
    func testEveryAnchorHasKeywords() {
        for anchor in SettingsAnchor.allCases {
            XCTAssertFalse(anchor.keywords.isEmpty, "\(anchor)")
        }
    }

    /// Someone typing in Spanish finds the same rows, whatever language the
    /// app is in (the tests see English titles), and an accent left off or
    /// added changes nothing. The language row alone carries its own.
    func testSpanishWordsFindTheirRows() {
        for anchor in SettingsAnchor.allCases where anchor != .appLanguage {
            XCTAssertFalse(anchor.spanishKeywords.isEmpty, "\(anchor)")
        }
        XCTAssertTrue(SettingsAnchor.search("portapapeles").contains(.clipboardHistory))
        XCTAssertTrue(SettingsAnchor.search("micrófono").contains(.microphoneInput))
        XCTAssertTrue(SettingsAnchor.search("microfono").contains(.microphoneInput))
        XCTAssertTrue(SettingsAnchor.search("suscripción").contains(.plans))
        XCTAssertTrue(SettingsAnchor.search("bateria").contains(.batteryPercentage))
        XCTAssertTrue(SettingsAnchor.search("transcripcion", callNotesOn: true).contains(.callNotes))
        XCTAssertTrue(SettingsAnchor.search("dictado").contains(.holdToDictate))
    }

    /// Every copy has a Plans page, Free included: it is where a key goes
    /// and where Plus and Pro are bought, and search leads to it by the words
    /// people use for either.
    func testEveryCopyHasAPlansPage() {
        XCTAssertTrue(SettingsPane.sidebarCases.contains(.license))
        XCTAssertEqual(SettingsPane.license.title, "Plans")
        XCTAssertTrue(SettingsAnchor.search("licence").contains(.licenceKey))
        XCTAssertEqual(SettingsAnchor.search("upgrade").first, .plans)
        XCTAssertEqual(SettingsAnchor.search("pro").first, .plans)
        XCTAssertTrue(SettingsAnchor.search("check my plan").contains(.checkPlan))
        XCTAssertEqual(SettingsPane.license.resolved, .license)
    }

    /// The words people actually type found nothing (SET-11): every row
    /// below had no anchor, so search could not see it.
    func testTheObviousWordFindsTheRow() {
        let expected: [(String, SettingsAnchor)] = [
            ("hover", .openOnHover), ("peek", .openOnHover),
            ("trackpad", .trackpadFeedback), ("haptic", .trackpadFeedback),
            ("version", .version), ("about", .version),
            ("help", .help), ("support", .help), ("contact", .help), ("email", .help),
            ("tap the key", .tapToLock),
            ("say punctuation", .sayPunctuation), ("scratch that", .scratchThat), ("saved texts", .savedTexts),
            ("past dictations", .pastDictations),
            ("disconnect", .agentConnections),
        ]
        for (query, anchor) in expected {
            XCTAssertEqual(SettingsAnchor.search(query, callNotesOn: false).first, anchor, query)
        }
    }

    /// Leaving, and money back, lead to the page where a subscription is
    /// changed or cancelled, and to the address that reaches a person.
    func testLeavingAndHelpWordsFindPlansAndHelp() {
        XCTAssertEqual(SettingsAnchor.search("cancel").first, .plans)
        XCTAssertTrue(SettingsAnchor.search("refund").contains(.plans))
        XCTAssertTrue(SettingsAnchor.search("refund").contains(.help))
        XCTAssertTrue(SettingsAnchor.search("uninstall").contains(.agentConnections))
        XCTAssertTrue(SettingsAnchor.search("uninstall").contains(.removeAirlock))
        XCTAssertTrue(SettingsAnchor.search("account").contains(.plans))
        XCTAssertTrue(SettingsAnchor.search("cancelar").contains(.plans))
        XCTAssertTrue(SettingsAnchor.search("ayuda").contains(.help))
    }

    /// The other misses from the review, each landing somewhere that
    /// answers it.
    func testOtherEverydayWordsLandSomewhere() {
        XCTAssertTrue(SettingsAnchor.search("full screen").contains(.displays))
        XCTAssertTrue(SettingsAnchor.search("menu bar", idleHideOn: false).contains(.displays))
        XCTAssertEqual(SettingsAnchor.search("dark mode").first, .surface)
        XCTAssertEqual(SettingsAnchor.search("theme").first, .surface)
        XCTAssertTrue(SettingsAnchor.search("delete").contains(.pastDictations))
        XCTAssertFalse(SettingsAnchor.search("quit").contains(.crashReports))
    }

    /// "Remember voices" sits under "Tell voices apart", with the other call
    /// rows, so it follows the call notes switch.
    func testRememberVoicesOnlyWhileCallNotesAreOn() {
        XCTAssertFalse(SettingsAnchor.search("remember voices", callNotesOn: false).contains(.rememberVoices))
        XCTAssertEqual(SettingsAnchor.search("remember voices", callNotesOn: true).first, .rememberVoices)
        XCTAssertEqual(SettingsAnchor.rememberVoices.pane, .callNotes)
    }

    /// "Only show the notch when something's happening" is drawn only over a
    /// stand-in for the camera housing, and search follows the page.
    func testIdleHideOnlyWhereGeneralDrawsIt() {
        XCTAssertFalse(SettingsAnchor.search("menu bar", idleHideOn: false).contains(.hidesWhenIdle))
        XCTAssertTrue(SettingsAnchor.search("menu bar", idleHideOn: true).contains(.hidesWhenIdle))
        XCTAssertEqual(SettingsAnchor.search("only show the notch", idleHideOn: true).first, .hidesWhenIdle)
    }

    /// A row search returns has to be on its page to scroll to: every case
    /// is worn by some view (`.settingsAnchor(.x)`). Three name a whole
    /// page, whose switch is its header, and land on its top.
    func testEveryAnchorIsWornByARow() throws {
        let wholePages: Set<SettingsAnchor> = [.addOns, .agentsSwitch, .callNotes]
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AirlockApp")
        var source = ""
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift", file.lastPathComponent != "SettingsAnchor.swift" else { continue }
            source += try String(contentsOf: file, encoding: .utf8)
        }
        for anchor in SettingsAnchor.allCases where !wholePages.contains(anchor) {
            XCTAssertTrue(source.contains("settingsAnchor(.\(anchor.rawValue))"), "\(anchor) is on no row")
        }
    }
}
