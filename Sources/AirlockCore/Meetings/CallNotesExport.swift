import Foundation

/// A call's notes made ready to share (release F, row F1): saved as
/// Markdown or a PDF, copied for Slack, or sent in an email.
///
/// **What goes out is what the call's page shows, and nothing it doesn't.**
/// It is read from the same page and record the Calls window draws, through
/// the same readers (`MeetingPage`, `CallNotesNotice`, `MeetingNotesShown`),
/// so a Free call shares its title, its transcript and the line that notes
/// are on Pro, and a Pro call its notes and to-dos. The person's edits are
/// the page, so they go too. Two things the page shows stay on the Mac:
/// the words to check, which are a question for the person with buttons,
/// and the buttons and offers themselves.
///
/// A sealed part (a Free call past its 60 minutes, `LockedPart`) is never
/// in the words to begin with; a line at or past the lock is left out here
/// as well, whatever the record holds.
///
/// Headings and Airlock's own lines are in the app's language, as the
/// window draws them; names are as the page shows them.
public enum CallNotesExport {
    // MARK: What is shared

    public struct Content: Equatable, Sendable {
        /// The call's name, as the window's header says it.
        public var title: String
        /// "Thursday, 8 October 2026 · 14:30–15:12 · 42 min": a whole date,
        /// since a file outlives "Today".
        public var when: String
        /// "On the call: You and Ana"; nil when nobody is known.
        public var people: String?
        /// The lines under the date the window draws as notices: how much
        /// of the call the transcript covers, why there are no notes yet.
        public var notices: [String]
        /// What the window's card says on a page without notes: "Notes and
        /// to-dos are on Pro" on Free.
        public var noNotes: String?
        public var sections: [Section]
        /// The foot: who wrote the notes, and that AI can be wrong.
        public var closing: [String]
        /// Nil when the person left it out.
        public var transcript: [Turn]?
    }

    public struct Section: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case summary, todos, topics, other }
        /// In the app's language; nil for the lines above the first heading.
        public var heading: String?
        public var kind: Kind
        public var lines: [Line]
    }

    public enum Line: Equatable, Sendable {
        /// A paragraph, in the page's Markdown.
        case text(String)
        /// `checked` nil for a plain bullet. `time` is the time of day it
        /// was said, as the window's chip says it.
        case item(String, checked: Bool?, owner: String?, time: String?)
        /// A topic's own heading, "1. Price and plans".
        case topic(String, time: String?)
    }

    public enum Turn: Equatable, Sendable {
        case said(who: String, time: String, text: String)
        /// A pause, or a change of language: the transcript's own line.
        case mark(String)

        /// Who said it; nil for a mark.
        public var who: String? {
            if case .said(let who, _, _) = self { return who }
            return nil
        }
    }

    /// Whether the transcript goes with the notes unless the person says
    /// otherwise: only where it is all there is (Free, or no notes yet).
    /// With the page not read yet (a row of the list), what the record
    /// says the page was written as.
    public static func includesTranscriptByDefault(record: MeetingRecord, page: String?) -> Bool {
        if let page { return !MeetingFiles.hasNotes(page) }
        guard let writer = record.notesWriter else { return false }
        return MeetingFiles.titleOnlyLines(writer) != nil || writer.noNotesYet != nil
    }

    /// What `page`, the notes of `record`, shows. `onPro`: the plan now
    /// writes notes online, so a Free call's card isn't selling Pro.
    public static func content(of record: MeetingRecord, page: String?, includeTranscript: Bool,
                               onPro: Bool = false, calendar: Calendar = .current) -> Content {
        let time = { (seconds: TimeInterval) in CallsCard.time(seconds, into: record.startedAt, calendar: calendar) }
        var content = Content(title: MeetingFiles.title(of: record), when: when(record, calendar: calendar),
                              people: CallPeople.line(CallPeople.people(of: record), count: CallPeople.count(of: record))
                                .map { String(localized: "On the call: \($0)") },
                              notices: [], noNotes: nil, sections: [], closing: [],
                              transcript: includeTranscript ? transcript(of: record, time: time) : nil)
        guard let page else { return content }

        let placed = MeetingPage.placed(page: page, header: MeetingFiles.header(of: record, timeZone: calendar.timeZone))
        let read = MeetingPage.sections(placed)
        let split = CallNotesNotice.split(read.sections)
        content.notices = split.notices.compactMap(notice)
        let empty = MeetingFiles.hasNotes(page) ? nil : CallNotesOffers.empty(of: page)
        content.noNotes = empty.map { empty in
            switch empty {
            case .notesOnPro: onPro ? String(localized: "No notes yet for this call")
                : String(localized: "Notes and to-dos are on Pro")
            case .turnOnAppleIntelligence: String(localized: "Turn on Apple Intelligence to get notes and to-dos")
            case .cantWriteNotes: String(localized: "This Mac can't write notes itself")
            }
        }
        for card in MeetingPage.cards(split.sections) {
            switch card {
            case .section(let section):
                guard section.heading != MeetingFiles.wordsHeading else { continue }
                let kind: Section.Kind = switch section.heading ?? "" {
                case MeetingFiles.summaryHeading: .summary
                case MeetingFiles.todosHeading: .todos
                default: .other
                }
                let lines = section.lines.compactMap { line(of: $0.block, time: time) }
                guard section.heading != nil || !lines.isEmpty else { continue }
                content.sections.append(Section(heading: section.heading.map(MeetingNotesShown.heading),
                                                kind: kind, lines: lines))
            case .topics(let head, let topics):
                var lines = head.lines.compactMap { line(of: $0.block, time: time) }
                for topic in topics {
                    if let heading = topic.heading, let read = MeetingPage.topic(heading) {
                        lines.append(.topic("\(read.number). \(read.title)", time: read.at.map(time)))
                    } else if let heading = topic.heading {
                        lines.append(.topic(heading, time: nil))
                    }
                    lines += topic.lines.compactMap { line(of: $0.block, time: time) }
                }
                content.sections.append(Section(heading: head.heading.map(MeetingNotesShown.heading),
                                                kind: .topics, lines: lines))
            }
        }
        // The window draws no foot under the card of a page without notes.
        if empty == nil {
            content.closing = read.closing.compactMap { line in
                guard case .paragraph(let text) = line.block else { return nil }
                return MeetingNotesShown.line(text)
            }
        }
        return content
    }

    /// One line of the page as the window shows it, or nil for one it
    /// draws as nothing.
    private static func line(of block: MeetingPage.Block, time: (TimeInterval) -> String) -> Line? {
        switch block {
        case .paragraph(let text):
            let shown = withoutTabPointer(MeetingNotesShown.line(text))
            return shown.isEmpty ? nil : .text(shown)
        case .item(let text, let checked, let owner, let at):
            return .item(text, checked: checked, owner: owner.map(MeetingRecord.shownLabel), time: at.map(time))
        case .unwritten(let from, let to):
            return .text("_" + MeetingNotesShown.unwritten(MeetingNotes.Stretch(start: from, end: to), clock: time) + "_")
        case .heading(let text, _):
            return .topic(MeetingNotesShown.heading(text), time: nil)
        case .rule:
            return nil
        }
    }

    /// "The full transcript is in the Transcript tab." points at the window,
    /// and means nothing in a file or a message.
    private static func withoutTabPointer(_ text: String) -> String {
        let pointer = String(localized: "The full transcript is in the Transcript tab.")
        var text = text
        for form in [pointer, "_\(pointer)_"] where text.hasSuffix(form) {
            text = String(text.dropLast(form.count))
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// A notice's words, whole: the window drops "No notes yet." beside its
    /// icon, a file can't.
    private static func notice(_ notice: CallNotesNotice) -> String? {
        switch notice {
        case .cover(let text), .allowanceUsed(let text), .improvedOnline(let text), .gaveUp(let text):
            return MeetingNotesShown.line(text)
        case .waitingForAllowance(let rest), .waitingForService(let rest), .waitingForNetwork(let rest),
             .waitingForPayment(let rest):
            return MeetingNotesShown.line(MeetingFiles.noNotesYet + " " + rest)
        case .noModel:
            return nil
        // A word to the person about their plan, not part of the notes they
        // pass on.
        case .freeTry:
            return nil
        }
    }

    /// What the Transcript tab shows, with names as it shows them, never a
    /// line at or past a sealed part's start.
    private static func transcript(of record: MeetingRecord, time: (TimeInterval) -> String) -> [Turn] {
        let lock = record.locked?.from
        return MeetingTimeline.entries(of: record).compactMap { entry in
            switch entry {
            case .speech(let turn, _):
                if let lock, turn.start >= lock || turn.end > lock { return nil }
                return .said(who: MeetingRecord.shownLabel(record.label(for: turn)), time: time(turn.start),
                             text: turn.text)
            case .jot(let jot):
                return .said(who: String(localized: "Your note"), time: time(jot.at), text: jot.text)
            case .pause(let pause):
                return .mark(MeetingTimeline.pauseLabel(pause, clock: time))
            case .language(let listening):
                return .mark(MeetingTimeline.languageLabel(listening, clock: time))
            }
        }
    }

    /// "Thursday, 8 October 2026 · 14:30–15:12 · 42 min".
    static func when(_ record: MeetingRecord, calendar: Calendar) -> String {
        let style = Date.FormatStyle(date: .complete, time: .omitted, locale: calendar.locale ?? .current,
                                     calendar: calendar, timeZone: calendar.timeZone)
        let day = record.startedAt.formatted(style)
        guard let end = record.shownEnd else {
            return "\(day) · \(CallsCard.time(record.startedAt, calendar: calendar))"
        }
        return "\(day) · \(CallsCard.clock(from: record.startedAt, to: end, calendar: calendar))"
            + " · \(CallsCard.length(from: record.startedAt, to: end))"
    }

    /// "2026-10-08 – Budget review.md": the day first, so the files sort by
    /// it, and nothing a file name can't carry.
    public static func fileName(for record: MeetingRecord, extension ext: String,
                                calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: record.startedAt)
        let name = MeetingFiles.safe(MeetingFiles.title(of: record))
        return (name.isEmpty ? day : "\(day) – \(name)") + "." + ext
    }

    // MARK: Markdown

    /// The whole of it as a Markdown file.
    public static func markdown(_ content: Content) -> String {
        var blocks: [String] = ["# " + MarkdownCopy.escaped(content.title)]
        blocks.append(([content.when] + (content.people.map { [$0] } ?? [])).joined(separator: "  \n"))
        blocks += content.notices.map(italic)
        if let noNotes = content.noNotes { blocks.append(italic(noNotes)) }
        for section in content.sections {
            if let heading = section.heading { blocks.append("## " + heading) }
            var list: [String] = []
            func flush() {
                if !list.isEmpty { blocks.append(list.joined(separator: "\n")) }
                list = []
            }
            for line in section.lines {
                switch line {
                case .text(let text):
                    flush()
                    blocks.append(text)
                case .item(let text, let checked, let owner, let time):
                    let box = checked.map { $0 ? "[x] " : "[ ] " } ?? ""
                    list.append("- " + box + text + (owner.map { " — " + $0 } ?? "") + (time.map { " · " + $0 } ?? ""))
                case .topic(let title, let time):
                    flush()
                    blocks.append("### " + title + (time.map { " · " + $0 } ?? ""))
                }
            }
            flush()
        }
        if !content.closing.isEmpty {
            blocks.append("---")
            blocks += content.closing
        }
        if let transcript = content.transcript, !transcript.isEmpty {
            blocks.append("## " + String(localized: "Transcript"))
            blocks += transcript.map { turn in
                switch turn {
                case .said(let who, let time, let text):
                    "**\(MarkdownCopy.escaped(who))** · \(time)  \n\(MarkdownCopy.escaped(text))"
                case .mark(let text):
                    italic(text)
                }
            }
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private static func italic(_ text: String) -> String {
        text.hasPrefix("_") && text.hasSuffix("_") ? text : "_\(text)_"
    }

    // MARK: Slack

    /// Slack's own flavour: one star for bold, an underscore for italics, a
    /// tilde to strike out, no headings and no tables. Short: the title,
    /// the date, the summary and the to-dos (and the transcript when asked).
    public static func slack(_ content: Content) -> String {
        var blocks: [String] = [
            (["*\(slackPlain(content.title))*", content.when] + (content.people.map { [$0] } ?? []))
                .joined(separator: "\n"),
        ]
        blocks += content.notices.map { "_\(plainInline($0))_" }
        if let noNotes = content.noNotes { blocks.append("_\(noNotes)_") }
        for section in content.sections where section.kind == .summary || section.kind == .todos {
            var lines: [String] = section.heading.map { ["*\($0)*"] } ?? []
            for line in section.lines {
                switch line {
                case .text(let text):
                    lines.append(slackInline(text))
                case .item(let text, let checked, let owner, _):
                    let words = slackInline(text)
                    lines.append("• " + (checked == true ? "~\(plainInline(text))~" : words)
                                 + (owner.map { " — " + $0 } ?? ""))
                case .topic(let title, _):
                    lines.append("*\(title)*")
                }
            }
            blocks.append(lines.joined(separator: "\n"))
        }
        if let transcript = content.transcript, !transcript.isEmpty {
            let turns = transcript.map { turn in
                switch turn {
                case .said(let who, let time, let text): "*\(slackPlain(who))* · \(time)\n\(text)"
                case .mark(let text): "_\(text)_"
                }
            }
            blocks.append("*" + String(localized: "Transcript") + "*\n" + turns.joined(separator: "\n\n"))
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// A line of the page's Markdown in Slack's marks.
    public static func slackInline(_ markdown: String) -> String {
        runs(markdown).map { run in
            // Slack only reads a mark that touches the words it holds.
            let core = run.text.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty, run.bold || run.italic || run.code else { return run.text }
            let lead = String(run.text.prefix { $0 == " " })
            let tail = String(run.text.reversed().prefix { $0 == " " })
            var marked = core
            if run.code { marked = "`\(marked)`" }
            if run.italic { marked = "_\(marked)_" }
            if run.bold { marked = "*\(marked)*" }
            return lead + marked + tail
        }.joined()
    }

    /// Words of the person's own, kept from reading as Slack's marks where
    /// they would wrap the whole of it.
    private static func slackPlain(_ text: String) -> String {
        text.replacingOccurrences(of: "*", with: "")
    }

    // MARK: Plain text (email)

    /// Without any marks: the body of an email.
    public static func plainText(_ content: Content) -> String {
        var blocks: [String] = [([content.title, content.when] + (content.people.map { [$0] } ?? []))
            .joined(separator: "\n")]
        blocks += content.notices.map(plainInline)
        if let noNotes = content.noNotes { blocks.append(noNotes) }
        for section in content.sections {
            var lines: [String] = section.heading.map { [$0.uppercased(with: nil)] } ?? []
            for line in section.lines {
                switch line {
                case .text(let text):
                    lines.append(plainInline(text))
                case .item(let text, let checked, let owner, let time):
                    let box = checked.map { $0 ? "☑ " : "☐ " } ?? "• "
                    lines.append(box + plainInline(text) + (owner.map { " — " + $0 } ?? "")
                                 + (time.map { " · " + $0 } ?? ""))
                case .topic(let title, let time):
                    lines.append("")
                    lines.append(title + (time.map { " · " + $0 } ?? ""))
                }
            }
            blocks.append(lines.joined(separator: "\n"))
        }
        if !content.closing.isEmpty { blocks.append(content.closing.map(plainInline).joined(separator: "\n")) }
        if let transcript = content.transcript, !transcript.isEmpty {
            blocks.append(String(localized: "Transcript").uppercased(with: nil))
            blocks += transcript.map { turn in
                switch turn {
                case .said(let who, let time, let text): "\(who) · \(time)\n\(text)"
                case .mark(let text): text
                }
            }
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// A line of Markdown with its marks taken off.
    public static func plainInline(_ markdown: String) -> String {
        runs(markdown).map(\.text).joined()
    }

    // MARK: Inline marks

    /// A stretch of a line with one look: what the PDF sets in bold or
    /// italics, and what Slack marks.
    public struct Run: Equatable, Sendable {
        public var text: String
        public var bold: Bool
        public var italic: Bool
        public var code: Bool

        public init(_ text: String, bold: Bool = false, italic: Bool = false, code: Bool = false) {
            self.text = text
            self.bold = bold
            self.italic = italic
            self.code = code
        }
    }

    /// `markdown`'s bold, italics and code read the way `MarkdownCopy` reads
    /// them: a mark counts only when it closes later on the line, an
    /// underscore inside a word is a character, and a backslash keeps the
    /// next character as it is.
    public static func runs(_ markdown: String) -> [Run] {
        let characters = Array(markdown)
        var runs: [Run] = []
        var current = ""
        var bold = false, italic = false
        func flush() {
            guard !current.isEmpty else { return }
            if let last = runs.last, last.bold == bold, last.italic == italic, !last.code {
                runs[runs.count - 1].text += current
            } else {
                runs.append(Run(current, bold: bold, italic: italic))
            }
            current = ""
        }
        func closes(_ mark: [Character], after start: Int) -> Bool {
            var at = start
            while at + mark.count <= characters.count {
                if characters[at] == "\\" { at += 2; continue }
                if Array(characters[at..<at + mark.count]) == mark { return true }
                at += 1
            }
            return false
        }
        var index = 0
        var open: Set<String> = []
        while index < characters.count {
            let character = characters[index]
            if character == "\\", index + 1 < characters.count {
                current.append(characters[index + 1])
                index += 2
                continue
            }
            if character == "`", let end = characters[(index + 1)...].firstIndex(of: "`") {
                flush()
                runs.append(Run(String(characters[(index + 1)..<end]), bold: bold, italic: italic, code: true))
                index = end + 1
                continue
            }
            if character == "*" || character == "_" {
                let double = index + 1 < characters.count && characters[index + 1] == character
                let mark = double ? [character, character] : [character]
                let key = String(mark)
                if open.contains(key) {
                    flush()
                    open.remove(key)
                    if double { bold = false } else { italic = false }
                    index += mark.count
                    continue
                }
                let wordBefore = index > 0 && (characters[index - 1].isLetter || characters[index - 1].isNumber)
                if !(character == "_" && wordBefore), closes(mark, after: index + mark.count) {
                    flush()
                    open.insert(key)
                    if double { bold = true } else { italic = true }
                    index += mark.count
                    continue
                }
            }
            current.append(character)
            index += 1
        }
        flush()
        return runs
    }
}
