import AppKit
import AirlockCore
import SwiftUI

/// "What each plan writes": the same made-up call on Free and on Pro
/// (`NotesComparisonSample`). Free keeps its transcript and a title; Pro
/// writes its notes. Opened by "See what Pro writes" beside a call without
/// notes, and from Settings › Plans. Lifetime is not shown: the app never
/// offers it.
///
/// What it shows was written once, by Pro's own model, and ships with the
/// app: opening it asks nothing of the network or of the Mac's model, and
/// none of the person's own calls is in it.
@MainActor
final class NotesComparisonWindowController {
    static let shared = NotesComparisonWindowController()

    private var window: NSWindow?
    private var hosting: NSHostingController<NotesComparisonView>?
    private var showPlans: @MainActor () -> Void = {}

    /// `plan` is the one this Mac is on: its tile says "Yours", and the foot
    /// offers Pro only to Free.
    func show(plan: AirlockPlan, showPlans: @escaping @MainActor () -> Void) {
        self.showPlans = showPlans
        let view = NotesComparisonView(plan: plan,
                                       close: { [weak self] in self?.window?.close() },
                                       showPlans: { [weak self] in self?.showPlans() })
        if let hosting {
            // Opened again, perhaps on another plan: start from its pick.
            hosting.rootView = view
        } else {
            let (window, hosting) = Self.makeWindow(view)
            window.centerOnNotchScreen()
            self.window = window
            self.hosting = hosting
        }
        if let window { DockPresenceController.shared.willShow(window) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The window `show` puts up, sized and laid out, not yet on screen.
    static func makeWindow(_ view: NotesComparisonView) -> (NSWindow, NSHostingController<NotesComparisonView>) {
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = String(localized: "What each plan writes")
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = NSColor(SettingsLook.ground)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.setContentSize(NotesComparisonView.size)
        hosting.view.layoutSubtreeIfNeeded()
        return (window, hosting)
    }
}

/// Two plan tiles across the top, each saying what it keeps of a call, how
/// much of it, and whether the voices were told apart; under them, what the
/// one picked keeps, as one readable page. The foot offers Pro to Free.
struct NotesComparisonView: View {
    static let size = NSSize(width: 840, height: 800)

    let plan: AirlockPlan
    let close: @MainActor () -> Void
    let showPlans: @MainActor () -> Void
    @State private var picked: AirlockPlan

    /// `picked` is the state gallery's; the window opens on Pro.
    init(plan: AirlockPlan, picked: AirlockPlan? = nil,
         close: @escaping @MainActor () -> Void, showPlans: @escaping @MainActor () -> Void) {
        self.plan = plan
        self.close = close
        self.showPlans = showPlans
        _picked = State(initialValue: picked ?? .pro)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.top, 34)
            HStack(alignment: .top, spacing: 10) {
                ForEach(AirlockPlan.offered, id: \.self) { tile in
                    NotesComparisonTile(plan: tile, picked: picked == tile, yours: plan == tile) {
                        picked = tile
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)
                .padding(.top, 18)
            ScrollView {
                Group {
                    if picked == .free {
                        NotesComparisonFreePage()
                    } else {
                        NotesComparisonPage(plan: picked)
                    }
                }
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
            }
            .scrollIndicators(.automatic)
            .id(picked)
            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)
            foot
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
        }
        .frame(minWidth: 720, minHeight: 560)
        .background(SettingsLook.ground)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What each plan writes")
                    .font(Theme.chrome(19, .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("The same \(NotesComparisonSample.minutes)-minute call on each plan. Pick one to see what it keeps. An example call, not one of yours.")
                    .font(Theme.chrome(13))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Button(action: close) {
                Label("Close", systemImage: "xmark")
                    .font(Theme.chrome(12.5, .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .clickable()
        }
    }

    /// Where each plan's words are kept and written, and Pro for Free.
    private var foot: some View {
        HStack(spacing: 10) {
            Text("Free keeps the transcript and gives the call a title, on your Mac. Pro writes the notes online, and no audio is kept.")
                .font(Theme.chrome(12))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if plan == .free {
                CallNotesOfferButton("Get Pro", tone: .pro, action: showPlans)
            }
        }
    }
}

/// One plan, as a tile to pick: its name and tag, what it keeps of a call
/// and where, how much of the call it heard, and whether each voice was
/// told apart. The picked one takes
/// its plan's colour.
private struct NotesComparisonTile: View {
    let plan: AirlockPlan
    let picked: Bool
    let yours: Bool
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let tint = PlanTag.tint(plan)
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Text(plan.label)
                        .font(Theme.chrome(15, .bold))
                        .foregroundStyle(Theme.textPrimary)
                    if plan != .free { PlanTag(plan) }
                    Spacer(minLength: 4)
                    if yours {
                        Text("Yours")
                            .font(Theme.chrome(10.5, .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                }
                fact(written, symbol: plan.notesOnline ? "cloud" : "laptopcomputer")
                    .padding(.top, 10)
                fact(heard, symbol: "waveform")
                    .padding(.top, 5)
                fact(voices, symbol: "person.2")
                    .padding(.top, 5)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(picked
                ? AnyShapeStyle(RadialGradient(colors: [tint.opacity(plan == .pro ? 0.16 : 0.20),
                                                        tint.opacity(0.03)],
                                               center: .topLeading, startRadius: 0, endRadius: 260))
                : AnyShapeStyle(Color.white.opacity(hovered ? 0.05 : 0.025))))
            .overlay(shape.strokeBorder(picked ? tint.opacity(plan == .free ? 0.5 : 0.45)
                                               : Color.white.opacity(0.08),
                                        lineWidth: picked ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .clickable()
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityHint("Shows \(plan.label)'s notes of the example call")
    }

    private func fact(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(picked ? PlanTag.text(plan) : Theme.textTertiary)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.chrome(12))
                .foregroundStyle(picked ? Theme.textPrimary.opacity(0.9) : Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var written: String {
        switch plan {
        case .free: String(localized: "A title, no notes")
        case .lifetime: String(localized: "On your Mac, basic model")
        case .pro: String(localized: "Notes online, the best model")
        }
    }

    /// Every plan heard the whole example: it is shorter than Free's limit.
    private var heard: String { String(localized: "The whole call") }

    /// Who said what, the same on every plan.
    private var voices: String { String(localized: "Each voice told apart") }
}

/// What Free keeps of the example call: a title and the transcript, and no
/// notes.
private struct NotesComparisonFreePage: View {
    private static let shown = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            box {
                head("Title", symbol: "textformat")
                Text(NotesComparisonSample.freeTitle)
                    .font(Theme.chrome(17, .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Written on your Mac. No notes and no to-dos.")
                    .font(Theme.chrome(12))
                    .foregroundStyle(Theme.textTertiary)
            }
            box {
                head("Transcript", symbol: "text.quote")
                ForEach(Array(NotesComparisonSample.opening(Self.shown).enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(line.who)
                            .font(Theme.chrome(12, .semibold))
                            .foregroundStyle(Theme.textTertiary)
                            .frame(width: 48, alignment: .leading)
                        Text(line.text)
                            .font(Theme.chrome(13))
                            .foregroundStyle(Theme.textPrimary.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("…and the rest of the call, word for word.")
                    .font(Theme.chrome(12))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }

    private func head(_ title: LocalizedStringKey, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(Theme.chrome(13, .semibold))
            .foregroundStyle(Theme.textSecondary)
    }
}

/// The picked plan's notes, as the notes window draws them.
private struct NotesComparisonPage: View {
    let plan: AirlockPlan

    var body: some View {
        let people = CallPeople.people(of: NotesComparisonSample.record)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(MeetingPage.cards(NotesComparisonSample.sections(plan)).enumerated()), id: \.offset) { _, card in
                switch card {
                case .section(let section):
                    CallNotesCard(call: nil, section: section, people: people)
                case .topics(let head, let topics):
                    CallNotesTopics(call: nil, head: head, topics: topics)
                }
            }
        }
    }
}
