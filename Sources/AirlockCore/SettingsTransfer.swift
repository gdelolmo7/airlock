import Foundation

/// What each of Airlock's preferences is, for the three things that touch
/// them all at once: saving settings to a file for another Mac, loading that
/// file, and putting every setting back to how Airlock came.
///
/// **An allow-list, on purpose.** Only a key named here as a setting or as
/// something of yours ever leaves this Mac. A key added later is not carried
/// until somebody decides it should be, because the cost of forgetting one is
/// a switch to flip again on the new Mac, and the cost of carrying the wrong
/// one is a licence key or a list of somebody's folders in a file they may
/// email to themselves.
///
/// Never in the file, whatever is added here: the licence (`license.*`), the
/// clipboard, calls, recordings, dictation history and the voices Airlock
/// learned. Those are files of their own, never preferences, and the licence
/// is refused by name (`neverCarriedPrefixes`) so a hand-edited file cannot
/// smuggle one in either.
public enum PreferenceRole: Equatable, Sendable {
    /// A switch, a choice or a shortcut. Carried to another Mac; put back
    /// to how it came by a reset.
    case setting
    /// Something the person wrote: words to know, replacements, saved
    /// texts. Carried to another Mac, and kept by a reset, which is about
    /// switches and not about their writing.
    case yours
    /// About this Mac or this copy: the licence, the privacy answers,
    /// setup being done, folders and devices that only exist here. Never
    /// carried, and kept by a reset.
    case thisMac
}

public enum AirlockPreferences {
    /// Every switch, choice and shortcut that means the same on any Mac.
    static let settingKeys: Set<String> = [
        // General and the notch
        "app.language", "feel.sounds", "feel.trackpadTicks", "settings.showAdvanced",
        "notch.centreTightening", "notch.followsMainDisplay", "notch.hidesIdleStandIn",
        "notch.openOnHover", "notch.panelWidth", "notch.showOnExternalWhenLidClosed",
        "notch.showsBatteryPercentage", "notch.showsUsageInGutter", "notch.surface", "notch.textScale",
        "panel.hotkey", "panel.hotkeyEnabled",
        "SUEnableAutomaticChecks",
        // Widgets
        "widget.agents.enabled", "widget.battery.enabled", "widget.calendar.enabled",
        "widget.clipboard.enabled", "widget.keymap.enabled", "widget.media.enabled",
        "widget.media.reactiveWave", "widget.repository.enabled", "widget.sound.enabled",
        "widget.system.enabled", "widget.systemControls.enabled", "widget.order", "widget.column",
        "systemControls.off", "systemControls.order",
        "keepAwake.batteryCutoff", "keepAwake.hotkey", "keepAwake.hotkeyEnabled",
        "keepAwake.letScreenSleep", "keepAwake.untilMinute", "keepAwake.whileAgentsWork",
        "keepAwake.whileAgentsWork.onBattery",
        // Shelf and clipboard
        "tray.enabled", "tray.dropCopies",
        "clipboard.autoPaste", "clipboard.capacity", "clipboard.hotkey", "clipboard.hotkeyEnabled",
        "clipboard.ignoreVendorTypes", "clipboard.ignoredApps", "clipboard.forgetAfterDays",
        // Window layouts
        "windowLayouts.enabled", "windowLayouts.greenButton", "windowLayouts.shortcuts",
        "windowLayouts.shortcut.centre", "windowLayouts.shortcut.restore", "windowLayouts.shortcut.tileAll",
        // Dictation
        "dictation.enabled", "dictation.holdKey", "dictation.tapToLock", "dictation.locale",
        "dictation.locale.secondary", "dictation.cleanup", "dictation.cleanupInstructions",
        "dictation.pausesMusic", "dictation.sounds", "dictation.spokenPunctuation", "dictation.scratchThat",
        "dictation.savedTexts", "dictation.learnsFromFixes", "dictation.learnsSilently",
        "dictation.keepsHistory", "dictation.keepsRecordings",
        "dictation.pasteLast.enabled", "dictation.pasteLast.hotkey",
        // Calls
        "meetings.enabled", "meetings.autoStart", "meetings.echoRemoval", "meetings.locale",
        "meetings.locale.secondary", "meetings.startSound", "meetings.stopKey", "meetings.stopKeyEnabled",
        "meetings.voices.enabled", "meetings.voices.remember",
        "meetings.cloudNotes.enabled", "meetings.cloudNotes.online", "callNotes.ownKeyModel",
        // Agents
        "agents.gateHotkey", "agents.gateHotkeyEnabled", "agents.gateSound", "agents.gateSoundName",
        "agents.notifyOnRequest", "agents.usageAlert.announceReset", "agents.usageAlert.level",
        "agents.usageFromClaudeSignIn", "quickPrompt.terminal",
    ]

    /// The run-once markers that go with `widget.order`: without them the
    /// new Mac would tidy an arrangement that was already tidied.
    static let settingPrefixes = ["widget.arrangement."]

    /// What the person wrote on the Words page.
    static let yoursKeys: Set<String> = [
        "words.replacements", "words.savedTexts", "words.builtInsRemoved", "meetings.knownWords",
    ]

    /// Kept by a reset and never carried. Listed so a reset does not undo
    /// what has nothing to do with switches: the licence, the answers to
    /// the privacy questions, setup being done, the Free plan's minutes.
    static let thisMacPrefixes = [
        "license.", "identity.", "usage.", "crashReports.", "onboarding.", "whatsNew.", "tally.",
        "meetings.cloudNotes.", "window.", "keymap.tips.",
        "widget.sound.appLevels", "widget.media.appVolume",
    ]

    static let thisMacKeys: Set<String> = [
        "upgradeReminders", "firstSteps", "addOns.seeded",
        "call.inProgress", "meetings.listening", "meetings.wordAnswers", "meetings.voices.rememberOffered",
        "meetings.callLock.givenUp", "meetings.freeNotesTry.used", "callNotes.otherSide",
        "policy.declinedSuggestions", "policy.scopeRoot",
        "quickPrompt.folder", "quickPrompt.recentFolders",
        "widget.calendar.selected", "dictation.inputDevice",
        "dictation.typingOffered", "dictation.tidyingOutOfReachSaid",
        "media.lastPlayer", "media.dormant", "agents.usageAlert.memory",
        // A clipboard pause is about this Mac right now: carried, it would
        // silently stop history on the other one.
        "clipboard.pause",
    ]

    /// Never read from a file, even one edited by hand to carry it.
    static let neverCarriedPrefixes = ["license.", "identity.", "usage.", "crashReports."]

    /// Nil for a key Airlock has not classified (Apple's window frames,
    /// the updater's bookkeeping, anything new): not carried, and cleared
    /// by a reset like any other leftover.
    public static func role(of key: String) -> PreferenceRole? {
        if neverCarriedPrefixes.contains(where: key.hasPrefix) { return .thisMac }
        if settingKeys.contains(key) || settingPrefixes.contains(where: key.hasPrefix) { return .setting }
        if yoursKeys.contains(key) { return .yours }
        if thisMacKeys.contains(key) || thisMacPrefixes.contains(where: key.hasPrefix) { return .thisMac }
        return nil
    }

    /// Whether a key goes in the settings file.
    public static func isCarried(_ key: String) -> Bool {
        switch role(of: key) {
        case .setting, .yours: return true
        case .thisMac, nil: return false
        }
    }

    /// The part of `stored` that goes to another Mac.
    public static func carried(from stored: [String: Any]) -> [String: Any] {
        stored.filter { isCarried($0.key) }
    }

    /// The keys a reset takes away: every setting, and anything Airlock
    /// does not know to keep.
    public static func keysToReset(in stored: [String: Any]) -> [String] {
        stored.keys.filter { key in
            switch role(of: key) {
            case .setting, nil: return true
            case .yours, .thisMac: return false
            }
        }.sorted()
    }

    /// Puts every setting in `domain` back to how Airlock came, keeping the
    /// person's words and everything about this Mac. Returns the keys taken.
    @discardableResult
    public static func reset(_ defaults: UserDefaults, domain: String) -> [String] {
        let stored = defaults.persistentDomain(forName: domain) ?? [:]
        let keys = keysToReset(in: stored)
        for key in keys { defaults.removeObject(forKey: key) }
        return keys
    }
}

/// The file "Save settings to a file" writes and "Load settings from a
/// file" reads: a property list, so the shortcuts (stored as data) go across
/// as they are, and somebody who opens it sees plain words.
public struct SettingsFile {
    public static let format = "airlock-settings"
    public static let currentVersion = 1
    /// What the save panel suggests.
    public static let suggestedName = "Airlock settings.plist"

    /// Carried preferences only (`AirlockPreferences.isCarried`).
    public var settings: [String: Any]
    /// The text of `~/.airlock/policy.yaml`, as written, comments and all.
    /// Nil when there is no rules file.
    public var rules: String?
    public var savedAt: Date
    public var appVersion: String

    public init(settings: [String: Any], rules: String?, savedAt: Date = Date(), appVersion: String) {
        self.settings = AirlockPreferences.carried(from: settings)
        self.rules = rules
        self.savedAt = savedAt
        self.appVersion = appVersion
    }

    public enum ReadError: Error, Equatable, Sendable {
        /// Not a settings file Airlock wrote.
        case notASettingsFile
        /// Written by a newer Airlock, in a shape this one can't be sure of.
        case newerVersion
        /// Its rules don't read as rules, so loading them would leave the
        /// new Mac with none in force.
        case rulesDoNotParse(String)
    }

    public func encoded() throws -> Data {
        var root: [String: Any] = [
            "format": Self.format,
            "version": Self.currentVersion,
            "savedAt": savedAt,
            "appVersion": appVersion,
            "settings": settings,
        ]
        if let rules { root["rules"] = rules }
        return try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
    }

    /// Reads a file, keeping only what may be carried, whatever it holds.
    public static func decode(_ data: Data) throws -> SettingsFile {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              root["format"] as? String == format,
              let version = root["version"] as? Int,
              let settings = root["settings"] as? [String: Any] else {
            throw ReadError.notASettingsFile
        }
        guard version <= currentVersion else { throw ReadError.newerVersion }
        let rules = root["rules"] as? String
        if let rules {
            do { _ = try PolicyParser.parse(rules) } catch {
                throw ReadError.rulesDoNotParse(String(describing: error))
            }
        }
        return SettingsFile(settings: settings, rules: rules,
                            savedAt: root["savedAt"] as? Date ?? Date(timeIntervalSince1970: 0),
                            appVersion: root["appVersion"] as? String ?? "")
    }

    /// Makes `domain` match the file: settings the file doesn't mention go
    /// back to how they came (they were at their default on the other Mac),
    /// the file's settings and words are written, and nothing about this Mac
    /// is touched.
    public func apply(to defaults: UserDefaults, domain: String) {
        let stored = defaults.persistentDomain(forName: domain) ?? [:]
        for key in stored.keys where AirlockPreferences.role(of: key) == .setting && settings[key] == nil {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in settings where AirlockPreferences.isCarried(key) {
            defaults.set(value, forKey: key)
        }
    }
}

extension PolicyStore {
    /// Puts `text` in place of the global rules file, keeping the one it
    /// replaces beside it as `policy.yaml.before-import` when the two differ.
    /// Refuses text that doesn't parse: a file of rules that reads as none
    /// would quietly turn every deny rule off.
    public func replaceGlobalRules(with text: String) throws {
        _ = try PolicyParser.parse(text)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: globalFileURL.deletingLastPathComponent(),
                                        withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        if let old = try? String(contentsOf: globalFileURL, encoding: .utf8) {
            guard old != text else { return }
            let backup = globalFileURL.appendingPathExtension("before-import")
            try? fileManager.removeItem(at: backup)
            try old.write(to: backup, atomically: true, encoding: .utf8)
        }
        try text.write(to: globalFileURL, atomically: true, encoding: .utf8)
    }

    /// The global rules file's text, or nil when there is none.
    public func globalRulesText() -> String? {
        try? String(contentsOf: globalFileURL, encoding: .utf8)
    }
}
