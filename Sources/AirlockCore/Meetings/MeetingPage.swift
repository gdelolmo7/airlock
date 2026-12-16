import Foundation

/// A notes page read back into pieces a window can draw: headings,
/// paragraphs, list items, the stretches with no notes and the closing line.
///
/// Read from the file rather than kept beside it, so the window shows what
/// is on disk, the owner's own edits included. Only the Markdown that
/// `MeetingFiles.notesPage` writes is understood; anything else is kept as a
/// paragraph, never dropped.
public enum MeetingPage {
    public enum Block: Equatable, Sendable {
        case heading(String, level: Int)
        case paragraph(String)
        /// `checked` is nil for a plain item, false for "- [ ]", true for "- [x]".
        /// `at` is the time a line of notes was said, from its closing
        /// " · 12:03"; `owner` is who a to-do is for, from " — Ana" before
        /// that. Both nil on a line without them, so older pages read the same.
        case item(String, checked: Bool?, owner: String? = nil, at: TimeInterval? = nil)
        /// A stretch of the call the model wrote no notes for
        /// (`MeetingNotes.Stretch`), from its own line on the page.
        case unwritten(from: TimeInterval, to: TimeInterval)
        case rule
    }

    public static func blocks(of page: String) -> [Block] {
        sourced(page).map(\.block)
    }

    /// The page's lines, as every edit counts them (`MeetingPageEdit`).
    public static func lines(of page: String) -> [String] {
        page.components(separatedBy: .newlines)
    }

    /// Each block with the lines of the page it was read from, counted from
    /// 0 as `lines(of:)` splits them: one for most, several for a
    /// paragraph written over more than one line.
    public static func sourced(_ page: String) -> [(block: Block, lines: Range<Int>)] {
        var blocks: [(block: Block, lines: Range<Int>)] = []
        var paragraph: [String] = []
        var paragraphStart = 0
        func flush(at end: Int) {
            if !paragraph.isEmpty {
                blocks.append((.paragraph(paragraph.joined(separator: " ")), paragraphStart..<end))
            }
            paragraph = []
        }
        let all = lines(of: page)
        for (index, raw) in all.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let here = index..<(index + 1)
            if line.isEmpty {
                flush(at: index)
            } else if let heading = heading(line) {
                flush(at: index)
                // A section title in either language the page may be written
                // in reads as Airlock's English name (`MeetingFiles.canonicalHeading`).
                let text = heading.level == 2 ? MeetingFiles.canonicalHeading(heading.text) : heading.text
                blocks.append((.heading(text, level: heading.level), here))
            } else if line == "---" || line == "***" {
                flush(at: index)
                blocks.append((.rule, here))
            } else if let item = item(line) {
                flush(at: index)
                blocks.append((.item(item.text, checked: item.checked, owner: item.owner, at: item.at), here))
            } else if let stretch = unwritten(line) {
                flush(at: index)
                blocks.append((.unwritten(from: stretch.start, to: stretch.end), here))
            } else {
                if paragraph.isEmpty { paragraphStart = index }
                paragraph.append(line)
            }
        }
        flush(at: all.count)
        return blocks
    }

    /// The page without what the window already shows above it: the title
    /// and, when it is the very next thing, the date line.
    public static func body(of page: String, header: String) -> [Block] {
        sourcedBody(of: page, header: header).map(\.block)
    }

    static func sourcedBody(of page: String, header: String) -> [(block: Block, lines: Range<Int>)] {
        var blocks = sourced(page)
        if case .heading(_, level: 1)? = blocks.first?.block { blocks.removeFirst() }
        if case .paragraph(let text)? = blocks.first?.block, text == header { blocks.removeFirst() }
        return blocks
    }

    /// `placed(body(of:header:))` with each line's place on the page, for
    /// editing it, and whether the person changed it or typed it in:
    /// a line `written` (the page as Airlock wrote it, names put in) does
    /// not have. Without `written`, no line is theirs.
    public static func placed(page: String, header: String, written: String? = nil) -> [Placed] {
        let sourced = sourcedBody(of: page, header: header)
        let pageLines = lines(of: page)
        let airlock = written.map { Set(lines(of: $0).map { $0.trimmingCharacters(in: .whitespaces) }) }
        var placed = placed(sourced.map(\.block))
        for index in placed.indices {
            let span = sourced[index].lines
            let changed = airlock.map { airlock in
                span.contains { !airlock.contains(pageLines[$0].trimmingCharacters(in: .whitespaces)) }
            } ?? false
            placed[index] = Placed(block: placed[index].block, section: placed[index].section,
                                   closing: placed[index].closing, lines: span, changed: changed)
        }
        return placed
    }

    /// A block and where it sits on the page.
    public struct Placed: Equatable, Sendable {
        public let block: Block
        /// The heading it sits under: the nearest one above it, or its own
        /// text for a heading. Nil above the first heading.
        public let section: String?
        /// Below the rule: the closing line about how the notes were made.
        public let closing: Bool
        /// The lines of the page it was read from (`sourced`), when known:
        /// what an edit of it changes.
        public let lines: Range<Int>?
        /// Changed by the person or typed in by them, after Airlock wrote
        /// the page (`placed(page:header:written:)`).
        public let changed: Bool

        public init(block: Block, section: String?, closing: Bool,
                    lines: Range<Int>? = nil, changed: Bool = false) {
            self.block = block
            self.section = section
            self.closing = closing
            self.lines = lines
            self.changed = changed
        }

        /// The person's own words, typed during the call ("Your notes"),
        /// rather than a line Airlock wrote. The heading itself is Airlock's.
        public var isYours: Bool {
            guard !closing, section == MeetingFiles.yourNotesHeading else { return false }
            if case .heading = block { return false }
            return true
        }
    }

    /// Each block with the heading it sits under and whether it is past the
    /// rule, read top to bottom.
    public static func placed(_ blocks: [Block]) -> [Placed] {
        var section: String?
        var closing = false
        return blocks.map { block in
            switch block {
            case .heading(let text, _): section = text
            case .rule: closing = true
            case .paragraph, .item, .unwritten: break
            }
            return Placed(block: block, section: section, closing: closing)
        }
    }

    /// A heading and the lines under it, which the window draws as one card.
    public struct Section: Equatable, Sendable {
        /// Nil for the lines above the first heading.
        public let heading: String?
        public let lines: [Placed]
        /// The heading's level: 2 for "## To-dos", 3 for a topic's
        /// "### 1. Price". 0 above the first heading.
        public let level: Int
        /// The page line its heading is on, when known (`Placed.lines`).
        public let headingLine: Int?

        public init(heading: String?, lines: [Placed], level: Int? = nil, headingLine: Int? = nil) {
            self.heading = heading
            self.lines = lines
            self.level = level ?? (heading == nil ? 0 : 2)
            self.headingLine = headingLine
        }
    }

    /// The page in cards: what sits above the first heading, then one per
    /// heading with everything under it, and apart from them the lines past
    /// the rule, without the rule itself. A heading the owner added in a
    /// text editor gets a card like any other.
    public static func sections(_ placed: [Placed]) -> (sections: [Section], closing: [Placed]) {
        var sections: [Section] = []
        var heading: String?
        var level = 0
        var headingLine: Int?
        var lines: [Placed] = []
        var started = false
        var closing: [Placed] = []
        func flush() {
            if started || !lines.isEmpty {
                sections.append(Section(heading: heading, lines: lines, level: level, headingLine: headingLine))
            }
        }
        for line in placed {
            if line.closing {
                if line.block != .rule { closing.append(line) }
                continue
            }
            if case .heading(let text, let depth) = line.block {
                flush()
                heading = text
                level = depth
                headingLine = line.lines?.lowerBound
                lines = []
                started = true
            } else {
                lines.append(line)
            }
        }
        flush()
        return (sections, closing)
    }

    // MARK: Notes by topic

    /// "heard as", between a word to check and how the transcript has it.
    public static let heardAs = "heard as"
    /// Before a topic's point the people agreed on.
    public static let decidedMark = "✓ "

    /// "Price: 40 € a month" as "**Price:** 40 € a month": a point's first
    /// words in bold when the notes lead with a few words and a colon. Any
    /// other line, and one already in bold, is left as it is.
    public static func bolded(_ text: String) -> String {
        guard !text.hasPrefix("**"), let colon = text.range(of: ": ") else { return text }
        let lead = text[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
        let rest = text[colon.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !lead.isEmpty, !rest.isEmpty, lead.count <= 40, !lead.contains("*"),
              lead.split(separator: " ").count <= 5 else { return text }
        return "**\(lead):** \(rest)"
    }

    /// A topic's point read back: whether it was decided, its bold lead
    /// without the colon ("Price"), and the rest.
    public static func point(_ text: String) -> (decided: Bool, lead: String?, rest: String) {
        var text = Substring(text)
        let decided = text.hasPrefix(decidedMark)
        if decided { text = text.dropFirst(decidedMark.count) }
        if text.hasPrefix("**"), let close = text.range(of: ":** ") {
            let lead = text[text.index(text.startIndex, offsetBy: 2)..<close.lowerBound]
            let rest = text[close.upperBound...]
            if !lead.isEmpty, !lead.contains("*"), !rest.isEmpty {
                return (decided, String(lead), String(rest))
            }
        }
        return (decided, nil, String(text))
    }

    /// A topic's heading read back: "1. Price and plans · 4:05" is topic 1,
    /// "Price and plans", from 4:05. Nil for any other heading.
    public static func topic(_ heading: String) -> (number: Int, title: String, at: TimeInterval?)? {
        guard let dot = heading.range(of: ". "), let number = Int(heading[..<dot.lowerBound]),
              number > 0 else { return nil }
        var title = String(heading[dot.upperBound...])
        var at: TimeInterval?
        if let mark = title.range(of: " · ", options: .backwards),
           let time = seconds(String(title[mark.upperBound...])) {
            at = time
            title = String(title[..<mark.lowerBound])
        }
        title = title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (number, title, at)
    }

    /// A word to check read back: "**Mapa** — heard as “napa”, “mapá”" is
    /// "Mapa", heard as ["napa", "mapá"]. Nil for any other line.
    public static func word(_ text: String) -> (best: String, heard: [String])? {
        let marker = "** — \(heardAs) "
        // Looked for after the opening stars: the marker begins with two of
        // its own, so on a line whose word had been deleted it was found at
        // the very start and the range below ran backwards, which is a crash
        // every time that call's notes were opened.
        guard text.hasPrefix("**") else { return nil }
        let opened = text.index(text.startIndex, offsetBy: 2)
        guard let split = text.range(of: marker, range: opened..<text.endIndex) else { return nil }
        let best = text[opened..<split.lowerBound]
        var heard: [String] = []
        var rest = text[split.upperBound...]
        while let open = rest.firstIndex(of: "“"),
              let close = rest[rest.index(after: open)...].firstIndex(of: "”") {
            let form = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if !form.isEmpty { heard.append(form) }
            rest = rest[rest.index(after: close)...]
        }
        guard !best.isEmpty, !heard.isEmpty else { return nil }
        return (String(best), heard)
    }

    /// An open question read back: "¿Qué precio? — _Depends on the
    /// supplier_" is the question and the context it came up in.
    public static func question(_ text: String) -> (text: String, context: String?) {
        guard text.hasSuffix("_"), let dash = text.range(of: " — _", options: .backwards) else {
            return (text, nil)
        }
        let context = text[dash.upperBound...].dropLast().trimmingCharacters(in: .whitespaces)
        let question = String(text[..<dash.lowerBound])
        return context.isEmpty || question.isEmpty ? (text, nil) : (question, context)
    }

    /// What the window draws one card for: a section on its own, or the
    /// topics, "## Topics" with each "### 1. Price" under it.
    public enum Card: Equatable, Sendable {
        case section(Section)
        case topics(heading: Section, topics: [Section])
    }

    /// The sections in cards: each topic's section gathered under the
    /// "## Topics" before it, until a heading that is not a topic's. A
    /// "### " heading anywhere else is a card of its own, as before.
    public static func cards(_ sections: [Section]) -> [Card] {
        var cards: [Card] = []
        var head: Section?
        var topics: [Section] = []
        func flush() {
            if let head { cards.append(.topics(heading: head, topics: topics)) }
            head = nil
            topics = []
        }
        for section in sections {
            if head != nil, section.level >= 3, let heading = section.heading, topic(heading) != nil {
                topics.append(section)
                continue
            }
            flush()
            if section.level == 2, section.heading == MeetingFiles.topicsHeading {
                head = section
            } else {
                cards.append(.section(section))
            }
        }
        flush()
        return cards
    }

    static func heading(_ line: String) -> (text: String, level: Int)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return (String(line.dropFirst(hashes + 1)).trimmingCharacters(in: .whitespaces), hashes)
    }

    static func item(_ line: String) -> (text: String, checked: Bool?, owner: String?, at: TimeInterval?)? {
        guard let marker = line.first, "-*•".contains(marker), line.dropFirst().first == " " else { return nil }
        var text = String(line.dropFirst(2))
        var checked: Bool?
        for (box, value) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where text.hasPrefix(box) {
            text = String(text.dropFirst(box.count))
            checked = value
            break
        }
        // " · 12:03" closes every line the notes writer makes. Only the last
        // " · " is looked at, and only a clock after it counts, so a dot in
        // the text itself is left alone.
        guard let dot = text.range(of: " · ", options: .backwards),
              let at = seconds(String(text[dot.upperBound...])) else {
            return (text, checked, nil, nil)
        }
        text = String(text[..<dot.lowerBound])
        // " — Ana" is only ever written on a to-do, before the time. The
        // writer softens any dash in the text itself, so the last one is the
        // owner's.
        var owner: String?
        if checked != nil, let dash = text.range(of: " — ", options: .backwards) {
            let name = text[dash.upperBound...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                owner = name
                text = String(text[..<dash.lowerBound])
            }
        }
        return (text, checked, owner, at)
    }

    /// The line `MeetingNotes.Stretch.sentence` writes, in its italics or
    /// without them. Any other wording is the owner's and stays a paragraph.
    private static func unwritten(_ line: String) -> MeetingNotes.Stretch? {
        var text = Substring(line)
        for mark in ["_", "*"] where text.count > 2 && text.hasPrefix(mark) && text.hasSuffix(mark) {
            text = text.dropFirst().dropLast()
            break
        }
        let lead = MeetingNotes.Stretch.lead, tail = MeetingNotes.Stretch.tail
        guard text.hasPrefix(lead), text.hasSuffix(tail) else { return nil }
        let times = text.dropFirst(lead.count).dropLast(tail.count).split(separator: "–")
        guard times.count == 2, let start = seconds(String(times[0])), let end = seconds(String(times[1])),
              start <= end else { return nil }
        return MeetingNotes.Stretch(start: start, end: end)
    }

    /// "4:05" or "1:02:09" as seconds, as `MeetingFiles.clock` writes them.
    static func seconds(_ clock: String) -> TimeInterval? {
        let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts[0].count <= 3,
              parts.dropFirst().allSatisfy({ $0.count == 2 }) else { return nil }
        var total = 0
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part),
                  index == 0 || value < 60 else { return nil }
            total = total * 60 + value
        }
        return TimeInterval(total)
    }
}
