import AirlockCore
import SwiftUI

/// What you see while holding the dictation key.
///
/// Dictation is the one feature with no visible surface of its own — you hold a
/// key somewhere else entirely and hope. Without this, "is it listening?" and
/// "did it hear me?" are unanswerable until the text either appears or doesn't,
/// which is far too late to do anything about.
///
/// The live text here is genuinely live: partial results stream in as you speak.
/// It is deliberately NOT typed into your document as it arrives. Volatile
/// results get replaced wholesale by the final — different casing, different
/// punctuation — so streaming into a text field would mean backspacing over text
/// this app does not own to correct itself. One drift in the count and it eats
/// your words instead of its own.
struct DictationOverlayView: View {
    /// How tall the transcript may grow. Passed in because the panel already
    /// computes the screen-derived budget and there is no reason for two
    /// answers to that question.
    var maxTranscriptHeight: CGFloat = 260
    /// The panel is closing behind what was just dismissed: keep drawing the
    /// last notice or card rather than what the model now says (nothing,
    /// which would be the bare listening strip). See
    /// `NotchUIState.holdDictationThroughCollapse`.
    var frozen = false

    @Environment(DictationModel.self) private var dictation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The two things that decide which card is up.
    private struct Shown: Equatable {
        var silent: DictationModel.SilentHold?
        var notice: DictationHoldNotice?
    }

    /// Recorded while live, so a frozen overlay has something to keep.
    @State private var lastShown = Shown()

    private var live: Shown {
        Shown(silent: dictation.heardNothing, notice: dictation.holdNotice)
    }

    private var shown: Shown { frozen ? lastShown : live }

    var body: some View {
        content
            .onChange(of: live, initial: true) { _, now in
                // Not while frozen: the change that froze it is the one
                // clearing the card this keeps on screen.
                if !frozen { lastShown = now }
            }
    }

    @ViewBuilder private var content: some View {
        if let silent = shown.silent {
            HeardNothingCard(silent: silent,
                             chooseInput: { dictation.chooseInput() },
                             dismiss: { dictation.dismissHeardNothing() })
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let notice = shown.notice {
                    HoldNoticeCard(notice: notice, fix: { dictation.fixHoldNotice() })
                        .transition(.opacity)
                }
                // Not under a notice for a hold that is over: the strip would
                // say "Tidying up…" over nothing.
                if shown.notice == nil || dictation.isActive {
                    listening
                }
            }
            .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: shown.notice)
        }
    }

    private var listening: some View {
        ListeningStrip(isListening: dictation.isListening,
                       isFinishing: dictation.isFinishing,
                       isLocked: dictation.isLockedOn,
                       keyGlyph: dictation.holdKeyGlyph,
                       route: dictation.route,
                       destinationName: dictation.destinationName,
                       liveText: dictation.liveText,
                       inputLevels: dictation.inputLevels,
                       maxTranscriptHeight: maxTranscriptHeight)
    }
}

/// A `DictationHoldNotice` as the notch draws it: the shared problem card,
/// so a dictation that could not record looks like every other problem in
/// the app (rule 6 of `docs/how-airlock-talks.md`).
///
/// Plain values in, like the card below, so the state gallery draws the
/// same card the notch does.
struct HoldNoticeCard: View {
    let notice: DictationHoldNotice
    var fix: () -> Void = {}

    var body: some View {
        ProblemCard(icon: notice.icon,
                    sentence: notice.sentence,
                    tone: notice.tone == .problem ? .needs : .note,
                    button: notice.fix?.button,
                    action: notice.fix == nil ? nil : fix,
                    face: Self.face(for: notice))
    }

    /// The cloud stands in for the icon in one place: where it was listening
    /// and came away with nothing, the same cloud that was just listening,
    /// puzzled. Every other notice is about the Mac, a permission or where the
    /// words went, and a face on those would be the app being cute about a
    /// setting.
    static func face(for notice: DictationHoldNotice) -> BloubExpression? {
        switch notice {
        case .nothingCaught: return .confused
        default: return nil
        }
    }
}

/// The hold that produced no audio at all — and which of the two that was.
///
/// It used to be one card saying the microphone was at fault, because the
/// only thing it looked at was the peak level. On a sub-second hold that is
/// the wrong half of the story: the app closed the window before the input
/// had started, and the card sent people to Settings to check hardware that
/// was working. `SilentCapture` decides which of these it was; this only
/// draws it. Plain values in, like `HoldNoticeCard`.
struct HeardNothingCard: View {
    let silent: DictationModel.SilentHold
    let chooseInput: () -> Void
    let dismiss: () -> Void

    var body: some View {
        let isInputFault = silent.cause == .inputProducedNothing
        // Amber is for the one that needs something changed. A hold that was
        // simply too short is guidance, and colouring it as a fault is how a
        // notice trains people to dismiss notices.
        let tint = isInputFault ? Theme.needs : Theme.running
        return HStack(alignment: .top, spacing: 12) {
            // The cloud, puzzled, where it listened and heard nothing. A hold
            // that was too short keeps its timer: there the cause is the
            // clock, and the glyph says so.
            if isInputFault {
                BloubView(expression: .confused, motion: .breathing, tint: BloubTint.attention.color)
                    .frame(width: 30, height: 30)
            } else {
                Image(systemName: "timer")
                    .font(.system(size: 15))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.14), in: .circle)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(isInputFault ? "Heard nothing" : "Too short")
                        .font(Theme.chrome(11, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(isInputFault ? "\(silent.device) stayed silent"
                                      : "let go before the microphone started")
                        .font(Theme.chrome(10))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }

                Text(isInputFault
                     ? "Airlock was listening, but no sound came in. Check that the right microphone is chosen, or hold the key again and speak closer."
                     : "The key came up before the microphone was ready. Bluetooth headphones take about a second to switch on their microphone, so hold a little longer and speak once the panel shows.")
                    .font(Theme.chrome(11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    // Prominent only when changing the input is actually the
                    // fix. On a short hold it is a detour, so it stays offered
                    // and stops being the answer.
                    OverlayCardButton(title: "Choose input…", prominent: isInputFault,
                                      tint: tint, perform: chooseInput)
                    OverlayCardButton(title: "Esc", prominent: false,
                                      tint: tint, perform: dismiss)
                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.rowFill, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(tint.opacity(0.4), lineWidth: 1)
        }
    }
}

/// The two cards' buttons.
private struct OverlayCardButton: View {
    let title: LocalizedStringKey
    let prominent: Bool
    var tint: Color = Theme.needs
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Text(title)
                .font(Theme.chrome(11, .semibold))
                .foregroundStyle(prominent ? tint : Theme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(prominent ? tint.opacity(0.16) : Color.white.opacity(0.06),
                            in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.airlock)
        // `.clickable()`, never a raw push and pop (review MOT-03): either
        // button takes the card away under the pointer, so hover-out never
        // came and the whole Mac kept a pointing hand.
        .clickable()
    }
}


struct ListeningStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isListening: Bool
    /// The key is up; the last words are still arriving.
    var isFinishing = false
    /// Locked on by a tap: the key is up and the caption says how to stop.
    var isLocked = false
    /// The dictation key's symbol, for that caption.
    var keyGlyph = "⌃"
    let route: DictationRoute
    let destinationName: String?
    let liveText: String
    /// Scaled readings, newest last (`MicLevel`).
    let inputLevels: [Double]
    var maxTranscriptHeight: CGFloat = 260

    /// The hold itself, redrawn on 2026-10-01 after the owner asked for "better
    /// notch views" for listening and transcribing.
    ///
    /// **No card, and nothing under it.** It was a bordered card above an
    /// emptied, full-height widget region, so a two-second hold opened the
    /// biggest dark panel the app draws. Now the panel is exactly this: the
    /// cloud moving with your voice, the words as they arrive, and one quiet line saying where
    /// they will go. The panel grows a line at a time as you speak, which reads
    /// as the words arriving rather than as the layout jumping.
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            indicator
                .frame(width: 44, height: 44, alignment: .bottom)
            VStack(alignment: .leading, spacing: 5) {
                transcript
                caption
            }
            // Centred on the cloud while short, so a lone "Tidying up…" sits
            // beside it rather than above it; longer words grow downward.
            .frame(minHeight: 44, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    /// The cloud alone, big enough to be the thing you look at, moving with
    /// your voice while the microphone is live and glancing about once it is
    /// off and the words are being tidied. See `ListeningBloub`.
    ///
    /// **No wave under it** (owner's gallery walk, 2026-10-05: "remove the
    /// wave form, make the cloud bigger and react to sound"). The wave was
    /// the meter and the cloud the character; now the cloud is both — it
    /// rises gently as you speak, so a cloud that stays still while you
    /// plainly speak still says "it cannot hear you".
    ///
    /// Bottom-aligned in a taller frame so the stretch has room above it and
    /// the words beside it never move.
    private var indicator: some View {
        ListeningBloub(isThinking: !isListening, level: levelScale, tint: tint)
            .frame(width: 40, height: 34)
    }

    private var tint: Color { Theme.running }

    /// Where the words are going, as one line: "Release to type into Notes",
    /// "Release to copy it", "Tidying up…".
    ///
    /// Type-or-copy comes from a focus probe — its worst case is a transcript
    /// on the clipboard rather than a sentence executed as keyboard shortcuts,
    /// which is why it is allowed to be a heuristic at all.
    private var caption: some View {
        HStack(spacing: 5) {
            if isListening && !isFinishing {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tint)
            } else {
                // Moving, because this pause is the one where a still "…"
                // read as the key having been missed (card B2).
                WaitingDots(tint: tint)
                    .scaleEffect(0.8)
                    .accessibilityHidden(true)
            }
            Text(captionText)
                .font(Theme.chrome(11))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
        }
        .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: captionText)
    }

    /// Split out of the view body: nesting a ternary inside an interpolation
    /// inside a ternary defeated the type-checker outright.
    private var captionText: String {
        guard isListening else {
            // The pause between letting go and anything happening is the model
            // working. Named, so it is not read as the app missing the key.
            return String(localized: "Tidying up…")
        }
        // Let go already: "Release to…" would be an instruction already
        // followed, and read as the key not having registered.
        if isFinishing { return String(localized: "Catching your last words…") }
        let destination = destinationName ?? String(localized: "the front app")
        // Locked on by a tap: nothing is held, so say how it ends.
        if isLocked {
            return route == .copy
                ? String(localized: "Tap \(keyGlyph) to copy it · Esc cancels")
                : String(localized: "Tap \(keyGlyph) to type into \(destination) · Esc cancels")
        }
        if route == .copy { return String(localized: "Release to copy it") }
        return String(localized: "Release to type into \(destination)")
    }

    private var symbol: String {
        return route == .copy ? "doc.on.clipboard" : "arrow.turn.down.right"
    }

    @ViewBuilder
    private var transcript: some View {
        if liveText.isEmpty {
            // Distinguishes "we are up and waiting" from "we heard nothing",
            // which look identical if the area is simply blank. Only while
            // listening: after release the caption's moving dots already say
            // it is working, and a grey "…" above them was a second, still set
            // of dots (owner, 2026-10-05: "remove that").
            if isListening {
                Text("Listening…")
                    .font(Theme.chrome(14, .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
        } else {
            // Grows with what you say up to the panel's budget, then keeps the
            // NEWEST words and lets the oldest fall off the top.
            //
            // No ScrollView: one is greedy vertically, so it claimed the full
            // budget whatever you had said and the panel ballooned on the first
            // word. `alignment: .bottom` does the whole job instead — the text
            // keeps its natural height, sits against the bottom of the frame,
            // and anything past the cap overflows upward where `clipped`
            // removes it.
            Text(liveText)
                .font(Theme.chrome(14, .medium))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(maxHeight: maxTranscriptHeight, alignment: .bottom)
                .clipped()
        }
    }

    /// The cloud moves with the last few readings averaged, so it follows the
    /// voice rather than every syllable.
    private var levelScale: CGFloat {
        let recent = inputLevels.suffix(3)
        guard !recent.isEmpty else { return 0 }
        return CGFloat(recent.reduce(0, +) / Double(recent.count))
    }
}
