import Foundation

/// What the person answered under "Check these words", kept for every call
/// after it.
///
/// A call's notes ask "Claude, heard as “Cloud”"; the answer is the same in
/// the next call, so it should not be asked again. Two things carry an
/// answer forward:
/// - **"Always write X as Y"** (`DictationWords`) for the ways it was heard
///   that are safe to change everywhere (`alwaysWritten`): several words
///   ("cloud code"), or one that is no ordinary word ("Claudio"). The
///   transcript is then spelled right before the notes are written, so the
///   question never comes up.
/// - **This list**, for the rest. "Cloud" is a real word and is never
///   changed in every call; but when a later call's notes ask about the
///   same word again, the answer given before is applied (`answer(for:heard:)`)
///   and the line is not shown. "Leave it" is kept the same way.
///
/// A word answered once is not asked again, even heard a new way: a way of
/// hearing it that was never answered takes the latest answer for that word.
/// Pure; the App keeps the list in Settings.
public struct MeetingWordMemory: Codable, Equatable, Sendable {
    /// The most answers kept; the oldest go first.
    public static let most = 300

    public struct Answer: Codable, Equatable, Sendable {
        /// The word the notes listed ("Claude").
        public var listed: String
        /// How the transcript had it ("Cloud", "Claudio").
        public var heard: [String]
        /// What it should read: the listed word for "Use", the person's own
        /// for "Type it". Nil for "Leave it".
        public var written: String?

        public init(listed: String, heard: [String], written: String?) {
            self.listed = listed
            self.heard = heard
            self.written = written
        }

        /// Whether it answers the word with this key: the one listed, or the
        /// one written in its place.
        func isFor(_ wordKey: String) -> Bool {
            MeetingKnownWords.key(listed) == wordKey || written.map(MeetingKnownWords.key) == wordKey
        }
    }

    public private(set) var answers: [Answer]

    public init(answers: [Answer] = []) {
        self.answers = answers
    }

    /// The list with one more answer. `best` is what was put in, `listed`
    /// the notes' guess when the person typed another word. A later answer
    /// for the same word and way of hearing it replaces the earlier one.
    public func remembering(_ best: String, heard: [String], use: Bool, listed: String? = nil) -> Self {
        let listed = listed ?? best
        let forms = Self.tidied(heard)
        guard !MeetingKnownWords.key(listed).isEmpty, !forms.isEmpty else { return self }
        let wordKey = MeetingKnownWords.key(listed)
        let formKeys = Set(forms.map(MeetingKnownWords.key))
        // What the new answer covers is taken out of the older ones.
        var kept: [Answer] = answers.compactMap { old in
            guard old.isFor(wordKey) else { return old }
            var old = old
            old.heard = old.heard.filter { !formKeys.contains(MeetingKnownWords.key($0)) }
            return old.heard.isEmpty ? nil : old
        }
        kept.append(Answer(listed: listed, heard: forms, written: use ? best : nil))
        return Self(answers: Array(kept.suffix(Self.most)))
    }

    /// What was answered before to a question.
    public enum Remembered: Equatable, Sendable {
        /// "Use" or "Type it": write this.
        case use(String)
        /// "Leave it".
        case leave
    }

    /// The answer given before to "`best`, heard as `heard`": for each way
    /// it was heard, the latest answer that covers it, else the latest for
    /// the word. Nil when the word was never answered, or the answers for
    /// it don't agree. The word is the one listed or the one written in its
    /// place, so a word typed in one call is known in the next.
    public func answer(for best: String, heard: [String]) -> Remembered? {
        let wordKey = MeetingKnownWords.key(best)
        let forms = Self.tidied(heard)
        guard !wordKey.isEmpty, !forms.isEmpty else { return nil }
        let forWord = answers.filter { $0.isFor(wordKey) }
        guard let latest = forWord.last else { return nil }
        let found = forms.map { form in
            let key = MeetingKnownWords.key(form)
            let covering = forWord.last { answer in answer.heard.contains { MeetingKnownWords.key($0) == key } }
            return (covering ?? latest).written
        }
        let first = found[0]
        guard found.allSatisfy({ $0 == first }) else { return nil }
        return first.map(Remembered.use) ?? .leave
    }

    /// The ways `best` was heard that "Use" should also put under "Always
    /// write X as Y", for every call and dictation: those with more than one
    /// word, or one word that `isDictionaryWord` (asked in lowercase) says is
    /// no ordinary word. Never a figure, never one that only differs from
    /// `best` in its capitals or accents, never more than
    /// `MeetingKnownWords.longestSplit` words.
    public static func alwaysWritten(_ heard: [String], as best: String,
                                     isDictionaryWord: (String) -> Bool) -> [String] {
        guard MeetingWordCheck.belongsInKnownWords(best) else { return [] }
        let bestKey = MeetingKnownWords.key(best)
        return tidied(heard).filter { form in
            let key = MeetingKnownWords.key(form)
            let words = form.split(separator: " ").count
            guard !key.isEmpty, key != bestKey, !form.contains(where: \.isNumber),
                  words <= MeetingKnownWords.longestSplit else { return false }
            return MeetingKnownWords.pieces(form) > 1 || !isDictionaryWord(form.lowercased())
        }
    }

    /// Trimmed, single spaces, empties and repeats dropped.
    static func tidied(_ forms: [String]) -> [String] {
        MeetingKnownWords.tidied(forms)
    }
}
