import AirlockCore
import SwiftUI

// The add-ons whose pages are short enough to live together. The longer ones
// (Clipboard, Coding agents, Dictation, Meeting notes) have files of their own.

/// The Shelf's page: what is on it, and where it is kept.
///
/// The folder buttons stay with the switch off too, because switching the
/// Shelf off keeps its files: this is where they can still be reached.
struct ShelfPane: View {
    @Environment(TrayModel.self) private var tray
    @State private var moreOptions: Bool
    /// "Clear" pressed once: "Sure?" for 3 seconds, like the notch's own
    /// Clear. A moved file may be the only copy (review WID-05).
    @State private var confirmingClear = false

    init(moreOptions: Bool = false) {
        _moreOptions = State(initialValue: moreOptions)
    }

    var body: some View {
        AddOnPage(.shelf, subtitle: String(localized: "Files you drop on the notch, kept until you clear them."),
                  learnMore: SettingsPane.tray.learnMore, moreOptions: $moreOptions) {
            LookGroupLabel("Files")
            LookRow("On the shelf", subtitle: tray.items.count == 1
                    ? String(localized: "1 item") : String(localized: "\(tray.items.count) items")) {
                HStack(spacing: 6) {
                    LookButton("Open folder") { tray.openFolder() }
                    LookButton(confirmingClear ? "Sure?" : "Clear") {
                        if confirmingClear {
                            tray.clear()
                            confirmingClear = false
                        } else {
                            confirmingClear = true
                        }
                    }
                        .disabled(tray.items.isEmpty)
                }
            }
            .settingsAnchor(.shelf)
            .task(id: confirmingClear) {
                guard confirmingClear else { return }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                confirmingClear = false
            }
            // Both ways of dropping follow it: on the notch and on the open
            // Shelf tab (`ShelfDropMode`).
            LookRow("When you drop a file") {
                LookMenu(tray.dropMode.title) {
                    Picker("When you drop a file", selection: Bindable(tray).dropMode) {
                        ForEach(ShelfDropMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            LookRow("Kept in") {
                LookValue(tray.directory.path, monospaced: true)
                    .textSelection(.enabled)
            }
        } more: {
            LookGroupLabel("Dropping files")
            LookNote("Clear moves everything to the Trash, so it is recoverable from there. Unless you choose to copy, a dropped file is moved in and leaves the folder you dragged it out of — hold Option while dropping to leave the original where it is. A format or action in the drop box never moves anything: it leaves the original alone and puts a new file here. The workspace beside it is where the notch opens a terminal.")
        }
    }
}

/// Window layouts' page: the green button and the keyboard shortcuts.
struct WindowLayoutsPane: View {
    var body: some View {
        AddOnPage(.windowLayouts,
                  subtitle: String(localized: "Drag a window to the notch and pick a half, a quarter, a third or the whole screen.")) {
            LookGroupLabel("Placing windows")
            WindowLayoutsSection(layouts: .shared)
        }
    }
}
