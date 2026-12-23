import AirlockCore
import SwiftUI

/// "Open Airlock with a shortcut", and every key Airlock answers, in one
/// place (review A11Y-02). The keys were spread over five pages and the open
/// notch's own keys were written nowhere, so the only way to learn that
/// ⌃Tab changes tab was to read the code.
///
/// Models are optional so the page can be drawn without the window's
/// environment; a key whose model is missing is simply not listed.
struct ShortcutsSection: View {
    @Bindable var panel = OpenPanelHotkey.shared
    @Environment(ClipboardWidgetModel.self) private var clipboard: ClipboardWidgetModel?
    @Environment(AgentsWidgetModel.self) private var agents: AgentsWidgetModel?
    @Environment(DictationModel.self) private var dictation: DictationModel?
    @Environment(SystemControlsModel.self) private var controls: SystemControlsModel?
    @State private var showsAll = false

    var body: some View {
        LookToggleRow("Open Airlock with a shortcut",
                      subtitle: String(localized: "Opens the notch where you left it, ready for the keyboard. Press it again to close."),
                      isOn: $panel.isEnabled)
            .settingsAnchor(.openPanelShortcut)
        if panel.isEnabled {
            HotkeyRecorder("Opens Airlock", binding: $panel.binding, conflict: clash)
            if let error = panel.error {
                ProblemCard(sentence: error, tone: .stopped)
            }
        }

        LookRow("Every Airlock shortcut", subtitle: String(localized: "The keys that work from any app, and in the open notch")) {
            LookButton(showsAll ? String(localized: "Hide") : String(localized: "Show")) { showsAll.toggle() }
        }
        .settingsAnchor(.keyboardShortcuts)
        if showsAll {
            everyKey
        }
    }

    /// Another Airlock shortcut already on these keys. Only one of the two
    /// would get them.
    private func clash(_ chord: GlobalHotkey.Binding) -> String? {
        let others: [(String, GlobalHotkey.Binding?)] = [
            (String(localized: "the clipboard"), clipboard.flatMap { $0.hotkeyEnabled ? $0.hotkey : nil }),
            (String(localized: "answering a request"), agents.flatMap { $0.hotkeyEnabled ? $0.hotkey : nil }),
            (String(localized: "keep awake"), controls.flatMap { $0.hotkeyEnabled ? $0.hotkey : nil }),
            (String(localized: "typing the last dictation"), dictation.flatMap { $0.pastesLast ? $0.pasteLastHotkey : nil }),
        ]
        guard let other = others.first(where: { $0.1 == chord }) else { return nil }
        return String(localized: "\(chord.displayName) is already the shortcut for \(other.0). Pick a different one.")
    }

    @ViewBuilder private var everyKey: some View {
        LookGroupLabel("From any app")
        keyRow(String(localized: "Open Airlock"), panel.isEnabled ? panel.binding.displayName : nil)
        if let clipboard {
            keyRow(String(localized: "Open the clipboard"),
                   clipboard.isEnabled && clipboard.hotkeyEnabled ? clipboard.hotkey.displayName : nil)
        }
        if let agents {
            keyRow(String(localized: "Answer a waiting request"),
                   agents.hotkeyEnabled ? agents.hotkey.displayName : nil)
        }
        if let dictation {
            keyRow(String(localized: "Dictate (hold)"), dictation.isEnabled ? dictation.holdKeyGlyph : nil)
            keyRow(String(localized: "Type the last dictation again"),
                   dictation.isEnabled && dictation.pastesLast ? dictation.pasteLastHotkey.displayName : nil)
        }
        if let controls {
            keyRow(String(localized: "Keep awake on or off"),
                   controls.hotkeyEnabled ? controls.hotkey.displayName : nil)
        }
        let layouts = WindowLayoutModel.shared
        keyRow(String(localized: "Move the window in front"),
               layouts.isEnabled && layouts.shortcutsEnabled ? String(localized: "⌃⌥ and an arrow or letter") : nil)

        LookGroupLabel("In the open notch")
        keyRow(String(localized: "Next or previous tab"), "⌃⇥  ⌃⇧⇥")
        keyRow(String(localized: "Go to a tab, left to right"), "⌃1 … ⌃6")
        keyRow(String(localized: "Close the notch"), "esc")
        keyRow(String(localized: "Shelf: choose, open, copy, move to the Trash"), "← → ↑ ↓  ↩  ⌘C  ⌘⌫")
        keyRow(String(localized: "Clipboard: choose, use, pin, delete"), "↑ ↓  ↩  ⌥P  ⌥⌫")
        keyRow(String(localized: "Clipboard: use one of the first nine"), "⌘1 … ⌘9")
        keyRow(String(localized: "A request: allow, deny"), "⌘Y  ⌘N")

        LookGroupLabel("In this window")
        keyRow(String(localized: "Search"), "⌘F")
        keyRow(String(localized: "Pages and calls: move up and down"), "↑ ↓")
        keyRow(String(localized: "A call: Notes or Transcript"), "⌘1  ⌘2")
        keyRow(String(localized: "A line of notes: edit, delete"), "↩  ⌫")
    }

    /// One key. `keys` nil means the shortcut is switched off.
    private func keyRow(_ title: String, _ keys: String?) -> some View {
        LookRow(title) {
            if let keys {
                LookChip(text: keys)
            } else {
                Text("Off")
                    .font(Theme.chrome(11.5))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
