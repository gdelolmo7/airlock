import XCTest
import AirlockCore
@testable import AirlockApp

/// The General page's last rows: found by the words people use for leaving
/// and moving, and the load question says what changes and what stays.
@MainActor
final class MoveResetRemoveRowsTests: XCTestCase {
    func testSearchFindsTheRowsByTheObviousWord() {
        XCTAssertTrue(SettingsAnchor.search("uninstall").contains(.removeAirlock))
        XCTAssertTrue(SettingsAnchor.search("desinstalar").contains(.removeAirlock))
        XCTAssertTrue(SettingsAnchor.search("reset").contains(.resetSettings))
        XCTAssertTrue(SettingsAnchor.search("export").contains(.saveSettings))
        XCTAssertTrue(SettingsAnchor.search("import").contains(.loadSettings))
        XCTAssertTrue(SettingsAnchor.search("new mac").contains(.saveSettings))
        for anchor in [SettingsAnchor.saveSettings, .loadSettings, .resetSettings, .removeAirlock] {
            XCTAssertEqual(anchor.pane, .general)
        }
    }

    func testTheLoadQuestionSaysWhereTheFileCameFromAndWhatStays() {
        let withRules = SettingsLoad(file: SettingsFile(settings: [:], rules: "version: 1\n", appVersion: "1.7.0"))
        XCTAssertTrue(withRules.summary.contains("Airlock 1.7.0"))
        XCTAssertTrue(withRules.summary.contains("its rules replace yours"))
        XCTAssertTrue(withRules.summary.contains("Your licence"))

        let noRules = SettingsLoad(file: SettingsFile(settings: [:], rules: nil, appVersion: "1.7.0"))
        XCTAssertFalse(noRules.summary.contains("rules"))
    }

    /// A reset Mac starts like a new one: the switches the run-once seed
    /// writes for a new Mac are the ones reset writes too.
    func testResetWritesWhatANewMacStartsWith() {
        XCTAssertEqual(Set(AddOnSwitches.baseOnKeys),
                       [SystemStatsWidgetModel.enabledKey, DictationModel.enabledKey])
        for key in AddOnSwitches.baseOnKeys {
            XCTAssertEqual(AirlockPreferences.role(of: key), .setting, key)
        }
    }
}
