import AirlockCore
import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// The last rows on General: take your settings to another Mac, put them
/// back to how Airlock came, or take Airlock off this Mac (review SET-10).
///
/// All three end with Airlock quitting, so each asks the quit question
/// (`SettingsModel.mayQuit`) before it changes anything: a call still being
/// written down is never cut short by a reset.
struct MoveResetRemoveRows: View {
    @Environment(SettingsModel.self) private var model
    @Environment(LicenseModel.self) private var license
    @State private var confirmingReset = false
    @State private var loading: SettingsLoad?
    @State private var removing = false
    @State private var problem: String?
    @State private var saved = false

    /// Under "More options": exactly what each row carries, keeps and takes.
    static let notes = [
        String(localized: "A settings file carries your switches, shortcuts, notch layout, words to know, replacements, saved texts and your rules. It never carries your licence key, clipboard history, calls, recordings, dictation history, the voices Airlock learned, your own Claude key, or folders and devices that only exist on this Mac."),
        String(localized: "On the other Mac, paste your licence key in Settings › Plans. If it says the key is on another Mac, move it there."),
        String(localized: "Reset keeps your licence, rules, words, clipboard history, calls, connected agents and your answers about crash reports and usage counts."),
        String(localized: "Remove disconnects every agent first. If one can't be disconnected, nothing else is touched and Airlock says which. The Airlock folder in your home folder, with your calls, notes and shelf files, always stays."),
    ]

    var body: some View {
        LookGroupLabel("Move, reset or remove")
        LookRow("Save settings to a file",
                subtitle: String(localized: "To set up Airlock the same way on another Mac")) {
            HStack(spacing: 8) {
                if saved { LookStatus(ok: true, text: String(localized: "Saved")) }
                LookButton("Save…") { save() }
            }
        }
        .settingsAnchor(.saveSettings)
        LookRow("Load settings from a file",
                subtitle: String(localized: "Airlock restarts with the settings in it")) {
            LookButton("Load…") { chooseFile() }
        }
        .settingsAnchor(.loadSettings)
        .confirmationDialog("Load these settings?", isPresented: Binding(
            get: { loading != nil }, set: { if !$0 { loading = nil } }), presenting: loading) { load in
            Button("Load and restart") { apply(load) }
            Button("Cancel", role: .cancel) {}
        } message: { load in
            Text(load.summary)
        }
        if let problem {
            ProblemCard(sentence: problem)
        }
        LookRow("Reset settings",
                subtitle: String(localized: "Every switch and shortcut back to how Airlock came")) {
            LookButton("Reset…") { confirmingReset = true }
        }
        .settingsAnchor(.resetSettings)
        .confirmationDialog("Reset Airlock's settings?", isPresented: $confirmingReset) {
            Button("Reset and restart", role: .destructive) { reset() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every switch, shortcut and choice goes back to how Airlock came, so things you turned off come back on. Your licence, rules, words, clipboard history, calls and connected agents stay. Airlock restarts.")
        }
        LookRow("Remove Airlock from this Mac",
                subtitle: String(localized: "Disconnects your agents and deletes what Airlock added. Asks first.")) {
            LookButton("Remove…") { removing = true }
        }
        .settingsAnchor(.removeAirlock)
        .sheet(isPresented: $removing) {
            RemoveAirlockSheet(holdsLicence: license.holdsASeat,
                               onSaveFirst: { save() },
                               onRemove: { await AirlockRemover.run(model: model, license: license) },
                               onCancel: { removing = false })
        }
    }

    // MARK: - Save

    private func save() {
        problem = nil
        saved = false
        let panel = NSSavePanel()
        panel.nameFieldStringValue = SettingsFile.suggestedName
        panel.allowedContentTypes = [.propertyList]
        panel.canCreateDirectories = true
        panel.message = String(localized: "Your switches, shortcuts, words and rules. Not your licence, clipboard or calls.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsFiles.write(to: url)
            saved = true
        } catch {
            problem = String(localized: "The settings couldn't be saved. \(PlainProblem.file(error))")
        }
    }

    // MARK: - Load

    private func chooseFile() {
        problem = nil
        saved = false
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            loading = SettingsLoad(file: try SettingsFile.decode(Data(contentsOf: url)))
        } catch let error as SettingsFile.ReadError {
            switch error {
            case .notASettingsFile:
                problem = String(localized: "That isn't a settings file from Airlock.")
            case .newerVersion:
                problem = String(localized: "Those settings come from a newer Airlock. Update this one, then load them.")
            case .rulesDoNotParse:
                problem = String(localized: "The rules in that file don't read as rules, so nothing was loaded.")
            }
        } catch {
            problem = String(localized: "That file couldn't be opened. \(PlainProblem.file(error))")
        }
    }

    private func apply(_ load: SettingsLoad) {
        guard model.mayQuit() else { return }
        if let rules = load.file.rules {
            do { try PolicyStore().replaceGlobalRules(with: rules) } catch {
                problem = String(localized: "The rules couldn't be written, so nothing was loaded. \(PlainProblem.file(error))")
                return
            }
        }
        load.file.apply(to: .standard, domain: SettingsFiles.domain)
        SettingsFiles.restart()
    }

    // MARK: - Reset

    private func reset() {
        guard model.mayQuit() else { return }
        AirlockPreferences.reset(.standard, domain: SettingsFiles.domain)
        // What a new Mac starts with, so a reset one starts the same way.
        for key in AddOnSwitches.baseOnKeys { UserDefaults.standard.set(true, forKey: key) }
        for key in AddOnSwitches.baseOffKeys { UserDefaults.standard.set(false, forKey: key) }
        UserDefaults.standard.set(true, forKey: AddOnSeed.sentinelKey)
        SettingsFiles.restart()
    }
}

/// A file read and waiting for the person's yes.
struct SettingsLoad: Identifiable {
    let id = UUID()
    let file: SettingsFile

    var summary: String {
        let date = file.savedAt.formatted(date: .abbreviated, time: .shortened)
        let saved = String(localized: "Saved on \(date) by Airlock \(file.appVersion).")
        let rules = file.rules == nil
            ? String(localized: "Your switches, shortcuts and words become the ones in the file.")
            : String(localized: "Your switches, shortcuts and words become the ones in the file, and its rules replace yours. Your current rules are kept beside them as a copy.")
        let stays = String(localized: "Your licence, clipboard history and calls stay as they are. Airlock restarts.")
        return [saved, rules, stays].joined(separator: " ")
    }
}

/// Reading and writing the settings file, and the restart after loading.
@MainActor
enum SettingsFiles {
    static var domain: String { Bundle.main.bundleIdentifier ?? "com.airlock.app" }

    static func write(to url: URL) throws {
        let stored = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let file = SettingsFile(settings: stored, rules: PolicyStore().globalRulesText(), appVersion: version)
        try file.encoded().write(to: url, options: .atomic)
    }

    /// Quits without asking again (the question was asked before anything
    /// changed) and opens a fresh copy, which reads the new settings.
    static func restart() {
        CFPreferencesAppSynchronize(domain as CFString)
        QuitQuestion.quittingOnPurpose()
        LanguageRow.restart()
    }
}

// MARK: - Remove

/// "Remove Airlock from this Mac?", with what goes and what stays written
/// out before anything happens.
struct RemoveAirlockSheet: View {
    let holdsLicence: Bool
    let onSaveFirst: () -> Void
    /// Nil when Airlock is gone (it quits before returning); a sentence
    /// when it stopped before removing anything.
    let onRemove: () async -> String?
    let onCancel: () -> Void

    @State private var working = false
    @State private var problem: String?

    private var removes: [String] {
        var lines = [
            String(localized: "Disconnect Claude Code and Codex, and give Claude back its own status line"),
            String(localized: "Stop opening at login"),
        ]
        if holdsLicence {
            lines.append(String(localized: "Free your licence, so you can use it on another Mac"))
        }
        lines += [
            String(localized: "Delete your clipboard history, dictation history, the voices it learned and the speech models it downloaded"),
            String(localized: "Delete your rules, your settings and your own Claude key"),
            String(localized: "Forget the macOS permissions you gave it"),
            String(localized: "Move itself to the Trash and quit"),
        ]
        return lines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Remove Airlock from this Mac?")
                .font(.headline)
            Text("Airlock will:")
                .font(.callout)
            bullets(removes)
            Text("These stay:")
                .font(.callout)
            bullets([String(localized: "Your calls, call notes and the files on your shelf, in the Airlock folder in your home folder"),
                     String(localized: "A settings file, if you save one first")])
            HStack(spacing: 8) {
                Button("Show the Airlock folder") {
                    let folder = AirlockFootprint.thisMac().keptFolders[0]
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                }
                Button("Save settings first…", action: onSaveFirst)
            }
            .disabled(working)
            if let problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(Theme.needs)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(working)
                Button("Remove Airlock", role: .destructive) {
                    working = true
                    problem = nil
                    Task {
                        problem = await onRemove()
                        working = false
                    }
                }
                .disabled(working)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func bullets(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•")
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// The removal itself, in the order that keeps a half-done one harmless.
///
/// Agents first, and nothing else unless every one let go: an agent left
/// pointing at a deleted hook program would print an error on every step.
/// The files and preferences go last, in one stretch on the main actor
/// with nothing awaited between them and the exit, so no save on a timer
/// can write them back. It leaves with `exit` rather than a quit, because
/// a quit's own saves (sessions, clipboard, the clean-exit mark) would
/// recreate the folder just deleted.
@MainActor
enum AirlockRemover {
    static func run(model: SettingsModel, license: LicenseModel) async -> String? {
        guard model.mayQuit() else { return nil }

        let installers = AgentRegistry.shared.all.map { (agent: $0.kind, installer: $0.installer) }
        if let failed = AgentDisconnect.firstFailure(AgentDisconnect.run(installers)) {
            model.refresh()
            let reason = failed.failure ?? ""
            return String(localized: "\(failed.agent.displayName) couldn't be disconnected, so Airlock stopped there and removed nothing else. \(reason)")
        }

        _ = await license.freeSeatBeforeRemoval()
        OwnKeyStore.remove()
        if AppBundle.isBundled { try? await SMAppService.mainApp.unregister() }
        forgetPermissions()

        let footprint = AirlockFootprint.thisMac()
        let deletion = footprint.deleteOwnFolders()
        for (folder, reason) in deletion.failed {
            Log.app.error("remove: \(folder.path, privacy: .private) stayed: \(reason, privacy: .private)")
        }
        for domain in [SettingsFiles.domain, IdentityMigration.Legacy.bundleIdentifier] {
            UserDefaults.standard.removePersistentDomain(forName: domain)
            CFPreferencesAppSynchronize(domain as CFString)
        }

        let trashed = AppBundle.isBundled
            && (try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)) != nil
        sayGoodbye(trashed: trashed)
        exit(0)
    }

    /// `tccutil reset All` for this app only: the permission switches in
    /// System Settings go. Best effort; a refusal changes nothing else.
    private static func forgetPermissions() {
        guard AppBundle.isBundled else { return }
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "All", SettingsFiles.domain]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        guard (try? reset.run()) != nil else { return }
        reset.waitUntilExit()
    }

    /// The one thing left to say before Airlock is gone: only when there is
    /// something for the person to finish.
    private static func sayGoodbye(trashed: Bool) {
        let homebrew = ["/opt/homebrew/Caskroom/airlock", "/usr/local/Caskroom/airlock"]
            .contains { FileManager.default.fileExists(atPath: $0) }
        guard !trashed || homebrew else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Airlock is removed")
        alert.informativeText = homebrew
            ? String(localized: "It came from Homebrew. To finish, run this in Terminal: brew uninstall --cask airlock")
            : String(localized: "To finish, drag Airlock from your Applications folder to the Trash.")
        alert.addButton(withTitle: String(localized: "OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
