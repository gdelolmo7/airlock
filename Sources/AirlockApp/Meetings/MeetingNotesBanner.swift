import AirlockCore
import SwiftUI

/// The call notes in the panel, above the widgets: the ask, the countdown,
/// the notes being taken (with a field to jot things down), then what the
/// notes say once they are written.
///
/// **Waits in the panel, never opens it.** Only a gate or a question may
/// expand the island by itself; this is neither, so the call pill carries a
/// mark instead (`CallPill`) and the notes are here when you look.
///
/// Neutral greys rather than the amber of the licence line: amber means
/// something is waiting on you, and notes never block anything. Purple is
/// Airlock taking notes, green the finished tick. No sound, ever: this sits
/// beside a call.
struct MeetingNotesBanner: View {
    let meetings: MeetingNotesModel

    var body: some View {
        switch meetings.flow.phase {
        case .idle:
            // A call that ended too short to keep says so, for as long as
            // it can still be kept: never dropped without a word.
            if meetings.flow.shortCall != nil {
                HStack(spacing: 7) {
                    Image(systemName: "text.badge.xmark")
                        .font(.system(size: 11, weight: .medium))
                    Text(CallNotesPanel.shortCallLine())
                        .font(Theme.chrome(11, .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    NotesPill("Keep this call", prominent: true) { meetings.keepShort() }
                    NotesClose { meetings.dismiss() }
                }
                .foregroundStyle(Theme.textSecondary)
                .modifier(BannerBox())
            } else if let off = meetings.flow.notesOff {
                // The call goes on and no notes are taken of it: said, with
                // the reason, for as long as that is true.
                HStack(spacing: 7) {
                    Image(systemName: "pencil.slash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityHidden(true)
                    NotesOffLine(off: off, meetings: meetings)
                    // With a call on, it stays for the call; without one,
                    // closing it is the only way it goes.
                    if !off.lastsUntilTheCallEnds { NotesClose { meetings.dismiss() } }
                }
                .modifier(BannerBox())
            }
        case .offering(let call):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: "pencil.line")
                        .font(.system(size: 11, weight: .medium))
                    Text("Take notes of \(meetings.callTitle(call))?")
                        .font(Theme.chrome(11, .medium))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    NotesPill("Take notes", prominent: true) { meetings.takeNotes() }
                    NotesPill("Always") { meetings.takeNotes(always: true) }
                        .notchHint("Takes notes of every call from now on, after a short countdown. Turn it off in the notes card or in Settings.")
                    NotesPill("Not now", quiet: true) { meetings.notNow() }
                }
                .foregroundStyle(Theme.textPrimary)
                Text(meetings.notesPlace.offerLine)
                    .font(Theme.chrome(10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                // On Free, the limit before the call, not at minute 55.
                if let limit = meetings.limitLine {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "clock")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(limit)
                            .font(Theme.chrome(10.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Theme.textTertiary)
                }
            }
            .modifier(BannerBox())
        case .startingSoon(let call, let startsAt):
            HStack(spacing: 7) {
                Image(systemName: "pencil.line")
                    .font(.system(size: 11, weight: .medium))
                TimelineView(.periodic(from: startsAt.addingTimeInterval(-MeetingNotesFlow.countdown), by: 1)) { context in
                    Text("Taking notes of \(meetings.callTitle(call)) in \(Self.secondsLeft(to: startsAt, at: context.date))…")
                        .font(Theme.chrome(11, .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                NotesPill("Start now", prominent: true) { meetings.startNow() }
                NotesPill("Skip", quiet: true) { meetings.skipCountdown() }
                    .notchHint(CallNotesCues.shared.workingStopKey
                        .map { String(localized: "Not this call · \($0)") } ?? String(localized: "Not this call"))
                // "Always" is why this is counting down: the way out of it is
                // here too, not only in Settings (review CALL-20).
                NotesPill("Not every call", quiet: true) { meetings.stopAlways() }
                    .notchHint("Turns off notes on every call, and skips this one")
            }
            .foregroundStyle(Theme.textPrimary)
            .modifier(BannerBox())
        case .recording(let call, let since):
            NotesBeingTaken(meetings: meetings, call: call, since: since,
                            firstStarted: meetings.flow.firstStarted ?? since)
                .modifier(NotesCardBox(live: !meetings.isPaused))
        case .writing(let call):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.mini)
                    // Free keeps a transcript: no notes are being written.
                    Text(meetings.notesPlace.writesNotes ? String(localized: "Writing your notes…")
                         : String(localized: "Saving the transcript…"))
                        .font(Theme.chrome(11, .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .layoutPriority(1)
                    Text("· \(meetings.listedTitle(call))")
                        .font(Theme.chrome(11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                if meetings.flow.endedBySleep {
                    Text(CallNotesPanel.stoppedBySleep)
                        .font(Theme.chrome(10.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                if meetings.flow.stoppedAtLimit, meetings.flow.notesOff?.reason != .sealFailed {
                    NotesOnPro(.stoppedAtLimit, meetings: meetings)
                }
                if meetings.flow.locked { NotesOnPro(.kept, meetings: meetings) }
                // Stopped while the call goes on, for a reason of its own.
                if let off = meetings.flow.notesOff, off.reason != .limit {
                    NotesOffLine(off: off, meetings: meetings)
                }
            }
            .modifier(BannerBox())
        case .ready(_, let call):
            NotesReady(meetings: meetings, title: meetings.listedTitle(call))
                .modifier(BannerBox())
        case .failed(let reason):
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 11, weight: .medium))
                Text(reason)
                    .font(Theme.chrome(11, .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                NotesClose { meetings.dismiss() }
            }
            .foregroundStyle(Theme.textSecondary)
            .modifier(BannerBox())
        }
    }

    /// The whole seconds before "Always" starts the notes, as the panel and
    /// the call pill count them: 3, 2, 1 and never 0, because at 0 the notes
    /// have started and the count is gone.
    static func secondsLeft(to startsAt: Date, at now: Date) -> Int {
        max(1, Int(startsAt.timeIntervalSince(now).rounded(.up)))
    }

    /// How long "Saved", "Marked…" and "Copied" stay before the line goes
    /// back to what it said.
    static let flashFor: Duration = .seconds(1.6)
}

// MARK: - Taking notes

/// Whether the jot field is being typed in. The clipboard's keys work across
/// the whole panel (Return pastes the row under the pointer), so it stands
/// aside while this is true.
@MainActor
enum CallNotesTyping {
    static var isActive = false
}

/// The notes while they are taken, as one card: the call's tile, its name
/// and how long, three buttons (the window, Pause, Stop), a field to jot
/// into with Mark at its end, and the heads-up for the first minute.
///
/// The transcript is in the window, a click away, not in the card: the card
/// keeps the size it started at, and what the other side says is not shown
/// in the panel to whoever is looking at the screen.
private struct NotesBeingTaken: View {
    let meetings: MeetingNotesModel
    let call: OngoingCall
    let since: Date
    /// When notes on this call first started, which the clock and the
    /// heads-up's minute count from: notes carried on after a drop or a
    /// sleep keep the transcript's times and do not offer the heads-up
    /// again (`MeetingNotesFlow.firstStarted`).
    let firstStarted: Date

    @State private var draft = ""
    @State private var flash: Flash?
    @State private var flashEnds: Task<Void, Never>?
    @State private var copied = false
    @State private var copiedEnds: Task<Void, Never>?
    /// Past the heads-up's minute. Set once, by a wait rather than a clock
    /// that ticks for the rest of the call.
    @State private var headsUpOver: Bool
    /// "Always", read where it is written, so turning it off here or in
    /// Settings shows at once.
    @AppStorage(MeetingNotesModel.autoStartKey) private var everyCall = false
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Flash: Equatable { case saved, marked }

    init(meetings: MeetingNotesModel, call: OngoingCall, since: Date, firstStarted: Date) {
        self.meetings = meetings
        self.call = call
        self.since = since
        self.firstStarted = firstStarted
        _headsUpOver = State(initialValue: !CallNotesPanel.showsHeadsUp(notesSince: firstStarted, now: Date()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            // A browser's sound is heard whole, so a video in another tab
            // ends up in the notes too: said, so it is no surprise.
            if CallGlyph.isBrowser(call.bundleID) {
                Text("Hearing everything \(call.appName) plays")
                    .font(Theme.chrome(10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .notchHint("A video playing in another tab is written down too")
            }
            // Paused, nothing is meant to reach the notes, so a side not
            // reaching them is no news.
            if !meetings.isPaused, let check = meetings.startCheck, check.isShowing {
                StartCheckStrip(check: check, inPerson: call.isInPerson, meetings: meetings)
            }
            if !meetings.isPaused { health }
            // Voices are on every plan, but the model comes by itself after
            // the first launch: until it is here, say why everyone is "Them".
            if meetings.voicesWaitForModel {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "person.2")
                        .font(.system(size: 9.5, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(CallVoiceModel.notHereYetLine)
                        .font(Theme.chrome(10.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.textSecondary)
            }
            jotField
            if !headsUpOver { headsUp }
            // With "Always" on, the way back, for the same first minute: the
            // card is where "Always" was pressed (review CALL-20).
            if !headsUpOver, everyCall { everyCallLine }
            // Free's last five minutes: said where the notes are, so the
            // stop at the limit is no surprise. Purple like the notes: amber
            // would say something waits on you, and nothing does.
            // Buying Pro now covers the whole call, so the way to it is here.
            if let word = meetings.limitWord, word == .stopsSoon || word == .locksSoon {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "clock")
                        .font(.system(size: 9.5, weight: .semibold))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(word.line)
                        Text(MeetingNotesFlow.LimitWord.upgradeNow)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .font(Theme.chrome(10.5))
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    NotesPill("See Pro", quiet: true) { meetings.showPlans() }
                        .notchHint("Opens Airlock's plans")
                }
                .foregroundStyle(CallsLook.saidText)
            }
            // Past it, still heard: what the notes cover, and the way to
            // the rest. Grey: news about the notes, nothing to answer.
            if meetings.limitWord == .stillListening {
                NotesOnPro(.stillListening, meetings: meetings)
            }
            // Pro bought past the limit: nothing more to buy, only when.
            if meetings.limitWord == .opensAfterCall {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "lock.open")
                        .font(.system(size: 9.5, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(MeetingNotesFlow.LimitWord.opensAfterCall.line)
                        .font(Theme.chrome(10.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .task(id: firstStarted) {
            let left = CallNotesPanel.headsUpWindow - Date().timeIntervalSince(firstStarted)
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            guard !Task.isCancelled else { return }
            headsUpOver = true
        }
        .onChange(of: typing) { _, now in CallNotesTyping.isActive = now }
        .onDisappear {
            flashEnds?.cancel()
            copiedEnds?.cancel()
            CallNotesTyping.isActive = false
        }
    }

    // MARK: The call, how long, and the controls

    private var header: some View {
        HStack(spacing: 10) {
            CallAppTile(kind: CallGlyph.kind(for: call), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(meetings.callTitle(call))
                    .font(Theme.chrome(13.5, .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                state
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 5) {
                // First, and in purple: the first person to try the notes
                // never found the window when it sat lower down.
                NotesIconButton("sidebar.right", label: "Open in a window", look: .window) {
                    meetings.openLiveWindow()
                }
                .notchHint("Watch the transcript in a window beside the call")
                if meetings.isPaused {
                    NotesIconButton("play.fill", label: "Resume", look: .prominent) { meetings.resume() }
                        .notchHint("Resume taking notes")
                } else {
                    NotesIconButton("pause.fill", label: "Pause") { meetings.pause() }
                        .notchHint("Nothing said until you resume is written down")
                }
                NotesIconButton("stop.fill", label: "Stop") { meetings.stop() }
                    .notchHint(CallNotesCues.shared.workingStopKey
                        .map { String(localized: "Stop taking notes and write them · \($0)") }
                        ?? String(localized: "Stop taking notes and write them"))
            }
        }
    }

    /// "Taking notes · 4 min" in purple with the breathing dot, or paused in
    /// grey with a hollow one, as on the call pill: nothing is written.
    @ViewBuilder
    private var state: some View {
        if meetings.isPaused {
            HStack(spacing: 5) {
                Circle()
                    .strokeBorder(Theme.textSecondary, lineWidth: 1.2)
                    .frame(width: 7, height: 7)
                Text("Paused · nothing is written down")
            }
            .font(Theme.chrome(11, .semibold))
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)
        } else {
            HStack(spacing: 5) {
                NotesBreathingDot(size: 7)
                TimelineView(.periodic(from: firstStarted, by: 1)) { context in
                    // How long, as the side window says it: "4:12" here
                    // would read as a time of day beside its lines.
                    // Past Free's limit the rest is still heard, and sealed.
                    // On Free, what is left beside it from the start.
                    let left = meetings.minutesLeft().map {
                        Text(verbatim: " · " + MeetingNotesFlow.minutesLeftWord($0)).foregroundColor(Theme.textTertiary)
                    } ?? Text(verbatim: "")
                    (Text(verbatim: (meetings.flow.locked ? String(localized: "Still listening")
                                                          : String(localized: "Taking notes"))
                          + " · " + CallsCard.length(from: firstStarted, to: context.date)) + left)
                        .monospacedDigit()
                }
            }
            .font(Theme.chrome(11, .semibold))
            .foregroundStyle(CallsLook.saidText)
            .lineLimit(1)
        }
    }

    // MARK: Jot something down, and Mark

    private var jotField: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 6) {
            TextField("Jot something…", text: $draft)
                .textFieldStyle(.plain)
                .font(Theme.chrome(11.5))
                .foregroundStyle(Theme.textPrimary)
                .focused($typing)
                .onSubmit(save)
                .notchHint("Return keeps the line in the notes, word for word")
            jotStatus
            // Paused, nothing from the last half-minute was written down
            // to mark. The field stays: a jot is the person's own words.
            if CallNotesPanel.offersMark(meetings.flow) {
                NotesMarkButton(marked: flash == .marked) { markIt() }
                    .notchHint("Marks the last \(Int(MeetingRecord.markReach)) seconds as important for the notes")
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(shape.fill(Color.white.opacity(0.06)))
        .overlay(shape.strokeBorder(Color.white.opacity(typing ? 0.2 : 0.08), lineWidth: 1))
    }

    /// "Saved" or "Marked…" for a moment, then how many lines are jotted.
    @ViewBuilder
    private var jotStatus: some View {
        Group {
            switch flash {
            case .saved:
                Text("Saved")
                    .transition(Motion.confirm.transition(reduceMotion: reduceMotion))
            case .marked:
                Text(CallNotesPanel.marked)
                    .transition(Motion.confirm.transition(reduceMotion: reduceMotion))
            case nil:
                if let jotted = CallNotesPanel.jotted(meetings.jotCount) {
                    Text(jotted)
                        .foregroundStyle(Theme.textTertiary)
                        .transition(Motion.confirm.transition(reduceMotion: reduceMotion))
                }
            }
        }
        .font(Theme.chrome(10.5))
        .foregroundStyle(Theme.textSecondary)
        .lineLimit(1)
        .fixedSize()
    }

    private func save() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let before = meetings.jotCount
        meetings.jot(text)
        // Said only when it was kept: notes that stopped a moment ago keep
        // nothing, and the line stays in the field to copy elsewhere.
        guard meetings.jotCount > before else { return }
        draft = ""
        show(.saved)
    }

    private func markIt() {
        guard meetings.mark() else { return }
        show(.marked)
    }

    private func show(_ shown: Flash) {
        flashEnds?.cancel()
        withAnimation(Motion.confirm.animation(reduceMotion: reduceMotion)) { flash = shown }
        flashEnds = Task { @MainActor in
            try? await Task.sleep(for: MeetingNotesBanner.flashFor)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.confirm.animation(reduceMotion: reduceMotion)) { flash = nil }
        }
    }

    // MARK: The heads-up, for the first minute

    @ViewBuilder
    private var headsUp: some View {
        if call.isInPerson {
            // No chat to paste into: said out loud, so nothing to copy.
            Text(CallNotesPanel.roomHeadsUp)
                .font(Theme.chrome(10.5))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            callHeadsUp
        }
    }

    /// Notes start by themselves on every call: say so, with "Turn off".
    /// The notes already being taken carry on.
    private var everyCallLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(CallNotesPanel.everyCallLine(page: SettingsPane.callNotes.title))
                .font(Theme.chrome(10.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            NotesPill("Turn off", quiet: true) { everyCall = false }
                .notchHint("Stops notes starting by themselves on every call. These notes carry on.")
        }
    }

    /// One short line and Copy: the line itself is what gets pasted, so the
    /// card doesn't spell it out (the pointer shows it).
    private var callHeadsUp: some View {
        HStack(spacing: 6) {
            Text("Tell the others you're taking notes")
                .font(Theme.chrome(10.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .notchHint(CallNotesPanel.headsUp)
            Spacer(minLength: 4)
            NotesPill(copied ? "Copied" : "Copy", quiet: true) {
                meetings.copyHeadsUp()
                copiedEnds?.cancel()
                copied = true
                copiedEnds = Task { @MainActor in
                    try? await Task.sleep(for: MeetingNotesBanner.flashFor)
                    guard !Task.isCancelled else { return }
                    copied = false
                }
            }
            .confirmSettle(when: copied)
            .notchHint("Copies \u{201C}\(CallNotesPanel.headsUp)\u{201D}, to paste into the call's chat")
        }
    }

    // MARK: Whether both sides are heard

    @ViewBuilder
    private var health: some View {
        // First: nothing said from here on is kept until it works again.
        if let saving = meetings.savingLine {
            Text(saving)
                .font(Theme.chrome(10.5))
                .foregroundStyle(Theme.needs)
                .fixedSize(horizontal: false, vertical: true)
        }
        if meetings.health.yoursMissing, meetings.microphoneRefused {
            // A refused microphone is the one cause that can be named, and
            // fixed from here. Not while the start check says it already.
            if !stripSaysRefusal {
                HStack(spacing: 6) {
                    note(call.isInPerson
                         ? "Nothing is being written down: Airlock isn't allowed to use the microphone."
                         : "Your side isn't being written down: Airlock isn't allowed to use the microphone.")
                    Spacer(minLength: 4)
                    NotesPill("Open Settings", quiet: true) { meetings.openMicrophonePermission() }
                }
            }
        } else if meetings.health.yoursMissing {
            // In the room the microphone is everybody, not one side.
            note(call.isInPerson
                 ? "The microphone isn't reaching Airlock. Nothing is being written down."
                 : "Your side isn't reaching Airlock. Only the other side is being written down.")
        }
        // The permission explains a missing other side, so it is said
        // instead of the plain line, not as well.
        if meetings.health.theirsNotAllowed {
            if !stripSaysRefusal {
                HStack(spacing: 6) {
                    note("The other side isn't reaching Airlock. It needs Screen & System Audio Recording.")
                    Spacer(minLength: 4)
                    NotesPill("Open Settings", quiet: true) { meetings.openAudioPermission() }
                }
            }
        } else if meetings.health.theirsMissing {
            note("The other side isn't reaching Airlock. Only your side is being written down.")
        }
    }

    /// The start check is on show with a refusal in it, and says it with
    /// its own button: the line below would say it twice.
    private var stripSaysRefusal: Bool {
        guard let check = meetings.startCheck else { return false }
        return check.isShowing && check.hasRefusal
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(Theme.chrome(10.5))
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Start check

/// "Writing down: you ✓ · them ✓" for the first seconds of call notes
/// (`CallStartCheck`). A refused side turns amber, with the one button that
/// fixes it and a line saying what is still being written down.
private struct StartCheckStrip: View {
    let check: CallStartCheck
    let inPerson: Bool
    let meetings: MeetingNotesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text("Writing down:")
                    .foregroundStyle(Theme.textPrimary)
                mark(inPerson ? "the room" : "you", check.you)
                if let them = check.them {
                    Text(verbatim: "·").foregroundStyle(Theme.textTertiary)
                    mark("them", them)
                }
                Spacer(minLength: 4)
                if check.hasRefusal {
                    NotesPill("Open System Settings") {
                        if check.you == .refused {
                            meetings.openMicrophonePermission()
                        } else {
                            meetings.openAudioPermission()
                        }
                    }
                }
            }
            .font(Theme.chrome(11, .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(check.hasRefusal ? Theme.needs.opacity(0.12) : Color.white.opacity(0.07)))
            if let advice {
                Text(advice)
                    .font(Theme.chrome(10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var advice: LocalizedStringKey? {
        if check.you == .refused {
            return inPerson
                ? "Switch Airlock on under Microphone. Nothing is being written down until then."
                : "Switch Airlock on under Microphone. Only the other side is being written down."
        }
        if check.them == .refused {
            return "Switch Airlock on under Screen & System Audio Recording. Your side is still being written down."
        }
        return nil
    }

    private func mark(_ who: LocalizedStringKey, _ mark: CallStartCheck.Mark) -> some View {
        HStack(spacing: 3) {
            Text(who)
            switch mark {
            case .heard: Image(systemName: "checkmark").accessibilityLabel(Text("heard"))
            case .refused: Image(systemName: "xmark").accessibilityLabel(Text("not allowed"))
            case .waiting: Image(systemName: "ellipsis").accessibilityLabel(Text("waiting"))
            }
        }
        .foregroundStyle(colour(mark))
    }

    private func colour(_ mark: CallStartCheck.Mark) -> Color {
        switch mark {
        case .heard: Theme.done
        case .refused: Theme.needs
        case .waiting: Theme.textSecondary
        }
    }
}

// MARK: - Ready

/// The notes, written: the first of the summary and of the to-dos, with
/// the whole of them a tap away, and any minutes left without notes. Notes
/// with nothing in them say only that they are ready.
private struct NotesReady: View {
    let meetings: MeetingNotesModel
    let title: String

    @State private var copied = false
    @State private var copiedEnds: Task<Void, Never>?

    var body: some View {
        let notes = CallNotesPanel.hasNotes(meetings.readyNotes) ? meetings.readyNotes : nil
        let tooLittle = meetings.readyOutcome == .tooLittleSaid
        let later = meetings.readyOutcome == .later
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if tooLittle {
                    // No tick: nothing was made. The same mark as a stretch
                    // the notes could not be written for, below.
                    Image(systemName: "text.badge.xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                        .accessibilityHidden(true)
                } else if later {
                    // No tick yet: the notes come later, online.
                    Image(systemName: "clock")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.done)
                }
                Text((CallNotesPanel.line(meetings.readyOutcome) ?? String(localized: "Notes ready"))
                     + " · \(title)")
                    .font(Theme.chrome(11, .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                // Still offered: the page keeps the transcript and anything
                // jotted, but it is not the news, so it is not the bright one.
                // A saved transcript with no notes opens as the call it is:
                // its page has nothing called notes on it.
                NotesPill(notes == nil && meetings.readySavedWhy != nil ? "Open call" : "Open notes",
                          prominent: !tooLittle) {
                    meetings.showNotes()
                }
                if notes != nil {
                    NotesPill(copied ? "Copied" : "Copy") { copy() }
                        .confirmSettle(when: copied)
                        .notchHint("Copies the notes, to paste anywhere")
                }
                NotesClose { meetings.dismiss() }
            }
            if meetings.flow.endedBySleep {
                Text(CallNotesPanel.stoppedBySleep)
                    .font(Theme.chrome(10.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            if meetings.flow.stoppedAtLimit, meetings.flow.notesOff?.reason != .sealFailed {
                NotesOnPro(.stoppedAtLimit, meetings: meetings)
            } else if meetings.flow.locked {
                NotesOnPro(.kept, meetings: meetings)
            }
            if let off = meetings.flow.notesOff, off.reason != .limit {
                NotesOffLine(off: off, meetings: meetings)
            }
            if let why = meetings.readySavedWhy {
                // Said with the tick, so a saved transcript is never taken
                // for notes. Quiet: the transcript is the news.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(why.line)
                        .font(Theme.chrome(10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    if why.offersPro {
                        NotesPill("See Pro", quiet: true) { meetings.showPlans() }
                            .notchHint("Opens Airlock's plans")
                    }
                }
            }
            if let waiting = meetings.readyWaiting {
                Text(MeetingNotesShown.line(waiting))
                    .font(Theme.chrome(10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notes {
                let lead = CallNotesPanel.summaryLead(notes.summary)
                if !lead.isEmpty {
                    Text(lead)
                        .font(Theme.chrome(10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let todos = CallNotesPanel.todos(notes.todos)
                if !todos.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(todos.lines.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "square")
                                    .font(.system(size: 8.5, weight: .medium))
                                    .foregroundStyle(Theme.textTertiary)
                                Text(line)
                                    .font(Theme.chrome(10.5))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                            }
                        }
                        if let more = todos.moreLine {
                            Text(more)
                                .font(Theme.chrome(10.5))
                                .foregroundStyle(Theme.textTertiary)
                                .padding(.leading, 15)
                        }
                    }
                }
                // Last, so the notes read first; but always shown, so the
                // to-dos above are not taken for the whole call.
                ForEach(Array(notes.unwritten.enumerated()), id: \.offset) { _, stretch in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "text.badge.xmark")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(Theme.textTertiary)
                            .accessibilityHidden(true)
                        Text(meetings.readyStartedAt.map { start in
                            stretch.sentence(clock: { CallsCard.time($0, into: start) })
                        } ?? stretch.sentence)
                            .font(Theme.chrome(10.5).italic())
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            // This month's online notes are used, so the Mac wrote these:
            // said once a month, as news rather than as a fault. On a Mac
            // that can't write notes, said every time, with the day they
            // will be written.
            if let until = meetings.readyAllowance {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(CloudNotesAllowance.message(until: until, macWrites: meetings.readyAllowanceMacWrites))
                        .font(Theme.chrome(10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    if CloudNotesAllowance.offersUpgrade {
                        NotesPill(CloudNotesAllowance.upgradeButton, quiet: true) { meetings.showPlans() }
                            .notchHint("Opens Plans in Settings")
                    }
                }
            }
        }
        .onDisappear { copiedEnds?.cancel() }
    }

    private func copy() {
        meetings.copyNotes()
        copiedEnds?.cancel()
        copied = true
        copiedEnds = Task { @MainActor in
            try? await Task.sleep(for: MeetingNotesBanner.flashFor)
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}

/// Under notes on Free, what Pro would have done, and the way to it.
/// Quiet grey: it is news about the notes, not something to answer.
private struct NotesOnPro: View {
    enum Said {
        /// Free's limit stopped the notes, being written or ready: how much
        /// was kept.
        case stoppedAtLimit
        /// Past Free's limit and still heard: the rest is sealed.
        case stillListening
        /// Locked notes, written or ready: how much is kept, and until when.
        case kept
    }

    let said: Said
    let meetings: MeetingNotesModel

    init(_ said: Said, meetings: MeetingNotesModel) {
        self.said = said
        self.meetings = meetings
    }

    private var line: String {
        switch said {
        case .stoppedAtLimit: MeetingNotesFlow.LimitWord.stopped.line
        case .stillListening: MeetingNotesFlow.LimitWord.stillListening.line
        case .kept:
            meetings.readyLocked.map { LockedCallWords.ready(minutes: $0.minutes, until: $0.until) }
                ?? MeetingNotesFlow.LimitWord.kept.line
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(line)
                .font(Theme.chrome(10.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            NotesPill("See Pro", quiet: true) { meetings.showPlans() }
                .notchHint("Opens Airlock's plans")
        }
    }
}

/// Why no notes are being taken of a call that goes on
/// (`MeetingNotesFlow.notesOff`), with the one way on: "Start again" where
/// starting can work, "See Pro" where Free's 60 minutes are what ran out.
private struct NotesOffLine: View {
    let off: MeetingNotesFlow.NotesOff
    let meetings: MeetingNotesModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(off.line)
                .font(Theme.chrome(10.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if off.reason.canStartAgain {
                // In the room, new notes can't start while the last are
                // still being written (`MeetingNotesFlow.handButton`).
                if !(off.call.isInPerson && meetings.handButton == .busy) {
                    NotesPill("Start again", prominent: true) { meetings.takeNotesAgain() }
                        .notchHint("Takes notes of this call again")
                }
            } else {
                NotesPill("See Pro", quiet: true) { meetings.showPlans() }
                    .notchHint("Opens Airlock's plans")
            }
        }
    }
}

// MARK: - Pieces

/// A small rounded button, as the licence line has them. The notch's Calls
/// tab uses it too, so the two ways into the notes look alike.
struct NotesPill: View {
    let title: Text
    var prominent = false
    var quiet = false
    let action: () -> Void

    init(_ title: LocalizedStringKey, prominent: Bool = false, quiet: Bool = false, action: @escaping () -> Void) {
        self.title = Text(title)
        self.prominent = prominent
        self.quiet = quiet
        self.action = action
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, prominent: Bool = false, quiet: Bool = false, action: @escaping () -> Void) {
        self.title = Text(title)
        self.prominent = prominent
        self.quiet = quiet
        self.action = action
    }

    var body: some View {
        title
            .font(Theme.chrome(11, .semibold))
            .foregroundStyle(quiet ? Theme.textSecondary : Theme.textPrimary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(quiet ? 0.04 : prominent ? 0.16 : 0.10)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(quiet ? 0.08 : 0.16), lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .clickable()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// A square button with a symbol: the card's window, Pause and Stop.
/// `.window` is in Airlock's purple, as the notes being taken are.
private struct NotesIconButton: View {
    enum Look { case plain, prominent, window }

    let symbol: String
    let label: LocalizedStringKey
    var look: Look = .plain
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.colorScheme) private var colorScheme

    init(_ symbol: String, label: LocalizedStringKey, look: Look = .plain, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.look = look
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: 28, height: 28)
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(edge, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(SinksWhenPressed())
        .onHover { inside in
            withAnimation(MotionEffect.pointer) { hovered = inside }
        }
        .clickable()
        .accessibilityLabel(label)
    }

    private var ink: Color {
        guard look == .window else { return Theme.textPrimary }
        return colorScheme == .dark ? LiveLook.liveText : LiveLook.windowTextOnLight
    }

    private var fill: Color {
        switch look {
        case .window: Theme.assistant.opacity(hovered ? 0.24 : 0.16)
        case .prominent: Color.white.opacity(hovered ? 0.22 : 0.16)
        case .plain: Color.white.opacity(hovered ? 0.14 : 0.08)
        }
    }

    private var edge: Color {
        switch look {
        case .window: Theme.assistant.opacity(0.45)
        case .prominent: Color.white.opacity(0.2)
        case .plain: Color.white.opacity(0.1)
        }
    }
}

/// Held down, the button sinks a little, so the click is answered before
/// whatever it does has come. A plain button's own press, not a drag
/// watcher: one of those was left holding the press when the island closed
/// under it, and the next click went to letting it go.
private struct SinksWhenPressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(MotionEffect.pointer, value: configuration.isPressed)
    }
}

/// Mark, at the end of the jot field: a bookmark, filled in purple for the
/// moment "Marked…" shows beside it.
private struct NotesMarkButton: View {
    let marked: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Image(systemName: marked ? "bookmark.fill" : "bookmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(marked ? CallsLook.saidText : hovered ? Theme.textPrimary : Theme.textSecondary)
            .frame(width: 22, height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(hovered ? 0.08 : 0)))
            .hitArea(drawn: CGSize(width: 22, height: 20))
            .onTapGesture(perform: action)
            .onHover { inside in
                withAnimation(MotionEffect.pointer) { hovered = inside }
            }
            .clickable()
            .accessibilityLabel("Mark")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

private struct NotesClose: View {
    let action: () -> Void

    var body: some View {
        Image(systemName: "xmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Theme.textTertiary)
            .hitArea(drawn: CGSize(width: 18, height: 18))
            .onTapGesture(perform: action)
            .clickable()
            .notchHint("Close")
            .accessibilityLabel("Close")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// The card notes are taken in: Airlock's purple while they are, as on the
/// call pill; grey while paused, when nothing is written.
private struct NotesCardBox: ViewModifier {
    let live: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(live
                ? AnyShapeStyle(LinearGradient(colors: [Theme.assistant.opacity(0.14), Theme.assistant.opacity(0.05)],
                                               startPoint: .leading, endPoint: .trailing))
                : AnyShapeStyle(Color.white.opacity(0.06))))
            .overlay(shape.strokeBorder(live ? Theme.assistant.opacity(0.28) : Color.white.opacity(0.08),
                                        lineWidth: 1))
    }
}

/// The licence line's box, in grey.
private struct BannerBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.06)))
    }
}

extension EnvironmentValues {
    /// The call pill's mark for call notes, set where the compact island is
    /// drawn so `CallPill` needs no model.
    @Entry var callNotesMark: MeetingNotesFlow.PillMark = .none
    /// What the pill says beyond the notes' mark, and since when (`CallPill`).
    @Entry var callNotesLimit: CallNotesLimit?
}

/// What the call pill says beyond the notes' mark (`CallPillNotice`: Free's
/// limit, notes that stopped, a side not heard), as the pill gets it.
struct CallNotesLimit: Equatable {
    let notice: CallPillNotice
    let since: Date

    init(notice: CallPillNotice, since: Date) {
        self.notice = notice
        self.since = since
    }

    /// Free's word about the notes' limit.
    init(word: MeetingNotesFlow.LimitWord, since: Date) {
        self.init(notice: .limit(word), since: since)
    }

    /// Whether the closed notch still says it at `now`.
    func shows(at now: Date) -> Bool {
        let shown = now.timeIntervalSince(since)
        return shown >= 0 && shown < CallPillNotice.wordFor
    }
}
