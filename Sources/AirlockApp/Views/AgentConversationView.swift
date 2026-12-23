import SwiftUI
import AirlockCore

/// One agent's conversation, in the panel: what you said, what it said back,
/// and its busy work folded to a line (`Conversation`). Opened by a click on
/// the agent in the inbox, never by itself.
///
/// Reading works wherever the agent runs, since it comes from the transcript
/// file. Replying does not, so the box shows only where a typed line really
/// arrives (`ReplyRoute`); elsewhere there is the "Open in …" button and one
/// line saying replies are typed there.
struct AgentConversationView: View {
    let session: AgentSession
    let back: () -> Void
    /// Items to draw instead of reading the file (the state gallery).
    var preview: [Conversation.Item]?

    @Environment(AppModel.self) private var model
    @State private var read: [Conversation.Item] = []
    private static let bottom = "bottom"

    private var items: [Conversation.Item] { preview ?? read }
    private var isWorking: Bool { AgentInbox.group(of: session) == .working }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // "Open in …" that could not land says so here, where it was
            // pressed: the list's card is not on screen in a conversation.
            if let trouble = model.terminalTrouble {
                TerminalTroubleCard(trouble: trouble).padding(.bottom, 6)
            }
            InboxRule()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if items.isEmpty {
                            // No transcript to read (another agent, or the file
                            // has gone): the last exchange the session kept.
                            if let prompt = session.lastPrompt { bubble(prompt) }
                            if let response = session.lastResponse { MessageText(text: response) }
                        }
                        ForEach(items) { item in
                            switch item.kind {
                            case .you(let text): bubble(text)
                            case .agent(let text): MessageText(text: text)
                            case let .steps(count, changed, last):
                                note(Conversation.words(steps: count, filesChanged: changed, last: last),
                                     tint: Theme.textTertiary)
                            }
                        }
                        if isWorking {
                            note(SessionCardText.activity(of: session) ?? String(localized: "Working"),
                                 tint: Theme.running)
                        }
                        Color.clear.frame(height: 1).id(Self.bottom)
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 300)
                .onChange(of: items.last?.id) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                .onAppear { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
            if AgentInbox.group(of: session) == .needsYou {
                InboxRule()
                InboxAnswer(session: session).padding(.vertical, 10)
            } else if let route = ReplyRoute.route(for: session) {
                ReplyBox(route: route)
            } else if let why = ReplyRoute.whyNoBox(for: session) {
                // No box, and the reason: "Open in …" above goes there.
                InboxRule()
                Text(why)
                    .font(Theme.chrome(10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 12)
        // Again whenever the session moves, which is when the file has grown.
        .task(id: session.lastActivity) {
            guard preview == nil, let path = session.transcriptPath else { return }
            // A working agent moves several times a second: read once it
            // settles, and never let an older read land over a newer one.
            if !read.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            let items = await BlockingWork.run {
                Conversation.tail(atPath: path).map { Conversation.items(fromTail: $0) } ?? []
            }
            guard !Task.isCancelled else { return }
            read = items
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: back) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                    Text("Agents").font(Theme.chrome(11, .semibold))
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .clickable()
            .accessibilityLabel("Back to all agents")

            Text(InlineMarkdown.render(SessionCardText.title(of: session), size: 12.5))
                .font(Theme.chrome(12.5, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Button { model.jump(to: session) } label: {
                Text(TerminalName.pretty(session.terminal?.app).map { String(localized: "Open in \($0)") }
                     ?? String(localized: "Open"))
                    .font(Theme.chrome(11, .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .clickable()
        }
        .padding(.top, 6)
    }

    /// What you said: to the right, on a soft pill, as in any chat.
    private func bubble(_ text: String) -> some View {
        Text(text)
            .font(Theme.chrome(12))
            .foregroundStyle(Theme.textPrimary)
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.09)))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 60)
    }

    private func note(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(Theme.chrome(10.5))
            .foregroundStyle(tint)
            .lineLimit(1)
    }
}

/// The box a reply is typed in. Its own view, so typing redraws the box and
/// not the conversation above it.
private struct ReplyBox: View {
    let route: ReplyRoute
    @Environment(AppModel.self) private var model
    @State private var reply = ""
    @State private var sending = false

    var body: some View {
        HStack(spacing: 8) {
            TextField(String(localized: "Reply…"), text: $reply)
                .textFieldStyle(.plain)
                .font(Theme.chrome(12.5))
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.claudeCoral)
                .onSubmit(send)
                .disabled(sending)
            if !ReplyRoute.oneLine(reply).isEmpty {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.claudeCoral)
                }
                .buttonStyle(.plain)
                .clickable()
                .accessibilityLabel("Send reply")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.white.opacity(0.07)))
        .padding(.vertical, 8)
    }

    private func send() {
        guard !ReplyRoute.oneLine(reply).isEmpty, !sending else { return }
        sending = true
        Task {
            // Kept in the box when it could not be sent, so nothing typed is lost.
            if await model.reply(reply, by: route) { reply = "" }
            sending = false
        }
    }
}

/// An agent's message with the shape it was written in: paragraphs, list
/// items and headings on their own lines, code in the mono face.
private struct MessageText: View {
    private let lines: [Line]

    init(text: String) { lines = Self.lines(of: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                switch line {
                case .code(let code):
                    Text(code).font(Theme.code).foregroundStyle(Theme.textSecondary)
                case .item(let words):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(Theme.textTertiary)
                        Text(InlineMarkdown.render(words, size: 12))
                    }
                case .heading(let words):
                    Text(InlineMarkdown.render(words, size: 12)).fontWeight(.semibold).padding(.top, 2)
                case .plain(let words):
                    Text(InlineMarkdown.render(words, size: 12))
                }
            }
        }
        .font(Theme.chrome(12))
        .foregroundStyle(Theme.textPrimary)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private enum Line { case plain(String), item(String), heading(String), code(String) }

    private static func lines(of text: String) -> [Line] {
        var out: [Line] = []
        var inCode = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inCode.toggle(); continue }
            if inCode { out.append(.code(String(raw))); continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                out.append(.item(String(line.dropFirst(2))))
            } else if line.hasPrefix("#") {
                out.append(.heading(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
            } else if !line.isEmpty {
                out.append(.plain(line))
            }
        }
        return out
    }
}
