import SwiftUI
import AirlockCore

/// The Agents tab's list, as an inbox (`AgentInbox`): who needs you, who is
/// working, who has finished. A heading in the group's colour over one soft
/// card with a line a session, as the Calls tab draws a day.
///
/// Only ONE waiting session is open, with its question and the buttons that
/// answer it. The others wait as a line with "Answer", which opens them. They
/// carry no Approve of their own on purpose: a line shows a command cut short,
/// and an approval belongs where the whole of it can be read.
struct AgentInboxView: View {
    let sessions: [AgentSession]
    @Environment(AppModel.self) private var model
    @Environment(\.showsOnlyWaitingSessions) private var onlyWaiting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The waiting session the user opened by hand. Without one it is the
    /// session whose card the keys answer, which is the first.
    @State private var opened: String?
    @State private var showsAll = false
    /// The session whose conversation is open in place of the list.
    @State private var reading: String?

    private static let workingCap = 6
    private static let finishedCap = 3

    var body: some View {
        if let session = sessions.first(where: { $0.id == reading }) {
            AgentConversationView(session: session, back: { reading = nil })
        } else {
            list
        }
    }

    @ViewBuilder private var list: some View {
        let groups = AgentInbox.grouped(sessions)
        let waiting = groups[.needsYou] ?? []
        let working = onlyWaiting ? [] : groups[.working] ?? []
        let finished = onlyWaiting ? [] : groups[.finished] ?? []
        let open = waiting.first { $0.id == opened }?.id
            ?? waiting.first { $0.id == model.focusedGate?.sessionID }?.id
            ?? waiting.first?.id
        let hidden = max(0, working.count - Self.workingCap) + max(0, finished.count - Self.finishedCap)

        VStack(alignment: .leading, spacing: 0) {
            if !waiting.isEmpty {
                // The panel a question opened holds nothing else, so it needs
                // no heading to tell the groups apart.
                if !onlyWaiting { heading(.needsYou, waiting.count, Theme.needs) }
                card(waiting) { session in
                    if session.id == open {
                        InboxOpenItem(session: session, read: { reading = session.id })
                    } else {
                        InboxLine(session: session, tint: Theme.textSecondary, read: { reading = session.id }, answer: {
                            withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) { opened = session.id }
                        })
                    }
                }
            }
            if !working.isEmpty {
                heading(.working, working.count, Theme.running)
                card(working.prefix(showsAll ? working.count : Self.workingCap)) { session in
                    InboxLine(session: session, tint: Theme.running, read: { reading = session.id })
                }
            }
            if !finished.isEmpty {
                heading(.finished, finished.count, Theme.done)
                card(finished.prefix(showsAll ? finished.count : Self.finishedCap)) { session in
                    InboxLine(session: session, tint: Theme.textSecondary, read: { reading = session.id })
                }
            }
            if hidden > 0 {
                Button { showsAll.toggle() } label: {
                    Text(showsAll ? String(localized: "Show fewer") : String(localized: "\(hidden) more"))
                        .font(Theme.chrome(10.5, .semibold))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.airlock(.rounded(radius: 8)))
                .clickable()
            }
        }
        // A session arriving, leaving or moving between groups moves the
        // rows with Swap rather than rebuilding the list in place, so the
        // eye can tell which one changed (motion item 11).
        .animation(Motion.swap.animation(reduceMotion: reduceMotion),
                   value: [waiting.map(\.id), working.map(\.id), finished.map(\.id)])
    }

    /// One group's sessions in one card, a rule between them.
    private func card<Sessions: RandomAccessCollection, Row: View>(
        _ sessions: Sessions, @ViewBuilder row: @escaping (AgentSession) -> Row
    ) -> some View where Sessions.Element == AgentSession {
        VStack(spacing: 0) {
            ForEach(sessions) { session in
                if session.id != sessions.first?.id { InboxRule() }
                row(session)
                    .transition(Motion.swap.transition(reduceMotion: reduceMotion))
            }
        }
        .inboxCard()
    }

    private func heading(_ group: AgentInbox.Group, _ count: Int, _ tint: Color) -> some View {
        Text(AgentInbox.heading(group, count: count))
            .font(Theme.chrome(11, .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The thin rule between two rows.
struct InboxRule: View {
    var body: some View {
        Rectangle().fill(Theme.rowStroke).frame(height: 1)
    }
}

extension View {
    /// The soft card every tab draws its groups on. Clipped, so a hovered
    /// first or last row keeps the card's corners.
    func inboxCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return background(Theme.rowFill)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.rowStroke, lineWidth: 1))
    }
}

/// One session, one line: its name, what it says, how long ago.
private struct InboxLine: View {
    let session: AgentSession
    let tint: Color
    /// A click on the line: opens the session's conversation.
    let read: () -> Void
    /// Set on a waiting session: the button that opens it in place.
    var answer: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(InlineMarkdown.render(SessionCardText.title(of: session), size: 12.5))
                .font(Theme.chrome(12.5, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            if let line = AgentInbox.line(of: session) {
                Text(InlineMarkdown.render(line, size: 11.5))
                    .font(Theme.chrome(11.5))
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let answer {
                Button(action: answer) {
                    Text("Answer")
                        .font(Theme.chrome(11, .semibold))
                        .foregroundStyle(Theme.pill)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.textPrimary))
                        .contentShape(Capsule())
                }
                .buttonStyle(.airlock(.soften))
                .clickable()
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(SessionCardText.compactDuration(max(context.date.timeIntervalSince(session.lastActivity), 60)))
                        .font(Theme.chrome(10.5))
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 12)
        .background(isHovered ? Color.white.opacity(0.04) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: read)
        .keyPressable(cornerRadius: 6, inset: 0, perform: read)
        .clickable()
        .onHover { hovering in
            withAnimation(MotionEffect.pointer) { isHovered = hovering }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the conversation")
        .accessibilityAction(.default, read)
    }
}

/// The waiting session that is open: its name, then whatever answers it.
private struct InboxOpenItem: View {
    let session: AgentSession
    let read: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(InlineMarkdown.render(SessionCardText.title(of: session), size: 14))
                    .font(Theme.chrome(14, .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(meta(at: context.date))
                        .font(Theme.chrome(10.5))
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: read)
            .keyPressable(cornerRadius: 6, perform: read)
            .clickable()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the conversation")
            .accessibilityAction(.default, read)

            InboxAnswer(session: session)
        }
        .padding(12)
    }

    /// "storefront · iTerm · 11m": the folder only when the name above is not
    /// already it.
    private func meta(at now: Date) -> String {
        var parts: [String] = []
        let place = SessionCardText.place(of: session)
        if place != SessionCardText.title(of: session) { parts.append(place) }
        if let terminal = TerminalName.pretty(session.terminal?.app) { parts.append(terminal) }
        let since = session.startedAt ?? session.lastActivity
        parts.append(SessionCardText.compactDuration(max(now.timeIntervalSince(since), 60)))
        return parts.joined(separator: " · ")
    }
}

/// Whatever answers a waiting session: its card, its question, or the account
/// of one that went back to the terminal.
struct InboxAnswer: View {
    let session: AgentSession
    @Environment(AppModel.self) private var model
    @Environment(LicenseModel.self) private var license: LicenseModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let request = session.pendingPermission {
                PermissionCardView(session: session, request: request, holdsKeys: true)
            } else if let receipt = session.questionReceipt {
                QuestionReceiptView(session: session, receipt: receipt)
            } else if let ask = SessionCardText.handedBackAsk(of: session) {
                // A request that went back to its terminal (AGT-09): what it
                // asked, where it is asking now, and the way there.
                TerminalAskCard(ask: ask, note: SessionCardText.wentBack) { model.jump(to: session) }
            }
        }
    }
}
