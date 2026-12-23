import CryptoKit
import Foundation

/// Notes written online for a subscriber, by a larger model than the Mac's.
///
/// The app never holds a model's key: it sends the numbered transcript and
/// the rules (`CallNotesPrompts.cloud`) to Airlock's server with the
/// subscriber's licence token, and the server asks the model. What comes
/// back is read here and checked exactly as the Mac's own lines are
/// (`MeetingLedger`): a line that cites no line of the transcript is
/// dropped, an owner nobody heard is taken off, a due date nobody said is
/// left out. Any failure, of any kind, leaves the notes to the Mac.
///
/// Here, not in the App, so reading the answer, the routing and the
/// wording are tested without a network.
public enum CloudNotes {
    /// What the model is told it may list at most; more is cut here too.
    public static let decisionLimit = 8
    public static let todoLimit = 15
    public static let questionLimit = 8
    public static let keyPointLimit = 5

    /// The same, for notes written by topic (`Draft.byTopic`). Only the
    /// to-dos someone is counting on are asked for, but a long planning
    /// meeting can have more than the summary's eight.
    public static let topicLimit = 10
    public static let pointLimit = 6
    public static let topicTodoLimit = 12
    public static let wordLimit = 5

    /// What the server is asked for when the app wants notes by topic. A
    /// server from before topics ignores it and answers in the old shape,
    /// which `parse` still reads.
    public static let topicsShape = "topics"

    /// The most the server takes, in UTF-16 units (what it counts):
    /// 10,000 for the instructions and 400,000 for the prompt. A meeting
    /// is sent only when its prompt is within `promptLimit`, kept a little
    /// under the server's so a count that differs by a few never costs a
    /// refused request; a longer one is written on the Mac.
    public static let instructionsLimit = 10_000
    public static let promptLimit = 390_000

    /// The size the server measures.
    public static func size(_ text: String) -> Int { text.utf16.count }

    /// Whose model wrote notes online, for the foot of the page, from the
    /// server's name for it: "OpenAI's GPT" for "openai/…", "Google's
    /// Gemini" for "google/…", and for notes from before the name was kept
    /// (all of them Gemini's). Nil for any other maker: the page then says
    /// only that they were written online.
    public static func maker(ofModel model: String?) -> String? {
        guard let model = model?.lowercased() else { return "Google's Gemini" }
        if model.hasPrefix("openai/") || model.hasPrefix("gpt") { return "OpenAI's GPT" }
        if model.hasPrefix("google/") || model.hasPrefix("gemini") { return "Google's Gemini" }
        return nil
    }

    /// Whether a failed request never left the Mac: no network, so it cost
    /// nothing, and the meeting can be written online once back online.
    /// A timeout or a dropped connection may have reached the server, and
    /// is not one: a call that may have cost money is never made again.
    public static func neverLeft(_ code: URLError.Code) -> Bool {
        [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff,
         .cannotFindHost, .dnsLookupFailed].contains(code)
    }

    /// The model's answer, read but not yet checked.
    public struct Draft: Equatable, Sendable {
        /// One subject talked about, as the model wrote it.
        public struct Topic: Equatable, Sendable {
            public var title: String
            public var gist: String
            public var points: [Point]

            public init(title: String, gist: String = "", points: [Point]) {
                self.title = title
                self.gist = gist
                self.points = points
            }
        }

        public struct Point: Equatable, Sendable {
            public var text: String
            /// Whether the model marked it as something decided.
            public var decision: Bool
            public var sources: [String]

            public init(text: String, decision: Bool = false, sources: [String]) {
                self.text = text
                self.decision = decision
                self.sources = sources
            }
        }

        /// A name or figure the transcript may have heard wrong.
        public struct Word: Equatable, Sendable {
            /// The ways the transcript has it.
            public var heard: [String]
            /// What it most likely is.
            public var best: String
            public var sources: [String]

            public init(heard: [String], best: String, sources: [String]) {
                self.heard = heard
                self.best = best
                self.sources = sources
            }
        }

        public var summary: String
        /// Decisions, to-dos and open questions; no topics. Notes by topic
        /// have no decisions here: they are points marked `decision`.
        public var lines: MeetingDraft
        public var keyPoints: [MeetingDraft.Fact]
        /// The meeting's name as written, not yet cleaned.
        public var title: String
        /// Whether the answer is in the shape by topic (it has "topics").
        public var byTopic: Bool
        public var topics: [Topic]
        public var words: [Word]

        public init(summary: String = "", lines: MeetingDraft = MeetingDraft(),
                    keyPoints: [MeetingDraft.Fact] = [], title: String = "", byTopic: Bool = false,
                    topics: [Topic] = [], words: [Word] = []) {
            self.summary = summary
            self.lines = lines
            self.keyPoints = keyPoints
            self.title = title
            self.byTopic = byTopic
            self.topics = topics
            self.words = words
        }
    }

    // MARK: - Reading the answer

    /// The answer read as notes, or nil when it is not the JSON asked for.
    ///
    /// Read leniently, since every slip seen from a model is a small one:
    /// the JSON fenced as code or with a line before it, a source written
    /// as the line's whole prefix ("[S12 4:05 You]") or as a bare number
    /// (12, or "12"), sources as one string, a missing list, a null owner.
    /// Only the line number of a source is read (`NumberedTranscript.id`).
    ///
    /// Both shapes are read: the one before topics (decisions, key points,
    /// one owner a to-do) and the one by topic (topics of points, owners a
    /// to-do, words to check), told apart by "topics".
    public static func parse(_ text: String) -> Draft? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let known = ["summary", "decisions", "todos", "questions", "keyPoints", "key_points", "topics",
                     "wordsToCheck"]
        guard known.contains(where: { object[$0] != nil }) else { return nil }

        let todos = list(object["todos"]).compactMap { entry -> MeetingDraft.Todo? in
            guard let item = entry as? [String: Any] else { return nil }
            let task = string(item["task"]) ?? string(item["text"]) ?? ""
            return MeetingDraft.Todo(task: task, owner: string(item["owner"]) ?? "", owners: names(item["owners"]),
                                     due: string(item["due"]) ?? "", sources: sources(item["sources"]))
        }
        let topics = list(object["topics"]).compactMap { entry -> Draft.Topic? in
            guard let item = entry as? [String: Any] else { return nil }
            let points = list(item["points"]).compactMap { entry -> Draft.Point? in
                if let text = entry as? String { return Draft.Point(text: text, sources: []) }
                guard let point = entry as? [String: Any] else { return nil }
                return Draft.Point(text: string(point["text"]) ?? "", decision: point["decision"] as? Bool ?? false,
                                   sources: sources(point["sources"]))
            }
            return Draft.Topic(title: string(item["title"]) ?? "", gist: string(item["gist"]) ?? "",
                               points: points)
        }
        let words = list(object["wordsToCheck"] ?? object["words_to_check"]).compactMap { entry -> Draft.Word? in
            guard let item = entry as? [String: Any] else { return nil }
            return Draft.Word(heard: names(item["heard"]), best: string(item["best"]) ?? "",
                              sources: sources(item["sources"]))
        }
        return Draft(summary: string(object["summary"]) ?? "",
                     lines: MeetingDraft(decisions: facts(object["decisions"]), todos: todos,
                                         questions: facts(object["questions"])),
                     keyPoints: facts(object["keyPoints"] ?? object["key_points"]),
                     title: string(object["title"]) ?? "",
                     byTopic: object["topics"] != nil, topics: topics, words: words)
    }

    private static func list(_ value: Any?) -> [Any] {
        value as? [Any] ?? []
    }

    private static func facts(_ value: Any?) -> [MeetingDraft.Fact] {
        list(value).compactMap { entry in
            if let text = entry as? String { return MeetingDraft.Fact(text: text, sources: []) }
            guard let item = entry as? [String: Any] else { return nil }
            return MeetingDraft.Fact(text: string(item["text"]) ?? "", sources: sources(item["sources"]),
                                     context: string(item["context"]) ?? "")
        }
    }

    /// Names or words as a list: a list of strings, or one string that may
    /// hold several ("You, Ana").
    private static func names(_ value: Any?) -> [String] {
        if let one = string(value) {
            return one.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return list(value).compactMap(string)
    }

    /// A string, or a number written as one; nil for null and anything else.
    private static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String: return text
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            return number.stringValue
        default: return nil
        }
    }

    /// Sources as the ledger reads them: a list of strings or numbers, or
    /// one string that may hold several ("S3, S4").
    private static func sources(_ value: Any?) -> [String] {
        if let one = string(value) {
            return one.split(whereSeparator: { $0 == "," || $0 == ";" }).map(String.init)
        }
        return list(value).compactMap(string)
    }

    // MARK: - Checking it

    /// The notes from a draft, every line checked against the transcript
    /// as the Mac's are (`MeetingLedger.add`), with the whole transcript
    /// shown: the model read all of it. Key points must cite a line too,
    /// and one that only says a decision, to-do or question again goes
    /// (`MeetingLedger.saysAgain`). The summary is cut to three sentences.
    public static func notes(from draft: Draft, record: MeetingRecord)
        -> (notes: MeetingNotes, tally: MeetingLedger.Tally) {
        if draft.byTopic { return topicNotes(from: draft, record: record) }
        var ledger = MeetingLedger(record: record)
        let shown = Set(ledger.transcript.turns.map(\.id))
        let lines = MeetingDraft(decisions: Array(draft.lines.decisions.prefix(decisionLimit)),
                                 todos: Array(draft.lines.todos.prefix(todoLimit)),
                                 questions: Array(draft.lines.questions.prefix(questionLimit)))
        var tally = ledger.add(lines, shown: shown)
        tally.dropped += draft.lines.decisions.count + draft.lines.todos.count + draft.lines.questions.count
            - lines.decisions.count - lines.todos.count - lines.questions.count

        let lined = ledger.notes()
        let listed = (lined.todos + lined.decisions + lined.questions).map(\.text)
        var points: [MeetingNotes.Item] = []
        for draft in draft.keyPoints {
            guard points.count < keyPointLimit, var point = ledger.checked(draft, shown: shown),
                  !listed.contains(where: { MeetingLedger.saysAgain(point.text, $0) }),
                  !points.contains(where: { MeetingText.key($0.text) == MeetingText.key(point.text) })
            else {
                tally.dropped += 1
                continue
            }
            point.at = ledger.transcript.turn(point.sources[0])?.start
            points.append(point)
            tally.kept += 1
        }
        var notes = ledger.notes(summary: draft.summary, keyPoints: points)
        notes.title = draft.title
        return (notes, tally)
    }

    /// Notes written by topic, checked as the rest are: every to-do,
    /// question and point must cite a line, owners must be somebody heard
    /// near it (or "Everyone"), and a word to check must be one the
    /// transcript has there. No key points and no decisions of their own:
    /// the topics say what was talked about, and a decision is a point
    /// marked as one. To-dos go person by person (`MeetingOwners.ordered`).
    private static func topicNotes(from draft: Draft, record: MeetingRecord)
        -> (notes: MeetingNotes, tally: MeetingLedger.Tally) {
        var ledger = MeetingLedger(record: record)
        let shown = Set(ledger.transcript.turns.map(\.id))
        let lines = MeetingDraft(todos: Array(draft.lines.todos.prefix(topicTodoLimit)),
                                 questions: Array(draft.lines.questions.prefix(questionLimit)))
        var tally = ledger.add(lines, shown: shown)
        tally.dropped += draft.lines.decisions.count + draft.lines.todos.count + draft.lines.questions.count
            - lines.todos.count - lines.questions.count
        let topics = ledger.checked(draft.topics, shown: shown, limit: topicLimit, pointLimit: pointLimit)
        tally.kept += topics.tally.kept
        tally.dropped += topics.tally.dropped
        let words = ledger.checked(draft.words, shown: shown, limit: wordLimit)
        var notes = ledger.notes(summary: draft.summary, keyPoints: [], topics: topics.topics, words: words)
        notes.todos = MeetingOwners.ordered(notes.todos, owner: \.owner)
        notes.title = draft.title
        return (notes, tally)
    }

    // MARK: - The server

    /// What is sent: the token, the rules and the question, and the shape
    /// of answer wanted when it is not the first one. Never a key.
    public static func requestBody(token: String, instructions: String, prompt: String,
                                   shape: String? = nil) -> Data {
        var body = ["token": token, "instructions": instructions, "prompt": prompt]
        if let shape { body["shape"] = shape }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    /// What the server said, read from its status and body.
    public enum Reply: Equatable, Sendable {
        /// 200: the model's answer, as text to `parse`.
        case notes(text: String, model: String?, usedFraction: Double?)
        /// 402: this month's online notes are used, until `resetsAt`.
        case allowanceUsed(resetsAt: Date?)
        /// 403: this licence can't have notes online.
        case notEligible
        /// 403 `not-paid-now`: a subscription whose payment hasn't gone
        /// through yet, or a licence past its date. It can have notes online
        /// again once it does, so this is asked again from `retryAt`
        /// (review SRV-07), never believed for a month like `notEligible`.
        case notPaidNow(retryAt: Date?)
        /// 401: the token wasn't accepted.
        case badToken
        /// 413: the meeting is too long to send.
        case tooLarge
        /// 5xx, a timeout, or an answer that can't be read.
        case unavailable
        /// The request never left: no network. Not from the server; the
        /// app tells this one apart from its own error.
        case offline

        public static func read(status: Int, body: Data) -> Reply {
            let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            switch status {
            case 200:
                let text: String?
                if let notes = object["notes"] as? String {
                    text = notes
                } else if let notes = object["notes"], JSONSerialization.isValidJSONObject(notes),
                          let data = try? JSONSerialization.data(withJSONObject: notes) {
                    // Already read by the server: put back as text, read the same way.
                    text = String(data: data, encoding: .utf8)
                } else {
                    text = nil
                }
                guard let text else { return .unavailable }
                let used = (object["usedFraction"] as? NSNumber)?.doubleValue
                return .notes(text: text, model: object["model"] as? String,
                              usedFraction: used.map { min(1, max(0, $0)) })
            case 401: return .badToken
            case 402: return .allowanceUsed(resetsAt: CloudNotesAllowance.date(object["resetsAt"] as? String))
            case 403:
                guard object["error"] as? String == "not-paid-now" else { return .notEligible }
                return .notPaidNow(retryAt: CloudNotesAllowance.date(object["retryAt"] as? String))
            case 413: return .tooLarge
            default: return .unavailable
            }
        }

        /// For the log: the kind only, never the text.
        public var logName: String {
            switch self {
            case .notes: return "notes"
            case .allowanceUsed: return "month's allowance used"
            case .notEligible: return "not eligible"
            case .notPaidNow: return "not paid for now"
            case .badToken: return "token refused"
            case .tooLarge: return "too large"
            case .unavailable: return "unavailable"
            case .offline: return "offline"
            }
        }
    }
}

// MARK: - Routing

/// What decides where a meeting's notes are written.
public struct CloudNotesConditions: Equatable, Sendable {
    /// `meetings.cloudNotes.enabled`: on unless set to false (from 1.0.20).
    public var hiddenSwitch: Bool
    /// "Write notes online" in Settings: nil until the switch is touched,
    /// which counts as on. Only false keeps a subscriber's notes on the Mac.
    public var setting: Bool?
    /// The plan the call runs under (`PlanSnapshot.kept`): the one it started
    /// on, or a bigger one bought since. Never the plan at the call's end
    /// alone, or a subscription that ended mid-call would take its notes with
    /// it.
    public var plan: PlanSnapshot
    public var hasToken: Bool
    /// The licence server's address, built into the app.
    public var hasServer: Bool
    public var online: Bool
    /// Words said in the meeting (`NumberedTranscript.wordCount`).
    public var words: Int
    /// The prompt's size as the server counts it (`CloudNotes.size`).
    public var promptSize: Int
    /// Until when this month's online notes are used (a 402).
    public var allowanceUntil: Date?
    /// Until when the server's "not eligible" is believed (a 403).
    public var notEligibleUntil: Date?
    /// The licence's payment can't be confirmed (`Entitlement.overdue`): a
    /// plan that writes notes online keeps its calls waiting for them.
    public var paymentLate: Bool
    public var now: Date

    public init(hiddenSwitch: Bool, setting: Bool?, plan: PlanSnapshot, hasToken: Bool,
                hasServer: Bool, online: Bool, words: Int, promptSize: Int = 0, allowanceUntil: Date? = nil,
                notEligibleUntil: Date? = nil, paymentLate: Bool = false, now: Date) {
        self.hiddenSwitch = hiddenSwitch
        self.setting = setting
        self.plan = plan
        self.hasToken = hasToken
        self.hasServer = hasServer
        self.online = online
        self.words = words
        self.promptSize = promptSize
        self.allowanceUntil = allowanceUntil
        self.notEligibleUntil = notEligibleUntil
        self.paymentLate = paymentLate
        self.now = now
    }
}

/// Where a meeting's notes are written: online, or on the Mac and why.
public enum CloudNotesRoute: Equatable, Sendable {
    case online
    case mac(Reason)

    public enum Reason: Equatable, Sendable {
        /// Notes online aren't switched on on this Mac: today's notes, untouched.
        case hiddenSwitchOff
        /// "Write notes online" switched off in Settings.
        case settingOff
        /// A plan that doesn't write notes online: Free, an old trial, or
        /// Lifetime (`PlanLimits.writesNotesOnline`).
        case notSubscribed
        /// Pro whose payment can't be confirmed (`Entitlement.overdue`): the
        /// call waits, and its notes are written once the licence is good
        /// again (the owner's call, 2026-12-21).
        case paymentLate
        case noToken
        /// This build has no licence server.
        case noServer
        /// Too little was said for notes at all (`MeetingNotes.minimumWords`).
        case tooShort
        /// Too long to send (`CloudNotes.promptLimit`).
        case tooLong
        /// The server said this licence can't have them, a little while ago.
        case notEligible(until: Date)
        /// This month's online notes are used.
        case allowanceUsed(until: Date)
        case offline

        /// For the log.
        public var logName: String {
            switch self {
            case .hiddenSwitchOff: return "switched off"
            case .settingOff: return "switched off in Settings"
            case .notSubscribed: return "not a subscriber"
            case .paymentLate: return "payment not confirmed"
            case .noToken: return "no licence token"
            case .noServer: return "no server in this build"
            case .tooShort: return "too little said"
            case .tooLong: return "too long to send"
            case .notEligible: return "not eligible, remembered"
            case .allowanceUsed: return "month's allowance used"
            case .offline: return "offline"
            }
        }
    }

    /// Online only when every condition holds; otherwise the first one that
    /// doesn't, in this order. Nobody is asked: a subscriber's notes go
    /// online unless "Write notes online" was switched off in Settings.
    public static func decide(_ conditions: CloudNotesConditions) -> CloudNotesRoute {
        let now = conditions.now
        guard conditions.hiddenSwitch else { return .mac(.hiddenSwitchOff) }
        guard conditions.setting != false else { return .mac(.settingOff) }
        guard conditions.plan.limits.writesNotesOnline else {
            return .mac(conditions.paymentLate && conditions.plan.plan.notesOnline ? .paymentLate : .notSubscribed)
        }
        guard conditions.hasToken else { return .mac(.noToken) }
        guard conditions.hasServer else { return .mac(.noServer) }
        guard conditions.words >= MeetingNotes.minimumWords else { return .mac(.tooShort) }
        guard conditions.promptSize <= CloudNotes.promptLimit else { return .mac(.tooLong) }
        if let until = conditions.notEligibleUntil, until > now { return .mac(.notEligible(until: until)) }
        if let until = conditions.allowanceUntil, until > now { return .mac(.allowanceUsed(until: until)) }
        guard conditions.online else { return .mac(.offline) }
        return .online
    }

    /// Notes the Mac writes for this reason are written online once the
    /// Mac is back online. Only for being offline: every other reason is one
    /// the Mac being online again doesn't change.
    public var waitsForOnline: Bool { self == .mac(.offline) }
}

// MARK: - The month's allowance

/// What is said when this month's online notes are used (a 402), and when.
public enum CloudNotesAllowance {
    /// How long a 403 ("not eligible") is believed before asking again, for
    /// the same licence token (`notEligibleUntil`). A licence that buys no
    /// online notes, a 100%-off friend's, would otherwise send a meeting to
    /// the server to be refused every day. A new token, renewed or bought,
    /// asks again at once.
    public static let notEligibleFor: TimeInterval = 30 * 86_400

    /// Until when a `not-paid-now` 403 is believed: the server's `retryAt`,
    /// held between an hour and two days, and a day when it sends none. A
    /// payment that goes through is seen within a day, and a server that
    /// says "now" or "next year" can't make the Mac ask every call or never.
    public static func notPaidUntil(retryAt: Date?, now: Date) -> Date {
        let wait = retryAt.map { $0.timeIntervalSince(now) } ?? 86_400
        return now.addingTimeInterval(min(max(wait, 3_600), 2 * 86_400))
    }

    /// A short mark of a licence token, kept beside a 403 so the refusal is
    /// tied to the licence it was for. Not the token: it can't be read back.
    public static func tokenMark(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The 403 kept on this Mac, believed only for the token it came with:
    /// nil for any other token, for none, or for one kept without a mark.
    public static func notEligibleUntil(saved: Date?, savedMark: String?, token: String?) -> Date? {
        guard let saved, let savedMark, let token, savedMark == tokenMark(token) else { return nil }
        return saved
    }

    /// The server's date: ISO 8601 with or without fractions of a second,
    /// or a day alone ("2026-11-01").
    public static func date(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let full = ISO8601DateFormatter()
        if let date = full.date(from: text) { return date }
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = full.date(from: text) { return date }
        full.formatOptions = [.withFullDate]
        return full.date(from: text)
    }

    /// Until when no notes are asked of the server: its `resetsAt`, the
    /// time to try again, whatever it is (the latest one sent wins).
    /// Without one, the first day of next month. One already past, from a
    /// clock that is off, waits an hour, so a refusal is never asked again
    /// straight away.
    public static func until(resetsAt: Date?, now: Date, calendar: Calendar = .current) -> Date {
        if let resetsAt { return resetsAt > now ? resetsAt : now.addingTimeInterval(3_600) }
        return calendar.dateInterval(of: .month, for: now)?.end ?? now.addingTimeInterval(30 * 86_400)
    }

    /// The day and month, the way the person's Mac writes them: "1 November",
    /// or "November 1" where that is the way.
    public static func day(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("dMMMM")
        return formatter.string(from: date)
    }

    /// Whether the notice offers a bigger plan: "Upgrade for more." and an
    /// Upgrade button to the website's plans. Off because there is no higher
    /// plan to move to yet; turning it on brings both back as they were.
    public static let offersUpgrade = false

    /// Said where the notes say they are ready, never as an error, in the
    /// words the notes page uses (`MeetingFiles.allowanceUsedMacLine`).
    /// `macWrites` false is a Mac that can't write notes: this call's are
    /// written online on that day instead (`CloudNotesRedo`).
    public static func message(until: Date, macWrites: Bool = true,
                               locale: Locale = .current, timeZone: TimeZone = .current,
                               offersUpgrade: Bool = CloudNotesAllowance.offersUpgrade) -> String {
        // Shown in the app, so in its language; the page keeps the English
        // line and `MeetingNotesShown` says it again.
        let day = day(until, locale: locale, timeZone: timeZone)
        let said = macWrites
            ? String(localized: "This month's online notes are used up, so these were written on your Mac.")
                + " " + String(localized: "Online notes are back on \(day).")
            : String(localized: "This month's online notes are used up, so this call's notes will be written on \(day).")
        return said + (offersUpgrade ? " " + String(localized: "Upgrade for more.") : "")
    }

    /// The button beside the notice, only while `offersUpgrade` is on.
    public static var upgradeButton: String { String(localized: "Upgrade") }

    /// Whether to say it: once a month, however many times the server
    /// refuses in it and whatever dates it sends.
    public static func noticeDue(lastShown: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let lastShown else { return true }
        return !calendar.isDate(lastShown, equalTo: now, toGranularity: .month)
    }
}

// MARK: - The switch in Settings

/// "Write notes online" in Settings, for subscribers: on until it is
/// switched off. Nothing asks under the notes; this row says where the
/// transcript goes, and is the way to keep it on the Mac.
public enum CloudNotesSetting {
    public static var title: String { String(localized: "Write notes online") }
    /// Says whose model the transcript goes to: OpenAI's GPT, run by
    /// Microsoft Azure (the server's only route to it that keeps nothing,
    /// `worker/src/openrouter.js`), and what switching it off leaves.
    public static let subtitle = String(localized: "When a call ends, its transcript goes through Airlock's server to OpenAI's GPT, run by Microsoft Azure, to write its notes and to-dos. Neither Airlock, OpenAI nor Microsoft keeps it, and it isn't used to train AI. Off, calls keep their transcript and a title.")

    /// On unless switched off: an untouched switch is on.
    public static func isOn(_ setting: Bool?) -> Bool { setting != false }
}

// MARK: - Written again once online

/// The meetings whose notes are still to be written online, written when
/// they can be: newest first, a few at a time, so it can never become a loop.
///
/// Two kinds wait. Notes the Mac wrote while offline are sent once at most,
/// when the network comes back: a meeting the server has answered for (an
/// error, a refusal, notes that didn't hold up) is never sent again, since a
/// failed call may already have cost money and the Mac's notes are there.
///
/// A Mac that can't write notes (no Apple Intelligence) has only the
/// online ones, so its meetings keep waiting: after a failure they are tried
/// again a few times (`retryWaits`), and after this month's online notes are
/// used they wait for the day they come back. The page says which
/// (`MeetingFiles.waitingLine`).
public enum CloudNotesRedo {
    /// Meetings written again each time the network comes back.
    public static let perReturn = 3
    /// Times a meeting with the Mac's notes is sent. Counted before it is,
    /// so a request cut short by a quit is not made again either.
    public static let maxTries = 1
    /// How long a meeting with no notes waits before each try after one that
    /// didn't work: an hour, then six, then a day. The first wait follows
    /// the call itself; after the last try, it stops waiting, and its page
    /// keeps the transcript and says why there are no notes.
    public static let retryWaits: [TimeInterval] = [3_600, 6 * 3_600, 86_400]

    /// Times a meeting is sent again: once for the Mac's notes, and once per
    /// wait in `retryWaits` for a page with none.
    public static func maxTries(for writer: MeetingNotesWriter) -> Int {
        writer.noNotesYet == nil ? maxTries : retryWaits.count
    }

    /// Whether a meeting's notes are to be written online now: waiting,
    /// tries left, and its date (if it has one) come.
    public static func isDue(_ writer: MeetingNotesWriter, now: Date) -> Bool {
        guard writer.waitsForOnline, writer.onlineTries < maxTries(for: writer) else { return false }
        return writer.notBefore.map { $0 <= now } ?? true
    }

    /// The meetings to write again now, newest first, at most `perReturn`:
    /// finished meetings that are due (`isDue`).
    public static func waiting(_ calls: [(folder: URL, record: MeetingRecord)], now: Date = Date())
        -> [(folder: URL, record: MeetingRecord)] {
        let waiting = calls.filter { call in
            guard let writer = call.record.notesWriter, call.record.endedAt != nil else { return false }
            return isDue(writer, now: now)
        }
        return Array(waiting.sorted { $0.record.startedAt > $1.record.startedAt }.prefix(perReturn))
    }

    /// How long after a look that left meetings due it looks again: they
    /// were not sent for a reason that may not have changed (switched off,
    /// more than `perReturn` at once), and are not asked about every minute.
    public static let lookAgainAfter: TimeInterval = 3_600

    /// When to look again for meetings that wait for a date: the earliest
    /// one to come, or `lookAgainAfter` from now for one already due. Nil
    /// when none waits for a date; the rest wait for the network.
    public static func nextLook(_ calls: [(folder: URL, record: MeetingRecord)], now: Date) -> Date? {
        calls.compactMap { call -> Date? in
            guard let writer = call.record.notesWriter, call.record.endedAt != nil,
                  writer.waitsForOnline, writer.onlineTries < maxTries(for: writer),
                  let date = writer.notBefore else { return nil }
            return date > now ? date : now.addingTimeInterval(lookAgainAfter)
        }.min()
    }

    /// Whether a change in the network is a reason to look: only coming
    /// online, from offline or from not knowing yet (the app starting).
    public static func shouldStart(wasOnline: Bool?, isOnline: Bool) -> Bool {
        isOnline && wasOnline != true
    }

    /// What to do with a waiting meeting, from where its notes would go now.
    public enum Step: Equatable, Sendable {
        /// Send it.
        case send
        /// Never: it stops waiting, with whatever notes the Mac wrote.
        case leave
        /// Not now: it keeps waiting, and so do the rest.
        case stop
        /// A page with no notes, and this month's online notes are used:
        /// it waits for the day they come back, and the page says so.
        case waitUntil(Date)
    }

    public static func step(for route: CloudNotesRoute, writer: MeetingNotesWriter? = nil) -> Step {
        switch route {
        case .online: return .send
        // Nothing about this meeting will change.
        case .mac(.tooShort), .mac(.tooLong): return .leave
        case .mac(.allowanceUsed(let until)) where writer?.noNotesYet != nil: return .waitUntil(until)
        // Waiting for a payment that won't come now: the shop said the
        // subscription ended. The page says what any Free call's says.
        case .mac(.notSubscribed) where writer?.noNotesYet == .paymentLate: return .leave
        // Offline again, this month's notes used, switched off, no longer
        // a subscriber: maybe later.
        case .mac: return .stop
        }
    }

    /// Why a meeting's notes weren't written online when the call ended.
    public enum Missed: Equatable, Sendable {
        /// Not asked, or refused, for this reason.
        case mac(CloudNotesRoute.Reason)
        /// Asked, and no notes came back that hold up.
        case failed
    }

    /// The writer for a meeting the Mac couldn't write notes for either:
    /// waiting to be written online, and from when. Nil when waiting would
    /// change nothing (switched off, not a subscriber, not eligible, too
    /// short or too long): the page says why there are no notes, as before.
    /// A payment that can't be confirmed waits with no date: for the
    /// licence to be good again, which the app looks at when the plan
    /// changes.
    public static func withoutNotes(_ missed: Missed, now: Date) -> MeetingNotesWriter? {
        switch missed {
        case .failed: return .noNotes(.failed, at: now, notBefore: now.addingTimeInterval(retryWaits[0]))
        case .mac(.offline): return .noNotes(.offline, at: now)
        case .mac(.allowanceUsed(let until)): return .noNotes(.allowanceUsed, at: now, notBefore: until)
        case .mac(.paymentLate): return .noNotes(.paymentLate, at: now)
        case .mac: return nil
        }
    }

    /// The writer once a sent meeting came back without notes.
    /// - The request never left the Mac (`CloudNotes.neverLeft`): still
    ///   waiting, its try given back.
    /// - A page with no notes and tries left: waiting for its next try.
    /// - Otherwise: it stops waiting (`stopped`).
    public static func afterFailedTry(_ writer: MeetingNotesWriter, neverLeft: Bool,
                                      now: Date = Date()) -> MeetingNotesWriter {
        var writer = writer
        if neverLeft {
            writer.onlineTries = max(0, writer.onlineTries - 1)
            return writer
        }
        guard writer.noNotesYet != nil, writer.onlineTries < retryWaits.count else { return stopped(writer) }
        writer.noNotesYet = .failed
        writer.notBefore = now.addingTimeInterval(retryWaits[writer.onlineTries])
        return writer
    }

    /// The writer of a page with no notes once this month's online notes
    /// are found used: waiting for `until`, its try given back, since a
    /// refusal costs nothing.
    public static func afterAllowanceUsed(_ writer: MeetingNotesWriter, until: Date,
                                          triedNow: Bool) -> MeetingNotesWriter {
        var writer = writer
        writer.noNotesYet = .allowanceUsed
        writer.notBefore = until
        if triedNow { writer.onlineTries = max(0, writer.onlineTries - 1) }
        return writer
    }

    /// Whether stopping the wait of `writer` leaves a call that was promised
    /// notes without any: the person is told, on the page and by the Mac,
    /// since by then nobody is looking at the notch for it.
    public static func gaveUp(_ writer: MeetingNotesWriter) -> Bool {
        writer.waitsForOnline && writer.noNotesYet != nil
    }

    /// The writer once a meeting stops waiting: its notes are what is on
    /// the page now.
    public static func stopped(_ writer: MeetingNotesWriter) -> MeetingNotesWriter {
        var writer = writer
        writer.waitsForOnline = false
        writer.noNotesYet = nil
        writer.notBefore = nil
        return writer
    }
}
