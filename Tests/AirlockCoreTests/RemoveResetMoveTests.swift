import XCTest
import AirlockTestSupport
@testable import AirlockCore

/// Remove Airlock from this Mac, reset its settings, and move them to another
/// Mac. Everything here runs on a scratch folder standing in for the home
/// folder and a scratch preferences domain: nothing reads or writes the real
/// `~/.claude`, `~/.codex`, `~/.airlock` or Airlock's own preferences.
final class RemoveResetMoveTests: XCTestCase {
    private let scratch = TestScratch("rrm")
    private let prefs = TestDefaults("com.airlock.tests.remove-reset-move")

    override func tearDown() {
        scratch.remove()
        prefs.remove()
    }

    // MARK: - What Remove deletes and what it leaves

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testRemoveDeletesAirlocksFoldersAndLeavesThePersonsFiles() throws {
        let home = scratch.folder("home")
        let footprint = AirlockFootprint(home: home, bundleIdentifier: "com.airlock.app")
        let support = home.appendingPathComponent("Library/Application Support")

        let hook = home.appendingPathComponent(".airlock/bin/airlock-hook")
        let rules = home.appendingPathComponent(".airlock/policy.yaml")
        let clipboard = support.appendingPathComponent("Airlock/clipboard.json")
        let voices = support.appendingPathComponent("Airlock/Voices/voices.json")
        let oldDot = home.appendingPathComponent(".agentic-notch/policy.yaml")
        let oldSupport = support.appendingPathComponent("AgenticNotch/clipboard.json")
        let cache = home.appendingPathComponent("Library/Caches/com.airlock.app/CrashReports/x")
        // The person's: never touched.
        let shelfFile = home.appendingPathComponent("Airlock/tray/only-copy.pdf")
        let callNotes = home.appendingPathComponent("Airlock/Meetings/2026-12-01/notes.md")
        let oldWorkspace = home.appendingPathComponent("agentic-notch/tray/old.png")
        let claudeSettings = home.appendingPathComponent(".claude/settings.json")
        let codexConfig = home.appendingPathComponent(".codex/config.toml")
        let someoneElse = support.appendingPathComponent("SomeOtherApp/data.json")
        for url in [hook, rules, clipboard, voices, oldDot, oldSupport, cache,
                    shelfFile, callNotes, oldWorkspace, claudeSettings, codexConfig, someoneElse] {
            try write("x", to: url)
        }

        let result = footprint.deleteOwnFolders()

        XCTAssertTrue(result.failed.isEmpty, "\(result.failed)")
        for gone in [hook, rules, clipboard, voices, oldDot, oldSupport, cache] {
            XCTAssertFalse(exists(gone), "\(gone.path) should be removed")
        }
        for kept in [shelfFile, callNotes, oldWorkspace, claudeSettings, codexConfig, someoneElse] {
            XCTAssertTrue(exists(kept), "\(kept.path) must stay")
        }
    }

    func testEveryFolderRemoveNamesIsInsideHomeAndOutsideThePersonsFolders() {
        let footprint = AirlockFootprint(home: URL(fileURLWithPath: "/Users/someone"))
        for folder in footprint.ownFolders {
            XCTAssertTrue(footprint.isSafeToDelete(folder), folder.path)
        }
        XCTAssertTrue(footprint.keptFolders.map(\.path).contains("/Users/someone/Airlock"))
    }

    func testTheGuardRefusesHomeThePersonsFoldersAndAnythingOutside() {
        let footprint = AirlockFootprint(home: URL(fileURLWithPath: "/Users/someone"))
        for path in ["/Users/someone", "/Users/someone/", "/Users/someone/Airlock",
                     "/Users/someone/Airlock/Meetings", "/Users/someone/agentic-notch",
                     "/Users/other/.airlock", "/Applications", "/Users/someoneelse/.airlock",
                     "/Users/someone/.airlock/../Airlock"] {
            XCTAssertFalse(footprint.isSafeToDelete(URL(fileURLWithPath: path)), path)
        }
    }

    func testALinkIsRemovedAsALinkAndWhatItPointsAtStays() throws {
        let home = scratch.folder("home")
        let elsewhere = scratch.file("dotfiles/airlock")
        try write("rules", to: elsewhere.appendingPathComponent("policy.yaml"))
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".airlock"),
                                                   withDestinationURL: elsewhere)

        let result = AirlockFootprint(home: home).deleteOwnFolders()

        XCTAssertEqual(result.deleted.map(\.lastPathComponent), [".airlock"])
        XCTAssertTrue(exists(elsewhere.appendingPathComponent("policy.yaml")))
    }

    // MARK: - Disconnecting the agents

    func testDisconnectGivesClaudesSettingsBackByteForByteStatusLineIncluded() throws {
        let settings = scratch.file("claude/settings.json")
        let original = """
        {
          "model": "opus",
          "statusLine": { "type": "command", "command": "~/my-status.sh" },
          "hooks": {
            "Stop": [ { "hooks": [ { "type": "command", "command": "say done" } ] } ]
          }
        }

        """
        try write(original, to: settings)
        let claude = ClaudeHookInstaller(configURL: settings)
        try claude.install(hookBinaryPath: "/x/airlock-hook")
        try ClaudeStatusLineInstaller(configURL: settings).install(bridgeBinaryPath: "/x/airlock-hook")
        XCTAssertNotEqual(try String(contentsOf: settings, encoding: .utf8), original)

        let outcomes = AgentDisconnect.run([(.claudeCode, claude)])

        XCTAssertNil(AgentDisconnect.firstFailure(outcomes))
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), original)
    }

    func testDisconnectTakesCodexsBlockOutAndKeepsTheRest() throws {
        let config = scratch.file("codex/config.toml")
        let original = "model = \"o3\"\n"
        try write(original, to: config)
        let codex = CodexHookInstaller(configURL: config)
        try codex.install(hookBinaryPath: "/x/airlock-hook")

        XCTAssertNil(AgentDisconnect.firstFailure(AgentDisconnect.run([(.codex, codex)])))
        XCTAssertEqual(codex.status(), .notInstalled)
        XCTAssertTrue(try String(contentsOf: config, encoding: .utf8).contains("model = \"o3\""))
    }

    func testAnAgentAirlockNeverWroteToIsLeftAloneAndIsNoReasonToStop() throws {
        let missing = CodexHookInstaller(configURL: scratch.file("nowhere/config.toml"))
        let broken = scratch.file("broken/settings.json")
        try write("{ not json", to: broken)
        let unreadable = FailingInstaller(status: .notInstalled)

        let outcomes = AgentDisconnect.run([(.codex, missing), (.claudeCode, ClaudeHookInstaller(configURL: broken)),
                                            (.cursor, unreadable)])

        XCTAssertNil(AgentDisconnect.firstFailure(outcomes))
        XCTAssertFalse(exists(scratch.file("nowhere/config.toml")), "nothing is created")
        XCTAssertEqual(try String(contentsOf: broken, encoding: .utf8), "{ not json")
    }

    func testAnAgentStillConnectedStopsTheRemovalAndSaysWhich() {
        let outcomes = AgentDisconnect.run([(.codex, FailingInstaller(status: .notInstalled)),
                                            (.claudeCode, FailingInstaller(status: .installed))])
        XCTAssertEqual(AgentDisconnect.firstFailure(outcomes)?.agent, .claudeCode)
    }

    // MARK: - What a settings file carries

    func testTheLicenceAndPrivateThingsNeverLeaveThisMac() {
        for key in ["license.token", "license.trialStarted", "license.hasSubscribedBefore",
                    "usage.install", "usage.enabled", "crashReports.enabled", "identity.migratedFromLegacyDomain",
                    "quickPrompt.recentFolders", "quickPrompt.folder", "policy.scopeRoot",
                    "policy.declinedSuggestions", "meetings.wordAnswers", "widget.calendar.selected",
                    "dictation.inputDevice", "call.inProgress", "meetings.listening",
                    "meetings.cloudNotes.usedMonth", "onboarding.completed", "upgradeReminders",
                    "NSWindow Frame Main", "SomethingAddedNextYear", "clipboard.history"] {
            XCTAssertFalse(AirlockPreferences.isCarried(key), key)
        }
    }

    func testSwitchesShortcutsAndWordsAreCarried() {
        for key in ["app.language", "notch.surface", "clipboard.ignoredApps", "clipboard.hotkey",
                    "dictation.holdKey", "meetings.cloudNotes.online", "widget.order",
                    "widget.arrangement.homeRowsLayout.2026-12-17", "windowLayouts.shortcut.centre",
                    "SUEnableAutomaticChecks"] {
            XCTAssertEqual(AirlockPreferences.role(of: key), .setting, key)
        }
        for key in ["words.replacements", "words.savedTexts", "meetings.knownWords"] {
            XCTAssertEqual(AirlockPreferences.role(of: key), .yours, key)
        }
    }

    func testAFileRoundTripsShortcutsListsAndRules() throws {
        let hotkey = Data("{\"key\":8,\"modifiers\":3}".utf8)
        let rules = "version: 1\nallow:\n  # mine\n  - Bash(git status)\ndeny:\n  - Bash(*prod*)\n"
        let file = SettingsFile(settings: ["clipboard.hotkey": hotkey, "notch.textScale": 1.2,
                                           "clipboard.ignoredApps": ["com.agilebits.onepassword7"],
                                           "words.replacements": ["teh": "the"],
                                           "license.token": "SECRET", "quickPrompt.recentFolders": ["/Users/x/p"]],
                                rules: rules, appVersion: "1.7.0")

        let data = try file.encoded()
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("SECRET"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("/Users/x/p"))

        let back = try SettingsFile.decode(data)
        XCTAssertEqual(back.settings["clipboard.hotkey"] as? Data, hotkey)
        XCTAssertEqual(back.settings["notch.textScale"] as? Double, 1.2)
        XCTAssertEqual(back.settings["clipboard.ignoredApps"] as? [String], ["com.agilebits.onepassword7"])
        XCTAssertEqual(back.settings["words.replacements"] as? [String: String], ["teh": "the"])
        XCTAssertNil(back.settings["license.token"])
        XCTAssertEqual(back.rules, rules)
        XCTAssertEqual(back.appVersion, "1.7.0")
    }

    func testAHandEditedFileCannotBringALicenceOrAnythingElseIn() throws {
        let root: [String: Any] = ["format": SettingsFile.format, "version": 1,
                                   "settings": ["license.token": "STOLEN", "usage.install": "abc",
                                                "notch.surface": "black"]]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        let file = try SettingsFile.decode(data)
        XCTAssertEqual(Set(file.settings.keys), ["notch.surface"])
    }

    func testFilesAirlockCantTrustAreRefusedBeforeAnythingChanges() throws {
        XCTAssertThrowsError(try SettingsFile.decode(Data("hello".utf8))) {
            XCTAssertEqual($0 as? SettingsFile.ReadError, .notASettingsFile)
        }
        let other = try PropertyListSerialization.data(fromPropertyList: ["settings": [:]], format: .xml, options: 0)
        XCTAssertThrowsError(try SettingsFile.decode(other)) {
            XCTAssertEqual($0 as? SettingsFile.ReadError, .notASettingsFile)
        }
        let newer = try PropertyListSerialization.data(
            fromPropertyList: ["format": SettingsFile.format, "version": 99, "settings": [:]], format: .xml, options: 0)
        XCTAssertThrowsError(try SettingsFile.decode(newer)) {
            XCTAssertEqual($0 as? SettingsFile.ReadError, .newerVersion)
        }
        let badRules = try PropertyListSerialization.data(
            fromPropertyList: ["format": SettingsFile.format, "version": 1, "settings": [:], "rules": "\tallow:"],
            format: .xml, options: 0)
        XCTAssertThrowsError(try SettingsFile.decode(badRules)) {
            guard case .rulesDoNotParse = $0 as? SettingsFile.ReadError else { return XCTFail("\($0)") }
        }
    }

    // MARK: - Loading a file

    func testLoadingMakesTheSettingsMatchTheOtherMacAndLeavesThisMacAlone() throws {
        let defaults = prefs.defaults
        defaults.set(true, forKey: "feel.trackpadTicks")          // set here, default there
        defaults.set("glass", forKey: "notch.surface")
        defaults.set("TOKEN", forKey: "license.token")
        defaults.set(true, forKey: "onboarding.completed")
        defaults.set(["mine": "kept"], forKey: "words.replacements")
        let file = SettingsFile(settings: ["notch.surface": "black", "license.token": "OTHER"],
                                rules: nil, appVersion: "1.7.0")

        file.apply(to: defaults, domain: prefs.name)

        XCTAssertNil(defaults.object(forKey: "feel.trackpadTicks"))
        XCTAssertEqual(defaults.string(forKey: "notch.surface"), "black")
        XCTAssertEqual(defaults.string(forKey: "license.token"), "TOKEN")
        XCTAssertTrue(defaults.bool(forKey: "onboarding.completed"))
        XCTAssertEqual(defaults.dictionary(forKey: "words.replacements") as? [String: String], ["mine": "kept"],
                       "words the file doesn't carry stay")
    }

    // MARK: - Reset

    func testResetPutsSwitchesBackAndKeepsTheLicenceWordsAndPrivacyAnswers() {
        let defaults = prefs.defaults
        let gone = ["notch.surface": "black", "feel.sounds": "off", "widget.order": "x",
                    "NSWindow Frame Main": "0 0 10 10", "addOns.seededLater": "x"]
        let kept: [String: Any] = ["license.token": "TOKEN", "license.trialStarted": 1.0,
                                   "usage.enabled": false, "usage.asked": true, "crashReports.enabled": false,
                                   "identity.migratedFromLegacyDomain": true, "onboarding.completed": true,
                                   "words.savedTexts": ["sig"], "meetings.knownWords": ["Airlock"],
                                   "addOns.seeded": true, "whatsNew.lastSeenVersion": "1.7.0"]
        for (key, value) in gone { defaults.set(value, forKey: key) }
        for (key, value) in kept { defaults.set(value, forKey: key) }

        let taken = AirlockPreferences.reset(defaults, domain: prefs.name)

        XCTAssertEqual(Set(taken), Set(gone.keys))
        for key in gone.keys { XCTAssertNil(defaults.object(forKey: key), key) }
        for key in kept.keys { XCTAssertNotNil(defaults.object(forKey: key), key) }
    }

    // MARK: - Rules

    func testLoadedRulesReplaceTheFileAndTheOldOneIsKeptBesideIt() throws {
        let store = PolicyStore(globalFileURL: scratch.file("airlock/policy.yaml"))
        let mine = "version: 1\nallow:\n  - Read\n"
        let theirs = "version: 1\ndeny:\n  - Bash(*prod*)\n"
        try write(mine, to: store.globalFileURL)

        try store.replaceGlobalRules(with: theirs)

        XCTAssertEqual(store.globalRulesText(), theirs)
        XCTAssertEqual(try String(contentsOf: store.globalFileURL.appendingPathExtension("before-import"),
                                  encoding: .utf8), mine)
    }

    func testRulesThatDontParseAreRefusedAndTheFileIsUntouched() throws {
        let store = PolicyStore(globalFileURL: scratch.file("airlock/policy.yaml"))
        let mine = "version: 1\nallow:\n  - Read\n"
        try write(mine, to: store.globalFileURL)

        XCTAssertThrowsError(try store.replaceGlobalRules(with: "\tallow:"))
        XCTAssertEqual(store.globalRulesText(), mine)
    }
}

/// An installer whose file can't be changed, for the stop-or-carry-on rule.
private struct FailingInstaller: HookInstaller {
    let state: HookInstallStatus
    init(status: HookInstallStatus) { state = status }
    var configPath: String { "/nowhere" }
    func install(hookBinaryPath: String) throws { throw CocoaError(.fileWriteNoPermission) }
    func status() -> HookInstallStatus { state }
    func uninstall() throws { throw CocoaError(.fileWriteNoPermission) }
}
