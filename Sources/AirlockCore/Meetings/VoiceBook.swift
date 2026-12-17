import Foundation

/// The voices Airlock remembers, so a voice named once is known at the next
/// meeting. Only kept while the person has said it may ("Remember voices",
/// Plus and Pro, off until then), and only ever on this Mac.
///
/// What is kept is a voice print, 256 numbers a voice model makes from a
/// few seconds of someone talking. It cannot be played back or turned into
/// words. Each meeting adds one print per person heard (`Heard`), with the
/// name given to them BY HAND, if any: a guessed name is never written
/// back, so one wrong guess cannot teach the book a wrong voice.
///
/// Matching says less rather than something wrong (`recognise`):
/// - **Sure** only when the print is clearly closer to one person than to
///   anyone else, and only one voice in a meeting can be that person.
/// - **Maybe** one or two people when it is close but not that close:
///   "Is this Jorge?", "Jorge or Alex?". The person decides.
/// - Nothing otherwise.
///
/// Pure and value-typed; the app loads and saves it (`load`, `save`).
public struct VoiceBook: Codable, Equatable, Sendable {
    /// Who a voice belongs to: a name, or "That's me".
    public struct Who: Codable, Hashable, Sendable {
        /// "Ana". Empty when `isYou`.
        public var name: String
        public var isYou: Bool

        public init(name: String, isYou: Bool = false) {
            self.name = isYou ? "" : name
            self.isYou = isYou
        }

        public static let you = Who(name: "", isYou: true)

        /// The name given by hand in `name`, if it is one.
        public init?(_ name: MeetingVoiceName) {
            guard !name.guessed else { return nil }
            self.init(name: name.name, isYou: name.isYou)
        }

        /// Two names written differently ("ana", "Ana ") are one person.
        var key: String { isYou ? "\u{1}you" : name.lowercased() }
    }

    /// One person heard in one meeting.
    public struct Heard: Codable, Equatable, Sendable {
        /// The meeting's folder name, which never changes.
        public var meeting: String
        /// Their voice in that meeting: a person number, or
        /// `MeetingRecord.otherSide`.
        public var voice: Int
        /// Unit length.
        public var print: [Float]
        /// Seconds of talk the print was made from: what it weighs.
        public var seconds: Double
        /// The name given to them by hand, if any.
        public var who: Who?
        public var at: Date
    }

    /// What a voice in a new meeting sounds like to the book.
    public enum Match: Equatable, Sendable {
        case sure(Who)
        /// The closest one or two, closest first.
        case maybe([Who])
    }

    public private(set) var heard: [Heard] = []

    public init() {}

    // MARK: - Thresholds

    /// How alike two prints are, -1…1. Measured with this model: the same
    /// voice 0.89–0.93, the same voice in another language 0.58–0.68,
    /// different voices 0.53 at most.
    static let sure: Float = 0.70
    /// "Sure" also needs the next person this far behind.
    static let margin: Float = 0.08
    static let maybe: Float = 0.55
    /// Prints made from less talk than this are too unsteady to keep.
    public static let shortestTalk: Double = 3
    /// Meetings whose unnamed voices are kept, in case they are named
    /// later, and prints kept per person, newest first.
    static let meetingsKept = 20
    static let printsPerPerson = 10

    // MARK: - Prints

    public static func normalised(_ print: [Float]) -> [Float] {
        let length = print.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length > 0 else { return print }
        return print.map { $0 / length }
    }

    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return -1 }
        return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }

    /// Several prints of one voice as one, each weighed by its talk.
    public static func combined(_ prints: [(print: [Float], seconds: Double)]) -> [Float]? {
        guard let first = prints.first?.print else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for (print, seconds) in prints where print.count == first.count {
            for i in sum.indices { sum[i] += print[i] * Float(seconds) }
        }
        return normalised(sum)
    }

    /// Several prints of one voice as one, with their talk added up.
    public static func merged(_ prints: [(print: [Float], seconds: Double)]) -> (print: [Float], seconds: Double)? {
        combined(prints).map { ($0, prints.reduce(0) { $0 + $1.seconds }) }
    }

    /// The stretch of `span` to make a print from: half a second in from
    /// each end, inside `within` (the audio still at hand), with nobody
    /// else talking over it, and long enough to trust. The latest ten
    /// seconds of the longest such piece, or nil.
    public static func clip(of span: CallVoices.Span, among spans: [CallVoices.Span],
                            within: ClosedRange<Double>) -> ClosedRange<Double>? {
        let start = max(span.start + 0.5, within.lowerBound), end = min(span.end - 0.5, within.upperBound)
        guard end - start >= shortestTalk else { return nil }
        var pieces = [start...end]
        for other in spans where other.voice != span.voice && other.end > start && other.start < end {
            pieces = pieces.flatMap { piece -> [ClosedRange<Double>] in
                guard other.end > piece.lowerBound, other.start < piece.upperBound else { return [piece] }
                var kept: [ClosedRange<Double>] = []
                if other.start > piece.lowerBound { kept.append(piece.lowerBound...other.start) }
                if other.end < piece.upperBound { kept.append(other.end...piece.upperBound) }
                return kept
            }
        }
        guard let longest = pieces.max(by: { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }),
              longest.upperBound - longest.lowerBound >= shortestTalk else { return nil }
        return max(longest.lowerBound, longest.upperBound - 10)...longest.upperBound
    }

    // MARK: - Who is known

    /// Everyone with a print, "You" first, then by name.
    public var people: [Who] {
        var seen: [String: Who] = [:]
        for entry in heard { if let who = entry.who, seen[who.key] == nil { seen[who.key] = who } }
        return seen.values.sorted {
            $0.isYou != $1.isYou ? $0.isYou : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Each known person's print, from every meeting but `meeting`: a voice
    /// is never recognised from itself.
    func prints(except meeting: String) -> [(who: Who, print: [Float])] {
        var grouped: [String: (who: Who, prints: [(print: [Float], seconds: Double)])] = [:]
        for entry in heard where entry.meeting != meeting {
            guard let who = entry.who else { continue }
            grouped[who.key, default: (who, [])].prints.append((entry.print, entry.seconds))
        }
        return grouped.values.compactMap { group in Self.combined(group.prints).map { (group.who, $0) } }
    }

    // MARK: - Recognising

    /// Who each voice of `meeting` sounds like, for the voices that sound
    /// like someone. Each person is sure for one voice at most: the
    /// closest.
    public func recognise(_ voices: [Int: [Float]], in meeting: String) -> [Int: Match] {
        let known = prints(except: meeting)
        guard !known.isEmpty else { return [:] }
        var scores: [Int: [(who: Who, score: Float)]] = [:]
        for (voice, print) in voices {
            let print = Self.normalised(print)
            scores[voice] = known.map { ($0.who, Self.similarity(print, $0.print)) }.sorted { $0.score > $1.score }
        }

        var matches: [Int: Match] = [:]
        var taken: Set<String> = []
        let sure = scores.compactMap { voice, ranked -> (voice: Int, who: Who, score: Float)? in
            guard let best = ranked.first, best.score >= Self.sure else { return nil }
            let next = ranked.dropFirst().first?.score ?? -1
            return best.score - next >= Self.margin ? (voice, best.who, best.score) : nil
        }.sorted { $0.score > $1.score }
        for pick in sure where !taken.contains(pick.who.key) {
            matches[pick.voice] = .sure(pick.who)
            taken.insert(pick.who.key)
        }
        for (voice, ranked) in scores where matches[voice] == nil {
            let close = ranked.filter { $0.score >= Self.maybe && !taken.contains($0.who.key) }.prefix(2)
            if !close.isEmpty { matches[voice] = .maybe(close.map(\.who)) }
        }
        return matches
    }

    /// The prints this book holds for `meeting`, by voice: what Who's who
    /// asks `recognise` about, during the meeting or long after.
    public func voices(of meeting: String) -> [Int: [Float]] {
        Dictionary(heard.filter { $0.meeting == meeting }.map { ($0.voice, $0.print) },
                   uniquingKeysWith: { first, _ in first })
    }

    /// Each sure match in `matches` given to its voice as a guessed name.
    /// Never over a name given by hand, nor a name somebody else in the
    /// meeting already has; a print outweighs loudness, so it may move or
    /// replace a guessed "You". Returns what it named.
    @discardableResult
    public static func name(_ record: inout MeetingRecord, as matches: [Int: Match]) -> [Int: Who] {
        var named: [Int: Who] = [:]
        for (voice, match) in matches.sorted(by: { $0.key < $1.key }) {
            guard case .sure(let who) = match, who.isYou ? record.isInPerson : !who.name.isEmpty else { continue }
            if let given = record.givenName(of: voice), !given.isGuessedYou { continue }
            let taken = record.names.contains { other in
                other.voice != voice && !other.isGuessedYou && Who(name: other.name, isYou: other.isYou).key == who.key
            }
            guard !taken else { continue }
            if who.isYou, let guess = record.names.first(where: \.isGuessedYou), guess.voice != voice {
                record.give(guess.voice, nil, isYou: false, guessed: false)
            }
            record.give(voice, who.name, isYou: who.isYou, guessed: true)
            named[voice] = who
        }
        return named
    }

    // MARK: - Learning

    /// The prints of `meeting`'s voices, with the names given by hand in
    /// `names`. A voice heard again in the same meeting (a call that came
    /// back) adds to its print rather than starting another.
    public mutating func hear(_ voices: [Int: (print: [Float], seconds: Double)], in meeting: String,
                              names: [MeetingVoiceName], at: Date) {
        for (voice, new) in voices where new.seconds >= Self.shortestTalk {
            let who = names.first { $0.voice == voice }.flatMap(Who.init)
            if let index = heard.firstIndex(where: { $0.meeting == meeting && $0.voice == voice }) {
                if let both = Self.merged([(heard[index].print, heard[index].seconds), new]) {
                    (heard[index].print, heard[index].seconds) = both
                }
                heard[index].who = who
                heard[index].at = at
            } else {
                heard.append(Heard(meeting: meeting, voice: voice, print: Self.normalised(new.print),
                                   seconds: new.seconds, who: who, at: at))
            }
        }
        prune()
    }

    /// `meeting`'s voices named as `names` says, as names change after the
    /// meeting. Only names given by hand count. Returns whether anything
    /// changed.
    @discardableResult
    public mutating func name(_ names: [MeetingVoiceName], in meeting: String) -> Bool {
        let before = heard
        for index in heard.indices where heard[index].meeting == meeting {
            heard[index].who = names.first { $0.voice == heard[index].voice }.flatMap(Who.init)
        }
        prune()
        return heard != before
    }

    /// Every print of `who`. Their names in meetings already written stay.
    public mutating func forget(_ who: Who) {
        heard.removeAll { $0.who?.key == who.key }
    }

    public mutating func forgetEveryone() {
        heard = []
    }

    /// Unnamed voices of the newest `meetingsKept` meetings, and the newest
    /// `printsPerPerson` prints of each person: enough to recognise them,
    /// not a record of every meeting they were in.
    mutating func prune() {
        var meetings: [String] = []
        for entry in heard.sorted(by: { $0.at > $1.at }) where !meetings.contains(entry.meeting) {
            meetings.append(entry.meeting)
        }
        let recent = Set(meetings.prefix(Self.meetingsKept))
        var perPerson: [String: Int] = [:]
        heard = heard.sorted { $0.at > $1.at }.filter { entry in
            guard let who = entry.who else { return recent.contains(entry.meeting) }
            perPerson[who.key, default: 0] += 1
            return perPerson[who.key]! <= Self.printsPerPerson
        }
    }

    // MARK: - On disk

    /// The book in `file`, or an empty one when there is none or it can't be
    /// read: a lost book only means voices are named again.
    public static func load(from file: URL) -> VoiceBook {
        guard let data = try? Data(contentsOf: file),
              let book = try? JSONDecoder().decode(VoiceBook.self, from: data) else { return VoiceBook() }
        return book
    }

    /// Written whole, readable by this user alone. An empty book removes
    /// the file: nothing left on disk.
    public func save(to file: URL) throws {
        let manager = FileManager.default
        guard !heard.isEmpty else {
            if manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
            return
        }
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
