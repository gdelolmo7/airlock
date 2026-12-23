import SwiftUI
import AirlockCore

/// First run, taught on the surface being taught.
///
/// The window version (`OnboardingView`) exists because an `LSUIElement` app
/// shows a first-timer nothing. But a 640×560 window explaining a notch panel is
/// still explaining it somewhere else, and step one's whole job is "it's up
/// there" — a sentence that answers itself the moment the wizard runs *in* the
/// panel. The tab strip is right there above this view. The clipboard
/// shortcut taught in `features` does nothing while setup is up
/// (`ClipboardHotkey`): a second press used to close the panel and end setup.
///
/// Two costs, both paid deliberately:
///
/// 1. **The prose is a third the length.** The panel's height budget is ~420pt
///    against the window's 560, and the widget stack is not competing for it
///    only because this view replaces it outright. Every string here is shorter
///    than its window counterpart on purpose — this is not the same copy
///    reflowed.
/// 2. **It must pin the panel open.** `IslandPresentation.Holds.onboarding` is
///    that pin, and `NotchController` owns setting and clearing it. Without it
///    the collapse timer eats the wizard mid-sentence.
///
/// Everything else is shared: this drives the *same* `OnboardingModel` the
/// window does, so hooks installed here are installed there, and the completion
/// flag is settled in one place. No second copy of the logic, and no second copy
/// of its bugs.
struct PanelOnboardingView: View {
    @Environment(OnboardingModel.self) private var model
    @Environment(NotchUIState.self) private var uiState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The same budget the widget stack gets. Passed rather than measured so a
    /// long agents list scrolls inside the wizard instead of growing the panel
    /// past the bottom of the screen.
    let maxContentHeight: CGFloat
    /// The tabs the strip above is showing right now, so the welcome step
    /// describes exactly those — it used to say "Four tabs" over five.
    let tabs: [NotchTab]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    if model.isResuming {
                        // A setup left halfway, back after a quit: say why it
                        // did not start at the welcome. Gone after one move.
                        Label("Picking up where you left off.", systemImage: "arrow.uturn.forward")
                            .font(Theme.chrome(10.5))
                            .foregroundStyle(Theme.textTertiary)
                    }

                    heading

                    stepContent
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: maxContentHeight)

            // Outside the scroll, so it is on screen however long the list
            // of tabs above it: leaving this step counts as having been
            // asked, so the question must not be below the fold.
            if model.step == .welcome, model.offersUsageCounts {
                UsageCountsSetupRow(isOn: Binding(get: { model.sharesUsageCounts },
                                                  set: { model.sharesUsageCounts = $0 }))
            }

            footer
        }
        .padding(.horizontal, 10)
        .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: model.stepIndex)
    }

    // MARK: - Chrome

    /// "setup · 2 of 5", and the way out.
    ///
    /// The counter is `OnboardingPlan.position` rather than arithmetic here —
    /// the window prints the same number, and an off-by-one in only one of them
    /// is the kind of thing nobody notices twice.
    private var header: some View {
        HStack(spacing: 6) {
            Text("setup · \(model.plan.position) of \(model.stepCount)")
                .font(Theme.label)
                .foregroundStyle(Theme.textTertiary)

            Spacer(minLength: 8)

            // Always available, on every step. A wizard you cannot leave is a
            // panel that does nothing until you finish it, and this one is
            // standing where the app itself normally is.
            Button { model.finish() } label: {
                Text("Skip setup")
                    .font(Theme.chrome(11, .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .clickable()
            .notchHint("Leave setup — the Agents tab and Settings can finish it later")
        }
    }

    /// The teaser plus the primary action.
    ///
    /// The teaser names what the next step is *for*, because the reason to press
    /// Next is the only thing a step cannot tell you about itself.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let teaser {
                Text(teaser)
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                if !model.isFirst {
                    Button { model.retreat() } label: {
                        Text("Back")
                            .font(Theme.chrome(12, .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .clickable()
                }

                Spacer(minLength: 0)

                primaryButton
            }
        }
    }

    /// `↩` is printed only when the panel actually holds the keyboard.
    ///
    /// The same rule every keycap in the panel follows: a `.keyboardShortcut`
    /// on a panel that is not key never fires, so printing the key when it is
    /// not held would be advertising something that does nothing.
    private var primaryButton: some View {
        Button { model.advance() } label: {
            Text(model.isLast ? "Done" : (uiState.keyboardHeld ? "Next ↩" : "Next"))
                .font(Theme.chrome(12, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )
                )
                // Inside the label, not outside the Button — `.buttonStyle(.plain)`
                // hit-tests the label's content and a `.background` does not
                // extend it. See `PermissionCardView.actionButton`.
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .clickable()
        .keyboardShortcut(.defaultAction)
    }

    /// The title and the blurb, with the cloud beside them on the pages that
    /// have one. Beside rather than above, so the pages that gain a face
    /// spend none of the height budget on it.
    @ViewBuilder private var heading: some View {
        let words = VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.chrome(13, .semibold))
                .foregroundStyle(Theme.textPrimary)

            Text(blurb)
                .font(Theme.chrome(11.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let face = Self.face(for: model.step) {
            HStack(spacing: 12) {
                BloubView(expression: face, motion: .breathing, tint: BloubTint.working.color)
                    .frame(width: 34, height: 34)
                words
            }
        } else {
            words
        }
    }

    /// Only the two pages that open and close setup get the cloud: pleased to
    /// meet you, and pleased with how it went. The three between are lists of
    /// things to do, where a face would sit beside work it has no part in.
    static func face(for step: OnboardingPlan.Step) -> BloubExpression? {
        switch step {
        case .welcome: .excited
        case .finish: .proud
        case .agents, .features, .permissions: nil
        }
    }

    // MARK: - Copy

    private var title: String {
        switch model.step {
        case .welcome: String(localized: "This is Airlock")
        case .agents: String(localized: "Connect your agents")
        case .features: String(localized: "Shortcuts")
        case .permissions: String(localized: "What macOS will ask")
        case .finish: String(localized: "That's setup")
        }
    }

    /// A third the length of the window's, and written for someone already
    /// looking at the thing being described — so no locator, no "up there".
    private var blurb: String {
        switch model.step {
        case .welcome:
            String(localized: "You're looking at it. What each tab above is for:")
        case .agents:
            String(localized: "Connect them and the Agents tab starts filling in. Skip, and the clipboard, files, dictation and call notes all work without them.")
        case .features:
            // Each key is taken from every app while it's on, so each one
            // says so and has its switch here (review WID-06, WID-07).
            String(localized: "These keys work from any app. Airlock takes them only while they're on.")
        case .permissions:
            String(localized: "Each one is optional, and macOS asks, not Airlock.")
        case .finish:
            // How to open it again first: Done leaves the panel open, but the
            // next time it is closed, nothing else would have said (SET-07).
            model.reopenSentence + " "
                + String(localized: "Everything else is in Settings, behind the gear above, and this guide is in the menu bar.")
        }
    }

    private var teaser: String? {
        switch model.step {
        case .welcome: String(localized: "Next: connecting your agents, so they can stop and ask you something.")
        case .agents: String(localized: "Next: the keys that work from any app — clipboard, hold to talk and window layouts.")
        case .features: String(localized: "Next: your calendar, and the question macOS asks the first time you jump to a terminal.")
        case .permissions: String(localized: "Next: the last step.")
        case .finish: nil
        }
    }

    // MARK: - Steps

    @ViewBuilder
    private var stepContent: some View {
        switch model.step {
        case .welcome: WelcomePanelStep(tabs: tabs)
        case .agents: AgentsPanelStep()
        case .features: FeaturesPanelStep()
        case .permissions: PermissionsPanelStep()
        case .finish: FinishPanelStep()
        }
    }
}

// MARK: - Welcome

/// What each tab is, one line each. The window's version has to draw a
/// picture of the notch; here the picture is the frame around it.
///
/// From the tabs actually on show, with each tab's own symbol and name, so
/// the list cannot drift from the strip: no count to go stale, and a tab
/// switched off is not described.
struct WelcomePanelStep: View {
    let tabs: [NotchTab]

    /// Exhaustive on purpose: a new tab does not compile until it says what
    /// it is for.
    static func detail(_ tab: NotchTab) -> String {
        switch tab {
        case .home: String(localized: "Music, sound, battery and the Mac's quick switches")
        case .dashboard: String(localized: "Your next meetings, and how busy the Mac is")
        case .tray: String(localized: "Drop files here to move them somewhere else")
        case .clipboard: String(localized: "Everything you copied, searchable")
        case .calls: String(localized: "Your last calls, and the notes from each")
        case .agents: String(localized: "Approve, deny and answer your coding agents")
        }
    }

    /// Wide enough for the longest tab name, "Portapapeles" in Spanish, so
    /// no name wraps and the descriptions still start in one column.
    static var labelWidth: CGFloat {
        Bundle.main.preferredLocalizations.first == "es" ? 90 : 74
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(tabs) { tab in
                HStack(spacing: 9) {
                    // Home is the cloud in the strip (`NotchTopBar`), so it is
                    // the cloud here too: a house would describe a tab nobody
                    // can find. Still and grey, as the strip draws it when it
                    // is not the one open.
                    if tab == .home {
                        BloubView(expression: .attentive, tint: Theme.textSecondary)
                            .frame(width: 16, height: 14)
                    } else {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 16)
                    }
                    Text(tab.label)
                        .font(Theme.chrome(12, .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .frame(width: Self.labelWidth, alignment: .leading)
                    Text(Self.detail(tab))
                        .font(Theme.chrome(11))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.rowFill))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.rowStroke, lineWidth: 1)
                )
            }
        }
    }
}

/// "Share usage counts?" on the first screen, off unless switched on. The
/// crash reports row's shape, at panel density.
struct UsageCountsSetupRow: View {
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "chart.bar")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text("Share usage counts?")
                    .font(Theme.chrome(12, .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(UsageCountsSection.subtitle)
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel("Share usage counts")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.rowStroke, lineWidth: 1)
        )
    }
}

// MARK: - Agents

private struct AgentsPanelStep: View {
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.hasDeclinedAgents {
                declined
            } else {
                ForEach(model.agents) { row in
                    PanelAgentRow(row: row)
                }

                HStack(spacing: 10) {
                    if model.installableCount > 1 {
                        Button("Connect all \(model.installableCount)") { model.installAll() }
                            .buttonStyle(.plain)
                            .font(Theme.chrome(11, .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .clickable()
                    }

                    // The answer the step would otherwise have no way to give.
                    // Skip postpones; this one answers, and leaves no Agents tab
                    // sitting permanently empty.
                    Button("I don't use coding agents") { model.declineAgents() }
                        .buttonStyle(.plain)
                        .font(Theme.chrome(11))
                        .foregroundStyle(Theme.textTertiary)
                        .clickable()

                    Spacer(minLength: 0)
                }
                .padding(.top, 1)

                // What Connect changes on the Mac, before anybody presses it.
                Label("Connect adds a few lines to each agent's settings file, with a backup. Disconnect in Settings takes them out.",
                      systemImage: "doc.badge.plus")
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Label("With Airlock closed, your agents behave exactly as they do now.",
                      systemImage: "checkmark.shield")
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var declined: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Agents are off.")
                .font(Theme.chrome(12, .medium))
                .foregroundStyle(Theme.textPrimary)
            Text("The Agents tab, the session icons beside the notch and the usage figures are hidden. Clipboard, shelf, dictation, calendar and media work as before.")
                .font(Theme.chrome(11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Actually, I do use them") { model.reconsiderAgents() }
                .buttonStyle(.plain)
                .font(Theme.chrome(11, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .clickable()
                .padding(.top, 1)
        }
        // Full width, like the agent rows it replaces — it used to shrink to
        // its text and sit narrower than everything else in the step.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.rowStroke, lineWidth: 1)
        )
    }
}

/// One agent, at panel density. The window's card is 13pt padding and a 19pt
/// glyph; this is the same three states in about half the height.
private struct PanelAgentRow: View {
    @Environment(OnboardingModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let row: SettingsModel.AgentRow

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: installed ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 13))
                .foregroundStyle(installed ? Theme.done
                                 : (conflictReason == nil ? Theme.textTertiary : Theme.needs))
                .contentTransition(.symbolEffect(.replace))

            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .font(Theme.chrome(12, .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(Theme.chrome(10))
                    .foregroundStyle(conflictReason == nil ? Theme.textTertiary : Theme.needs)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            switch row.status {
            case .installed:
                Text("Connected")
                    .font(Theme.chrome(11))
                    .foregroundStyle(Theme.textTertiary)
            case .notInstalled:
                chip(String(localized: "Connect")) { model.install(row) }
            case .partlyInstalled:
                chip(String(localized: "Connect again")) { model.install(row) }
            case .conflict:
                // Both answers, same as the window: showing the file is only
                // half of it. Without a re-read the row goes on saying
                // "conflict" after the user has already fixed it — until the
                // next launch, which is the worst moment to find out it worked.
                HStack(spacing: 5) {
                    chip(String(localized: "Check again")) { model.settings.refresh() }
                    chip(String(localized: "Show the file")) { model.settings.revealConfig(row) }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
        .overlay(
            // A conflict is the one row that blocks the step — it is why
            // `OnboardingPlan.shouldPresent` refuses to suppress first run — so
            // it is tinted rather than left looking untouched.
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(conflictReason != nil ? Theme.needs.opacity(0.45)
                              : (installed ? Theme.done.opacity(0.32) : Theme.rowStroke),
                              lineWidth: 1)
        )
        // Installing is something done: a Confirm.
        .animation(Motion.confirm.animation(reduceMotion: reduceMotion), value: installed)
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.chrome(11, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .clickable()
    }

    private var installed: Bool { row.status == .installed }

    /// A row that needs something done: in Airlock's way, or partly connected.
    private var conflictReason: String? {
        if case .conflict(let reason) = row.status { return reason }
        if case .partlyInstalled(let reason) = row.status { return reason }
        return nil
    }

    /// A failed install's error outranks everything — it is the only text here
    /// that says why nothing happened when the button was pressed.
    private var detail: String {
        if let error = row.actionError { return error }
        return OnboardingAgentText.detail(row.status)
    }
}

// MARK: - Features

/// The three that are off, invisible, or both — and the keys that reach them.
///
/// Every binding is read through to the live model rather than mirrored: these
/// are user-configurable, and a guide that prints the default while the app
/// listens for something else is worse than one that stays quiet.
private struct FeaturesPanelStep: View {
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 5) {
            row(symbol: "mic", name: String(localized: "Hold to talk"), key: model.holdKeyName,
                detail: model.dictationEnabled ? String(localized: "On") : String(localized: "Off — turning it on starts the model download")) {
                Toggle("", isOn: Binding(get: { model.dictationEnabled },
                                         set: { model.setDictationEnabled($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }

            // Asked here as well as in the window, because either wizard can be
            // the only one somebody sees — and dictation that hears one language
            // fails silently in the other. See `SecondLanguageRow` in
            // OnboardingView for the whole reason.
            row(symbol: "globe", name: String(localized: "Second language"), key: nil, detail: secondLanguageDetail) {
                Picker("", selection: $model.secondDictationLanguage) {
                    Text("Off").tag("")
                    if let suggestion = model.suggestedSecondLanguage {
                        Divider()
                        Text(suggestion.name).tag(suggestion.id)
                    }
                    Divider()
                    ForEach(otherLanguages) { language in
                        Text(language.name).tag(language.id)
                    }
                }
                .labelsHidden()
                .controlSize(.mini)
                .frame(maxWidth: 132)
                .disabled(!model.dictationEnabled)
            }

            // On to begin with (the owner's call, 2026-12-21), and said so:
            // the key is taken from every app, Figma's and Chrome's own
            // ⇧⌘C included, so the row names that and offers the switch.
            row(symbol: "doc.on.clipboard", name: String(localized: "Clipboard"),
                key: model.clipboardHotkeyEnabled ? model.clipboardHotkeyName : nil,
                detail: model.clipboardHotkeyEnabled
                    ? String(localized: "On — opens the history in every app, in place of their own \(model.clipboardHotkeyName)")
                    : String(localized: "Hotkey off — the tab still works")) {
                Toggle("", isOn: Binding(get: { model.clipboardHotkeyEnabled },
                                         set: { model.setClipboardHotkeyEnabled($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }

            // Off on a new Mac until turned on here (the owner's call,
            // 2026-12-21): about seventeen ⌃⌥ chords, the same ones other
            // window tools use. The keycap shows one, so the switch says
            // what it would take.
            row(symbol: "rectangle.split.2x1", name: String(localized: "Window layouts"),
                key: model.windowKeyName,
                detail: model.windowKeysEnabled
                    ? String(localized: "Keys on — they move the window in front, from any app")
                    : String(localized: "Keys off — turn them on for halves, thirds and corners")) {
                Toggle("", isOn: Binding(get: { model.windowKeysEnabled },
                                         set: { model.setWindowKeysEnabled($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
    }

    /// Listed once: two entries with the same tag leave the selection ambiguous.
    private var otherLanguages: [OnboardingModel.SpokenLanguage] {
        let suggested = model.suggestedSecondLanguage?.id
        return model.dictationLanguages.filter { $0.id != suggested }
    }

    /// Short, because the row stops at two lines — so the state comes first and
    /// the reasoning is left to the window wizard.
    private var secondLanguageDetail: String {
        guard model.dictationEnabled else { return String(localized: "Turn dictation on first") }
        guard !model.secondDictationLanguage.isEmpty else {
            if let suggestion = model.suggestedSecondLanguage {
                return String(localized: "Off — this Mac also uses \(suggestion.name)")
            }
            return String(localized: "Off — hears \(model.dictationPrimaryName) only")
        }
        let chosen = model.dictationLanguages.first { $0.id == model.secondDictationLanguage }
        // The installed list can be empty (no speech assets yet, or the gallery),
        // and a raw code like `es_ES` is not a language anyone speaks.
        let id = model.secondDictationLanguage
        let name = chosen?.name ?? SpokenLanguages.name(id) ?? id
        return String(localized: "Also hears \(name)")
    }

    @ViewBuilder
    private func row<Accessory: View>(symbol: String, name: String, key: String?, detail: String,
                                      @ViewBuilder accessory: () -> Accessory = { EmptyView() })
    -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(name)
                        .font(Theme.chrome(12, .medium))
                        .foregroundStyle(Theme.textPrimary)
                    if let key { Keycap(key) }
                }
                // Two lines: the clipboard's says which key it takes from
                // other apps, and in Spanish that does not fit in one.
                Text(detail)
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)
            accessory()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.rowStroke, lineWidth: 1)
        )
    }
}

/// 10pt bold **rounded** — deliberately not `Theme.chrome`, per the handoff.
private struct Keycap: View {
    private let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(0.09)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.white.opacity(0.13), lineWidth: 1))
    }
}

// MARK: - Permissions

/// The one step the handoff argued belongs in the window, because both rows
/// raise a dialog of macOS's own.
///
/// It stays here, and the reason it can is `Holds.onboarding`: the pin does not
/// depend on focus, so the panel is still open behind the system prompt and
/// still open after it. What the step does NOT do is pretend to be that prompt —
/// each row says who is about to ask, so a dialog appearing over the panel reads
/// as the consequence of the button rather than as something the app did.
private struct PermissionsPanelStep: View {
    @Environment(OnboardingModel.self) private var model
    /// Hold to talk's two steps, walked one at a time. Nil until read.
    @State private var switches: DictationSwitches?
    /// The step whose list was opened, so "ticks by itself" shows under that
    /// step only and not under the next one before its button is pressed.
    @State private var openedFor: DictationSwitches.Step?
    /// Accessibility, for the window keys. Nil until read.
    @State private var canMoveWindows: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // First, because it is the one with something to do in System
            // Settings: the key's is a switch no dialog can turn on.
            // The gallery's stand-in first: it draws without running `.task`.
            if model.walksDictationSwitches, let switches = model.previewSwitches ?? switches {
                holdToTalk(switches)
            }

            // Only for somebody who turned the window keys on in the step
            // before: they move nothing without Accessibility, which setup
            // otherwise never asks for.
            if model.asksForWindowAccess {
                let allowed = canMoveWindows ?? model.readCanMoveWindows()
                card(symbol: "rectangle.split.2x1", name: String(localized: "Window layouts"),
                     detail: allowed ? String(localized: "Allowed — the keys move your windows")
                                     : String(localized: "The keys you turned on need Accessibility. macOS's warning about it is broad; Airlock uses it only to move and resize windows."),
                     granted: allowed,
                     action: allowed ? nil : (String(localized: "Allow"), { model.allowWindowAccess() }))
            }

            if let problem = model.calendarCard, problem.isProblem {
                // Refused (or otherwise stuck): the same card and button the
                // calendar widget and Settings show, so "Ask macOS" no longer
                // sits there doing nothing after a no. Next carries on.
                ProblemCard(icon: "calendar", sentence: problem.sentence,
                            button: problem.remedy.button,
                            action: problem.remedy == .nothing ? nil : { model.performCalendarRemedy() })
                Text(OnboardingAgentText.calendarLater(next: String(localized: "Next")))
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                card(symbol: "calendar", name: String(localized: "Calendar"),
                     detail: model.calendarGranted ? String(localized: "Granted — the next meeting shows beside the notch")
                                                   : String(localized: "Shows what's next, and nothing leaves the Mac"),
                     granted: model.calendarGranted,
                     action: model.calendarGranted ? nil : (String(localized: "Ask macOS"), { model.performCalendarRemedy() }))
            }

            // Not a prompt we can raise — it appears on the first jump, from
            // whichever terminal you jump into. Saying so now is the whole
            // point: it is otherwise a dialog out of nowhere, weeks later. No
            // button: there is nothing to do until then.
            // Named for what it is for, not macOS's word for the permission
            // (review SET-17); the sentence says it is the Automation prompt.
            card(symbol: "terminal", name: String(localized: "Jumping to a terminal"),
                 detail: OnboardingAgentText.automation,
                 granted: false,
                 action: nil)

            // Not a permission, but asked about here for the same reason: it
            // is a switch in System Settings that something here uses. On Free
            // it names each call; no warning tag, since nothing important
            // waits on it (`AppleIntelligenceSetup`).
            let ai = model.appleIntelligence
            card(symbol: "apple.intelligence", name: "Apple Intelligence",
                 detail: ai.detail, granted: ai.isOn,
                 action: ai.button.map { button in (button.title, { model.performAppleIntelligenceButton() }) })
        }
        // A switch flipped in System Settings ticks here without a click back
        // into the panel. The hold key is re-measured first: a tap built
        // before Input Monitoring was on stays deaf until it is rebuilt.
        .watchingPermissions { _ in
            model.calendar.recheckAuthorization()
            model.dictation.recheckHoldKey()
            switches = model.readDictationSwitches()
            canMoveWindows = model.readCanMoveWindows()
        }
        // Apple Intelligence changes nothing `watchingPermissions` reads, and
        // finishing a download is not a switch at all, so it is looked at
        // again on its own, every two seconds while this step shows.
        .task {
            switches = model.readDictationSwitches()
            model.recheckAppleIntelligence()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                model.recheckAppleIntelligence()
            }
        }
    }

    /// One card that changes as the switches come on: which step, what to do
    /// in the list that opens, and one button. Ticked once both are on.
    private func holdToTalk(_ switches: DictationSwitches) -> some View {
        var detail = switches.instruction(key: model.holdKeyName)
        if let step = switches.current, step == openedFor {
            detail += " " + DictationSwitches.ticksByItself
        }
        return card(symbol: "mic", name: String(localized: "Hold to talk"), tag: switches.stepLabel,
                    detail: detail, granted: switches.isDone,
                    action: switches.button.map { title in
                        (title, {
                            if switches.opensList { openedFor = switches.current }
                            model.performDictationStep(switches)
                        })
                    })
    }

    @ViewBuilder
    private func card(symbol: String, name: String, tag: String? = nil, detail: String, granted: Bool,
                      action: (String, () -> Void)?) -> some View {
        HStack(spacing: 9) {
            Image(systemName: granted ? "checkmark.circle.fill" : symbol)
                .font(.system(size: 13))
                .foregroundStyle(granted ? Theme.done : Theme.textSecondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                // The tag goes under the name when both don't fit on one
                // line: the Spanish pane names are about twice as long.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        cardName(name)
                        if let tag { cardTag(tag) }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        cardName(name)
                        if let tag { cardTag(tag).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                Text(detail)
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            if let (title, run) = action {
                Button(action: run) {
                    Text(title)
                        .font(Theme.chrome(11, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.white.opacity(0.10)))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .clickable()
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(granted ? Theme.done.opacity(0.32)
                                  : tag != nil ? Theme.needs.opacity(0.45) : Theme.rowStroke, lineWidth: 1)
        )
    }

    private func cardName(_ name: String) -> some View {
        Text(name)
            .font(Theme.chrome(12, .medium))
            .foregroundStyle(Theme.textPrimary)
    }

    private func cardTag(_ tag: String) -> some View {
        Text(tag)
            .font(Theme.chrome(10.5, .semibold))
            .foregroundStyle(Theme.needs)
    }
}

// MARK: - Finish

private struct FinishPanelStep: View {
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Only for a bundled copy. Offering it from a debug build writes a
            // login item pointing at a path that will not exist tomorrow.
            if model.isBundled {
                HStack(spacing: 9) {
                    Image(systemName: "power")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Open at login")
                            .font(Theme.chrome(12, .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("So clipboard history and call notes work from the moment you log in.")
                            .font(Theme.chrome(10))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Spacer(minLength: 6)
                    Toggle("", isOn: Binding(get: { model.launchAtLogin },
                                             set: { model.setLaunchAtLogin($0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.rowStroke, lineWidth: 1)
                )
            }

            // Asked once, here, and off unless switched on. Only in a build
            // that could send a report: the switch is a promise about where
            // a crash goes, and a build without a DSN sends nothing anywhere.
            if model.offersCrashReports {
                HStack(spacing: 9) {
                    Image(systemName: "ladybug")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Send crash reports?")
                            .font(Theme.chrome(12, .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("When Airlock crashes or stops answering, a report helps us fix it. Nothing personal is included.")
                            .font(Theme.chrome(10))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    Toggle("", isOn: Binding(get: { model.sendsCrashReports },
                                             set: { model.sendsCrashReports = $0 }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .accessibilityLabel("Send crash reports")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.rowStroke, lineWidth: 1)
                )
            }

            // The voice model's one download, said before it surprises
            // anybody on a slow or capped connection (review LEAD-01).
            if let voice = model.voiceDownloadNote {
                HStack(spacing: 9) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(OnboardingAgentText.voiceDownloadTitle)
                            .font(Theme.chrome(12, .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text(voice)
                            .font(Theme.chrome(10))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.rowStroke, lineWidth: 1)
                )
            }

            // The same words the window's finish step uses, at panel
            // density. It has to be in BOTH: first run goes through the panel,
            // and the window is only reached from the menu bar afterwards — so
            // the panel is the one most people will actually read. There is no
            // trial to announce: a new copy starts on Free.
            VStack(alignment: .leading, spacing: 3) {
                Text(PlanSetupNote.title)
                    .font(Theme.chrome(12, .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(PlanSetupNote.detail)
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.rowFill))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.rowStroke, lineWidth: 1)
            )
        }
    }
}

/// The words both wizards share for an agent row and the permissions step,
/// so the window and the panel cannot drift apart.
enum OnboardingAgentText {
    /// Plain words for an agent's state. The row used to show the agent's
    /// settings file path, and a conflict as "Something else owns its notify
    /// entry" — words for whoever wrote the installer, not for the reader.
    static func detail(_ status: HookInstallStatus) -> String {
        switch status {
        case .installed: String(localized: "Shows up in the notch while it works.")
        case .notInstalled: String(localized: "Not connected yet.")
        case .partlyInstalled(let reason): reason
        case .conflict:
            String(localized: "Its settings file already has Airlock lines that Airlock didn't write. Delete them, then check again.")
        }
    }

    static let automation =
        String(localized: "macOS asks the first time you jump to a terminal. Say yes, and the jump works from then on.")

    /// How to open the notch again, at the end of setup: resting the pointer
    /// works only while "Open on hover" is on, a click always (SET-07).
    static func reopen(opensOnHover: Bool) -> String {
        opensOnHover
            ? String(localized: "Rest the pointer on the notch, or click it, to open this again.")
            : String(localized: "Click the notch to open this again.")
    }

    /// The voice model for calls downloads by itself about 30 seconds after
    /// the first launch, on every plan (`CallVoiceDownload`), usually while
    /// setup is still up. Said while it is still to come, with the size
    /// Settings gives (review LEAD-01); nil once it is here, or when call
    /// notes or "Tell voices apart" are off and nothing will fetch it.
    static func voiceDownload(installed: Bool, wanted: Bool) -> String? {
        guard !installed, wanted else { return nil }
        let megabytes = CallVoiceDownload.megabytes
        return String(localized: "Airlock downloads a voice model once, about \(megabytes) MB, so call notes can tell voices apart. It waits for a network that isn't metered or in Low Data Mode.")
    }

    static let voiceDownloadTitle = String(localized: "One download to expect")

    /// Under a refused Calendar: the step is not a dead end.
    static func calendarLater(next: String) -> String {
        String(localized: "Or press \(next) and turn it on later in Settings › \(SettingsPane.permissions.title).")
    }
}
