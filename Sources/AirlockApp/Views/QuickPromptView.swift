import SwiftUI
import AirlockCore

/// The AI-first signature: type a task and fire it at a fresh Claude Code
/// session in a new terminal — without opening a terminal yourself. Nobody
/// else's notch does this. The panel can become key, so the field takes focus
/// on click.
///
/// Drawn like the command bar's field (`CommandField`) since 2026-10-01: a card
/// inset from the panel's edges rather than a grey capsule running under its
/// rounded corners. Coral on the rim rather than blue — this one hands the
/// words to Claude in a new terminal, not to Airlock.
struct QuickPromptBar: View {
    @Environment(AppModel.self) private var model
    @State private var text: String
    @FocusState private var focused: Bool
    /// `ImageRenderer` cannot draw a text field; a snapshot draws the words.
    var drawsAsLabel = false
    static let placeholder = String(localized: "Ask Claude to…")

    /// `text` is the state gallery's, for the words a failed send kept. The
    /// panel never passes it.
    init(drawsAsLabel: Bool = false, text: String = "") {
        self.drawsAsLabel = drawsAsLabel
        _text = State(initialValue: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            field
            // Under the words, level with them: where Claude will start.
            QuickPromptPlaceRow(drawsAsLabel: drawsAsLabel)
                .padding(.leading, 24)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.rowFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(focused ? Theme.claudeCoral.opacity(0.5) : Theme.rowStroke, lineWidth: 1)
        )
        // Off the panel's rounded corners, level with the tab's other rows.
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var field: some View {
        HStack(spacing: 10) {
            ClaudeMarkView(size: 14)

            if drawsAsLabel {
                Text(Self.placeholder)
                    .font(Theme.chrome(13))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(Self.placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(Theme.chrome(13))
                    .foregroundStyle(Theme.textPrimary)
                    .tint(Theme.claudeCoral)
                    .focused($focused)
                    .onSubmit(send)
            }

            if text.isEmpty {
                Text("new terminal")
                    .font(Theme.chrome(10.5, .medium))
                    .foregroundStyle(Theme.textTertiary)
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.claudeCoral)
                        .hitArea(drawn: CGSize(width: 18, height: 18))
                }
                .buttonStyle(.plain)
                .clickable()
                .keyboardShortcut(.return, modifiers: [])
                // An arrow with no name read as "button" (review A11Y-13).
                .notchHint("Send")
                .accessibilityLabel("Send")
            }
        }
        .notchHint("Opens a new terminal with Claude Code, and hands it your prompt.")
    }

    /// The words stay until a terminal has them. They were cleared before the
    /// send was even tried, so a refused one lost them.
    private func send() {
        let sent = text
        focused = false
        Task {
            if await model.submitQuickPrompt(sent), text == sent { text = "" }
        }
    }
}

/// "in api · iTerm": the folder Claude starts in and the terminal it opens
/// in, each a menu (review AGT-21). The folders are the agents' own projects,
/// most recent first, then ones picked before, then Airlock's own folder and
/// "Choose…"; the terminals are the ones on this Mac. Both are kept.
struct QuickPromptPlaceRow: View {
    @Environment(AppModel.self) private var model
    var drawsAsLabel = false

    var body: some View {
        let place = model.quickPlace
        HStack(spacing: 4) {
            Text("in")
                .foregroundStyle(Theme.textTertiary)
            if drawsAsLabel {
                chip(QuickPromptFolders.label(place.folder), icon: "folder", arrow: false)
            } else {
                folderMenu(place)
            }
            Text(verbatim: "·")
                .foregroundStyle(Theme.textTertiary)
            if drawsAsLabel || place.installed.count < 2 {
                chip(place.terminal.name, icon: "terminal", arrow: false)
            } else {
                terminalMenu(place)
            }
            Spacer(minLength: 0)
        }
        .font(Theme.chrome(10.5, .medium))
        .lineLimit(1)
    }

    private func folderMenu(_ place: QuickPromptChoices) -> some View {
        let folders = place.folders(from: model.sessions)
        return Menu {
            if !folders.isEmpty {
                Section("Recent projects") {
                    ForEach(folders, id: \.self) { folder in
                        Button { place.pick(folder: folder) } label: {
                            picked(Self.name(folder, among: folders), on: folder == place.folder)
                        }
                    }
                }
            }
            Button { place.pick(folder: place.workspace) } label: {
                picked(String(localized: "Airlock's folder"), on: place.isWorkspace)
            }
            Divider()
            Button("Choose…") { place.chooseFolder() }
        } label: {
            chip(QuickPromptFolders.label(place.folder), icon: "folder", arrow: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .clickable()
        .notchHint(String(localized: "Claude starts in \(place.folder). Click to pick another folder."))
        .accessibilityLabel(String(localized: "Folder: \(QuickPromptFolders.label(place.folder))"))
    }

    private func terminalMenu(_ place: QuickPromptChoices) -> some View {
        Menu {
            ForEach(place.installed) { terminal in
                Button { place.pick(terminal: terminal) } label: {
                    picked(terminal.name, on: terminal == place.terminal)
                }
            }
        } label: {
            chip(place.terminal.name, icon: "terminal", arrow: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .clickable()
        .notchHint(String(localized: "Opens in \(place.terminal.name). Click to pick another terminal."))
        .accessibilityLabel(String(localized: "Terminal: \(place.terminal.name)"))
    }

    private func chip(_ text: String, icon: String, arrow: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .medium))
            Text(verbatim: text)
                .truncationMode(.middle)
            if arrow {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
            }
        }
        .foregroundStyle(Theme.textSecondary)
        .frame(maxWidth: 160, alignment: .leading)
    }

    @ViewBuilder
    private func picked(_ title: String, on: Bool) -> some View {
        if on {
            Label(title, systemImage: "checkmark")
        } else {
            Label { Text(verbatim: title) } icon: { EmptyView() }
        }
    }

    /// The folder's own name, with the folder above it when two share it.
    static func name(_ folder: String, among folders: [String]) -> String {
        let label = QuickPromptFolders.label(folder)
        let twins = folders.filter { QuickPromptFolders.label($0) == label }
        guard twins.count > 1 else { return label }
        let parent = QuickPromptFolders.label((folder as NSString).deletingLastPathComponent)
        return "\(label) (\(parent))"
    }
}

/// Why a terminal did not open or come forward, with the one thing to do.
///
/// At the top of the Agents section, whichever way the panel is drawn — the
/// whole tab or only what is waiting — since every way to a terminal starts
/// there or in the quick prompt under it. Not on the bar as well: both are on
/// screen together, and one problem said twice reads as two.
struct TerminalTroubleCard: View {
    let trouble: TerminalTrouble
    @Environment(AppModel.self) private var model

    var body: some View {
        ProblemCard(icon: "terminal",
                    sentence: trouble.sentence,
                    tone: .stopped,
                    // The sentence sends you to System Settings, so the button
                    // goes there and says so: "Open Settings" in the notch
                    // reads as Airlock's own.
                    button: trouble.opensAutomationSettings ? PermissionPage.button : String(localized: "Dismiss"),
                    action: {
                        if trouble.opensAutomationSettings {
                            PermissionPage.automation.open()
                        }
                        model.dismissTerminalTrouble()
                    })
    }
}
