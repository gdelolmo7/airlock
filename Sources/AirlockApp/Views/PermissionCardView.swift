import SwiftUI
import AirlockCore

/// The approval card — shows the *actual* command or diff, not just a tool name,
/// so you approve with real context. Approve / Deny / Always route straight back
/// to the waiting agent.
struct PermissionCardView: View {
    let session: AgentSession
    let request: PermissionRequest
    /// Set by a list that draws only this card. See `ownsKeys`.
    let holdsKeys: Bool?
    @Environment(AppModel.self) private var model
    @Environment(NotchUIState.self) private var uiState
    /// For the key that gives the card the keyboard. Optional: the gallery
    /// and Settings' preview draw cards without it.
    @Environment(AgentsWidgetModel.self) private var agents: AgentsWidgetModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The ask, one question at a time, and the answers so far — see
    /// `QuestionWalk`. Rebuilt for every new request; see the `onChange` in
    /// `body`.
    @State private var walk: QuestionWalk
    /// Which labels are ticked on a `multiSelect` question, by question, so
    /// stepping back finds them where they were left. Reset on every new
    /// request.
    @State private var picks: [Int: Set<String>] = [:]
    /// The typed answer, for the rung of the ladder that is a field.
    @State private var draft: String = ""
    @FocusState private var draftFocused: Bool
    /// True for a moment after a newer request took this card in place — see
    /// `settle()`.
    @State private var settling = false
    @State private var settleGeneration = 0
    /// Which of the rules "Always" would save, picked with Narrower and
    /// Wider. Nil is the one it starts on (`RuleGeneralizer.preferredIndex`).
    @State private var ruleChoice: Int?
    /// Approve or Deny, just pressed: said on the card for a beat before it
    /// goes (`answer`).
    @State private var answered: PermissionDecision?

    init(session: AgentSession, request: PermissionRequest, holdsKeys: Bool? = nil) {
        self.session = session
        self.request = request
        self.holdsKeys = holdsKeys
        _walk = State(initialValue: QuestionWalk(request.questions))
    }

    /// One source of truth for "risky" — the same floor the policy engine uses.
    private var risk: RiskAssessor.Risk? { RiskAssessor.assess(request) }
    private var isRisky: Bool { risk != nil }

    /// Whether THIS card is the one the keys answer.
    ///
    /// **Two sessions waiting used to mean two cards bound to ⌘Y.** A key
    /// equivalent goes to whichever bound view SwiftUI finds first, which is
    /// view order rather than the card being read — so an approval could land
    /// on another session's command. Worse while a card was settling: a
    /// disabled button does not claim its shortcut, so ⌘Y aimed at the card
    /// that had just been promoted fell through to the other session's Approve.
    ///
    /// So exactly one card binds them, named once in `SessionState.focusedGate`
    /// — the first in display order, which is the card at the top of the panel.
    /// Every other card passes `nil` and claims nothing, and this one keeps its
    /// claim while it settles: the answers are swallowed there (see `answer`),
    /// never handed on.
    ///
    /// The inbox draws one card at a time and says so (`holdsKeys`): the keys
    /// answer the card on screen, also after "Answer" opened a later one.
    private var ownsKeys: Bool { holdsKeys ?? (model.focusedGate?.requestID == request.id) }

    /// A shortcut this card is allowed to claim, or nothing.
    private func key(_ shortcut: KeyboardShortcut) -> KeyboardShortcut? {
        ownsKeys ? shortcut : nil
    }

    /// Whether to PRINT the key equivalents.
    ///
    /// A `.keyboardShortcut` on a panel that is not key never fires, and this
    /// card appears without the panel taking the keyboard (deliberately: see
    /// `NotchController.focusPendingGate`). Printing "⌘Y" while ⌘Y does nothing
    /// is worse than printing nothing, so the labels appear only once the keys
    /// are live — and only on the card that owns them, which is what tells the
    /// reader which card they answer.
    private var showsShortcuts: Bool { uiState.keyboardHeld && ownsKeys }

    var body: some View {
        Group {
            if request.question != nil, let question = liveWalk.current {
                questionCard(question)
            } else {
                permissionCard
            }
        }
        // The walk, the draft and the picks belong to ONE ask. Without this they
        // survive into the next one, and the agent gets an answer assembled
        // from questions nobody read. Out here rather than on the question
        // card, because a newer gate can replace a question with a command and
        // back again without the card ever leaving the screen.
        .onChange(of: request.id) {
            walk = QuestionWalk(request.questions)
            picks = [:]
            draft = ""
            ruleChoice = nil
            answered = nil
            settle()
        }
    }

    /// A newer request in the same session takes the card IN PLACE, under the
    /// pointer, and a click already on its way — aimed at the card you had been
    /// reading — lands on one you have not seen. Every id check agrees it was
    /// meant for the new one, because that is what it hit. So for a moment
    /// after the card changes, its answers answer nothing, and look it.
    ///
    /// Only a change in place: a card that appears where there was none has no
    /// click on its way to it. A generation, so that a third request inside the
    /// window restarts it rather than being cut short by the second's timer.
    private func settle() {
        settleGeneration += 1
        let generation = settleGeneration
        // The dim fades in and out on Swap's timing (motion item 3): a snap
        // on the thing you are about to click reads as a glitch, a fade as
        // "wait". The 600 ms guard itself is unchanged.
        let fade = Motion.swap.animation(reduceMotion: reduceMotion)
        withAnimation(fade) { settling = true }
        Task { @MainActor in
            try? await Task.sleep(for: Self.settleDelay)
            if settleGeneration == generation { withAnimation(fade) { settling = false } }
        }
    }

    /// Longer than a click already in flight, shorter than anyone reading the
    /// new card would notice waiting.
    private static let settleDelay: Duration = .milliseconds(600)

    // MARK: - Question ("Claude asks")

    /// `walk`, as of THIS request.
    ///
    /// State outlives a change of request by one update — the `onChange` that
    /// rebuilds it runs after the body has already been drawn — and a card drawn
    /// from the previous ask's walk would show its question under this one's id.
    private var liveWalk: QuestionWalk {
        walk.questions == request.questions ? walk : QuestionWalk(request.questions)
    }

    /// The ticks on the question on screen.
    private var picked: Set<String> { picks[liveWalk.step] ?? [] }

    @ViewBuilder
    private func questionCard(_ question: QuestionPrompt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let counter = session.queueCounter {
                queueStrip(counter)
            }
            HStack(spacing: 5) {
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(question.header ?? String(localized: "\(session.agent.displayName) asks"))
                    .font(Theme.chrome(11, .semibold))
                if question.multiSelect {
                    // The one word that changes what every row below means. A
                    // checkbox is a weak signal on its own — it looks like a
                    // radio button at 12pt — so the mode is stated.
                    Text("Pick any")
                        .font(Theme.label)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                if let position = liveWalk.position {
                    Text(position)
                        .font(Theme.label)
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                        .accessibilityLabel("Question \(position)")
                }
                dismissButton
            }
            .foregroundStyle(Theme.running)

            // One subtree per question, so moving on starts the next one clean
            // rather than morphing the last one's rows into it.
            VStack(alignment: .leading, spacing: 8) {
                if let earlier = liveWalk.earlierAnswers {
                    earlierAnswersRow(earlier)
                }

                Text(question.question)
                    .font(Theme.chrome(12, .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Group {
                    if question.multiSelect {
                        multiSelectOptions(question)
                    } else {
                        singleSelectOptions(question)
                    }
                }
                // Not `.disabled`: see `answer`. The answers are swallowed
                // while settling, so the keys stay claimed by this card.
                .opacity(settling ? 0.45 : 1)
            }
            .id(liveWalk.step)
            // The next question rises in (motion item 4): the layout is the
            // same, so without it step 2 could pass for step 1 unchanged. The
            // one leaving goes at once, so the card never holds both.
            .transition(.asymmetric(insertion: Motion.swap.transition(reduceMotion: reduceMotion),
                                    removal: .identity))

            keyboardHint
            countdownLine
        }
    }

    /// What the earlier questions were answered with, and the way back to them.
    ///
    /// Moving on used to leave no trace: the next question replaced the last,
    /// and nothing said the first answer had registered. One quiet line, never
    /// more — a long answer is cut rather than pushing the question down.
    ///
    /// Back lives here, beside the answers it changes, and not in the header,
    /// where it sat against the counter and read as one phrase: "Back 2 of 2".
    private func earlierAnswersRow(_ earlier: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.running.opacity(0.8))
                Text(earlier)
                    .font(Theme.chrome(10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Answered: \(earlier)")
            // The full line, for when it was cut.
            .notchHint(earlier)

            Spacer(minLength: 0)

            Button(action: goBack) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 8, weight: .bold))
                    Text("Back")
                        .font(Theme.chrome(10.5, .semibold))
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 8)
                .frame(minHeight: 20)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.07)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.airlock)
            .clickable()
            // The answers give way to it, never the other way round.
            .fixedSize()
            .keyboardShortcut(key(KeyboardShortcut("[", modifiers: .command)))
            // Said, because "back" usually means "undo", and this keeps every
            // answer already given.
            .notchHint("Back to the previous question. Your other answers are kept.")
        }
    }

    /// Every answer comes through here — a click, a number key, the field,
    /// "None of them" — so each one steps the same way, and only the last one
    /// sends. A single-question ask is the degenerate case: its first answer is
    /// its last, and what is sent is exactly what always was.
    private func choose(_ answer: String) {
        guard !settling else { return }
        var next = liveWalk
        switch next.answer(answer) {
        case .next:
            withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) { walk = next }
            restoreDraft(next)
        case let .finished(reply):
            walk = next
            model.answer(session, choice: reply, answers: next.answersByQuestion)
        }
    }

    /// The card's own answers, guarded in one place.
    ///
    /// **A settling card swallows them rather than being disabled.** Disabling
    /// is what a click needs, and it is exactly wrong for the keys: a disabled
    /// button does not claim its shortcut, so ⌘Y meant for this card used to
    /// fall through to another session's Approve. The buttons still look
    /// unavailable — that is the opacity — and while they are, nothing they can
    /// say is delivered. See `settle()` and `ownsKeys`.
    ///
    /// **Approve and Deny say which they were before the card goes** (motion
    /// item 2). They used to end identically, so a click on the wrong one
    /// was learnt from the terminal. "Approved" or "Denied" settles in with
    /// Confirm for `answerBeat`, then the answer is sent. The session is the
    /// one CLICKED, so if the card changed in the beat (the request ended,
    /// a newer one took its place) `resolve` finds a different live gate and
    /// answers nothing, as for any click on a card that has moved on. The
    /// buttons stay in place, unseen, through the beat and keep the keys,
    /// and a second answer is swallowed like one on a settling card.
    private func answer(_ decision: PermissionDecision) {
        guard !settling, answered == nil else { return }
        // Which question is on screen, so that dismissing an ask of several
        // leaves an account of the one being read rather than the first.
        let step = request.question == nil ? nil : liveWalk.step
        guard decision == .allowOnce || decision == .deny else {
            // Ignoring hands the request back: nothing to confirm.
            model.resolve(session, decision, atQuestion: step)
            return
        }
        let clicked = session
        withAnimation(Motion.confirm.animation(reduceMotion: reduceMotion)) { answered = decision }
        Task { @MainActor in
            try? await Task.sleep(for: Self.answerBeat)
            model.resolve(clicked, decision, atQuestion: step)
            // Still here only if nothing was answered (the card was drawn
            // for a gate that had gone): the buttons come back.
            answered = nil
        }
    }

    /// How long "Approved" or "Denied" shows before the card goes: Confirm's
    /// settle, and no longer, so a queue of requests is not slowed.
    static let answerBeat: Duration = .milliseconds(350)

    /// "Approved ✓" in green or "Denied" in grey, where the buttons were and
    /// at their height, so nothing under the pointer moves.
    private func answeredRow(_ decision: PermissionDecision) -> some View {
        let approved = decision == .allowOnce
        return HStack(spacing: 6) {
            Image(systemName: approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .accessibilityHidden(true)
            Text(approved ? String(localized: "Approved") : String(localized: "Denied"))
                .font(Theme.chrome(12, .semibold))
        }
        .foregroundStyle(approved ? Theme.done : Theme.textSecondary)
        .frame(height: 26)
    }

    private func goBack() {
        var previous = liveWalk
        previous.back()
        withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) { walk = previous }
        restoreDraft(previous)
    }

    /// A typed answer comes back into the field it was typed in. A picked one
    /// needs nothing: its row shows it — see `optionRow`.
    private func restoreDraft(_ walk: QuestionWalk) {
        guard let question = walk.current, !question.multiSelect,
              let answer = walk.currentAnswer,
              !question.options.contains(where: { $0.label == answer }) else {
            draft = ""
            return
        }
        draft = answer
    }

    // MARK: - One answer

    /// Numbered, one-click answers — ⌘1…⌘9 pick without the mouse, once the
    /// panel actually holds the keyboard.
    @ViewBuilder
    private func singleSelectOptions(_ question: QuestionPrompt) -> some View {
        VStack(spacing: 4) {
            ForEach(Array(question.options.enumerated()), id: \.element.id) { index, option in
                let chosen = liveWalk.currentAnswer == option.label
                Button { choose(option.label) } label: {
                    optionRow(index: index, label: option.label, detail: option.detail, chosen: chosen)
                }
                .buttonStyle(.airlock)
                .clickable()
                .keyboardShortcut(optionKey(index))
                .accessibilityAddTraits(chosen ? [.isSelected] : [])
            }

            // The last rung is a field, not a choice.
            //
            // Always offered since 2026-10-01. It used to wait for the gate
            // hotkey, on the reasoning that a panel without the keyboard cannot
            // type — but clicking the field TAKES the keyboard
            // (`takeKeyboardForAnswer`), so it was never a dead end.
            //
            // ONE row since B3. A "Neither — I'll say" row above the field
            // opened the field it sat on top of, so the card offered the same
            // answer twice. Its key survives, on a button with no face, so the
            // number after the last option still lands in the field. A
            // question with nothing to pick is this field alone.
            if question.options.count < 9 {
                freeTextRow(placeholder: question.options.isEmpty
                            ? Self.wordsOnlyPlaceholder : Self.wordsPlaceholder)
                    .background {
                        Button {
                            uiState.takeKeyboardForAnswer()
                            draftFocused = true
                        } label: { EmptyView() }
                        .buttonStyle(.airlock)
                        .keyboardShortcut(optionKey(question.options.count))
                        .accessibilityHidden(true)
                    }
            }
        }
    }

    /// The field's words: an invitation beside options, the whole answer
    /// where there are none.
    static let wordsPlaceholder = String(localized: "None of these? Answer in your own words…")
    static let wordsOnlyPlaceholder = String(localized: "Answer in your own words…")

    private func freeTextRow(placeholder: String) -> some View {
        HStack(spacing: 6) {
            if showsShortcuts, Self.optionShortcut(index: liveWalk.current?.options.count ?? 9) != nil {
                Text("⌘\((liveWalk.current?.options.count ?? 0) + 1)")
                    .font(.system(size: 10 * Theme.textScale, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.running)
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Theme.running.opacity(0.16)))
            }
            TextField(placeholder, text: $draft)
                .textFieldStyle(.plain)
                .font(Theme.chrome(12))
                .foregroundStyle(Theme.textPrimary)
                .focused($draftFocused)
                .onSubmit(sendDraft)
                // Clicked straight into: the panel becomes key on its own for a
                // field, but this also marks the keyboard as the gate's, so it
                // is handed back once the card is answered.
                .onChange(of: draftFocused) { _, focused in
                    if focused { uiState.takeKeyboardForAnswer() }
                }

            Button(action: sendDraft) {
                Text("⌘↩")
                    .font(.system(size: 10 * Theme.textScale, weight: .bold, design: .rounded))
                    .foregroundStyle(draft.isEmpty ? Theme.textTertiary : Theme.running)
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Theme.running.opacity(draft.isEmpty ? 0 : 0.16)))
                    .contentShape(.rect)
            }
            .buttonStyle(.airlock)
            .clickable()
            .disabled(draft.isEmpty)
            .keyboardShortcut(key(KeyboardShortcut(.return, modifiers: .command)))
            .accessibilityLabel("Send answer")
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.white.opacity(0.05)))
    }

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        choose(text)
    }

    // MARK: - Several answers

    /// `QuestionPrompt.multiSelect` is parsed and stored by the decoder and has
    /// never been drawn: every ask rendered as one-shot buttons, so "unit tests
    /// and lint but not snapshots" could only be answered in the terminal.
    ///
    /// ⌘1…⌘9 TOGGLE here rather than answering — same keys, different verb,
    /// which is why the mode is spelled out at the top of the card.
    @ViewBuilder
    private func multiSelectOptions(_ question: QuestionPrompt) -> some View {
        VStack(spacing: 4) {
            ForEach(Array(question.options.enumerated()), id: \.element.id) { index, option in
                Button { toggle(option.label) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: picked.contains(option.label)
                              ? "checkmark.square.fill" : "square")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(picked.contains(option.label)
                                             ? Theme.running : Theme.textTertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(option.label)
                                .font(Theme.chrome(12, .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let detail = option.detail {
                                // Whole — see `optionRow`.
                                Text(detail)
                                    .font(Theme.chrome(10))
                                    .foregroundStyle(Theme.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 4)
                        if showsShortcuts, Self.optionShortcut(index: index) != nil {
                            Text("⌘\(index + 1)")
                                .font(.system(size: 10 * Theme.textScale, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.running)
                                .padding(.horizontal, 5).padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Theme.running.opacity(0.16)))
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.05)))
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.airlock)
                .clickable()
                .keyboardShortcut(optionKey(index))
                .accessibilityAddTraits(picked.contains(option.label) ? [.isSelected] : [])
            }

            HStack(spacing: 6) {
                Button { sendPicked(question) } label: {
                    // "Send" only on the last question, because only the last
                    // one sends — the others move on and keep the ticks.
                    // With nothing ticked it says what it is waiting for, in
                    // readable type. "Send 0" at 40% opacity was a button
                    // nobody could read, saying something nobody could send.
                    (Text(sendLabel)
                     + Text(showsShortcuts && !picked.isEmpty ? " ⌘↩" : "")
                        .foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.18).opacity(0.55)))
                        .font(Theme.chrome(12, .semibold))
                        .foregroundStyle(picked.isEmpty ? Theme.textSecondary
                                         : Color(red: 0.02, green: 0.13, blue: 0.18))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(picked.isEmpty ? Color.white.opacity(0.06) : Theme.running))
                        .contentShape(.rect)
                }
                .buttonStyle(.airlock)
                .clickable()
                .disabled(picked.isEmpty)
                .keyboardShortcut(key(KeyboardShortcut(.return, modifiers: .command)))

                // An explicit empty answer, and deliberately NOT Escape.
                // Escape ignores the question — it hands the ask back to the
                // agent's own prompt — and "run none of these" is a different
                // thing to say. Collapsing them would send silence where the
                // user meant no.
                Button { choose("None of them") } label: {
                    Text("None of them")
                        .font(Theme.chrome(12, .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        .contentShape(.rect)
                }
                .buttonStyle(.airlock(.rounded(radius: 8)))
                .clickable()
            }
            .padding(.top, 2)

            if showsShortcuts {
                Text("esc ignores")
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    /// "Send 2", "Next (1)" — or, with nothing ticked, what it needs.
    private var sendLabel: String {
        if picked.isEmpty { return Self.pickFirst }
        return liveWalk.isLast ? String(localized: "Send \(picked.count)") : String(localized: "Next (\(picked.count))")
    }

    static let pickFirst = String(localized: "Tick at least one")

    private func toggle(_ label: String) {
        picks[liveWalk.step, default: []].formSymmetricDifference([label])
    }

    /// Joined in the question's own order, not the order they were clicked —
    /// the agent reads this back as prose, and "lint and unit tests" for a list
    /// it wrote as "unit tests, lint" reads like a different answer.
    private func sendPicked(_ question: QuestionPrompt) {
        let ordered = question.options.map(\.label).filter { picked.contains($0) }
        guard !ordered.isEmpty else { return }
        choose(ordered.joined(separator: ", "))
    }

    /// One row of the ladder, shared by the agent's options and the free-text
    /// rung so they cannot drift apart.
    ///
    /// `chosen` marks the answer already given, for a question somebody has
    /// stepped back to.
    private func optionRow(index: Int, label: String, detail: String?, chosen: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if showsShortcuts, Self.optionShortcut(index: index) != nil {
                Text("⌘\(index + 1)")
                    // Scaled by hand rather than via `Theme.chrome`, which hardcodes
                    // `design: .default` — this keycap is deliberately rounded, and
                    // a straight conversion would have silently changed the face.
                    .font(.system(size: 10 * Theme.textScale, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.running)
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Theme.running.opacity(0.16)))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(Theme.chrome(12, .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    // Whole, wrapping. It was cut to one line, and the
                    // description is where an option says what it will
                    // actually do — the part worth reading before picking it.
                    // The height it costs is what the widget region scrolls for.
                    Text(detail)
                        .font(Theme.chrome(10))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if chosen {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.running)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(chosen ? Theme.running.opacity(0.12) : Color.white.opacity(0.05)))
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// ⌘1…⌘9 for the first nine rows, and nothing at all past them.
    ///
    /// It used to clamp — `min(index + 1, 9)` — so every option from the ninth
    /// on was bound to ⌘9 as well, while the keycap printed for the first nine
    /// only. One key answered several rows, and picked whichever the view
    /// offered it first.
    ///
    /// **The same answer decides whether the keycap is drawn**, so the two
    /// cannot drift into disagreeing again: a row with a key says so, and a row
    /// that says so has one.
    static func optionShortcut(index: Int) -> KeyboardShortcut? {
        guard index < 9 else { return nil }
        return KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
    }

    /// `optionShortcut`, claimed only by the card the keys belong to.
    private func optionKey(_ index: Int) -> KeyboardShortcut? {
        Self.optionShortcut(index: index).flatMap(key)
    }

    // MARK: - Permission

    /// "3 waiting": how many requests this session is holding, this card
    /// included, above everything else on it.
    ///
    /// Its own line, with its own mark, because a question with several parts
    /// counts its steps as "1 of 2" in its header — the same style, on purpose,
    /// and never in the same place, so that a queued question reads as "one of
    /// three requests" and "the first of its two parts" rather than as one
    /// number said twice. It counts down as each is answered, dismissed or
    /// ends; see `AgentSession.queueCounter` for why it no longer counts up.
    private func queueStrip(_ counter: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "square.stack")
                .font(.system(size: 9, weight: .semibold))
            Text(counter)
                .font(Theme.label)
                .monospacedDigit()
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.textSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(counter) — this card and the rest of the queue")
    }

    /// Ignoring is a legitimate answer: hand the decision back to the agent's
    /// own prompt (the same path the ask_timeout takes) instead of holding the
    /// island hostage until it expires.
    private var dismissButton: some View {
        Button {
            // While an Always is waiting to be saved, the X and Esc take it
            // back rather than handing the request away.
            if pendingAlways != nil { model.undoAlways(requestID: request.id) } else { answer(.deferred) }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.textTertiary)
                // Laid out at 20×20 and clicked over 24×24 (review A11Y-13):
                // the one that sits beside Approve, so the target grew, not
                // the drawing, and the card looks the same.
                .hitArea(drawn: CGSize(width: 20, height: 20))
        }
        .buttonStyle(.airlock(.pill()))
        .clickable()
        .keyboardShortcut(key(KeyboardShortcut(.escape, modifiers: [])))
        .notchHint("Ignore — the agent asks in its terminal instead")
        // An X with no name. "Ignore" is what it does; the hint is why that is
        // a real answer rather than a way of losing the request.
        .accessibilityLabel("Ignore")
        .accessibilityHint("Hands the decision back to the agent's own prompt")
        // Ignoring is an answer too — see `settle()` and `answer`.
        .opacity(settling ? 0.45 : 1)
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let counter = session.queueCounter {
                queueStrip(counter)
            }
            HStack(alignment: .top, spacing: 6) {
                content
                Spacer(minLength: 4)
                dismissButton
            }

            if let risk {
                riskLine(risk)
            }

            if let pending = pendingAlways {
                savingRow(pending)
            } else {
                HStack(spacing: 14) {
                    // One filled button, the rest plain words. A risky request
                    // turns the weights round: Deny is the filled
                    // button and Approve is tinted in the warning colour. The
                    // keys and the order stay put, so a hand that knows ⌘Y is not
                    // retrained — only the eye is told which one is the safe one.
                    actionButton(String(localized: "Approve"), shortcut: showsShortcuts ? "Y" : nil,
                                 fg: isRisky ? Theme.danger : Theme.pill,
                                 bg: isRisky ? Theme.danger.opacity(0.2) : Theme.textPrimary) { answer(.allowOnce) }
                        .keyboardShortcut(key(KeyboardShortcut("y", modifiers: .command)))
                    actionButton(String(localized: "Deny"), shortcut: showsShortcuts ? "N" : nil,
                                 fg: isRisky ? Theme.pill : Theme.textSecondary,
                                 bg: isRisky ? Theme.textPrimary : .clear) { answer(.deny) }
                        .keyboardShortcut(key(KeyboardShortcut("n", modifiers: .command)))
                    // Only where a rule would be honoured. The risk floor is read
                    // before any allow rule, so on a risky card "Always" wrote a
                    // rule that never fired and the card came back every time.
                    if request.offersAlways {
                        actionButton(String(localized: "Always"), shortcut: nil, fg: Theme.textSecondary,
                                     bg: .clear) {
                            guard !settling else { return }
                            model.alwaysAllow(session, rule: alwaysRule)
                        }
                        .notchHint(alwaysSentence.replacingOccurrences(of: "`", with: ""))
                    }
                    Spacer(minLength: 0)
                }
                .opacity(settling ? 0.45 : 1)
                .opacity(answered == nil ? 1 : 0)
                .accessibilityHidden(answered != nil)
                .overlay(alignment: .leading) {
                    if let answered {
                        answeredRow(answered)
                            .transition(Motion.confirm.transition(reduceMotion: reduceMotion))
                    }
                }

                if request.offersAlways {
                    alwaysLine
                }
            }

            keyboardHint
            countdownLine
        }
    }

    /// Which key answers this card, while the card does not hold the keyboard
    /// yet (A11Y-05). The card prints ⌘Y and ⌘N only once the keys work; the
    /// key that makes them work was said only to VoiceOver and in Settings.
    /// Read from the live binding, and never printed when it would not work:
    /// switched off, or not registered.
    @ViewBuilder
    private var keyboardHint: some View {
        if !uiState.keyboardHeld, ownsKeys, let agents, agents.hotkeyEnabled, agents.hotkeyError == nil {
            HStack(spacing: 5) {
                Image(systemName: "keyboard")
                    .font(.system(size: 9))
                    .accessibilityHidden(true)
                Text("\(agents.hotkey.displayName) to answer from the keyboard")
                Spacer(minLength: 0)
            }
            .font(Theme.chrome(10))
            .foregroundStyle(Theme.textSecondary)
            .accessibilityElement(children: .combine)
        }
    }

    /// The card's last minute: how long until the request goes back to the
    /// agent's own prompt (`GateCountdown`). Nothing before that, and nothing
    /// for a card whose deadline the bridge never gave. Under the buttons, so
    /// it never moves one from under the pointer.
    @ViewBuilder
    private var countdownLine: some View {
        if let deadline = model.gateDeadlines[request.id] {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = GateCountdown.secondsLeft(until: deadline, now: context.date)
                // Amber, the "needs you" colour, and rising in with Swap
                // (A11Y-08): it was the faintest grey on the card at the one
                // moment the app is about to give up on the person. Spoken
                // once when the minute starts (`NotchController.lastMinute`),
                // never re-read each second.
                VStack(alignment: .leading, spacing: 0) {
                    if let left {
                        HStack(spacing: 5) {
                            Image(systemName: "clock")
                                .font(.system(size: 9, weight: .semibold))
                            Text(GateCountdown.line(secondsLeft: left))
                                .monospacedDigit()
                            Spacer(minLength: 0)
                        }
                        .font(Theme.chrome(10, .medium))
                        .foregroundStyle(Theme.needs)
                        .accessibilityElement(children: .combine)
                        .transition(Motion.swap.transition(reduceMotion: reduceMotion))
                    }
                }
                .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: left != nil)
            }
        }
    }

    /// Why this card is red, in full view: it was a tooltip on a six-point
    /// dot, and the dot was the only warning on the card that the floor fired.
    private func riskLine(_ risk: RiskAssessor.Risk) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9, weight: .semibold))
            Text(risk.cardLine)
                .font(Theme.chrome(10.5, .medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.danger)
        .accessibilityElement(children: .combine)
    }

    /// What the agent asked for, all of it.
    ///
    /// **Approve approves the whole request, so the whole request is on the
    /// card.** It used to stop at five lines of a command (six of an edit's
    /// new text), and the rest — a heredoc's tail, a line after six blank
    /// ones — was approved unseen. Now a long one scrolls inside a box of a
    /// fixed height (`ScrollsWhenLong`), so the island is never a wall of
    /// text and never changes size under the pointer, and a short one looks
    /// exactly as it did. Characters that hide are drawn as marks
    /// (`RequestPreview.visible`).
    @ViewBuilder private var content: some View {
        if let command = request.command {
            HStack(alignment: .top, spacing: 6) {
                if isRisky {
                    // Six points of colour beside the command, which is tinted
                    // the same hue. The reason is said in words under it
                    // (`riskLine`) — it was only this dot's tooltip, so the
                    // floor firing was legible only to people who can see red.
                    Circle().fill(Theme.danger).frame(width: 6, height: 6).padding(.top, 5)
                        .accessibilityHidden(true)
                }
                let shown = RequestPreview.visible(command)
                ScrollsWhenLong(lines: RequestPreview.lineCount(shown)) {
                    Text(shown)
                        .font(Theme.code)
                        .foregroundStyle(isRisky ? Theme.danger : Theme.codeText)
                }
                .id(request.id)
            }
        } else if let heading = fileHeading {
            VStack(alignment: .leading, spacing: 7) {
                fileHeadingView(heading)
                changeBox
            }
        } else if !changeLines.isEmpty {
            // NotebookEdit: its own words for the headline, then the cell.
            VStack(alignment: .leading, spacing: 7) {
                Text(request.summary)
                    .font(Theme.chrome(12, .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                changeBox
            }
        } else {
            Text(request.summary)
                .font(Theme.chrome(12, .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .truncationMode(.tail)
        }
    }

    /// Which file, what kind of change, and where — with anything outside the
    /// session's project said in words. The headline used to be built and
    /// never drawn, so an edit card named no file at all, and a write over
    /// `~/.zshrc` looked like one to `src/a.swift`.
    private var fileHeading: RequestPreview.FileHeading? {
        let exists = request.toolName == "Write"
            ? request.target.map { FileManager.default.fileExists(atPath: $0) } : nil
        return RequestPreview.fileHeading(for: request, projectRoot: session.cwd,
                                          home: NSHomeDirectory(), fileExists: exists)
    }

    private func fileHeadingView(_ heading: RequestPreview.FileHeading) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: heading.change == .create ? "doc.badge.plus"
                      : heading.change == .replace || heading.change == .write ? "doc.text" : "pencil")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
                Text(heading.title)
                    .font(Theme.chrome(12, .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if heading.outsideProject {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Theme.needs)
                        .accessibilityHidden(true)
                    Text("Outside this project")
                        .foregroundStyle(Theme.needs)
                    Text(verbatim: "·")
                }
                Text(heading.place)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .notchHint(request.target ?? heading.place)
                Text(verbatim: "·")
                Text(heading.effect)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .font(Theme.chrome(10.5))
            .foregroundStyle(Theme.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    private var changeLines: [RequestPreview.ChangeLine] { RequestPreview.changeLines(for: request) }

    /// The change, old text then new, signed so the colour is never the only
    /// thing telling them apart.
    @ViewBuilder private var changeBox: some View {
        let lines = changeLines
        if !lines.isEmpty {
            ScrollsWhenLong(lines: lines.count) {
                Text(Self.changeText(lines))
                    .font(Theme.code)
            }
            .id(request.id)
        }
    }

    private static func changeText(_ lines: [RequestPreview.ChangeLine]) -> AttributedString {
        var text = AttributedString()
        for (index, line) in lines.enumerated() {
            var part: AttributedString
            switch line.kind {
            case .removed:
                part = AttributedString("− " + line.text)
                part.foregroundColor = Theme.danger.opacity(0.85)
            case .added:
                part = AttributedString("+ " + line.text)
                part.foregroundColor = Theme.done
            case .content:
                part = AttributedString(line.text)
                part.foregroundColor = Theme.codeText
            case .gap:
                part = AttributedString("⋯")
                part.foregroundColor = Theme.textTertiary
            }
            if index > 0 { text.append(AttributedString("\n")) }
            text.append(part)
        }
        return text
    }

    // MARK: - What "Always" saves

    /// Every rule "Always" could save for this request, narrowest first
    /// (`RuleGeneralizer.candidates`).
    private var alwaysCandidates: [RuleCandidate] { RuleGeneralizer.candidates(for: request) }

    private var alwaysIndex: Int {
        let candidates = alwaysCandidates
        let index = ruleChoice ?? RuleGeneralizer.preferredIndex(in: candidates, projectRoot: session.cwd)
        return min(max(index, 0), candidates.count - 1)
    }

    /// The rule "Always" will save: the one the line under the buttons says.
    private var alwaysRule: RuleCandidate { alwaysCandidates[alwaysIndex] }

    /// The rule goes in this project's rules when the session has a folder,
    /// and in the Everywhere rules when it has none — see `AppModel.resolve`.
    private var savesInProject: Bool { session.cwd != nil }

    private var alwaysSentence: String {
        RuleGeneralizer.sentence(for: alwaysRule, toolName: request.toolName, inProject: savesInProject)
    }

    private var pendingAlways: AppModel.PendingAlways? { model.pendingAlways[request.id] }

    /// What "Always" is about to save, in words, with the narrower and wider
    /// rules a click away.
    ///
    /// It was one ten-point grey line in rule syntax (`Always writes
    /// Bash(npm *)`), cut in the middle when long, with no other choice than
    /// the widest-but-one. Now it is a sentence, "Always allow any `npm test`
    /// command, in this project", and Narrower and Wider step through the
    /// rules that would also cover this request. They change the words in
    /// place: the line never opens a list, so nothing under the pointer
    /// moves. The rule itself, and where it is saved, are one hover away for
    /// whoever wants them.
    private var alwaysLine: some View {
        let candidates = alwaysCandidates
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "text.badge.checkmark")
                .font(.system(size: 9))
                .foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
            Text(InlineMarkdown.render(alwaysSentence, size: 10.5))
                .font(Theme.chrome(10.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .notchHint(ruleHelp)
            Spacer(minLength: 4)
            if candidates.count > 1 {
                stepButton(String(localized: "Narrower"), enabled: alwaysIndex > 0) {
                    ruleChoice = alwaysIndex - 1
                }
                stepButton(String(localized: "Wider"), enabled: alwaysIndex < candidates.count - 1) {
                    ruleChoice = alwaysIndex + 1
                }
            }
        }
        .accessibilityElement(children: .contain)
        .id(request.id)
    }

    /// The rule as the file will hold it, for whoever hovers to ask. Not for
    /// an MCP tool, whose rule is a machine name that says nothing.
    private var ruleHelp: String {
        if ToolPhrase.isMCP(request.toolName) { return alwaysSentence.replacingOccurrences(of: "`", with: "") }
        return savesInProject
            ? String(localized: "Saves the rule \(alwaysRule.text) in this project's rules")
            : String(localized: "Saves the rule \(alwaysRule.text) in your rules for every project")
    }

    private func stepButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.chrome(10.5, .semibold))
                .foregroundStyle(enabled ? Theme.textSecondary : Theme.textTertiary.opacity(0.6))
                .padding(.horizontal, 7)
                .frame(minHeight: 20)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.white.opacity(enabled ? 0.14 : 0.06), lineWidth: 1))
                .contentShape(.rect)
        }
        .buttonStyle(.airlock(.rounded(radius: 6)))
        .clickable()
        .disabled(!enabled)
        .fixedSize()
    }

    /// "Always" pressed: what is being saved, and Undo, until it is.
    ///
    /// In the place of the buttons and the line, at about their height, so
    /// Undo is where the eye already is and the card does not jump. Escape
    /// and the X undo too.
    private func savingRow(_ pending: AppModel.PendingAlways) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.done)
                    .accessibilityHidden(true)
                Text(InlineMarkdown.render(RuleGeneralizer.sentence(for: pending.rule, toolName: request.toolName,
                                                                     inProject: savesInProject), size: 12))
                    .font(Theme.chrome(12, .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                actionButton(String(localized: "Undo"), shortcut: nil, fg: Theme.pill, bg: Theme.textPrimary) {
                    model.undoAlways(requestID: request.id)
                }
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = max(Int(pending.savesAt.timeIntervalSince(context.date).rounded(.up)), 0)
                Text(left > 0 ? String(localized: "Saving and allowing this request in \(left) s")
                              : String(localized: "Saving…"))
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func actionButton(
        _ title: String, shortcut: String?, fg: Color, bg: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            (Text(title) + Text(shortcut.map { " ⌘\($0)" } ?? "").foregroundStyle(fg.opacity(0.55)))
                .font(Theme.chrome(12, .semibold))
                .foregroundStyle(fg)
                // A pill when it is filled; plain words otherwise, which
                // still get the pill's height so the row is one line.
                .padding(.horizontal, bg == .clear ? 0 : 14)
                .frame(height: 26)
                .background(Capsule().fill(bg))
                // INSIDE the label, not outside the Button. The button style
                // hit-tests the label's content, and a `.background` does not
                // extend that — so Approve/Deny/Always only clicked on their
                // text, with the padded rectangle around it inert. The option
                // rows above always had this; these three never did, and the
                // pointing-hand cursor is what finally made the dead zone
                // visible.
                .contentShape(.rect)
        }
        // Plain words get a pill on hover, reaching past them as a filled
        // button's padding would (review MOT-01: "Deny" and "Always" were
        // bare words, and nothing but the cursor said they were buttons).
        // A white pill cannot brighten, so it softens.
        .buttonStyle(.airlock(bg == .clear ? .pill(inset: 9) : bg == Theme.textPrimary ? .soften : .brighten))
        .clickable()
    }
}

/// A request's text at its own height when it is short, and in a box of a
/// fixed height that scrolls when it is long, with a line under it saying
/// there is more.
///
/// The height is measured, not guessed, and it is the text's own up to
/// `cap`: a box that grew when clicked would move the buttons out from under
/// the pointer, which the island never does. Short text gets no scroll bar
/// and no wheel, so the panel around it scrolls as before.
private struct ScrollsWhenLong<Content: View>: View {
    let lines: Int
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0

    /// About eight lines of code type.
    private var cap: CGFloat { 120 * Theme.textScale }
    private var isLong: Bool { height > cap + 0.5 }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ScrollView(.vertical) {
                content()
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollIndicators(isLong ? .visible : .hidden)
            .scrollDisabled(!isLong)
            .frame(height: min(max(height, 1), cap))

            if isLong {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 8, weight: .semibold))
                    Text(lines > 1 ? String(localized: "\(lines) lines · scroll to read them all")
                                   : String(localized: "Long · scroll to read all of it"))
                        .monospacedDigit()
                    Spacer(minLength: 0)
                }
                .font(Theme.chrome(10))
                .foregroundStyle(Theme.textTertiary)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
