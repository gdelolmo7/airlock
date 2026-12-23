import Foundation

/// Searching inside calls (review CALL-13): which calls hold every word
/// searched for, how many places in each, a short piece of the best one to
/// show under the call in the list, and the moments in the transcript the
/// window steps through.
///
/// A call is found when every word is somewhere in it (its name, its notes
/// page, what was said, what the person typed), whatever the case and
/// accents, as the list always searched (`CallsCard.matches`). Inside it,
/// the places are the lines holding every word; when no single line holds
/// them all, the lines holding any of them.
public enum CallSearch {
    /// Where in a call a line is.
    public enum Place: Equatable, Sendable {
        case title
        case notes
        /// Said at that many seconds into the call.
        case said(TimeInterval)
        /// Typed by the person at that many seconds in.
        case typed(TimeInterval)

        /// The moment in the call, for a line of the transcript.
        public var moment: TimeInterval? {
            switch self {
            case .said(let at), .typed(let at): at
            case .title, .notes: nil
            }
        }
    }

    /// One line of a call, as searched: as written, and folded once
    /// (lower case, no accents) so each search is a plain look.
    public struct Line: Equatable, Sendable {
        public let place: Place
        public let text: String
        let folded: String

        public init(place: Place, text: String) {
            self.place = place
            self.text = text
            folded = CallSearch.fold(text)
        }
    }

    /// Everything a call is searched by, read once from its files.
    public struct Document: Equatable, Sendable {
        public let lines: [Line]

        public init(lines: [Line]) {
            self.lines = lines
        }

        /// A call's name, notes page, what was said and what was typed.
        /// The notes page is searched line by line, without its Markdown
        /// marks, and its title line is left to the call's name.
        public init(record: MeetingRecord, page: String?) {
            var lines = [Line(place: .title, text: MeetingFiles.title(of: record))]
            for raw in (page ?? "").components(separatedBy: .newlines) {
                let text = CallSearch.plain(raw)
                guard !text.isEmpty, !raw.hasPrefix("# ") else { continue }
                lines.append(Line(place: .notes, text: text))
            }
            var spoken: [Line] = record.segments.map { Line(place: .said($0.start), text: $0.text) }
            spoken += record.jots.map { Line(place: .typed($0.at), text: $0.text) }
            spoken.sort { ($0.place.moment ?? 0) < ($1.place.moment ?? 0) }
            self.lines = lines + spoken
        }
    }

    /// What a search found in one call.
    public struct Found: Equatable, Sendable {
        /// How many places hold the words.
        public let count: Int
        /// The line to show under the call in the list: said or typed
        /// first, then the notes; nil when only the name holds the words,
        /// which the list already shows.
        public let best: Line?
        /// The moments in the transcript that hold the words, in order: the
        /// first is where the call opens, ⌘G steps to the next.
        public let moments: [TimeInterval]
    }

    /// What searching `query` finds in `document`, or nil when some word of
    /// it is nowhere in the call. Nil too for an empty query, which finds
    /// every call and nothing inside one.
    public static func find(_ query: String, in document: Document) -> Found? {
        let words = Self.words(query)
        guard !words.isEmpty else { return nil }
        guard words.allSatisfy({ word in document.lines.contains { $0.folded.contains(word) } }) else {
            return nil
        }
        let together = document.lines.filter { line in words.allSatisfy { line.folded.contains($0) } }
        let places = together.isEmpty
            ? document.lines.filter { line in words.contains { line.folded.contains($0) } }
            : together
        let best = places.first { $0.place.moment != nil } ?? places.first { $0.place == .notes }
        return Found(count: places.count, best: best, moments: places.compactMap(\.place.moment))
    }

    /// The words of a query, folded the way the lines are.
    public static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }.filter { !$0.isEmpty }
    }

    /// A short piece of `text` around the first word of `query` found in
    /// it, with "…" where it was cut: what the list shows under a call.
    public static func snippet(of text: String, for query: String, width: Int = 64) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > width else { return text }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let found = query.split(whereSeparator: \.isWhitespace).lazy
            .compactMap { text.range(of: String($0), options: options) }.first
        guard let found else { return String(text.prefix(width)).trimmingCharacters(in: .whitespaces) + "…" }
        let before = text.distance(from: text.startIndex, to: found.lowerBound)
        // A little room before the word, so it reads in context and stays
        // in sight when the list cuts the line short.
        var start = text.index(text.startIndex, offsetBy: max(0, min(before - min(width / 4, 16), text.count - width)))
        // Start on a word, not halfway through one.
        if start > text.startIndex, let space = text[start..<found.lowerBound].firstIndex(of: " ") {
            start = text.index(after: space)
        }
        let end = text.index(start, offsetBy: width, limitedBy: text.endIndex) ?? text.endIndex
        let piece = text[start..<end].trimmingCharacters(in: .whitespaces)
        return (start > text.startIndex ? "…" : "") + piece + (end < text.endIndex ? "…" : "")
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// A notes line without its Markdown: list marks, boxes, headings,
    /// bold and the "said at" times in brackets are not words anybody
    /// searched for.
    static func plain(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        for mark in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "### ", "## ", "> "] where text.hasPrefix(mark) {
            text.removeFirst(mark.count)
            break
        }
        return text.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
    }
}
