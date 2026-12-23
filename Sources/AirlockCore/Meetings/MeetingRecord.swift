import Foundation

/// Who said a line in a call transcript.
///
/// Known from WHERE the words came from, never guessed from a voice: the
/// microphone is you, and the call app's own sound is everyone else. The two
/// are recorded as separate tracks and never mixed, which is what makes this
/// certain rather than a model's opinion. "Them" can be several people. When
/// the voice model is on they are told apart as Person 1, Person 2…, by voice
/// within one call and never by name (`MeetingSegment.person`, `CallVoices`):
/// a wrong name is worse than none. A call the calendar says was with one
/// person is the exception: the other side can only be them
/// (`MeetingRecord.label(for:)`). Notes of a meeting in person have no
/// "you" side: the one microphone hears the whole room, so every line is
/// "them" and is told apart by voice like a call's (`isInPerson`).
public enum MeetingSpeaker: String, Codable, Sendable {
    case me
    case them

    public var label: String { self == .me ? "You" : "Them" }
}

/// One finished stretch of speech, as the recogniser delivered it.
public struct MeetingSegment: Codable, Equatable, Sendable {
    public var speaker: MeetingSpeaker
    /// Seconds from the start of the meeting.
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
    /// Which voice on the other side said it, numbered from 1 in the order
    /// they first spoke, in this call only. Nil for "You", for a call heard
    /// as one voice, and for every call before the voice model (an older
    /// `meeting.json` has no key, and decodes as nil).
    public var person: Int?

    public init(speaker: MeetingSpeaker, start: TimeInterval, end: TimeInterval, text: String,
                person: Int? = nil) {
        self.speaker = speaker
        self.start = start
        self.end = max(start, end)
        self.text = text
        self.person = person
    }
}

/// A line the person typed during the call. Theirs, word for word: it is
/// shown as they wrote it, and it tells the notes what mattered to them.
public struct MeetingJot: Codable, Equatable, Sendable {
    /// Seconds from the start of the meeting.
    public var at: TimeInterval
    public var text: String

    public init(at: TimeInterval, text: String) {
        self.at = at
        self.text = text
    }
}

/// A stretch of the call the notes were paused for. Nothing said in it is
/// written down, and the transcript says where the gap is so it does not
/// read as silence.
public struct MeetingPause: Codable, Equatable, Sendable {
    /// Seconds from the start of the meeting.
    public var start: TimeInterval
    /// Nil while still paused.
    public var end: TimeInterval?

    public init(start: TimeInterval, end: TimeInterval? = nil) {
        self.start = start
        self.end = end.map { max(start, $0) }
    }
}

/// Which language one side of a call was listened in, from when.
///
/// One when a side settles its language, and one more each time it follows
/// the call into another (`CallLanguageFollow`). What the transcript's
/// "Catalan from 10:12" divider is drawn from, and what tells the notes which
/// stretches are in a language their writer cannot read.
public struct MeetingListening: Codable, Equatable, Sendable {
    public var speaker: MeetingSpeaker
    /// Seconds from the start of the meeting.
    public var from: TimeInterval
    /// A locale identifier, "ca_ES".
    public var language: String

    public init(speaker: MeetingSpeaker, from: TimeInterval, language: String) {
        self.speaker = speaker
        self.from = from
        self.language = language
    }
}

/// A line heard by the take a side switched away from, kept while the one
/// shown is in a language Apple's notes writer cannot read, so the notes
/// can be written from it instead. Never shown in the transcript.
public struct MeetingShadowLine: Codable, Equatable, Sendable {
    public var segment: MeetingSegment
    /// The locale the shadow listened in, "es_ES".
    public var language: String

    public init(segment: MeetingSegment, language: String) {
        self.segment = segment
        self.language = language
    }
}

/// A name the person gave one voice: "Person 2" is Ana, or, in the room,
/// "Person 2" is me. Two kinds of name are guessed (`guessed`), and any
/// name given by hand replaces them: "You" in the room, the voice nearest
/// the Mac, clearly the loudest; and, with "Remember voices" on, a voice
/// that clearly sounds like someone named before (`VoiceBook`).
public struct MeetingVoiceName: Codable, Equatable, Sendable {
    /// The voice: its person number, or `MeetingRecord.otherSide` for the
    /// other side of a call heard as one voice.
    public var voice: Int
    /// What they are called, "Ana". Empty when `isYou`.
    public var name: String
    /// "That's me": in the room, the voice of the person the notes are for.
    public var isYou: Bool
    /// Worked out, not said by the person: "You" from how loud each voice
    /// was on the Mac's microphone, which each pass of telling voices apart
    /// may move or drop, or a name from a remembered voice.
    public var guessed: Bool

    public init(voice: Int, name: String, isYou: Bool = false, guessed: Bool = false) {
        self.voice = voice
        self.name = isYou ? "" : name
        self.isYou = isYou
        self.guessed = guessed
    }

    private enum CodingKeys: String, CodingKey { case voice, name, isYou, guessed }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        voice = try container.decode(Int.self, forKey: .voice)
        name = try container.decode(String.self, forKey: .name)
        isYou = try container.decode(Bool.self, forKey: .isYou)
        // Names saved before guesses existed were all given by hand.
        guessed = try container.decodeIfPresent(Bool.self, forKey: .guessed) ?? false
    }

    /// "You" worked out from loudness.
    public var isGuessedYou: Bool { isYou && guessed }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(voice, forKey: .voice)
        try container.encode(name, forKey: .name)
        try container.encode(isYou, forKey: .isYou)
        if guessed { try container.encode(guessed, forKey: .guessed) }
    }
}

/// The calendar event a call belongs to, as far as the notes need it: the
/// name people know the meeting by, and who else was invited.
public struct MeetingEvent: Codable, Equatable, Sendable {
    public var title: String
    public var start: Date
    /// The OTHER people on the invite, by display name. Never you: a call
    /// with one name here is a call with that one person.
    public var attendees: [String]

    public init(title: String, start: Date, attendees: [String] = []) {
        self.title = title
        self.start = start
        self.attendees = attendees
    }

    /// The other person's name on a one-to-one call, else nil.
    public var oneToOne: String? {
        guard attendees.count == 1 else { return nil }
        let name = attendees[0].trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// The title, when it says anything.
    public var name: String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }
}

/// The recording a meeting's notes were written from, when they were not
/// heard live: a voice memo or a voice note added afterwards
/// (`RecordingImport`). The sound itself is never copied or kept; this is
/// what is known of it.
public struct MeetingRecording: Codable, Equatable, Sendable {
    /// The file's name as it was, "Kitchen planning.m4a".
    public var fileName: String
    /// How long the recording is, in seconds.
    public var seconds: TimeInterval

    public init(fileName: String, seconds: TimeInterval) {
        self.fileName = fileName
        self.seconds = max(0, seconds)
    }

    /// The meeting's name, from the file's (`RecordingImport.title`).
    public var title: String { RecordingImport.title(forFile: fileName) }
}

/// Who wrote a meeting's notes: the Mac's own model, or a larger one online
/// (`CloudNotes`), and whether they still wait to be written online
/// (`CloudNotesRedo`): notes the Mac wrote while offline, and the notes of a
/// Mac that can't write any (no Apple Intelligence).
///
/// Kept only while notes online are switched on at all; every other
/// meeting has none, and its `meeting.json` is what it always was.
public struct MeetingNotesWriter: Codable, Equatable, Sendable {
    public enum Place: String, Codable, Sendable {
        case mac
        case online
    }

    /// The name kept for the Mac's own model.
    public static let macModel = "apple-on-device"

    /// Why a page has no notes yet, on a Mac that can't write them: they
    /// come from online only, later (`CloudNotesRedo`).
    public enum NoNotesYet: String, Codable, Sendable {
        /// The Mac was offline when the call ended.
        case offline
        /// Writing them online didn't work; tried again later.
        case failed
        /// This month's online notes were used; written once they're back.
        case allowanceUsed
        /// Pro whose payment couldn't be confirmed (`Entitlement.overdue`);
        /// written once the licence is good again.
        case paymentLate
    }

    /// Why the Mac wrote the notes rather than the online service: said on
    /// the page (`MeetingFiles.notesPage`) and read by the window, which
    /// offers a better model to notes that didn't get one.
    public enum MacWhy: String, Codable, Sendable {
        /// The plan writes them on the Mac: Free, a trial from before plans,
        /// a subscription that is overdue (whose calls wait for their notes
        /// online, `NoNotesYet.paymentLate`).
        case plan
        /// "Write notes online" is switched off in Settings.
        case setting
        /// The online notes service was asked and didn't answer, or answered
        /// with nothing that held up.
        case serviceDown
        /// This month's online notes are used up (`backOn`).
        case allowanceUsed
        /// Offline when the call ended.
        case offline
        /// Too long to send for notes online (`CloudNotes.promptLimit`).
        /// Older pages say `other`, and an older app reads this as no reason.
        case tooLong
        /// Anything else: too little said, no licence server, a licence the
        /// server won't write notes for.
        case other
    }

    public var place: Place
    /// The model that wrote them: the server's name for it when online.
    /// None while a page has no notes yet.
    public var model: String?
    public var writtenAt: Date
    /// To be written online: notes the Mac wrote while it was offline, or
    /// the notes of a Mac that can't write any (`noNotesYet`). The page says
    /// so under the date (`MeetingFiles.waitingLine`).
    public var waitsForOnline: Bool
    /// How many times writing them online again was tried.
    public var onlineTries: Int
    /// Set while the page has no notes because the Mac can't write them,
    /// and why; nil whenever the Mac wrote them.
    public var noNotesYet: NoNotesYet?
    /// Not sent again before this: the day this month's online notes come
    /// back, or the next try after one that didn't work.
    public var notBefore: Date?
    /// Why the Mac wrote them; nil for notes written online, and on every
    /// page from before it was kept.
    public var why: MacWhy?
    /// The plan the notes were written under (`PlanSnapshot.kept`); nil on
    /// every page from before plans.
    public var plan: PlanSnapshot?
    /// The day this month's online notes come back, for notes the Mac wrote
    /// because they were used up (`MacWhy.allowanceUsed`). Only said on the
    /// page: unlike `notBefore`, nothing waits for it.
    public var backOn: Date?
    /// Written by Claude with the person's own Anthropic key (`OwnKeyNotes`),
    /// not by Airlock's online notes service.
    public var ownKey: Bool
    /// Why the person's own key couldn't write them, when it was asked and
    /// the notes were written the usual way instead: said under the date.
    public var ownKeyProblem: OwnKeyNotes.Problem?
    /// Written online as this Mac's one free try of Pro's notes, on Free
    /// (`FreeNotesTry`): the page says so under the date
    /// (`MeetingFiles.freeTryLine`).
    public var freeTry: Bool

    public init(place: Place, model: String?, writtenAt: Date, waitsForOnline: Bool = false,
                onlineTries: Int = 0, noNotesYet: NoNotesYet? = nil, notBefore: Date? = nil,
                why: MacWhy? = nil, plan: PlanSnapshot? = nil, backOn: Date? = nil,
                ownKey: Bool = false, ownKeyProblem: OwnKeyNotes.Problem? = nil, freeTry: Bool = false) {
        self.place = place
        self.model = model
        self.writtenAt = writtenAt
        self.waitsForOnline = waitsForOnline
        self.onlineTries = max(0, onlineTries)
        self.noNotesYet = noNotesYet
        self.notBefore = notBefore
        self.why = why
        self.plan = plan
        self.backOn = backOn
        self.ownKey = ownKey
        self.ownKeyProblem = ownKeyProblem
        self.freeTry = freeTry
    }

    public static func mac(at date: Date, waitsForOnline: Bool = false, why: MacWhy? = nil,
                           plan: PlanSnapshot? = nil, backOn: Date? = nil) -> MeetingNotesWriter {
        MeetingNotesWriter(place: .mac, model: macModel, writtenAt: date, waitsForOnline: waitsForOnline,
                           why: why, plan: plan, backOn: backOn)
    }

    public static func online(model: String?, at date: Date, plan: PlanSnapshot? = nil) -> MeetingNotesWriter {
        MeetingNotesWriter(place: .online, model: model, writtenAt: date, plan: plan)
    }

    /// Notes written online as this Mac's one free try of Pro's notes.
    public static func freeTry(model: String?, at date: Date) -> MeetingNotesWriter {
        MeetingNotesWriter(place: .online, model: model, writtenAt: date, plan: .free, freeTry: true)
    }

    /// Notes Claude wrote with the person's own key.
    public static func ownKey(model: String?, at date: Date, plan: PlanSnapshot? = nil) -> MeetingNotesWriter {
        MeetingNotesWriter(place: .online, model: model ?? OwnKeyNotes.model, writtenAt: date, plan: plan,
                           ownKey: true)
    }

    /// A page with no notes, on a Mac that can't write them, waiting for
    /// them to be written online.
    public static func noNotes(_ why: NoNotesYet, at date: Date, notBefore: Date? = nil) -> MeetingNotesWriter {
        MeetingNotesWriter(place: .mac, model: nil, writtenAt: date, waitsForOnline: true,
                           noNotesYet: why, notBefore: notBefore)
    }

    private enum CodingKeys: String, CodingKey {
        case place, model, writtenAt, waitsForOnline, onlineTries, noNotesYet, notBefore, why, plan, backOn
        case ownKey, ownKeyProblem, freeTry
    }

    /// Fields missing from an older file read as nothing waiting; a reason
    /// or a plan this version doesn't know reads as none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(place: try container.decode(Place.self, forKey: .place),
                  model: try container.decodeIfPresent(String.self, forKey: .model),
                  writtenAt: try container.decode(Date.self, forKey: .writtenAt),
                  waitsForOnline: try container.decodeIfPresent(Bool.self, forKey: .waitsForOnline) ?? false,
                  onlineTries: try container.decodeIfPresent(Int.self, forKey: .onlineTries) ?? 0,
                  noNotesYet: (try? container.decodeIfPresent(NoNotesYet.self, forKey: .noNotesYet)) ?? nil,
                  notBefore: try container.decodeIfPresent(Date.self, forKey: .notBefore),
                  why: (try? container.decodeIfPresent(MacWhy.self, forKey: .why)) ?? nil,
                  plan: (try? container.decodeIfPresent(PlanSnapshot.self, forKey: .plan)) ?? nil,
                  backOn: try container.decodeIfPresent(Date.self, forKey: .backOn),
                  ownKey: (try? container.decodeIfPresent(Bool.self, forKey: .ownKey)) ?? false,
                  ownKeyProblem: (try? container.decodeIfPresent(OwnKeyNotes.Problem.self,
                                                                  forKey: .ownKeyProblem)) ?? nil,
                  freeTry: (try? container.decodeIfPresent(Bool.self, forKey: .freeTry)) ?? false)
    }

    /// As the synthesised encoding, except that notes not written with the
    /// person's own key, or not a free try, say nothing about it, so every
    /// other file stays what it was.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(place, forKey: .place)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encode(writtenAt, forKey: .writtenAt)
        try container.encode(waitsForOnline, forKey: .waitsForOnline)
        try container.encode(onlineTries, forKey: .onlineTries)
        try container.encodeIfPresent(noNotesYet, forKey: .noNotesYet)
        try container.encodeIfPresent(notBefore, forKey: .notBefore)
        try container.encodeIfPresent(why, forKey: .why)
        try container.encodeIfPresent(plan, forKey: .plan)
        try container.encodeIfPresent(backOn, forKey: .backOn)
        if ownKey { try container.encode(ownKey, forKey: .ownKey) }
        try container.encodeIfPresent(ownKeyProblem, forKey: .ownKeyProblem)
        if freeTry { try container.encode(freeTry, forKey: .freeTry) }
    }
}

extension MeetingNotesWriter.MacWhy {
    /// Why the Mac wrote them, from why the online service wasn't asked or
    /// refused (`CloudNotesRoute.Reason`).
    public init(_ reason: CloudNotesRoute.Reason) {
        switch reason {
        case .settingOff: self = .setting
        case .notSubscribed, .paymentLate: self = .plan
        case .allowanceUsed: self = .allowanceUsed
        case .offline: self = .offline
        case .tooLong: self = .tooLong
        case .hiddenSwitchOff, .noToken, .noServer, .tooShort, .notEligible: self = .other
        }
    }
}

/// Everything known about one call's notes: which app, when, and what was said.
///
/// Text only, on purpose (the owner, 2026-10-08): no audio is ever written to
/// disk. That makes this record the whole of what is kept, and the reason it is
/// rewritten after every segment — a crash or a quit mid-call loses at most
/// the sentence in flight, not the meeting.
public struct MeetingRecord: Codable, Equatable, Sendable {
    public var bundleID: String
    public var appName: String
    public var site: MeetingLink.Provider?
    public var startedAt: Date
    /// Nil while notes are still being taken.
    public var endedAt: Date?
    /// When the call ended too short to keep (`MeetingNotesFlow.shortestKept`).
    /// The folder is removed once the call has had its chance to come back
    /// (`sameMeetingWindow`), and until then nothing lists it. Nil for every
    /// call that is kept, and cleared if this one carries on.
    public var droppedAt: Date?
    /// The recogniser languages that produced the text, for the record.
    public var languages: [String]
    /// In order of when they were said, whichever track they came from.
    public private(set) var segments: [MeetingSegment]
    /// The calendar event the call was found to belong to, if any. Copied in
    /// when the notes start and kept with them, so the notes stay named after
    /// the meeting whatever the calendar says later.
    public var event: MeetingEvent?
    /// Lines typed during the call, in time order.
    public private(set) var jots: [MeetingJot]
    /// Moments the person flagged as important, in time order. Each one
    /// covers the half-minute before it (`markReach`): by the time somebody
    /// reaches for the button, the thing worth keeping has just been said.
    public private(set) var marks: [TimeInterval]
    /// When the notes were paused, in time order. Only the last can be open.
    public private(set) var pauses: [MeetingPause]
    /// Which language each side was listened in, from when, in time order.
    public private(set) var listenings: [MeetingListening]
    /// What the other listening heard while a side was in a language the
    /// notes writer cannot read, in time order (`MeetingShadowLine`).
    public private(set) var shadow: [MeetingShadowLine]
    /// The names given to voices after the meeting, one per voice, in the
    /// order they were given (`name(_:as:)`).
    public private(set) var names: [MeetingVoiceName]
    /// The recording the notes were written from, for a meeting added from
    /// one rather than heard live; nil for every other. A recording is read
    /// as a meeting in the room (`isInPerson`), and `endedAt` stays nil
    /// until every second of it has been heard.
    public var recording: MeetingRecording?
    /// Who wrote the notes, while notes online are switched on
    /// (`MeetingNotesWriter`); nil otherwise, and on every older meeting.
    public var notesWriter: MeetingNotesWriter?
    /// The short name the notes gave the meeting (`MeetingNotes.title`),
    /// kept from the last notes that named it. It names a meeting the
    /// calendar and a recording do not (`MeetingFiles.title(of:)`); nil on
    /// every older meeting, which keeps the name it had.
    public var topic: String?
    /// The plan the call started on. Its notes are written the way that plan
    /// writes them even if the plan changes before the call ends
    /// (`PlanSnapshot.kept`). Nil on every call from before plans.
    public var startedOn: PlanSnapshot?
    /// How long the notes listened when the plan's limit stopped them
    /// (`PlanLimits.notesListenFor`): the call went on without them, and the
    /// notes page says they cover only its start. Nil for notes that
    /// listened as long as they were meant to.
    public var stoppedAtLimit: TimeInterval?
    /// What a Free call said past the notes limit, sealed (`LockedPart`).
    /// `segments` hold only what came before it, so the notes, the
    /// transcript file and search see the first part alone. Nil on every
    /// call that wasn't locked, and once a paid plan opened it.
    public var locked: LockedPart?
    /// How many minutes a paid plan opened (`unlock`): the notes of the
    /// part before the limit were written without them, which the offer to write them
    /// again says. Nil on every call that was never locked.
    public var openedMinutes: Int?
    /// The name the person gave the call in the notes window. It names the
    /// call before anything else does (`MeetingFiles.title(of:)`); nil until
    /// they rename it.
    public var givenTitle: String?

    public init(bundleID: String, appName: String, site: MeetingLink.Provider? = nil,
                startedAt: Date, endedAt: Date? = nil, languages: [String] = [],
                segments: [MeetingSegment] = [], event: MeetingEvent? = nil,
                jots: [MeetingJot] = [], marks: [TimeInterval] = [], pauses: [MeetingPause] = [],
                listenings: [MeetingListening] = [], shadow: [MeetingShadowLine] = [],
                droppedAt: Date? = nil, names: [MeetingVoiceName] = [],
                recording: MeetingRecording? = nil, notesWriter: MeetingNotesWriter? = nil,
                topic: String? = nil, startedOn: PlanSnapshot? = nil, stoppedAtLimit: TimeInterval? = nil,
                locked: LockedPart? = nil) {
        self.bundleID = bundleID
        self.appName = appName
        self.site = site
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.droppedAt = droppedAt
        self.languages = languages
        self.segments = segments.sorted { $0.start < $1.start }
        self.event = event
        self.jots = jots.sorted { $0.at < $1.at }
        self.marks = marks.sorted()
        self.pauses = pauses.sorted { $0.start < $1.start }
        self.listenings = listenings.sorted { $0.from < $1.from }
        self.shadow = shadow.sorted { $0.segment.start < $1.segment.start }
        self.recording = recording
        self.notesWriter = notesWriter
        self.topic = MeetingNotes.title(topic)
        self.startedOn = startedOn
        self.stoppedAtLimit = stoppedAtLimit
        self.locked = locked
        self.names = []
        for name in names { self.name(name.voice, as: name.isYou ? nil : name.name, isYou: name.isYou) }
    }

    /// A `meeting.json` written before events, jots, marks, pauses,
    /// listenings, the shadow, names, recordings, topics, plans and locks existed has none of
    /// their keys. It still opens, with all of them empty: those files are
    /// calls somebody had, and an update must not lose them.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            bundleID: try container.decode(String.self, forKey: .bundleID),
            appName: try container.decode(String.self, forKey: .appName),
            site: try container.decodeIfPresent(MeetingLink.Provider.self, forKey: .site),
            startedAt: try container.decode(Date.self, forKey: .startedAt),
            endedAt: try container.decodeIfPresent(Date.self, forKey: .endedAt),
            languages: try container.decodeIfPresent([String].self, forKey: .languages) ?? [],
            segments: try container.decodeIfPresent([MeetingSegment].self, forKey: .segments) ?? [],
            event: try container.decodeIfPresent(MeetingEvent.self, forKey: .event),
            jots: try container.decodeIfPresent([MeetingJot].self, forKey: .jots) ?? [],
            marks: try container.decodeIfPresent([TimeInterval].self, forKey: .marks) ?? [],
            pauses: try container.decodeIfPresent([MeetingPause].self, forKey: .pauses) ?? [],
            listenings: try container.decodeIfPresent([MeetingListening].self, forKey: .listenings) ?? [],
            shadow: try container.decodeIfPresent([MeetingShadowLine].self, forKey: .shadow) ?? [],
            droppedAt: try container.decodeIfPresent(Date.self, forKey: .droppedAt),
            names: try container.decodeIfPresent([MeetingVoiceName].self, forKey: .names) ?? [],
            recording: try container.decodeIfPresent(MeetingRecording.self, forKey: .recording),
            notesWriter: try container.decodeIfPresent(MeetingNotesWriter.self, forKey: .notesWriter),
            topic: try container.decodeIfPresent(String.self, forKey: .topic),
            startedOn: try container.decodeIfPresent(PlanSnapshot.self, forKey: .startedOn),
            stoppedAtLimit: try container.decodeIfPresent(TimeInterval.self, forKey: .stoppedAtLimit),
            locked: try container.decodeIfPresent(LockedPart.self, forKey: .locked))
        openedMinutes = try container.decodeIfPresent(Int.self, forKey: .openedMinutes)
        givenTitle = try container.decodeIfPresent(String.self, forKey: .givenTitle)
    }

    /// The name people know the call by: the meeting service when the call is
    /// in a browser tab, the app otherwise.
    public var callName: String { site?.displayName ?? appName }

    /// Inserted in time order. The two tracks finish their sentences at
    /// different moments, so arrival order is not speaking order.
    ///
    /// Never past a lock: a line from there is sealed (`add(_:sealing:)`),
    /// and one that reaches here is dropped rather than kept in plain text.
    public mutating func add(_ segment: MeetingSegment) {
        let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let locked, segment.start >= locked.from { return }
        var clean = segment
        clean.text = text
        let index = segments.lastIndex { $0.start <= clean.start }.map { $0 + 1 } ?? 0
        segments.insert(clean, at: index)
    }

    public var isEmpty: Bool { segments.isEmpty }

    /// The same call with other lines, for what is written from it rather
    /// than shown (`MeetingNotesSource`).
    mutating func replaceSegments(with segments: [MeetingSegment]) {
        self.segments = segments.sorted { $0.start < $1.start }
    }

    /// The shadow with other lines (`CallVoices`, which numbers its voices).
    mutating func replaceShadow(with shadow: [MeetingShadowLine]) {
        self.shadow = shadow.sorted { $0.segment.start < $1.segment.start }
    }

    /// What the transcript and the summary read: every segment the microphone
    /// heard only because the speakers were playing it is gone.
    public var spokenSegments: [MeetingSegment] { MeetingEcho.removingEchoes(from: segments) }

    /// Seconds from start to end, or to `now` while still running.
    public func duration(at now: Date) -> TimeInterval {
        max(0, (endedAt ?? now).timeIntervalSince(startedAt))
    }

    // MARK: - Who the other side is

    /// Notes started by hand with no call (`OngoingCall.inPerson`): the
    /// microphone heard everyone in the room, you among them. Every line is
    /// on the "them" side, so the voices are told apart like a call's other
    /// side, and nothing is ever "You": which voice is yours is not known.
    public var isInPerson: Bool { bundleID == OngoingCall.inPersonBundleID }

    /// The other person's name when the calendar says the call was with one
    /// person, else nil. Only then is "Them" certainly one person; with two
    /// or more on the invite, any one name could be the wrong one. Never in
    /// person: the room's one microphone heard you as well as them.
    public var otherName: String? { isInPerson ? nil : event?.oneToOne }

    /// What a speaker is called in the transcript: "You", or the other
    /// person's name on a one-to-one call, or the name given to the other
    /// side (`names`). In person, a line no voice was given to is "Someone",
    /// or the name given to the room when it was one voice (`isOneVoiceRoom`).
    public func label(for speaker: MeetingSpeaker) -> String {
        if speaker == .them, let named = givenLabel(of: Self.otherSide), !isInPerson || isOneVoiceRoom {
            return named
        }
        return unnamedLabel(for: speaker)
    }

    /// What the speaker of `segment` is called: as `label(for:)`, except
    /// that on a call with several voices told apart each is "Person 2",
    /// or the name given to that voice. The calendar's one name wins over
    /// the voices: a one-to-one call is never split.
    public func label(for segment: MeetingSegment) -> String {
        if !names.isEmpty, let voice = voice(of: segment), let named = givenLabel(of: voice) { return named }
        return voiceLabel(for: segment)
    }

    /// `label(for:)` without the names given after the meeting: "Person 2".
    /// What the notes writer reads, so the notes are written the same way
    /// whatever anyone was called, and the names are put in afterwards
    /// (`MeetingNaming`), where they can be changed again.
    public func voiceLabel(for segment: MeetingSegment) -> String {
        guard segment.speaker == .them, otherName == nil, let person = segment.person else {
            return unnamedLabel(for: segment.speaker)
        }
        return Self.personLabel(person)
    }

    private func unnamedLabel(for speaker: MeetingSpeaker) -> String {
        if isInPerson { return Self.someone }
        return speaker == .me ? speaker.label : (otherName ?? speaker.label)
    }

    public static func personLabel(_ person: Int) -> String { "Person \(person)" }

    /// A speaker label as the screen shows it. The labels themselves stay
    /// English: they are saved, compared, and handed to the notes writer.
    public static func shownLabel(_ label: String) -> String {
        switch label {
        case MeetingSpeaker.me.label: return String(localized: "You")
        case MeetingSpeaker.them.label: return String(localized: "Them")
        case someone: return String(localized: "Someone")
        default:
            if label.hasPrefix("Person "), let person = Int(label.dropFirst(7)) {
                return String(localized: "Person \(person)")
            }
            return label
        }
    }

    /// Whoever said a line in a meeting in person, when the voices were not
    /// told apart: never "You", which may be wrong.
    public static let someone = "Someone"

    /// The highest person number given so far, 0 when none: a call that
    /// drops and carries on numbers its new voices after these, since
    /// nothing says the voices are the same ones.
    public var lastPerson: Int { segments.compactMap(\.person).max() ?? 0 }

    // MARK: - Names given after the meeting

    /// The voice a name for the other side of a call heard as one voice is
    /// given to. Person numbers start at 1, so it is never one of theirs.
    public static let otherSide = 0

    /// Which voice said `segment`, as far as one can be named: its person
    /// number, or `otherSide` on a call whose other side is one voice (a
    /// one-to-one call always is), and in a room that was one voice. Nil for
    /// your own lines, and in person for a line no voice was given to when
    /// others were: that "Someone" is anyone in the room.
    public func voice(of segment: MeetingSegment) -> Int? {
        voice(of: segment, oneVoiceRoom: isOneVoiceRoom)
    }

    private func voice(of segment: MeetingSegment, oneVoiceRoom: @autoclosure () -> Bool) -> Int? {
        guard segment.speaker == .them else { return nil }
        if otherName == nil, let person = segment.person { return person }
        guard isInPerson else { return Self.otherSide }
        return oneVoiceRoom() ? Self.otherSide : nil
    }

    /// A meeting in the room where no voices were told apart: Airlock heard
    /// one voice, as when somebody takes notes alone, or could not tell them
    /// apart. Every line is then the one voice `otherSide`, which can be
    /// named, or be "That's me", as the other side of a call heard as one
    /// voice can. Until then each line is still "Someone".
    public var isOneVoiceRoom: Bool { isInPerson && !segments.contains { $0.person != nil } }

    /// Every voice that can be named, in the order first heard.
    public var voices: [Int] {
        let room = isOneVoiceRoom
        var heard: [Int] = []
        for segment in spokenSegments {
            if let voice = voice(of: segment, oneVoiceRoom: room), !heard.contains(voice) { heard.append(voice) }
        }
        return heard
    }

    /// The name given to `voice`, if any.
    public func givenName(of voice: Int) -> MeetingVoiceName? {
        names.first { $0.voice == voice }
    }

    /// What a named voice is called: its name, or "You" for "That's me".
    /// Nil while it has no name.
    public func givenLabel(of voice: Int) -> String? {
        givenName(of: voice).map { $0.isYou ? MeetingSpeaker.me.label : $0.name }
    }

    /// Names `voice`, or with `isYou` says it is the person the notes are
    /// for (only ever in the room: on a call your side is your microphone).
    /// A blank name with no `isYou` takes the name away, back to "Person 2".
    public mutating func name(_ voice: Int, as name: String?, isYou: Bool = false) {
        give(voice, name, isYou: isYou, guessed: false)
    }

    /// `name`, keeping whether it was a guess. "You" said by hand takes any
    /// guessed "You" away: there is only one of you.
    mutating func give(_ voice: Int, _ name: String?, isYou: Bool, guessed: Bool) {
        let name = MeetingText.oneLine(name ?? "")
        let you = isYou && isInPerson
        names.removeAll { $0.voice == voice }
        if you && !guessed { names.removeAll(where: \.isGuessedYou) }
        guard you || !name.isEmpty else { return }
        names.append(MeetingVoiceName(voice: voice, name: name, isYou: you, guessed: guessed))
    }

    /// Every voice named as `names` says, and any voice they leave out
    /// back to its number.
    public mutating func replaceNames(with names: [MeetingVoiceName]) {
        self.names = []
        for given in names { give(given.voice, given.name, isYou: given.isYou, guessed: given.guessed) }
    }

    // MARK: - Jots, marks and pauses

    /// A line typed during the call, kept in time order. Blank is ignored.
    public mutating func jot(_ text: String, at: TimeInterval) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let index = jots.lastIndex { $0.at <= at }.map { $0 + 1 } ?? 0
        jots.insert(MeetingJot(at: at, text: text), at: index)
    }

    /// "That was important": the half-minute up to `at` is marked.
    public mutating func mark(at: TimeInterval) {
        let index = marks.lastIndex { $0 <= at }.map { $0 + 1 } ?? 0
        marks.insert(at, at: index)
    }

    /// How far back a mark reaches.
    public static let markReach: TimeInterval = 30

    /// Whether a stretch of speech falls within any mark's reach.
    public func isMarked(_ segment: MeetingSegment) -> Bool {
        marks.contains { mark in segment.start <= mark && segment.end >= mark - Self.markReach }
    }

    /// Opens a pause. A second pause while one is open changes nothing.
    public mutating func pause(at: TimeInterval) {
        guard !isPaused else { return }
        pauses.append(MeetingPause(start: max(at, pauses.last?.end ?? at)))
    }

    /// Closes the open pause, if there is one.
    public mutating func resume(at: TimeInterval) {
        guard isPaused, let last = pauses.indices.last else { return }
        pauses[last].end = max(pauses[last].start, at)
    }

    public var isPaused: Bool { pauses.last.map { $0.end == nil } ?? false }

    /// Brings the saved pauses in line with the notes: `pausedSince` is when
    /// the notes were paused, nil while they are written down (or once they
    /// have ended). A pause the record has not got yet opens where the notes'
    /// pause began; a pause the notes no longer have closes at `now`, which
    /// is also how notes that end while paused close their last pause.
    /// Returns whether anything changed, so the caller knows to save.
    @discardableResult
    public mutating func followPause(since pausedSince: Date?, now: Date) -> Bool {
        switch (pausedSince, isPaused) {
        case let (since?, false):
            pause(at: max(0, since.timeIntervalSince(startedAt)))
            return true
        case (nil, true):
            resume(at: max(0, now.timeIntervalSince(startedAt)))
            return true
        default:
            return false
        }
    }

    // MARK: - Languages

    /// One side is listened in `language` from `from` on. The same language
    /// again is no change; a listening already recorded at or after `from`
    /// is replaced, since what was heard there is being replaced too.
    public mutating func listen(_ speaker: MeetingSpeaker, from: TimeInterval, in language: String) {
        listenings.removeAll { $0.speaker == speaker && $0.from >= from }
        if listenings.last(where: { $0.speaker == speaker })?.language == language { return }
        let index = listenings.lastIndex { $0.from <= from }.map { $0 + 1 } ?? 0
        listenings.insert(MeetingListening(speaker: speaker, from: from, language: language), at: index)
    }

    /// A line from the other listening, in time order. Blank is ignored,
    /// and so is a line past a lock: the shadow is plain text.
    public mutating func addShadow(_ line: MeetingShadowLine) {
        var line = line
        line.segment.text = line.segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.segment.text.isEmpty else { return }
        if let locked, line.segment.start >= locked.from { return }
        let index = shadow.lastIndex { $0.segment.start <= line.segment.start }.map { $0 + 1 } ?? 0
        shadow.insert(line, at: index)
    }

    /// One side followed the call into `language` from `seam` on: what it
    /// said from there is replaced by `lines`, heard in that language.
    ///
    /// `keptAs` names the language the replaced lines were heard in when
    /// they are to be kept as the shadow, which is when `language` is one the
    /// notes writer cannot read. Shadow lines from the seam on go either way:
    /// they were the other listening of a stretch that now has a new one.
    public mutating func switchLanguage(of speaker: MeetingSpeaker, at seam: TimeInterval,
                                        to language: String, lines: [MeetingSegment],
                                        keptAs replaced: String? = nil) {
        let removed = segments.filter { $0.speaker == speaker && $0.start >= seam }
        segments.removeAll { $0.speaker == speaker && $0.start >= seam }
        shadow.removeAll { $0.segment.speaker == speaker && $0.segment.start >= seam }
        if let replaced {
            for segment in removed { addShadow(MeetingShadowLine(segment: segment, language: replaced)) }
        }
        for line in lines where line.speaker == speaker && line.start >= seam { add(line) }
        listen(speaker, from: seam, in: language)
    }
}

// MARK: - The locked part

extension MeetingRecord {
    /// How many minutes of the call are locked, or were before the week
    /// ran out: from the lock to the end, rounded, one at least. Nil for a
    /// call that wasn't locked, or is still going.
    public var lockedMinutes: Int? {
        guard let locked, let endedAt else { return nil }
        let seconds = endedAt.timeIntervalSince(startedAt) - locked.from
        return max(1, Int((seconds / 60).rounded()))
    }

    /// When the last line was heard, the locked lines past the plan's limit
    /// included: where a call the notes never finished ends.
    public var lastHeard: Date {
        let plain = segments.lazy.map(\.end).max() ?? 0
        let sealed = locked?.lines.lazy.map(\.end).max() ?? 0
        return startedAt.addingTimeInterval(max(plain, sealed))
    }

    /// A line heard while the call is locked: sealed when it starts past
    /// the lock, kept plain when it was begun before it.
    public mutating func add(_ segment: MeetingSegment, sealing sealer: CallLock.Sealer) {
        guard let from = locked?.from, segment.start >= from else { return add(segment) }
        var clean = segment
        clean.text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.text.isEmpty, let line = try? sealer.seal(clean) else { return }
        locked?.add(line)
    }

    /// `switchLanguage` on a locked call: the new lines before the lock go
    /// in plain, the rest sealed, and the side's locked lines from the seam
    /// on are replaced. Nothing locked becomes the shadow.
    public mutating func switchLanguage(of speaker: MeetingSpeaker, at seam: TimeInterval,
                                        to language: String, lines: [MeetingSegment],
                                        keptAs replaced: String? = nil, sealing sealer: CallLock.Sealer) {
        guard let from = locked?.from else {
            return switchLanguage(of: speaker, at: seam, to: language, lines: lines, keptAs: replaced)
        }
        switchLanguage(of: speaker, at: seam, to: language, lines: lines.filter { $0.start < from },
                       keptAs: replaced)
        locked?.removeLines(of: speaker, from: seam)
        for line in lines where line.speaker == speaker && line.start >= max(seam, from) {
            add(line, sealing: sealer)
        }
    }

    /// The call whole again: the lock goes, the opened lines join the
    /// others, and so does the note that the notes stopped at the limit.
    public mutating func unlock(_ lines: [MeetingSegment]) {
        openedMinutes = lockedMinutes
        locked = nil
        stoppedAtLimit = nil
        for line in lines { add(line) }
    }
}
