import AppKit
import AirlockCore
import SwiftUI

/// The Calls page of the Airlock window: every call's notes and transcript,
/// newest first, read from the files in `~/Airlock/Meetings/`. "Show" after a
/// call opens it, and so do the menu bar's "Call Notes…" and Settings, on
/// the newest call.
///
/// The files stay the record. This only reads them, so an edit made in a
/// text editor shows here on the next look, and nothing here can lose one.
///
/// It was a window of its own until the owner asked for one Airlock window
/// (2026-10-16). It holds no window now: it chooses the call, then asks the
/// Airlock window to show the calls (`open`, set by `AirlockWindowController`).
@MainActor
final class CallsPage {
    let library: CallNotesLibrary
    /// Shows the Airlock window on the calls.
    var open: (@MainActor () -> Void)?
    /// Whether the calls are on screen right now.
    var isShowing: (@MainActor () -> Bool)?

    init(store: MeetingStore) {
        library = CallNotesLibrary(store: store)
    }

    /// Opens on `folder`'s call, or with nil on the newest, whatever was
    /// showing before: nil is the way in that names no call (the menu bar,
    /// Settings), and somebody going to look at their calls expects the
    /// latest, not the one an answer pointed at last week.
    func show(folder: URL?) {
        if let folder {
            library.reload(selecting: folder.lastPathComponent)
        } else {
            library.reloadOnNewest()
        }
        present()
    }

    /// Opens on `folder`'s transcript at `time` seconds in, the turn said
    /// then lit for a moment: where an answer about the call came from.
    func show(folder: URL, saidAt time: TimeInterval) {
        library.reload(selecting: folder.lastPathComponent, saidAt: time,
                       reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        present()
    }

    /// Opens on `folder`'s call, on `tab`: from the window beside a call,
    /// which may want its transcript rather than its notes.
    func show(folder: URL, on tab: CallNotesLibrary.Tab) {
        library.reload(selecting: folder.lastPathComponent)
        library.tab = tab
        present()
    }

    /// The call notes are being taken of, drawn as it is written, and the
    /// window beside the call that "Open in a window" opens.
    func follow(_ live: CallNotesLive, openWindow: @escaping @MainActor () -> Void,
                isPaused: @escaping @MainActor () -> Bool,
                canName: @escaping @MainActor (Int) -> Bool = { _ in false },
                name: @escaping @MainActor ([MeetingVoiceName]) -> Void = { _ in }) {
        library.live = CallNotesLibrary.Live(call: live, openWindow: openWindow, isPaused: isPaused,
                                             canName: canName, name: name)
    }

    /// The "Take notes" button at the foot of the list: what it says now, and
    /// pressing it.
    func takeNotes(state: @escaping @MainActor () -> MeetingNotesFlow.HandButton,
                   press: @escaping @MainActor () -> Void) {
        library.takeNotes = CallNotesLibrary.TakeNotes(state: state, press: press)
    }

    /// Where names given in the window go: through the notes model, so a
    /// call that carries on keeps them (`CallNotesLibrary.saveNames`).
    func saveNames(_ save: @escaping @MainActor (URL, [MeetingVoiceName]) -> Void) {
        library.saveNames = save
    }

    /// Where "Use" and "Leave it" on "Check these words" go: through the
    /// notes model, for the same reason (`CallNotesLibrary.checkWord`).
    func checkWords(_ check: @escaping @MainActor (URL, CallNotesLibrary.WordAnswer) -> Void) {
        library.checkWord = check
    }

    /// What the notes offer by plan, and where their buttons go.
    func offering(_ offering: CallNotesLibrary.Offering) {
        library.offering = offering
    }

    /// "Add a recording" at the foot of the list, files dropped on the
    /// window, and the page of a recording being read.
    func recordings(_ recordings: CallNotesLibrary.Recordings) {
        library.recordings = recordings
    }

    /// Notes finished while the calls are up: they appear without a click.
    func refreshIfOpen() {
        guard isShowing?() == true else { return }
        library.reload(selecting: nil)
    }

    private func present() {
        open?()
    }
}

/// The calls on disk, and which one the window shows.
@MainActor
@Observable
final class CallNotesLibrary {
    struct Call: Identifiable, Equatable, Sendable {
        let folder: URL
        let record: MeetingRecord
        /// What the notes file says; nil before it is written.
        let page: String?
        /// The page as Airlock wrote it, with the names given since put in:
        /// what the person's edits are told apart from. Nil for notes from
        /// before it was kept, and in the gallery.
        var written: String? = nil
        var id: String { folder.lastPathComponent }

        /// Whether the person changed the notes since Airlock wrote them.
        var hasEdits: Bool {
            guard let written, let page else { return false }
            return page != written
        }
    }

    enum Tab: Hashable { case notes, transcript }

    /// The button at the foot of the list, as the Calls tab has it: notes of
    /// a meeting in the room, of the call that is on, or "Stop notes".
    struct TakeNotes {
        let state: @MainActor () -> MeetingNotesFlow.HandButton
        let press: @MainActor () -> Void
    }

    /// "Add a recording": the recording being read, and the ways to add
    /// one and stop it (`RecordingImporter`).
    struct Recordings {
        let reading: @MainActor () -> RecordingImporter.Reading?
        /// Whether a file dropped now would be read.
        let takes: @MainActor (URL) -> Bool
        let add: @MainActor () -> Void
        let drop: @MainActor (URL) -> Void
        let stop: @MainActor () -> Void
    }

    /// A file held over the window: its name and length once they are read.
    struct Dropping: Equatable {
        var fileName: String?
        var seconds: TimeInterval?
    }

    /// A line of the notes was tapped: the transcript entry it was said at,
    /// lit for a moment.
    struct Spotlight: Equatable {
        /// The call it belongs to, so another call's entry is never lit.
        let call: String
        /// Its place in `MeetingTimeline.shown(of:)`.
        let entry: Int
        /// One more on every tap, so the same line tapped twice lands twice.
        let serial: Int
        /// Full strength while true; turning false is the fade.
        var lit: Bool
    }

    /// One call in the list: what the meetings index holds of it, none of
    /// its words (review CALL-14). The call being looked at is read whole
    /// (`selected`).
    typealias Row = CallListing

    /// Every call, newest first, as the index lists them.
    private(set) var rows: [Row] = []
    /// The call being looked at, read whole from its folder; nil until it
    /// is, and while another call is chosen.
    private(set) var opened: Call?
    /// False until the first read finishes, so an empty list is not shown
    /// as "no calls" for the moment it takes to look.
    private(set) var loaded = false
    var selection: String? {
        didSet { if selection != oldValue { openSelected() } }
    }
    var tab: Tab = .notes
    private(set) var spotlight: Spotlight?
    /// What the search field above the list says. Empty lists every call.
    var search = "" {
        didSet { if search != oldValue { searchChanged() } }
    }
    /// The order of the list (review CALL-12).
    var sort: Sort = .newest {
        didSet { if sort != oldValue { openSelected() } }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case newest, oldest, longest
        var id: String { rawValue }

        var label: String {
            switch self {
            case .newest: String(localized: "Newest first")
            case .oldest: String(localized: "Oldest first")
            case .longest: String(localized: "Longest first")
            }
        }
    }

    /// What the search found in each call it found, by folder name; nil
    /// while nothing is searched, and until the first look at a new search
    /// ends (the list stays as it was meanwhile).
    private(set) var found: [String: CallSearch.Found]?
    /// Which of the chosen call's found moments the transcript is on (⌘G).
    private(set) var foundAt = 0
    /// The call "Move to Trash" is being asked about; nil while nothing is.
    var deleting: String?
    /// Why the last delete didn't happen, for the alert; nil when it did.
    var deleteProblem: String?
    /// Where a deleted call goes: through the notes model, which may still
    /// hold the call it just took (`MeetingNotesModel.deleteCall`). Nil
    /// moves the folder to the Trash itself.
    @ObservationIgnored var deleteCall: (@MainActor (URL) throws -> MeetingStore.Removal)?
    /// Bumped by ⌘F while the calls show; the search field takes the cursor.
    var searchRequest = 0
    /// Nil draws no button.
    @ObservationIgnored var takeNotes: TakeNotes?
    /// The call whose voices "Who's who" is naming; nil while it is closed.
    var naming: String?
    /// Who the gallery's voices sound like, in place of the voices this Mac
    /// remembers. Nil outside the gallery.
    private(set) var previewSoundsLike: [Int: VoiceBook.Match]?
    /// The name in the transcript that was clicked to say who it is; nil
    /// while none was.
    var renaming: Renaming?
    /// Where names go. Nil writes them straight to the call's folder; the
    /// app sends them through the notes model, which may still be holding
    /// the call (`MeetingNotesModel.saveNames`).
    @ObservationIgnored var saveNames: (@MainActor (URL, [MeetingVoiceName]) -> Void)?
    /// Where a word on "Check these words" is answered. Nil writes straight
    /// to the call's folder; the app sends it through the notes model.
    @ObservationIgnored var checkWord: (@MainActor (URL, WordAnswer) -> Void)?

    /// "Use Mapa" (`use`) or "Leave it" for one word on the list. A word
    /// typed in place of the guess is `best`, the guess `listed`.
    struct WordAnswer: Equatable, Sendable {
        let best: String
        let heard: [String]
        let use: Bool
        var listed: String?
    }
    /// Nil draws no "Add a recording" and takes no drops.
    @ObservationIgnored var recordings: Recordings?
    /// A file is held over the window; nil when none is.
    var dropping: Dropping?
    /// What Copy just put on the clipboard. Its button says "Copied" for a
    /// moment while that call and tab are showing, and nowhere else.
    private(set) var copied: Copied?
    /// The call notes are being taken of. Nil draws every call from disk
    /// alone, with no "Live" and no "Open in a window".
    @ObservationIgnored var live: Live?

    /// What the notes offer by plan (`CallNotesOffers`), and where their
    /// buttons go. Nil offers nothing but what the page itself says.
    @ObservationIgnored var offering: Offering?

    struct Offering {
        /// What to offer beside a call's notes, asked as the page is drawn.
        let offers: @MainActor (Call) -> CallNotesOffers
        /// The plans, on the website.
        let showPlans: @MainActor () -> Void
        /// "What each plan writes".
        let showComparison: @MainActor () -> Void
        /// A call's notes written again online.
        let redo: @MainActor (Call) async -> CloudNotesService.Redo
        /// The plan now, for what a redo that wasn't sent says.
        let plan: @MainActor () -> PlanSnapshot
        /// "Try again" on a locked part a paid plan hasn't opened: asks the
        /// server now rather than at the next hourly look.
        var openLocked: @MainActor () async -> Void = {}
        /// "Try Pro notes on this call, free": this Mac's one free try of
        /// Pro's notes (`FreeNotesTry`).
        var freeTry: @MainActor (Call) async -> FreeNotesTry.Outcome = { _ in .failed }
    }

    /// Whether the server is being asked to open a call's locked part now.
    private(set) var openingLocked = false

    /// "Try again" on a locked part that hasn't opened (`LockedCallWords.problem`).
    func openLocked() {
        guard let offering, !openingLocked else { return }
        openingLocked = true
        Task { @MainActor [weak self] in
            await offering.openLocked()
            self?.openingLocked = false
            self?.reload(selecting: nil)
        }
    }

    /// What to say of `call`'s locked part instead of "Pro opens them":
    /// why a paid plan hasn't opened it, and the one button for it.
    func lockedProblem(of call: Call) -> (line: String, button: LockedCallWords.ProblemButton?)? {
        guard let offering else { return nil }
        return LockedCallWords.problem(of: call.record, plan: offering.plan())
    }

    /// The call whose notes are being written again now.
    private(set) var redoing: String?
    /// What came of the last redo that has something to say, under its
    /// button, for that call only.
    private(set) var redone: Redone?

    struct Redone: Equatable {
        let call: String
        let said: String
    }

    /// What to offer beside `call`'s notes. With no offering, only what the
    /// page needs to be drawn: which card stands in for notes there are none of.
    func offers(_ call: Call) -> CallNotesOffers {
        offering?.offers(call) ?? CallNotesOffers.of(call.record, page: call.page, plan: .free, online: .none)
    }

    /// "Redo with better notes": the plans, on a plan that doesn't write
    /// notes online; otherwise the notes written again online, the page
    /// read again once they are.
    func redo(_ call: Call) {
        guard let offering, redoing == nil else { return }
        switch offers(call).redo {
        case .opensPlans?:
            offering.showPlans()
        case .rewritesOnline?:
            rewrite(call, with: offering)
        case nil:
            break
        }
    }

    /// "Try Pro notes on this call, free": the call's notes written once,
    /// as Pro writes them, and the page read again once they are. Anything
    /// that didn't work is said on the card, for that call only.
    func tryFree(_ call: Call) {
        guard let offering, redoing == nil else { return }
        redoing = call.id
        redone = nil
        editing = nil
        Task { @MainActor [weak self] in
            let outcome = await offering.freeTry(call)
            guard let self else { return }
            redoing = nil
            if let said = FreeNotesTry.said(outcome) { redone = Redone(call: call.id, said: said) }
            if outcome == .written { undoPages[call.id] = nil }
            reload(selecting: nil)
        }
    }

    /// "Try again", on notes still waiting for the online notes service:
    /// asked now, not at the next try the wait has planned.
    func tryAgain(_ call: Call) {
        guard let offering, redoing == nil else { return }
        rewrite(call, with: offering)
    }

    private func rewrite(_ call: Call, with offering: Offering) {
        redoing = call.id
        redone = nil
        editing = nil
        let edited = call.hasEdits
        Task { @MainActor [weak self] in
            let result = await offering.redo(call)
            guard let self else { return }
            redoing = nil
            if let said = Self.said(result) {
                redone = Redone(call: call.id, said: said)
            }
            if result == .written {
                // Undo can't reach past notes written again.
                undoPages[call.id] = nil
                if edited, let file = Self.newestEarlier(in: call.folder) {
                    keptEdits = (call.id, file)
                }
                reload(selecting: nil)
            }
        }
    }

    /// What a redo says under its button, or nil once the new notes are on
    /// the page, which says it for itself.
    static func said(_ redo: CloudNotesService.Redo, locale: Locale = .current,
                     timeZone: TimeZone = .current) -> String? {
        func usedUp(_ until: Date) -> String {
            String(localized: "This month's online notes are used up.") + " "
                + String(localized: "Online notes are back on \(CloudNotesAllowance.day(until, locale: locale, timeZone: timeZone)).")
        }
        let offline = String(localized: "This Mac is offline. Try again once it's back online.")
        switch redo {
        case .written: return nil
        case .allowanceUsed(let until): return usedUp(until)
        case .offline: return offline
        case .failed: return String(localized: "The online notes service didn't answer. Try again in a while.")
        case .notSent(let reason):
            switch reason {
            case .allowanceUsed(let until): return usedUp(until)
            case .offline: return offline
            case .settingOff: return String(localized: "Writing notes online is switched off in Settings.")
            case .tooShort: return String(localized: "Too little was said on this call for notes.")
            case .tooLong: return String(localized: "This call is too long to send for notes online.")
            case .notSubscribed: return String(localized: "Your plan writes notes on your Mac.")
            case .paymentLate:
                return String(localized: "Airlock couldn't confirm your Pro subscription. Check it in Settings › Plans.")
            case .hiddenSwitchOff, .noToken, .noServer, .notEligible:
                return String(localized: "Online notes aren't available on this Mac right now.")
            }
        }
    }

    /// The notes model's call as it is written, and what the window can do
    /// with it.
    struct Live {
        let call: CallNotesLive
        let openWindow: @MainActor () -> Void
        let isPaused: @MainActor () -> Bool
        /// Whether a voice of the call can be named while it is being
        /// written, and naming them: the same as the window beside the call.
        let canName: @MainActor (Int) -> Bool
        let name: @MainActor ([MeetingVoiceName]) -> Void
    }

    /// `call` as it stands: while it is being written, the notes model's
    /// record, a line or two ahead of the file; once the file has caught up
    /// with its end, the file, which carries any names given since.
    func current(_ call: Call) -> Call {
        guard let live = live?.call, live.folder?.lastPathComponent == call.id, let record = live.record,
              record.endedAt == nil || call.record.endedAt == nil else { return call }
        return Call(folder: call.folder, record: record, page: call.page)
    }

    /// Whether `call` is the one being written down now.
    func isLive(_ call: Call) -> Bool { isLive(id: call.id) }
    func isLive(_ row: Row) -> Bool { isLive(id: row.id) }

    func isLive(id: String) -> Bool {
        guard let live, live.call.folder?.lastPathComponent == id, let record = live.call.record else {
            return false
        }
        return CallLive.stage(of: record, paused: false, outcome: live.call.outcome).isLive
    }

    /// Whether the notes are paused now.
    var isPaused: Bool { live?.isPaused() ?? false }

    struct Copied: Equatable {
        let call: String
        let tab: Tab
    }

    /// Whether Copy above `call` should say "Copied" now.
    func justCopied(_ call: Call) -> Bool {
        copied == Copied(call: call.id, tab: tab)
    }

    /// The recording being read, read from the importer as the view draws,
    /// so the page follows it.
    var reading: RecordingImporter.Reading? { recordings?.reading() }

    /// Whether `call` is the meeting the recording being read makes.
    func isRead(_ call: Call) -> Bool { isRead(id: call.id) }
    func isRead(_ row: Row) -> Bool { isRead(id: row.id) }

    func isRead(id: String) -> Bool {
        reading?.folder?.lastPathComponent == id
    }

    /// A name in the transcript, clicked: the call, and its place in
    /// `MeetingTimeline.shown(of:)`.
    struct Renaming: Equatable {
        let call: String
        let entry: Int
    }

    /// The calls the list shows, in the order chosen: every one, or those
    /// the search finds.
    var shown: [Row] {
        let ordered = Self.ordered(rows, by: sort)
        guard isSearching, let found else { return ordered }
        return ordered.filter { found[$0.id] != nil }
    }

    /// Whether something is typed in the search field.
    var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    /// `rows` in `sort`'s order. Newest first is the order they are read in.
    static func ordered(_ rows: [Row], by sort: Sort) -> [Row] {
        switch sort {
        case .newest: rows
        case .oldest: rows.reversed()
        case .longest: rows.enumerated().sorted {
            $0.element.seconds != $1.element.seconds ? $0.element.seconds > $1.element.seconds : $0.offset < $1.offset
        }.map(\.element)
        }
    }

    /// The call chosen in the list, else the first the list shows.
    var selectedID: String? {
        let shown = shown
        return (shown.first { $0.id == selection } ?? shown.first)?.id
    }

    /// The chosen call, read whole. Nil for the moment it takes to read.
    var selected: Call? {
        guard let id = selectedID else { return nil }
        if let previews { return previews[id] }
        return opened?.id == id ? opened : nil
    }

    /// What the search found in the chosen call; nil while not searching.
    var foundInSelected: CallSearch.Found? {
        guard isSearching, let id = selectedID else { return nil }
        return found?[id]
    }

    @ObservationIgnored private let store: MeetingStore
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var searching: Task<Void, Never>?
    /// What each call is searched by, read once per search session and
    /// read again only for a call whose files changed; dropped when the
    /// search is cleared.
    @ObservationIgnored private var documents: [String: Searched] = [:]
    /// The gallery's calls, whole, read from no disk; nil in the app.
    @ObservationIgnored private var previews: [String: Call]?
    @ObservationIgnored private var spotlights = 0
    @ObservationIgnored private var fading: Task<Void, Never>?
    @ObservationIgnored private var copiedEnds: Task<Void, Never>?
    /// A moment to light once the calls are read. Kept until a read
    /// finishes rather than handed to one, because the window becoming key
    /// starts a second read that cancels the first.
    @ObservationIgnored private var pendingMoment: (call: String, time: TimeInterval, reduceMotion: Bool)?
    /// The newest call is to be chosen once the calls are read. Kept until a
    /// read finishes, for the same reason as `pendingMoment`.
    @ObservationIgnored private var pendingNewest = false

    init(store: MeetingStore) {
        self.store = store
    }

    /// For the state gallery: these calls, read from no disk. `offers` is
    /// what every call's notes offer, as on a plan; `redone`, what the first
    /// call's last redo said. `spotlightAt`
    /// draws the first call as if the line of notes said then had just been
    /// tapped, its turn lit at full strength and left that way.
    /// `naming` opens "Who's who" on the first call; `renamingAt` opens the
    /// box beside that transcript entry's name.
    /// `reading` is a recording being read into the first call;
    /// `dropping`, a file held over the window; `copied`, the first call's
    /// tab just copied; `live`, the first call being written down now.
    init(previewing calls: [Call], tab: Tab = .notes, spotlightAt time: TimeInterval? = nil,
         search: String = "", hand: MeetingNotesFlow.HandButton = .takeNotes,
         naming: Bool = false, renamingAt entry: Int? = nil,
         reading: RecordingImporter.Reading? = nil, dropping: Dropping? = nil, copied: Bool = false,
         live: Bool = false, hearing: [CallLive.Hearing] = [], offers: CallNotesOffers? = nil,
         redone: String? = nil, soundsLike: [Int: VoiceBook.Match] = [:], plan previewPlan: PlanSnapshot = .free,
         sort: Sort = .newest) {
        store = MeetingStore(root: URL(fileURLWithPath: "/var/empty"))
        previewSoundsLike = soundsLike
        if let offers {
            offering = Offering(offers: { _ in offers }, showPlans: {}, showComparison: {},
                                redo: { _ in .written }, plan: { previewPlan })
        }
        if let redone, let call = calls.first { self.redone = Redone(call: call.id, said: redone) }
        rows = calls.map(Row.init)
        self.sort = sort
        previews = Dictionary(calls.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.tab = tab
        self.search = search
        if !search.isEmpty { searchChanged() }
        takeNotes = TakeNotes(state: { hand }, press: {})
        recordings = Recordings(reading: { reading }, takes: { _ in true }, add: {}, drop: { _ in }, stop: {})
        self.dropping = dropping
        loaded = true
        if naming { self.naming = calls.first?.id }
        if copied, let call = calls.first { self.copied = Copied(call: call.id, tab: tab) }
        if live, let call = calls.first {
            self.live = Live(call: CallNotesLive(previewing: call.record, folder: call.folder, hearing: hearing),
                             openWindow: {}, isPaused: { false },
                             canName: { _ in true }, name: { _ in })
        }
        if let entry, let call = calls.first { renaming = Renaming(call: call.id, entry: entry) }
        if let time, let call = calls.first,
           let entry = MeetingTimeline.spoken(at: time, in: MeetingTimeline.shown(of: call.record)) {
            spotlight = Spotlight(call: call.id, entry: entry, serial: 0, lit: true)
        }
    }

    /// How long a tapped line's turn stays lit before it fades with Close,
    /// which takes it out over about half a second more.
    static let spotlightHold: Duration = .seconds(1)
    /// Under Reduce Motion there is no fade: the light holds this long, then
    /// is simply gone.
    static let calmSpotlight: Duration = .seconds(1.5)

    /// A line of the notes said at `time` was tapped: the transcript opens on
    /// the turn said then (or just before), lit, and the light goes after a
    /// moment. The detail view does the scrolling.
    func showSaid(at time: TimeInterval, in call: Call, reduceMotion: Bool) {
        fading?.cancel()
        spotlights += 1
        let serial = spotlights
        spotlight = MeetingTimeline.spoken(at: time, in: MeetingTimeline.shown(of: call.record))
            .map { Spotlight(call: call.id, entry: $0, serial: serial, lit: true) }
        withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) { tab = .transcript }
        guard spotlight != nil else { return }
        fading = Task { [weak self] in
            try? await Task.sleep(for: reduceMotion ? Self.calmSpotlight : Self.spotlightHold)
            guard !Task.isCancelled, let self, spotlight?.serial == serial else { return }
            guard !reduceMotion else {
                spotlight = nil
                return
            }
            withAnimation(Motion.close.animation(reduceMotion: false)) { spotlight?.lit = false }
            try? await Task.sleep(for: .seconds(Motion.close.duration(reduceMotion: false)))
            guard !Task.isCancelled, spotlight?.serial == serial else { return }
            spotlight = nil
        }
    }

    /// Reads the list again, off the main thread, from the meetings index
    /// (only calls whose files changed are read), and the chosen call
    /// whole. `folder` names the call to show; nil keeps the one showing.
    /// With `time`, it opens on the transcript at that moment instead of
    /// the notes.
    func reload(selecting folder: String?, saidAt time: TimeInterval? = nil, reduceMotion: Bool = false) {
        guard previews == nil, store.root.path != "/var/empty" else { return }
        if let folder {
            selection = folder
            tab = time == nil ? .notes : .transcript
            if let time { pendingMoment = (folder, time, reduceMotion) }
            pendingNewest = false
        }
        let store = store
        loading?.cancel()
        loading = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { store.listings() }.value
            guard !Task.isCancelled, let self else { return }
            if found != rows { rows = found }
            loaded = true
            if pendingNewest {
                pendingNewest = false
                // Unless a call was picked in the sidebar while it read.
                if selection == nil { selection = shown.first?.id }
            }
            // Files may have changed under the call being looked at.
            openSelected(again: true)
            if isSearching { searchChanged(at: .zero) }
            await opening?.value
        }
    }

    /// Reads the chosen call whole, off the main thread, unless it already
    /// is (`again` reads it anyway). A moment waiting for it is lit once it
    /// is in.
    func openSelected(again: Bool = false) {
        guard previews == nil else {
            landPendingMoment()
            return
        }
        guard let id = selectedID else {
            opening?.cancel()
            opened = nil
            return
        }
        guard again || opened?.id != id else {
            landPendingMoment()
            return
        }
        let store = store
        let folder = store.root.appendingPathComponent(id, isDirectory: true)
        opening?.cancel()
        opening = Task { [weak self] in
            let call = await Task.detached(priority: .userInitiated) { () -> Call? in
                guard let record = store.keptRecord(in: folder) else { return nil }
                return Call(folder: folder, record: record, page: store.notesPage(in: folder),
                            written: store.writtenNotes(in: folder).map { MeetingNaming.apply(record, to: $0) })
            }.value
            guard !Task.isCancelled, let self, selectedID == id else { return }
            if call != opened { opened = call }
            landPendingMoment()
        }
    }

    /// A moment asked for before its call was read, lit now that it is.
    private func landPendingMoment() {
        guard let moment = pendingMoment, let call = selected, call.id == moment.call else { return }
        pendingMoment = nil
        showSaid(at: moment.time, in: call, reduceMotion: moment.reduceMotion)
    }

    /// A call picked in the list. While searching, it opens on the
    /// transcript at the first place the words were said, lit.
    func choose(_ id: String, reduceMotion: Bool) {
        foundAt = 0
        if isSearching, let first = found?[id]?.moments.first {
            pendingMoment = (id, first, reduceMotion)
        }
        selection = id
        landPendingMoment()
    }

    /// ⌘G and ⇧⌘G: the next (or the last) place in the chosen call the
    /// searched words were said, lit in the transcript.
    func jump(by step: Int, reduceMotion: Bool) {
        guard let moments = foundInSelected?.moments, !moments.isEmpty, let call = selected else { return }
        foundAt = ((foundAt + step) % moments.count + moments.count) % moments.count
        showSaid(at: moments[foundAt], in: call, reduceMotion: reduceMotion)
    }

    // MARK: Searching inside calls

    /// One call's words as searched, and the files they were read from.
    struct Searched: Sendable {
        let stamp: String
        let document: CallSearch.Document
    }

    /// How long typing must pause before the calls are searched.
    static let searchPause: Duration = .milliseconds(150)

    /// The search changed: every call is searched again, off the main
    /// thread, once typing pauses. The words of each call are read once
    /// and kept while something is searched. The gallery searches at once.
    private func searchChanged(at pause: Duration = searchPause) {
        searching?.cancel()
        foundAt = 0
        guard isSearching else {
            found = nil
            documents = [:]
            openSelected()
            return
        }
        let query = search
        if let previews {
            found = rows.reduce(into: [:]) { found, row in
                guard let call = previews[row.id] else { return }
                found[row.id] = CallSearch.find(query, in: CallSearch.Document(record: call.record, page: call.page))
            }
            return
        }
        let rows = rows
        let store = store
        let known = documents
        searching = Task { [weak self] in
            if pause > .zero { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            let looked = await Task.detached(priority: .userInitiated) {
                Self.look(for: query, in: rows, store: store, known: known)
            }.value
            guard !Task.isCancelled, let self else { return }
            documents = looked.documents
            found = looked.found
            openSelected()
        }
    }

    /// Searches every call in `rows` for `query`, reading the words of any
    /// call `known` doesn't hold as it is now.
    nonisolated private static func look(for query: String, in rows: [Row], store: MeetingStore,
                                         known: [String: Searched])
        -> (found: [String: CallSearch.Found], documents: [String: Searched]) {
        var found: [String: CallSearch.Found] = [:]
        var documents: [String: Searched] = [:]
        for row in rows {
            let searched: Searched
            if let kept = known[row.id], kept.stamp == row.stamp {
                searched = kept
            } else {
                let folder = store.root.appendingPathComponent(row.id, isDirectory: true)
                guard let record = store.loadRecord(in: folder) else { continue }
                searched = Searched(stamp: row.stamp,
                                    document: CallSearch.Document(record: record, page: store.notesPage(in: folder)))
            }
            documents[row.id] = searched
            if let hit = CallSearch.find(query, in: searched.document) { found[row.id] = hit }
        }
        return (found, documents)
    }

    // MARK: Deleting a call

    /// The folder of the call named `id`.
    func folder(of id: String) -> URL {
        store.root.appendingPathComponent(id, isDirectory: true)
    }

    /// Whether `id`'s call can be moved to the Trash now: not while it is
    /// being written down, read from a recording, or its notes written again.
    func canDelete(_ id: String) -> Bool {
        !isLive(id: id) && !isRead(id: id) && redoing != id
    }

    /// "Move to Trash…": asks first (`deleting`).
    func askToDelete(_ id: String?) {
        guard let id, canDelete(id) else { return }
        deleting = id
    }

    /// The call's folder to the Trash, where Finder can put it back, and
    /// the list moves on to the call below it (or above, at the end). Its
    /// minutes are not given back: what a plan counts is kept by the notes,
    /// never read from the folders.
    func delete(_ id: String) {
        deleting = nil
        guard canDelete(id), rows.contains(where: { $0.id == id }) else { return }
        let order = shown.map(\.id)
        let next = order.firstIndex(of: id).flatMap { index in
            index + 1 < order.count ? order[index + 1] : (index > 0 ? order[index - 1] : nil)
        }
        if previews == nil {
            let folder = store.root.appendingPathComponent(id, isDirectory: true)
            do {
                let went = try (deleteCall ?? { [store] in try store.trash($0) })(folder)
                AccessibilityNotification.Announcement(went == .trashed
                    ? String(localized: "Moved to the Trash") : String(localized: "Call deleted")).post()
            } catch {
                deleteProblem = String(localized: "That call couldn't be moved to the Trash.")
                return
            }
        }
        rows.removeAll { $0.id == id }
        previews?[id] = nil
        found?[id] = nil
        documents[id] = nil
        undoPages[id] = nil
        if opened?.id == id { opened = nil }
        if naming == id { naming = nil }
        if editing.map({ Self.call(of: $0) == id }) == true { editing = nil }
        selection = next
        reload(selecting: nil)
    }

    private static func call(of editing: Editing) -> String {
        switch editing {
        case .line(let call, _), .adding(let call, _), .title(let call): call
        }
    }

    /// Reads every call again and shows the newest, on its notes: the way in
    /// that names no call. The choice is cleared at once, so the window does
    /// not open on a call looked at before while the read runs (`selected`
    /// falls back to the first call, and the list is newest first). It is
    /// then pinned to the newest, so a call that ends while the window is up
    /// joins the list without taking the page over. With no calls at all the
    /// read still finishes, and the window says there are none yet.
    func reloadOnNewest() {
        selection = nil
        tab = .notes
        pendingMoment = nil
        pendingNewest = true
        reload(selecting: nil)
    }

    /// Waits for the reads and the search in flight. For tests, which have
    /// no window to watch them land in.
    func settled() async {
        await loading?.value
        await searching?.value
        await opening?.value
    }

    /// Whether `record`'s voices can be named: once the call is over, and
    /// only when it has voices to tell apart (`MeetingRecord.voices`).
    static func canName(_ record: MeetingRecord) -> Bool {
        record.endedAt != nil && !record.voices.isEmpty
    }

    /// Names `call`'s voices as `names` say, every voice left out going back
    /// to its number, and closes whatever asked. The transcript and the
    /// people above it change at once; the notes when the files are read
    /// again, a moment later.
    func name(_ call: Call, as names: [MeetingVoiceName]) {
        naming = nil
        renaming = nil
        var record = call.record
        record.replaceNames(with: names)
        guard Self.sorted(record.names) != Self.sorted(call.record.names) else { return }
        let preview = store.root.path == "/var/empty"
        // The gallery has no files to read again: its page is named here.
        let page = preview ? call.page.map { MeetingNaming.apply(record, to: $0) } : call.page
        update(Call(folder: call.folder, record: record, page: page, written: call.written))
        guard !preview else { return }
        if isLive(call), let live {
            // The notes model keeps the call being written: names go through
            // it, so the next line it saves carries them too.
            live.name(record.names)
        } else if let saveNames {
            saveNames(call.folder, record.names)
        } else {
            try? store.saveNames(of: record, in: call.folder)
        }
        reload(selecting: nil)
    }

    /// One word on "Check these words" answered: with "Use", `best` in
    /// place of every way it was heard, in the notes and the transcript;
    /// either way, the line comes off the list. Shown at once, then read
    /// again from the files.
    func check(_ call: Call, _ answer: WordAnswer) {
        let preview = store.root.path == "/var/empty"
        if let page = call.page {
            var record = call.record
            if answer.use {
                let forms = MeetingWordCheck.forms(answer.heard, listed: answer.listed, best: answer.best)
                MeetingWordCheck.use(answer.best, for: forms, in: &record)
            }
            update(Call(folder: call.folder, record: record, page: MeetingWordCheck.answer(
                page, best: answer.best, heard: answer.heard, use: answer.use, listed: answer.listed),
                written: call.written.map { MeetingWordCheck.answer(
                    $0, best: answer.best, heard: answer.heard, use: answer.use, listed: answer.listed) }))
        }
        guard !preview else { return }
        if let checkWord {
            checkWord(call.folder, answer)
        } else {
            _ = try? store.checkWord(answer.best, heard: answer.heard, use: answer.use,
                                     listed: answer.listed, in: call.folder)
        }
        reload(selecting: nil)
    }

    private static func sorted(_ names: [MeetingVoiceName]) -> [MeetingVoiceName] {
        names.sorted { $0.voice < $1.voice }
    }

    /// The tab showing, as text, onto the clipboard, and Copy says
    /// "Copied" for a moment. With nothing to copy it says nothing.
    func copy(_ call: Call) {
        let text: String
        switch tab {
        case .notes: text = call.page ?? ""
        case .transcript: text = Self.markdownTranscript(of: call.record)
        }
        guard !text.isEmpty else { return }
        AirlockCopy.putMarkdown(text)
        let done = Copied(call: call.id, tab: tab)
        copied = done
        AccessibilityNotification.Announcement(String(localized: "Copied")).post()
        copiedEnds?.cancel()
        copiedEnds = Task { [weak self] in
            try? await Task.sleep(for: MeetingNotesBanner.flashFor)
            guard !Task.isCancelled, let self, copied == done else { return }
            copied = nil
        }
    }

    /// The file for the tab showing, picked out in Finder; the call's folder
    /// when that file is not there yet.
    func reveal(_ call: Call) {
        let name = tab == .notes ? MeetingFiles.notesName : MeetingFiles.transcriptName
        let file = call.folder.appendingPathComponent(name)
        let target = FileManager.default.fileExists(atPath: file.path) ? file : call.folder
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    // MARK: Sharing (release F, row F1)

    /// Whether Share takes the transcript along, by call, as the person
    /// chose it in the menu. Kept while the app runs.
    private(set) var transcriptChoice: [String: Bool] = [:]
    /// The call whose notes Copy for Slack just put on the clipboard: its
    /// Share says "Copied" for a moment.
    private(set) var copiedForSlack: String?
    @ObservationIgnored private var slackCopyEnds: Task<Void, Never>?

    /// Whether Share takes the transcript for `id`'s call: the person's
    /// choice, else only where it is all there is (a Free call).
    func sharesTranscript(id: String) -> Bool {
        if let chosen = transcriptChoice[id] { return chosen }
        if let call = whole(id) {
            return CallNotesExport.includesTranscriptByDefault(record: call.record, page: call.page)
        }
        guard let row = rows.first(where: { $0.id == id }) else { return true }
        return CallNotesExport.includesTranscriptByDefault(record: row.record, page: nil)
    }

    func setSharesTranscript(_ on: Bool, id: String) {
        transcriptChoice[id] = on
    }

    /// Whether `id`'s call can be shared now: its page is written, and it
    /// is not being written down or read from a recording.
    func canShare(id: String) -> Bool {
        guard !isLive(id: id), !isRead(id: id) else { return false }
        if let call = whole(id) { return call.page != nil }
        return rows.first { $0.id == id }?.hasNotes ?? false
    }

    /// `id`'s call as the window holds it whole, without reading anything.
    private func whole(_ id: String) -> Call? {
        if let previews { return previews[id] }
        return opened?.id == id ? opened : nil
    }

    /// `id`'s call shared `way`: what its page shows on this plan, read
    /// from its folder first when the list's right-click names one that
    /// isn't open.
    func share(id: String, as way: CallNotesShare) {
        guard canShare(id: id) else { return }
        let transcript = sharesTranscript(id: id)
        let onPro = offering?.plan().limits.writesNotesOnline == true
        if let call = whole(id) {
            share(current(call), as: way, transcript: transcript, onPro: onPro)
            return
        }
        guard store.root.path != "/var/empty" else { return }
        let store = store
        let folder = store.root.appendingPathComponent(id, isDirectory: true)
        Task { [weak self] in
            let call = await Task.detached(priority: .userInitiated) { () -> Call? in
                guard let record = store.keptRecord(in: folder) else { return nil }
                return Call(folder: folder, record: record, page: store.notesPage(in: folder))
            }.value
            guard let self, let call, call.page != nil else { return }
            share(call, as: way, transcript: transcript, onPro: onPro)
        }
    }

    private func share(_ call: Call, as way: CallNotesShare, transcript: Bool, onPro: Bool) {
        let content = CallNotesExport.content(of: call.record, page: call.page, includeTranscript: transcript,
                                              onPro: onPro)
        switch way {
        case .markdown: CallNotesSharing.saveMarkdown(content, record: call.record)
        case .pdf: CallNotesSharing.savePDF(content, record: call.record)
        case .email: CallNotesSharing.email(content)
        case .slack:
            CallNotesSharing.copyForSlack(content)
            copiedForSlack = call.id
            AccessibilityNotification.Announcement(String(localized: "Copied for Slack")).post()
            slackCopyEnds?.cancel()
            slackCopyEnds = Task { [weak self] in
                try? await Task.sleep(for: MeetingNotesBanner.flashFor)
                guard !Task.isCancelled, let self, copiedForSlack == call.id else { return }
                copiedForSlack = nil
            }
        }
    }

    // MARK: Editing the notes

    /// What is being typed into now: a line of the notes, a line being
    /// added to a card, or the call's name. One at a time.
    enum Editing: Hashable {
        case line(call: String, lines: Range<Int>)
        case adding(call: String, at: Int)
        case title(call: String)
    }

    var editing: Editing?
    /// The pages each call had before its last edits, the newest last:
    /// what Undo goes back to. Kept while the app runs.
    private(set) var undoPages: [String: [String]] = [:]
    /// How many edits Undo can go back through, per call.
    static let undoDepth = 100
    /// A redo wrote over edited notes: the call, and the file the edited
    /// page was kept in, one click away.
    private(set) var keptEdits: (call: String, file: URL)?

    /// Whether `call`'s notes can be changed now: written, and not being
    /// written down or written again.
    func canEdit(_ call: Call) -> Bool {
        call.page != nil && !isLive(call) && redoing != call.id && !isRead(call)
    }

    func canUndo(_ call: Call) -> Bool { !(undoPages[call.id] ?? []).isEmpty }

    /// A to-do ticked, or unticked.
    func toggle(_ call: Call, lines: Range<Int>) {
        guard let page = call.page else { return }
        edit(call, to: MeetingPageEdit.toggle(page, lines: lines))
    }

    /// A line of the notes reading `text` instead; empty takes it off.
    func replace(_ call: Call, lines: Range<Int>, with text: String) {
        editing = nil
        guard let page = call.page else { return }
        edit(call, to: MeetingPageEdit.replace(page, lines: lines, with: text))
    }

    func delete(_ call: Call, lines: Range<Int>) {
        editing = nil
        guard let page = call.page else { return }
        edit(call, to: MeetingPageEdit.delete(page, lines: lines))
    }

    /// A line the person typed, added before page line `at`.
    func add(_ call: Call, at index: Int, text: String, todo: Bool) {
        editing = nil
        guard let page = call.page else { return }
        edit(call, to: MeetingPageEdit.add(page, at: index, text: text, todo: todo))
    }

    /// The last edit taken back.
    func undo(_ call: Call) {
        guard var pages = undoPages[call.id], let page = pages.popLast() else { return }
        undoPages[call.id] = pages
        editing = nil
        save(call, page: page)
    }

    /// "Back to what Airlock wrote": the edits gone, as one edit Undo can
    /// take back.
    func restoreWritten(_ call: Call) {
        guard let written = call.written else { return }
        editing = nil
        edit(call, to: written)
    }

    /// The call named `title` by the person; empty gives it back its name.
    func retitle(_ call: Call, as title: String) {
        editing = nil
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title != MeetingFiles.title(of: call.record) else { return }
        var record = call.record
        record.givenTitle = title.isEmpty ? nil : title
        let heading = MeetingFiles.title(of: record, inFile: true)
        update(Call(folder: call.folder, record: record,
                    page: call.page.map { MeetingPageEdit.retitled($0, as: heading) },
                    written: call.written.map { MeetingPageEdit.retitled($0, as: heading) }))
        guard store.root.path != "/var/empty" else { return }
        try? store.saveGivenTitle(title, in: call.folder)
        reload(selecting: nil)
    }

    /// `call`'s page changed to `page`, the one before kept for Undo.
    private func edit(_ call: Call, to page: String) {
        guard let before = call.page, page != before else { return }
        var pages = undoPages[call.id] ?? []
        pages.append(before)
        if pages.count > Self.undoDepth { pages.removeFirst(pages.count - Self.undoDepth) }
        undoPages[call.id] = pages
        save(call, page: page)
    }

    /// Shown at once, and written to the notes file: the file is the notes.
    private func save(_ call: Call, page: String) {
        let now = (opened?.id == call.id ? opened : previews?[call.id]) ?? call
        update(Call(folder: now.folder, record: now.record, page: page, written: now.written))
        guard store.root.path != "/var/empty" else { return }
        try? store.saveEditedNotes(page, in: call.folder)
    }

    /// `call` changed here: shown at once, on its page and its row (its
    /// name, its to-dos), before the files are read again.
    private func update(_ call: Call) {
        if opened?.id == call.id { opened = call }
        if previews?[call.id] != nil { previews?[call.id] = call }
        guard let index = rows.firstIndex(where: { $0.id == call.id }) else { return }
        var row = Row(call)
        row.bytes = rows[index].bytes
        row.stamp = rows[index].stamp
        rows[index] = row
    }

    /// The newest earlier version of `call`'s notes kept in its folder.
    private static func newestEarlier(in folder: URL) -> URL? {
        let stem = (MeetingFiles.earlierNotesFirstName as NSString).deletingPathExtension
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(stem) }
            .max { modified($0) < modified($1) }
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// The kept edited notes, opened in the Mac's app for them.
    func openKeptEdits() {
        guard let keptEdits else { return }
        NSWorkspace.shared.open(keptEdits.file)
    }

    /// What Copy puts on the clipboard from the Transcript tab: what the tab
    /// shows, typed notes, pauses and changes of language included, as
    /// Markdown, with the same times of day. Who spoke is in bold with the
    /// time beside it, and pauses and changes of language are in italics, as
    /// the tab draws them. What was said is escaped, so a star in it stays
    /// a star.
    static func markdownTranscript(of record: MeetingRecord, calendar: Calendar = .current) -> String {
        let time = { (seconds: TimeInterval) in CallsCard.time(seconds, into: record.startedAt, calendar: calendar) }
        let said = { (who: String, at: TimeInterval, text: String) in
            "**\(MarkdownCopy.escaped(who))** · \(time(at))\n\(MarkdownCopy.escaped(text))"
        }
        return MeetingTimeline.entries(of: record).map { entry in
            switch entry {
            case .speech(let turn, _):
                said(record.label(for: turn), turn.start, turn.text)
            case .jot(let jot):
                said(String(localized: "Your note"), jot.at, jot.text)
            case .pause(let pause):
                "_\(MeetingTimeline.pauseLabel(pause, clock: time))_"
            case .language(let listening):
                "_\(MeetingTimeline.languageLabel(listening, clock: time))_"
            }
        }
        .joined(separator: "\n\n")
    }

    /// The calls the list shows, by the day each began, in the order given
    /// (newest first): "Today", "Yesterday", "Fri 9 Oct". Each day once, so
    /// its start (`day`) names it in the list: two days can share a
    /// heading, a year apart, and two calls of one day can come apart.
    static func days(_ calls: [Row], now: Date = Date(),
                     calendar: Calendar = .current) -> [(day: Date, heading: String, calls: [Row])] {
        var days: [(start: Date, calls: [Row])] = []
        for call in calls {
            let start = calendar.startOfDay(for: call.record.startedAt)
            if let index = days.firstIndex(where: { $0.start == start }) {
                days[index].calls.append(call)
            } else {
                days.append((start, [call]))
            }
        }
        return days.map { ($0.start, CallsCard.dayHeading($0.start, now: now, calendar: calendar), $0.calls) }
    }

    /// The list's sections in `sort`'s order: by day for newest and oldest
    /// first, and one list under "Longest first", whose rows say their day.
    static func sections(_ rows: [Row], sort: Sort, now: Date = Date(),
                         calendar: Calendar = .current) -> [(day: Date, heading: String, calls: [Row])] {
        guard sort == .longest else { return days(rows, now: now, calendar: calendar) }
        return rows.isEmpty ? [] : [(.distantPast, Sort.longest.label, rows)]
    }

    /// "Today 14:30", "Yesterday 09:05", "Mon 6 Oct 14:30" — and how long.
    /// Worded in Core beside the notch's Calls tab, so the two name a day
    /// the same way.
    static func when(_ record: MeetingRecord, now: Date = Date()) -> String {
        CallsCard.when(startedAt: record.startedAt, endedAt: record.endedAt, now: now)
    }

    /// "Today 10:02–10:16 · 14 min" under the call's title: the list's day,
    /// worded by the same rule (`CallsCard.header`).
    static func header(_ record: MeetingRecord, now: Date = Date()) -> String {
        CallsCard.header(startedAt: record.startedAt, endedAt: record.endedAt, now: now)
    }
}

extension CallListing {
    /// A call held whole, as the list draws it.
    init(_ call: CallNotesLibrary.Call) {
        self.init(folder: call.id, record: call.record, page: call.page)
    }
}

// MARK: - Views

struct CallNotesView: View {
    @Environment(CallNotesLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The window's smallest size comes from an empty box, not from the
        // calls: the window asks for it again on every change, and asking the
        // calls laid the whole page out a second time, every frame of a slide.
        Color.clear
            .frame(minWidth: 640, minHeight: 420)
            .overlay { calls }
            .background(SettingsLook.ground)
            .onDrop(of: [.fileURL], delegate: CallNotesDrop(library: library, reduceMotion: reduceMotion))
            .overlay {
                if let id = library.naming, let call = library.selected, call.id == id {
                    CallNotesWhosWho(call: call, soundsLike: library.previewSoundsLike)
                        .transition(.opacity)
                }
            }
            .confirmationDialog(deletingTitle, isPresented: askingToDelete, titleVisibility: .visible,
                                presenting: library.deleting) { id in
                Button("Move to Trash", role: .destructive) {
                    withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) { library.delete(id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its notes and transcript go to the Trash. You can put them back from there in Finder.")
            }
            .alert(library.deleteProblem ?? "", isPresented: Binding(
                get: { library.deleteProblem != nil }, set: { if !$0 { library.deleteProblem = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .background {
                // ⌘G and ⇧⌘G step through the places the search found in
                // the call showing (review CALL-13).
                Button("Next match") { library.jump(by: 1, reduceMotion: reduceMotion) }
                    .keyboardShortcut("g")
                    .hidden()
                Button("Previous match") { library.jump(by: -1, reduceMotion: reduceMotion) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .hidden()
            }
            .task(id: library.selectedID) { library.openSelected() }
    }

    private var askingToDelete: Binding<Bool> {
        Binding(get: { library.deleting != nil }, set: { if !$0 { library.deleting = nil } })
    }

    /// "Move “Budget review” to the Trash?"
    private var deletingTitle: String {
        let title = library.deleting.flatMap { id in library.rows.first { $0.id == id }?.title } ?? ""
        return String(localized: "Move “\(title)” to the Trash?")
    }

    private var calls: some View {
        HStack(spacing: 0) {
            CallNotesSidebar()
            Group {
                if let call = library.selected {
                    CallNotesDetail(call: library.current(call), live: library.isLive(call))
                } else if library.selectedID != nil {
                    // Being read: a moment, not worth a word.
                    Color.clear
                } else if library.loaded, !library.rows.isEmpty {
                    CallNotesEmpty(title: "No calls found",
                                   detail: "No call's name, notes or transcript has those words.")
                } else if library.loaded {
                    CallNotesEmpty(title: "No call notes yet",
                                   detail: "When Airlock takes notes of a call, they appear here.",
                                   bloub: true)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if let dropping = library.dropping {
                    CallNotesDropOverlay(dropping: dropping)
                        .transition(.opacity)
                }
            }
        }
    }
}

/// The calls down the side: a search field, the calls by day with their
/// app's tile and the to-dos each left, and "Take notes" at the foot.
private struct CallNotesSidebar: View {
    @Environment(CallNotesLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight
    @FocusState private var listFocused: Bool

    static let width: CGFloat = 226

    var body: some View {
        @Bindable var library = library
        // Once a drawing, not once a row: it reads the whole list.
        let selectedID = library.selectedID
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                CallNotesSearchField(text: $library.search, focusRequest: library.searchRequest)
                CallNotesSortMenu(sort: $library.sort)
            }
                .padding(.horizontal, 10)
                // Its middle level with the Settings search to its left
                // (`LookSidebar`: 10 above a 26-point field).
                .padding(.top, 9)
                .padding(.bottom, 4)
            if let found = library.foundInSelected, !found.moments.isEmpty {
                CallNotesFoundSteps(at: library.foundAt, of: found.moments.count) { step in
                    library.jump(by: step, reduceMotion: reduceMotion)
                }
                .padding(.horizontal, 12)
                .padding(.top, 2)
            }
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(CallNotesLibrary.sections(library.shown, sort: library.sort), id: \.day) { day in
                        Text(day.heading)
                            .font(Theme.chrome(10.5, .semibold))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.horizontal, 8)
                            .padding(.top, 12)
                            .padding(.bottom, 5)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(day.calls) { call in
                            CallNotesListRow(call: call, isSelected: call.id == selectedID,
                                             live: library.isLive(call), highlight: highlight,
                                             reading: library.isRead(call) ? library.reading?.progress : nil,
                                             says: library.sort == .longest ? .day : .time,
                                             found: library.isSearching ? library.found?[call.id] : nil,
                                             query: library.search) {
                                withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) {
                                    library.choose(call.id, reduceMotion: reduceMotion)
                                }
                            }
                            .contextMenu {
                                Menu("Share") { CallNotesShareItems(id: call.id) }
                                    .disabled(!library.canShare(id: call.id))
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([library.folder(of: call.id)])
                                }
                                if library.canDelete(call.id) {
                                    Divider()
                                    Button("Move to Trash\u{2026}") { library.askToDelete(call.id) }
                                }
                            }
                            .id(call.id)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
                .padding(.top, 2)
                // One stop for Tab, and the arrows move from call to call
                // (review A11Y-06): a hundred calls were a hundred Tab stops
                // with macOS "Keyboard navigation" on, and none with it off.
                .focusable()
                .focused($listFocused)
                .keyboardFocusRing(listFocused, cornerRadius: 10, inset: -4)
                // Delete on the list asks to move the chosen call to the
                // Trash (review CALL-12).
                .onDeleteCommand { library.askToDelete(library.selectedID) }
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down else { return }
                    // In the order drawn: by day, as the list shows them.
                    let ids = CallNotesLibrary.sections(library.shown, sort: library.sort).flatMap(\.calls).map(\.id)
                    guard let next = ListCursor.step(ids, from: library.selectedID, down: direction == .down),
                          next != library.selectedID else { return }
                    withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) {
                        library.selection = next
                    }
                    withAnimation(MotionEffect.pointer) { proxy.scrollTo(next) }
                }
            }
            .scrollIndicators(.never)
            }
            VStack(spacing: 8) {
                if let takeNotes = library.takeNotes {
                    CallNotesTakeNotes(takeNotes: takeNotes)
                }
                if let recordings = library.recordings {
                    CallNotesAddRecording(recordings: recordings, busy: library.reading != nil)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(CallsLook.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(SettingsLook.rowStroke).frame(width: 1).ignoresSafeArea()
        }
    }
}

/// "Search calls": finds a call by its name, its notes or what was said.
private struct CallNotesSearchField: View {
    @Binding var text: String
    /// Changes when ⌘F is pressed; the field takes the cursor.
    var focusRequest = 0
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
            TextField("Search calls", text: $text)
                .textFieldStyle(.plain)
                .font(Theme.chrome(12))
                .foregroundStyle(Theme.textPrimary)
                .focused($focused)
                .onExitCommand { text = ""; focused = false }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .clickable()
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
        .onChange(of: focusRequest) { focused = true }
    }
}

/// One call in the list: its app's tile, its name over when it began and
/// how long it lasted, and the to-dos still open on its notes. While
/// searching, where the words were found and how many times.
private struct CallNotesListRow: View {
    /// What the line under the name begins with: the time, under a day's
    /// heading, or the day too, in a list with no day headings.
    enum Says { case time, day }

    let call: CallNotesLibrary.Row
    let isSelected: Bool
    /// Being written down now: "Live" beside when it began.
    let live: Bool
    let highlight: Namespace.ID
    /// How far along the recording this meeting is read from is; nil
    /// unless it is being read.
    let reading: RecordingImport.Progress?
    var says: Says = .time
    /// What the search found in this call; nil while not searching.
    var found: CallSearch.Found?
    var query = ""
    let select: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The meeting's own name when the calendar gave one, as the header
        // and the folder have it.
        let title = call.title
        let todos = call.todos
        Button(action: select) {
            HStack(spacing: 9) {
                CallAppTile(kind: CallGlyph.kind(for: call.record), size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(Theme.chrome(12.5, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 7) {
                        Text(subline)
                            .font(Theme.chrome(11))
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                            .lineLimit(1)
                        if live { CallLiveChip() }
                    }
                    if let snippet {
                        Text(snippet)
                            .font(Theme.chrome(11))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(2)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let reading {
                    RecordingProgressRing(fraction: reading.fraction, size: 17)
                } else if let found {
                    Text("\(found.count)")
                        .font(Theme.chrome(10.5, .bold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Capsule().fill(Theme.wash(0.08, high: 0.2)))
                        .help(CallNotesListRow.foundLine(found.count))
                        .accessibilityLabel(CallNotesListRow.foundLine(found.count))
                } else if todos > 0 {
                    Text("\(todos)")
                        .font(Theme.chrome(10.5, .bold))
                        .monospacedDigit()
                        // A to-do ticked counts down with a roll (motion item 9).
                        .rollingDigits(Double(todos))
                        .animation(MotionEffect.reading(reduceMotion: reduceMotion), value: todos)
                        .foregroundStyle(CallsLook.todoText)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Capsule().fill(Theme.needs.opacity(0.16)))
                        .accessibilityLabel(CallsCard.todos(todos) ?? "")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background {
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                if isSelected {
                    shape.fill(Theme.running.opacity(0.16))
                        .overlay(shape.strokeBorder(Theme.running.opacity(0.22), lineWidth: 1))
                        .matchedGeometryEffect(id: "selected", in: highlight)
                } else if hovered {
                    shape.fill(Color.white.opacity(0.04))
                }
            }
        }
        .buttonStyle(.plain)
        // The list is the Tab stop, not each call (see `CallNotesSidebar`).
        .focusable(false)
        .onHover { inside in
            withAnimation(MotionEffect.pointer) { hovered = inside }
        }
        .clickable()
        .help(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// "10:02 · 14 min": the day is the heading above. A recording being
    /// read is as long as the recording. "Mon 6 Oct 10:02 · 14 min" in a
    /// list with no day headings.
    private var subline: String {
        let record = call.record
        if says == .day, !live { return CallsCard.when(startedAt: record.startedAt, endedAt: call.shownEnd) }
        let start = CallsCard.time(record.startedAt)
        guard let end = record.shownEnd else { return String(localized: "\(start) · now") }
        return "\(start) · \(CallsCard.length(from: record.startedAt, to: end))"
    }

    /// "10:14  …we cut the budget by ten…": where the search found the
    /// words, said or typed with the time it was, or in the notes.
    private var snippet: String? {
        guard let line = found?.best else { return nil }
        let piece = CallSearch.snippet(of: line.text, for: query, width: 48)
        if let moment = line.place.moment {
            return "\(CallsCard.time(moment, into: call.record.startedAt))  \(piece)"
        }
        return String(localized: "Notes: \(piece)")
    }

    /// "Found in 1 place", "Found in 3 places".
    static func foundLine(_ count: Int) -> String {
        count == 1 ? String(localized: "Found in 1 place") : String(localized: "Found in \(count) places")
    }
}

/// The order of the list, beside the search field: newest first, oldest
/// first, or longest first.
private struct CallNotesSortMenu: View {
    @Binding var sort: CallNotesLibrary.Sort

    var body: some View {
        Menu {
            Picker("Sort calls", selection: $sort) {
                ForEach(CallNotesLibrary.Sort.allCases) { sort in
                    Text(sort.label).tag(sort)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(sort == .newest ? Theme.textTertiary : Theme.textPrimary)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.wash(0.06, high: 0.18)))
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .clickable()
        .help(String(localized: "Sort calls: \(sort.label)"))
        .accessibilityLabel(String(localized: "Sort calls"))
        .accessibilityValue(sort.label)
    }
}

/// "2 of 7 in the transcript" under the search field, with the arrows ⇧⌘G and
/// ⌘G also press: the places the search found in the call showing.
private struct CallNotesFoundSteps: View {
    let at: Int
    let of: Int
    let step: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text("\(at + 1) of \(of) in the transcript")
                .font(Theme.chrome(11))
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: 4)
            arrow("chevron.up", String(localized: "Previous place (⇧⌘G)")) { step(-1) }
            arrow("chevron.down", String(localized: "Next place (⌘G)")) { step(1) }
        }
        .frame(height: 22)
    }

    private func arrow(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickable()
        .help(help)
        .accessibilityLabel(help)
    }
}

/// "Take notes" across the foot of the list, as on the Calls tab; "Stop
/// notes" while notes are taken, since this window has no banner.
private struct CallNotesTakeNotes: View {
    let takeNotes: CallNotesLibrary.TakeNotes

    @State private var hovered = false

    var body: some View {
        let hand = takeNotes.state()
        if let label = CallsCard.handLabel(hand) {
            let stop = hand == .stop
            let tint = stop ? Theme.assistant : Theme.running
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            Button { takeNotes.press() } label: {
                HStack(spacing: 6) {
                    if stop {
                        NotesBreathingDot(size: 7)
                    } else {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(label)
                        .font(Theme.chrome(11.5, .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(stop ? CallsLook.saidText : CallsLook.takeText)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(shape.fill(tint.opacity(hovered ? 0.26 : 0.18)))
                .overlay(shape.strokeBorder(tint.opacity(0.3), lineWidth: 1))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { inside in
                withAnimation(MotionEffect.pointer) { hovered = inside }
            }
            .clickable()
            .help(CallsCard.handHelp(hand))
        }
    }
}

/// "Add a recording…" under "Take notes": a recording somebody already has,
/// read into a meeting of its own. Greyed while one is read.
private struct CallNotesAddRecording: View {
    let recordings: CallNotesLibrary.Recordings
    let busy: Bool

    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button { recordings.add() } label: {
            HStack(spacing: 6) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 11, weight: .semibold))
                Text("Add a recording\u{2026}")
                    .font(Theme.chrome(11.5, .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(CallsLook.quietText)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(shape.fill(Color.white.opacity(hovered && !busy ? 0.09 : 0.05)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy ? 0.45 : 1)
        .onHover { inside in
            withAnimation(MotionEffect.pointer) { hovered = inside }
        }
        .clickable()
        .help(busy ? "Airlock reads one recording at a time"
                   : "Get notes from a recording you already have, or drop one on this window")
    }
}

private struct CallNotesDetail: View {
    @Environment(CallNotesLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let call: CallNotesLibrary.Call
    /// Being written down now: its transcript follows the newest line.
    let live: Bool

    /// The page's side margin. The scroll view itself runs edge to edge, so
    /// a lit transcript turn can reach a little into it.
    private static let margin: CGFloat = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CallNotesHeader(call: call, live: live)
                .padding(.horizontal, Self.margin)
                // Over the page, for the "Copied" that hangs below an icon.
                .zIndex(1)
            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if library.isRead(call), let reading = library.reading {
                            // Nothing to read on either tab yet: how far along, and what was heard.
                            CallNotesReading(reading: reading) { library.recordings?.stop() }
                        } else {
                            switch library.tab {
                            case .notes: CallNotesPage(call: call)
                            case .transcript: CallTranscript(call: call, live: live)
                            }
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 18)
                    .padding(.bottom, 30)
                    .padding(.horizontal, Self.margin)
                }
                .scrollIndicators(.automatic)
                .followsNewest(said: following ? CallLive.spokenCount(MeetingTimeline.shown(of: call.record)) : 0,
                               enabled: following, ground: SettingsLook.ground, pinsShortToFoot: false)
                .task(id: library.spotlight?.serial) { await land(proxy) }
            }
            // A new call starts at its top, not where the last one was left.
            .id("\(call.id)·\(library.tab)")
        }
    }

    /// The transcript of a call being written, which keeps its newest line
    /// in view.
    private var following: Bool { live && library.tab == .transcript }

    /// Brings the turn a tapped line points to into the middle of the
    /// transcript. The short wait is for the transcript, which has only just
    /// replaced the notes and is laid out once before it can be scrolled.
    private func land(_ proxy: ScrollViewProxy) async {
        guard let spotlight = library.spotlight, spotlight.call == call.id,
              library.tab == .transcript else { return }
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
        // The transcript makes only the turns in view, and guesses how tall
        // the rest are: the first scroll lands where it guesses and makes the
        // turns there, and the second, once they are measured, centres it.
        proxy.scrollTo(spotlight.entry, anchor: .center)
        try? await Task.sleep(for: .milliseconds(30))
        guard !Task.isCancelled else { return }
        withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) {
            proxy.scrollTo(spotlight.entry, anchor: .center)
        }
    }
}

/// Above a call's notes: its app, its name, when and how long, who was on
/// it, then Notes | Transcript with Copy and Show in Finder.
private struct CallNotesHeader: View {
    @Environment(CallNotesLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let call: CallNotesLibrary.Call
    let live: Bool
    @State private var askingRestore = false
    @State private var titleHovered = false

    var body: some View {
        @Bindable var library = library
        let title = MeetingFiles.title(of: call.record)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                CallAppTile(kind: CallGlyph.kind(for: call.record), size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    titleLine(title)
                    meta
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 12)
            HStack(alignment: .bottom, spacing: 8) {
                CallNotesTabs(tab: $library.tab)
                if live {
                    CallLiveChip(capsule: true)
                        .padding(.bottom, 10)
                        .padding(.leading, 4)
                }
                Spacer(minLength: 12)
                // Words while they fit, then Copy and Show in Finder down to
                // their icons, then Name people too.
                ViewThatFits(in: .horizontal) {
                    tools(compact: false)
                    tools(compact: true)
                    tools(compact: true, nameCompact: true)
                }
            }
            .padding(.top, 18)
        }
        .background(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                .padding(.horizontal, -30)
        }
    }

    /// The call's name; a click on it, once the call is over, makes it a
    /// field to give it another. Empty gives it back the name it had.
    @ViewBuilder private func titleLine(_ title: String) -> some View {
        if library.editing == .title(call: call.id) {
            CallNotesTitleField(initial: title) { text in
                if let text { library.retitle(call, as: text) } else { library.editing = nil }
            }
        } else if call.record.endedAt != nil, !live {
            Button {
                library.editing = .title(call: call.id)
            } label: {
                HStack(spacing: 8) {
                    titleText(title)
                    Image(systemName: "pencil")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                        .opacity(titleHovered ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                withAnimation(MotionEffect.pointer) { titleHovered = inside }
            }
            .help(String(localized: "Rename this call"))
            .accessibilityHint("Gives this call a name of your own")
        } else {
            titleText(title).help(title)
        }
    }

    private func titleText(_ title: String) -> some View {
        Text(title)
            .font(Theme.chrome(21, .bold))
            .foregroundStyle(Theme.textPrimary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    /// Name people (once the call is over and has voices), Undo and "Back to
    /// what Airlock wrote" once the notes were changed here, Copy, Show in
    /// Finder, Move to Trash.
    private func tools(compact: Bool, nameCompact: Bool = false) -> some View {
        HStack(spacing: 8) {
            if library.tab == .notes, library.canEdit(call) {
                if library.canUndo(call), library.editing == nil {
                    CallNotesTool(String(localized: "Undo"), symbol: "arrow.uturn.backward", compact: compact) {
                        library.undo(call)
                    }
                    .keyboardShortcut("z", modifiers: .command)
                }
                if call.hasEdits {
                    CallNotesTool(String(localized: "Back to what Airlock wrote"), symbol: "clock.arrow.circlepath",
                                  compact: compact) { askingRestore = true }
                        .confirmationDialog("Go back to the notes as Airlock wrote them?",
                                            isPresented: $askingRestore) {
                            Button("Go back") { library.restoreWritten(call) }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Your changes to these notes go. Undo brings them back while this window is open.")
                        }
                }
            }
            if CallNotesLibrary.canName(call.record) {
                CallNotesTool(String(localized: "Name people"), symbol: "person.2", tone: .take, compact: nameCompact) {
                    withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) { library.naming = call.id }
                }
            }
            CallNotesTool(String(localized: "Copy"), symbol: "doc.on.doc", compact: compact,
                          confirmation: String(localized: "Copied"), confirmed: library.justCopied(call)) { library.copy(call) }
            CallNotesShareMenu(id: call.id, compact: compact)
            if live, let open = library.live?.openWindow {
                CallNotesTool(String(localized: "Open in a window"), symbol: "sidebar.right", tone: .live, compact: compact) { open() }
            }
            CallNotesTool(String(localized: "Show in Finder"), symbol: "folder", compact: compact) { library.reveal(call) }
            // The icon alone at every width: the words are in its tooltip,
            // and it asks before anything goes (review CALL-12).
            if library.canDelete(call.id) {
                CallNotesTool(String(localized: "Move to Trash"), symbol: "trash", compact: true) {
                    library.askToDelete(call.id)
                }
            }
        }
        .fixedSize()
    }

    /// "Today 10:02–10:16", "14 min", "From a recording" when it was, and
    /// who was there. A recording being read is as long as the recording.
    private var meta: some View {
        let record = call.record
        let people = CallPeople.people(of: record)
        let line = CallPeople.line(people, count: CallPeople.count(of: record))
        return HStack(spacing: 14) {
            label("calendar", CallsCard.dayAndClock(startedAt: record.startedAt, endedAt: record.shownEnd))
            if live {
                // A minute at a time is all "13 min so far" can show.
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    label("clock", CallLive.soFar(record, now: context.date))
                }
            } else {
                label("clock", record.shownEnd.map { CallsCard.length(from: record.startedAt, to: $0) } ?? String(localized: "now"))
            }
            if record.recording != nil {
                label("waveform", String(localized: "From a recording"))
            }
            if let line {
                HStack(spacing: 5) {
                    HStack(spacing: -4) {
                        ForEach(Array(people.prefix(4).enumerated()), id: \.offset) { _, person in
                            CallPersonAvatar(name: person.name, seat: CallPeople.seat(of: person.name, in: people),
                                             size: 18, ring: SettingsLook.ground)
                        }
                    }
                    .padding(.trailing, people.isEmpty ? 0 : 3)
                    Text(line)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .font(Theme.chrome(11.5, .medium))
        .foregroundStyle(Theme.textSecondary)
        .monospacedDigit()
    }

    private func label(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(1)
        }
        .fixedSize()
    }
}

/// The call's name being changed, in the header's own type.
private struct CallNotesTitleField: View {
    let initial: String
    let done: (String?) -> Void
    @State private var text = ""
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField(String(localized: "Name this call"), text: $text)
            .textFieldStyle(.plain)
            .font(Theme.chrome(21, .bold))
            .foregroundStyle(Theme.textPrimary)
            .focused($focused)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.06)))
            .padding(.horizontal, -6)
            .onSubmit { finish(text) }
            .onExitCommand { finish(nil) }
            .onChange(of: focused) { _, now in
                if !now { finish(text) }
            }
            .onAppear {
                text = initial
                focused = true
            }
    }

    private func finish(_ words: String?) {
        guard !finished else { return }
        finished = true
        done(words)
    }
}

/// Copy, Show in Finder: quiet buttons on the tabs' line. Name people is
/// the one in blue: the thing to do next, while the voices are numbers.
/// Open in a window is in Airlock's purple, as everything about notes being
/// taken is.
private struct CallNotesTool: View {
    enum Tone { case quiet, take, live }

    let title: String
    let symbol: String
    let tone: Tone
    /// The icon alone, the words in its tooltip: for a narrow window.
    let compact: Bool
    /// What it says for a moment once it has done its job ("Copied"), with
    /// a green tick for its icon.
    let confirmation: String?
    let confirmed: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, symbol: String, tone: Tone = .quiet, compact: Bool = false,
         confirmation: String? = nil, confirmed: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tone = tone
        self.compact = compact
        self.confirmation = confirmation
        self.confirmed = confirmed
        self.action = action
    }

    private var showsConfirmation: Bool { confirmed && confirmation != nil }

    private var accent: Bool { tone != .quiet }

    /// The icon's colour, and the words'.
    private var iconTint: Color {
        switch tone {
        case .quiet: Theme.textSecondary
        case .take: CallsLook.takeText
        case .live: LiveLook.liveText
        }
    }

    private var textTint: Color {
        switch tone {
        case .quiet: CallsLook.quietText
        case .take: CallsLook.takeText
        case .live: LiveLook.windowText
        }
    }

    private func fill(hovered: Bool) -> Color {
        switch tone {
        case .quiet: Color.white.opacity(hovered ? 0.1 : 0.06)
        case .take: Theme.running.opacity(hovered ? 0.24 : 0.16)
        case .live: Theme.assistant.opacity(hovered ? 0.2 : 0.12)
        }
    }

    private var stroke: Color {
        switch tone {
        case .quiet: Color.white.opacity(0.06)
        case .take: Theme.running.opacity(0.3)
        case .live: Theme.assistant.opacity(0.4)
        }
    }

    private static let height: CGFloat = 28

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: showsConfirmation ? "checkmark" : symbol)
                    .font(.system(size: 11, weight: showsConfirmation ? .bold : .medium))
                    .foregroundStyle(showsConfirmation ? Theme.done : iconTint)
                    .contentTransition(.symbolEffect(.replace))
                if !compact {
                    // Sized for the longer of the two words, so the buttons
                    // beside it stay put while it says "Copied".
                    ZStack(alignment: .leading) {
                        if let confirmation {
                            Text(confirmation).hidden()
                        }
                        Text(showsConfirmation ? confirmation ?? title : title)
                            .foregroundStyle(showsConfirmation ? Theme.textPrimary : textTint)
                    }
                    .font(Theme.chrome(11.5, accent ? .semibold : .medium))
                    .lineLimit(1)
                }
            }
            .padding(.leading, compact ? 9 : 9)
            .padding(.trailing, compact ? 9 : 11)
            .frame(height: Self.height)
            .background(shape.fill(fill(hovered: hovered)))
            .overlay(shape.strokeBorder(stroke, lineWidth: 1))
            .contentShape(shape)
            .fixedSize()
        }
        .buttonStyle(.plain)
        .help(compact ? title : "")
        .accessibilityLabel(showsConfirmation ? confirmation ?? title : title)
        .animation(Motion.confirm.animation(reduceMotion: reduceMotion), value: showsConfirmation)
        .confirmSettle(when: showsConfirmation)
        // An icon alone has no room for the word: it hangs just below
        // instead, over the page, so nothing on the line moves.
        .overlay(alignment: .top) {
            if compact, showsConfirmation, let confirmation {
                Text(confirmation)
                    .font(Theme.chrome(11, .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(Color(white: 0.17)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                    .offset(y: Self.height + 6)
                    .transition(Motion.open.transition(reduceMotion: reduceMotion))
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.open.animation(reduceMotion: reduceMotion), value: showsConfirmation)
        .onHover { inside in
            withAnimation(MotionEffect.pointer) { hovered = inside }
        }
        .clickable()
        .padding(.bottom, 8)
    }
}

/// What Share offers for a call, in the header's menu and in the list's
/// right-click menu: the four ways, and whether the transcript goes too.
/// A real menu, so the keyboard (Tab, Space, the arrows) and VoiceOver
/// reach every item.
struct CallNotesShareItems: View {
    @Environment(CallNotesLibrary.self) private var library
    let id: String

    var body: some View {
        Button("Save as Markdown…") { library.share(id: id, as: .markdown) }
        Button("Save as PDF…") { library.share(id: id, as: .pdf) }
        Button("Copy for Slack") { library.share(id: id, as: .slack) }
        Button("Email…") { library.share(id: id, as: .email) }
        Divider()
        Toggle("Include the transcript", isOn: Binding(
            get: { library.sharesTranscript(id: id) },
            set: { library.setSharesTranscript($0, id: id) }))
    }
}

/// Share, on the tabs' line beside Copy: drawn like the buttons there, and
/// saying "Copied" for a moment after Copy for Slack.
private struct CallNotesShareMenu: View {
    @Environment(CallNotesLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String
    /// The icon alone, the word in its tooltip: for a narrow window.
    let compact: Bool

    private static let height: CGFloat = 28

    var body: some View {
        let copied = library.copiedForSlack == id
        let can = library.canShare(id: id)
        let title = String(localized: "Share")
        let confirmation = String(localized: "Copied")
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Menu {
            CallNotesShareItems(id: id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: copied ? "checkmark" : "square.and.arrow.up")
                    .font(.system(size: 11, weight: copied ? .bold : .medium))
                    .foregroundStyle(copied ? Theme.done : Theme.textSecondary)
                    .contentTransition(.symbolEffect(.replace))
                if !compact {
                    // Sized for the longer word, so nothing beside it moves.
                    ZStack(alignment: .leading) {
                        Text(confirmation).hidden()
                        Text(title).hidden()
                        Text(copied ? confirmation : title)
                            .foregroundStyle(copied ? Theme.textPrimary : CallsLook.quietText)
                    }
                    .font(Theme.chrome(11.5, .medium))
                    .lineLimit(1)
                }
            }
            .padding(.leading, 9)
            .padding(.trailing, compact ? 9 : 11)
            .frame(height: Self.height)
            .background(shape.fill(Theme.wash(0.06, high: 0.18)))
            .overlay(shape.strokeBorder(Theme.wash(0.06, high: 0.18), lineWidth: 1))
            .contentShape(shape)
            .fixedSize()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        // A menu's press is the menu opening; the hover is the shared
        // button style's (`hoverFeedback`, as Settings' menus have it).
        .hoverFeedback()
        .opacity(can ? 1 : 0.45)
        .clickable()
        .disabled(!can)
        .help(compact ? title : String(localized: "Save these notes as a file, copy them for Slack or email them"))
        .accessibilityLabel(copied ? confirmation : title)
        .accessibilityHint(String(localized: "Save these notes as a file, copy them for Slack or email them"))
        .animation(Motion.confirm.animation(reduceMotion: reduceMotion), value: copied)
        .padding(.bottom, 8)
    }
}

/// Notes | Transcript, each with its icon, the one showing underlined in
/// blue on the header's bottom line.
private struct CallNotesTabs: View {
    @Binding var tab: CallNotesLibrary.Tab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var underline

    var body: some View {
        HStack(spacing: 22) {
            item("Notes", "list.bullet", .notes, key: "1")
            item("Transcript", "text.quote", .transcript, key: "2")
        }
    }

    /// ⌘1 and ⌘2, since this reads as a tab bar and a tab bar on the Mac
    /// answers them (review A11Y-06). The tooltip says so.
    private func item(_ title: LocalizedStringKey, _ symbol: String, _ value: CallNotesLibrary.Tab,
                      key: Character) -> some View {
        let on = tab == value
        return Button {
            withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) { tab = value }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(on ? Theme.running : Theme.textTertiary)
                Text(title)
                    .font(Theme.chrome(12.5, .semibold))
                    .foregroundStyle(on ? Theme.textPrimary : Theme.textTertiary)
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 12)
            // As wide as the words: the line is drawn under the label alone.
            .overlay(alignment: .bottom) {
                if on {
                    Capsule().fill(Theme.running).frame(height: 2)
                        .matchedGeometryEffect(id: "underline", in: underline)
                }
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickable()
        .keyboardShortcut(KeyEquivalent(key), modifiers: .command)
        .help(Text(verbatim: "⌘\(key)"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The notes file, drawn as cards: the summary on Airlock's purple, the
/// person's own notes on paper yellow, then to-dos, decisions, open questions
/// and key points, each with its colour and icon, and the closing line under
/// a lock.
///
/// The person's own words are white; everything Airlock wrote is a step
/// under, so the two never read as one voice. A line that says when it was
/// said can be tapped to see that moment in the transcript.
private struct CallNotesPage: View {
    @Environment(CallNotesLibrary.self) private var library
    let call: CallNotesLibrary.Call

    var body: some View {
        if let page = call.page {
            let placed = MeetingPage.placed(page: page, header: MeetingFiles.header(of: call.record),
                                            written: call.written)
            let page = MeetingPage.sections(placed)
            // The lines under the date that say how the notes came to be
            // are drawn as notices, not as text.
            let split = CallNotesNotice.split(page.sections)
            let offers = library.offers(call)
            let people = CallPeople.people(of: call.record)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(split.notices.enumerated()), id: \.offset) { _, notice in
                    CallNotesNoticeBanner(call: call, notice: notice, offers: offers)
                }
                if let empty = offers.empty {
                    CallNotesNoModel(call: call, empty: empty, offers: offers)
                }
                ForEach(Array(MeetingPage.cards(split.sections).enumerated()), id: \.offset) { _, card in
                    switch card {
                    case .section(let section):
                        CallNotesCard(call: call, section: section, people: people)
                    case .topics(let head, let topics):
                        // A call of its own folds its own way.
                        CallNotesTopics(call: call, head: head, topics: topics)
                            .id(call.id)
                    }
                }
                // A page the Mac had no model for says it all in its card.
                if offers.empty == nil, !page.closing.isEmpty {
                    CallNotesClosing(call: call, lines: page.closing, offers: offers)
                }
            }
        } else if call.record.endedAt == nil, call.record.recording == nil {
            CallNotesEmpty(title: "This call is still being written down",
                           detail: "The notes come when it ends. The transcript so far is in the other tab.")
        } else {
            CallNotesEmpty(title: "The notes are still being written",
                           detail: "They appear here on their own in a moment.")
        }
    }
}

/// A recording being read, in place of its notes: how far along, the steps
/// done and to come, how long is left with "Stop", then the last lines heard,
/// dimmed, as they come.
private struct CallNotesReading: View {
    let reading: RecordingImporter.Reading
    let stop: () -> Void

    /// The last lines heard, at most.
    private static let lines = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            card
            if !reading.lines.isEmpty {
                heard
            }
        }
    }

    private var card: some View {
        let progress = reading.progress
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CallsLook.recording)
                    .accessibilityHidden(true)
                Text(progress.heading)
                    .font(Theme.chrome(15, .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("\(progress.percent)%")
                    .font(Theme.chrome(14, .bold))
                    .foregroundStyle(CallsLook.recording)
                    .monospacedDigit()
            }
            RecordingProgressBar(fraction: progress.fraction)
                .padding(.top, 15)
            VStack(alignment: .leading, spacing: 11) {
                ForEach(Array(progress.steps.enumerated()), id: \.offset) { _, step in
                    row(step)
                }
            }
            .padding(.top, 18)
            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 1)
                .padding(.top, 18)
            HStack(spacing: 18) {
                Text(reading.stopping ? String(localized: "Stopping\u{2026}") : progress.timeLeftSentence + " "
                     + String(localized: "You can close this window: Airlock carries on, and the notch shows a tick when the notes are ready."))
                    .font(Theme.chrome(12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RecordingStopButton(stopping: reading.stopping, action: stop)
            }
            .padding(.top, 15)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background(shape.fill(CallsLook.recording.opacity(0.045)))
        .overlay(shape.strokeBorder(CallsLook.recording.opacity(0.26), lineWidth: 1))
        .textSelection(.disabled)
    }

    private func row(_ step: RecordingImport.Step) -> some View {
        HStack(spacing: 10) {
            mark(step.state)
                .frame(width: 16, height: 16)
            Text(step.text)
                .font(Theme.chrome(13, step.state == .now ? .medium : .regular))
                .foregroundStyle(step.state == .later ? Theme.textTertiary : Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if let detail = step.detail {
                Text(detail)
                    .font(Theme.chrome(12.5, .semibold))
                    .foregroundStyle(CallsLook.recording)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.state == .done ? "Done" : step.state == .now ? "Now" : "To come")
    }

    @ViewBuilder private func mark(_ state: RecordingImport.Step.State) -> some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.done)
        case .now:
            Circle()
                .fill(CallsLook.recording)
                .frame(width: 9, height: 9)
                .padding(3.5)
                .background(Circle().fill(CallsLook.recording.opacity(0.25)))
        case .later:
            Circle()
                .strokeBorder(Theme.textTertiary.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [2.2, 2.2]))
                .frame(width: 12, height: 12)
        }
    }

    /// The last lines written down, nobody's yet: the voices are told apart
    /// at the end.
    private var heard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Heard so far")
                .font(Theme.chrome(11.5, .semibold))
                .foregroundStyle(Theme.textTertiary)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(reading.lines.suffix(Self.lines).enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 11) {
                    Circle()
                        .fill(Color.white.opacity(0.05))
                        .frame(width: 24, height: 24)
                        .overlay(Circle().fill(Theme.textTertiary).frame(width: 2.5, height: 2.5))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(MeetingRecord.someone)
                                .font(Theme.chrome(12, .semibold))
                            Text(reading.startedAt.map { CallsCard.time(line.start, into: $0) }
                                 ?? MeetingFiles.clock(line.start))
                                .font(Theme.chrome(11))
                                .monospacedDigit()
                        }
                        .foregroundStyle(Theme.textTertiary)
                        Text(line.text)
                            .font(Theme.chrome(13.5))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// A file held over the window, over the page, dimmed: what dropping it
/// does, the file and how long it is, and where a recording can come from.
private struct CallNotesDropOverlay: View {
    let dropping: CallNotesLibrary.Dropping

    var body: some View {
        let border = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let tile = RoundedRectangle(cornerRadius: 18, style: .continuous)
        ZStack {
            SettingsLook.ground.opacity(0.92)
            border
                .fill(CallsLook.recording.opacity(0.035))
                .overlay(border.strokeBorder(CallsLook.recording.opacity(0.7),
                                             style: StrokeStyle(lineWidth: 1.5, dash: [7, 6])))
                .padding(18)
            VStack(spacing: 0) {
                tile
                    .fill(CallsLook.recording.opacity(0.16))
                    .background(tile.fill(SettingsLook.ground))
                    .frame(width: 72, height: 72)
                    .overlay {
                        Image(systemName: "waveform.badge.plus")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(CallsLook.recording)
                    }
                Text("Drop to get notes from this recording")
                    .font(Theme.chrome(17, .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 18)
                if let name = dropping.fileName {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CallsLook.recording)
                        Text(name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let seconds = dropping.seconds {
                            Text("\u{00B7}")
                                .foregroundStyle(Theme.textTertiary)
                            Text(RecordingImport.length(seconds))
                                .monospacedDigit()
                        }
                    }
                    .font(Theme.chrome(12.5, .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 27)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .background(Capsule().fill(SettingsLook.ground))
                    .padding(.top, 12)
                }
                Text("Voice Memos, WhatsApp voice notes, or any sound file. The recording stays on your Mac.")
                    .font(Theme.chrome(12))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 12)
            }
            .padding(.horizontal, 44)
        }
        .allowsHitTesting(false)
    }
}

/// Files dropped on the notes window: a sound file is read into a meeting
/// of its own (`RecordingImporter`). The overlay shows while one is held
/// over the window, with its name and length once they are read. Refused
/// while a recording is being read.
private struct CallNotesDrop: DropDelegate {
    let library: CallNotesLibrary
    let reduceMotion: Bool

    func validateDrop(info: DropInfo) -> Bool {
        library.recordings != nil && library.reading == nil && info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) {
            library.dropping = CallNotesLibrary.Dropping()
        }
        guard let provider = info.itemProviders(for: [.fileURL]).first else { return }
        let shown = library
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in
                guard shown.dropping != nil, RecordingImport.isSound(url) else { return }
                shown.dropping?.fileName = url.lastPathComponent
                let seconds = await RecordingImporter.length(of: url)
                guard shown.dropping?.fileName == url.lastPathComponent else { return }
                shown.dropping?.seconds = seconds
            }
        }
    }

    func dropExited(info: DropInfo) {
        withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) { library.dropping = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        library.dropping = nil
        guard validateDrop(info: info), let provider = info.itemProviders(for: [.fileURL]).first else { return false }
        let target = library
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            // Any file: one that isn't sound is said so (`RecordingImport.unreadable`).
            Task { @MainActor in target.recordings?.drop(url) }
        }
        return true
    }
}

/// How a section's card is drawn, by its heading.
private struct CallNotesCardLook {
    enum Kind { case summary, yours, todos, words, list, loose }
    let kind: Kind
    let symbol: String?
    let tint: Color

    init(_ heading: String?) {
        switch heading {
        case nil: (kind, symbol, tint) = (.loose, nil, Theme.textSecondary)
        case MeetingFiles.summaryHeading?: (kind, symbol, tint) = (.summary, "sparkles", CallsLook.summaryText)
        case MeetingFiles.yourNotesHeading?: (kind, symbol, tint) = (.yours, "pencil", CallsLook.yours)
        case MeetingFiles.todosHeading?: (kind, symbol, tint) = (.todos, "checklist", CallsLook.todoText)
        case MeetingFiles.decisionsHeading?:
            (kind, symbol, tint) = (.list, "checkmark.seal.fill", CallsLook.decisions)
        case MeetingFiles.questionsHeading?:
            (kind, symbol, tint) = (.list, "questionmark.bubble.fill", CallsLook.questions)
        case MeetingFiles.keyPointsHeading?: (kind, symbol, tint) = (.list, "lightbulb.fill", CallsLook.keyPoints)
        case MeetingFiles.topicsHeading?: (kind, symbol, tint) = (.list, "list.number", CallsLook.topics)
        case MeetingFiles.wordsHeading?: (kind, symbol, tint) = (.words, "text.magnifyingglass", CallsLook.words)
        // A heading the owner wrote in a text editor: a plain card.
        default: (kind, symbol, tint) = (.list, nil, Theme.textPrimary)
        }
    }
}

/// One section of the notes as a card: its heading with icon and count,
/// then its lines, a hairline between list lines. Without a call (the
/// example in "What each plan writes") the lines say no time and go nowhere.
struct CallNotesCard: View {
    let call: CallNotesLibrary.Call?
    let section: MeetingPage.Section
    let people: [CallPeople.Person]

    var body: some View {
        let look = CallNotesCardLook(section.heading)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let lines = section.lines
        VStack(alignment: .leading, spacing: 0) {
            if let heading = section.heading {
                CallNotesCardHead(heading: heading, count: lines.filter(Self.isItem).count, look: look)
                    .padding(.bottom, look.kind == .summary ? 7 : 4)
            }
            if look.kind == .todos, let groups = Self.byPerson(lines) {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    CallNotesOwnerHead(owner: group.owner, count: group.lines.count, people: people)
                    list(group.lines, look: look, grouped: true)
                }
            } else {
                list(lines, look: look)
            }
            if let call, let at = MeetingPageEdit.end(of: section), Self.takesNewLines(look) {
                CallNotesAddLine(call: call, at: at, todo: look.kind == .todos)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, look.kind == .summary ? 14 : (look.kind == .loose ? 0 : 12))
        .padding(.horizontal, look.kind == .summary ? 16 : (look.kind == .loose ? 2 : 14))
        .padding(.bottom, look.kind == .summary ? 15 : (look.kind == .loose ? 0 : 8))
        .background {
            switch look.kind {
            case .summary:
                shape.fill(LinearGradient(colors: [Theme.assistant.opacity(0.16), Theme.running.opacity(0.08)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(shape.strokeBorder(Theme.assistant.opacity(0.26), lineWidth: 1))
            case .yours:
                shape.fill(CallsLook.yours.opacity(0.045))
                    .overlay(shape.strokeBorder(CallsLook.yours.opacity(0.12), lineWidth: 1))
            case .todos, .list:
                shape.fill(Color.white.opacity(0.03))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.05), lineWidth: 1))
            case .words:
                shape.fill(CallsLook.words.opacity(0.05))
                    .overlay(shape.strokeBorder(CallsLook.words.opacity(0.16), lineWidth: 1))
            case .loose:
                EmptyView()
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// The cards a line of the person's own can be added to: lists, not the
    /// summary, the words to check or the lines above the first heading.
    private static func takesNewLines(_ look: CallNotesCardLook) -> Bool {
        switch look.kind {
        case .todos, .list, .yours: return true
        case .summary, .words, .loose: return false
        }
    }

    /// Lines one under the other, a hairline between list lines.
    private func list(_ lines: [MeetingPage.Placed], look: CallNotesCardLook, grouped: Bool = false) -> some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            CallNotesEditableLine(call: call, line: line, look: look) {
                draw(line, look: look, grouped: grouped)
            }
                .overlay(alignment: .top) {
                    if index > 0, Self.isItem(line), Self.isItem(lines[index - 1]) {
                        Rectangle().fill(Color.white.opacity(0.04)).frame(height: 1)
                    }
                }
        }
    }

    /// The to-dos person by person (`MeetingOwners`): you, each person,
    /// everyone, then those with no name. Nil when no to-do names anyone,
    /// which draws the plain list.
    static func byPerson(_ lines: [MeetingPage.Placed]) -> [(owner: String?, lines: [MeetingPage.Placed])]? {
        let groups = MeetingOwners.grouped(lines) { line -> String? in
            if case .item(_, _, let owner, _) = line.block { return owner }
            return nil
        }
        guard groups.contains(where: { $0.owner != nil }) else { return nil }
        return groups.map { ($0.owner, $0.items) }
    }

    @ViewBuilder
    private func draw(_ line: MeetingPage.Placed, look: CallNotesCardLook, grouped: Bool) -> some View {
        if look.kind == .words, case .item(let text, _, _, let at) = line.block, let word = MeetingPage.word(text) {
            let said = call.flatMap { call in at.map { CallsCard.time($0, into: call.record.startedAt) } }
            CallNotesWordRow(call: call, best: word.best, heard: word.heard, at: at, said: said)
        } else {
            draw(line, look: look, shared: grouped)
        }
    }
    @ViewBuilder
    private func draw(_ line: MeetingPage.Placed, look: CallNotesCardLook, shared: Bool) -> some View {
        switch line.block {
        case .paragraph(let text):
            Text(CallNotesItem.inline(MeetingNotesShown.line(text)))
                .font(Theme.chrome(look.kind == .summary ? 14 : 13.5))
                .foregroundStyle(paragraphInk(look, yours: line.isYours || line.changed))
                .lineSpacing(look.kind == .summary ? 4 : 3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, look.kind == .summary ? 0 : 4)
        case .item(let text, let checked, let owner, let at):
            let said = call.flatMap { call in at.map { CallsCard.time($0, into: call.record.startedAt) } }
            // Under its person's name, a to-do only says who else it is for;
            // an open question says what it came up in.
            let question = section.heading == MeetingFiles.questionsHeading ? MeetingPage.question(text) : nil
            let others = shared ? MeetingOwners.others(owner) : []
            let detail = question?.context ?? (others.isEmpty ? nil : String(localized: "with \(others.map(MeetingRecord.shownLabel).joined(separator: ", "))"))
            let item = CallNotesItem(text: question?.text ?? text, checked: checked, owner: shared ? nil : owner,
                                     said: said, look: look, yours: line.isYours || line.changed, people: people,
                                     detail: detail, tick: tick(line))
            if let at, let call {
                CallNotesJump(call: call, at: at) { item }
            } else {
                item
            }
        case .unwritten(let from, let to):
            Group {
                if let call {
                    CallNotesJump(call: call, at: from) {
                        CallNotesUnwritten(stretch: MeetingNotes.Stretch(start: from, end: to),
                                           start: call.record.startedAt)
                    }
                } else {
                    CallNotesUnwritten(stretch: MeetingNotes.Stretch(start: from, end: to))
                }
            }
            .padding(.top, look.kind == .summary ? 10 : 4)
        case .heading(let text, _):
            // Only ever a section's own heading, drawn above; kept for a page
            // whose sections could not be told apart.
            Text(MeetingNotesShown.heading(text))
                .font(Theme.chrome(12, .bold))
                .foregroundStyle(Theme.textPrimary)
        case .rule:
            EmptyView()
        }
    }

    /// What a click on a to-do's circle does: ticks it, saved at once.
    /// Nil where the notes can't be changed now.
    private func tick(_ line: MeetingPage.Placed) -> (() -> Void)? {
        guard let call, let lines = line.lines else { return nil }
        return { [library] in
            guard let library, library.canEdit(call) else { return }
            library.toggle(call, lines: lines)
        }
    }

    @Environment(CallNotesLibrary.self) private var library: CallNotesLibrary?

    private func paragraphInk(_ look: CallNotesCardLook, yours: Bool) -> Color {
        if yours { return Theme.textPrimary }
        switch look.kind {
        case .summary: return CallsLook.summaryBody
        case .loose: return Theme.textSecondary
        default: return CallsLook.noteText
        }
    }

    private static func isItem(_ line: MeetingPage.Placed) -> Bool {
        if case .item = line.block { return true }
        return false
    }
}

/// A card's heading: its icon and name in the card's colour, and how many
/// lines it has.
private struct CallNotesCardHead: View {
    let heading: String
    let count: Int
    let look: CallNotesCardLook

    var body: some View {
        HStack(spacing: 7) {
            if let symbol = look.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(MeetingNotesShown.heading(heading))
                .font(Theme.chrome(12, .bold))
            if look.kind != .summary, count > 0 {
                Text("\(count)")
                    .font(Theme.chrome(10.5, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.07)))
                    .padding(.leading, 2)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(look.tint)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Whose to-dos follow, in the to-dos card: their face and name, or
/// "Everyone", or "Not assigned" for those with no name on them.
private struct CallNotesOwnerHead: View {
    let owner: String?
    let count: Int
    let people: [CallPeople.Person]

    var body: some View {
        HStack(spacing: 7) {
            if let owner, !MeetingOwners.isEveryone(owner) {
                CallPersonAvatar(name: owner, seat: CallPeople.seat(of: owner, in: people), size: 16)
            } else {
                Image(systemName: owner == nil ? "questionmark.circle" : "person.3.fill")
                    .font(.system(size: owner == nil ? 12 : 10, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            }
            Text(owner.map(MeetingRecord.shownLabel) ?? String(localized: "Not assigned"))
                .font(Theme.chrome(12, .semibold))
                .foregroundStyle(CallsLook.quietText)
            Text("\(count)")
                .font(Theme.chrome(10.5, .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(.top, 8)
        .padding(.bottom, 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A word the transcript may have heard wrong: what the notes took it to
/// be, how it was heard, when, and "Use" or "Leave it".
private struct CallNotesWordRow: View {
    let call: CallNotesLibrary.Call?
    let best: String
    let heard: [String]
    let at: TimeInterval?
    let said: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(words)
                    .font(Theme.chrome(13.5))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let said, let at, let call {
                    CallNotesJump(call: call, at: at) { CallNotesTimeChip(time: said) }
                } else if let said {
                    CallNotesTimeChip(time: said)
                }
            }
            if let call {
                CallNotesWordButtons(call: call, best: best, heard: heard)
            }
        }
        .padding(.vertical, 7)
    }

    /// "Mapa  heard as “napa”, “mapá”", the word in bold.
    private var words: AttributedString {
        var best = AttributedString(best)
        best.font = Theme.chrome(13.5, .semibold)
        best.foregroundColor = Theme.textPrimary
        var rest = AttributedString("  \(MeetingPage.heardAs) " + heard.map { "“\($0)”" }.joined(separator: ", "))
        rest.foregroundColor = Theme.textSecondary
        return best + rest
    }
}

/// "Use Mapa", "Type it" and "Leave it", for a call the window shows.
/// "Type it" opens a field with the guess in it, to write the word right.
struct CallNotesWordButtons: View {
    @Environment(CallNotesLibrary.self) private var library
    let call: CallNotesLibrary.Call
    let best: String
    let heard: [String]

    /// What the field says; nil while it is closed.
    @State private var typing: String?
    @FocusState private var focused: Bool

    /// `typing` opens the field from the start, for a picture of it.
    init(call: CallNotesLibrary.Call, best: String, heard: [String], typing: String? = nil) {
        self.call = call
        self.best = best
        self.heard = heard
        _typing = State(initialValue: typing)
    }

    var body: some View {
        if let typing {
            field(typing)
        } else {
            HStack(spacing: 8) {
                CallNotesOfferButton("Use “\(best)”", tone: .light) {
                    library.check(call, .init(best: best, heard: heard, use: true))
                }
                .help("Write “\(best)” everywhere it was heard, in the notes and the transcript")
                CallNotesOfferButton("Type it") {
                    typing = best
                    focused = true
                }
                .help("Write the word yourself, when “\(best)” is wrong too")
                CallNotesOfferButton("Leave it") {
                    library.check(call, .init(best: best, heard: heard, use: false))
                }
                .help("Take it off this list and change nothing")
            }
        }
    }

    private func field(_ text: String) -> some View {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 8) {
            TextField("The right word", text: Binding(get: { typing ?? "" }, set: { typing = $0 }),
                      prompt: Text(""))
                .textFieldStyle(.plain)
                .font(Theme.chrome(13))
                .foregroundStyle(Theme.textPrimary)
                .focused($focused)
                .onSubmit { use(word) }
                .onExitCommand { typing = nil }
                .padding(.horizontal, 10)
                .frame(width: 220, height: 28)
                .background(shape.fill(Color.white.opacity(0.06)))
                .overlay(shape.strokeBorder(focused ? Theme.running.opacity(0.75) : Color.white.opacity(0.1),
                                            lineWidth: 1))
            CallNotesOfferButton("Use", tone: .light) { use(word) }
                .disabled(word.isEmpty)
                .opacity(word.isEmpty ? 0.5 : 1)
                .help("Write this word everywhere it was heard, in the notes and the transcript")
            CallNotesOfferButton("Cancel") { typing = nil }
        }
        .onAppear { focused = true }
    }

    /// The typed word in place of every way it was heard and of the guess.
    private func use(_ word: String) {
        guard !word.isEmpty else { return }
        typing = nil
        let listed = word == best ? nil : best
        library.check(call, .init(best: word, heard: heard, use: true, listed: listed))
    }
}

/// The topics of notes written online, in one card: each numbered, with
/// when it came up and what came of it, its points folded under it.
struct CallNotesTopics: View {
    let call: CallNotesLibrary.Call?
    let head: MeetingPage.Section
    let topics: [MeetingPage.Section]
    @State private var open: Set<Int> = []

    var body: some View {
        let look = CallNotesCardLook(MeetingFiles.topicsHeading)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let all = Set(topics.indices)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                CallNotesCardHead(heading: head.heading ?? MeetingFiles.topicsHeading, count: topics.count, look: look)
                Spacer(minLength: 8)
                if topics.count > 1 {
                    Button(open == all ? "Fold all" : "Open all") {
                        withAnimation(MotionEffect.pointer) { open = open == all ? [] : all }
                    }
                    .buttonStyle(.plain)
                    .font(Theme.chrome(11.5, .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .clickable()
                }
            }
            .padding(.bottom, 4)
            // Anything the person wrote under "Topics" itself.
            ForEach(Array(head.lines.enumerated()), id: \.offset) { _, line in
                if case .paragraph(let text) = line.block {
                    Text(CallNotesItem.inline(text))
                        .font(Theme.chrome(13.5))
                        .foregroundStyle(CallsLook.noteText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 4)
                }
            }
            ForEach(Array(topics.enumerated()), id: \.offset) { index, topic in
                CallNotesTopicRow(call: call, section: topic, place: index + 1, open: Binding(
                    get: { open.contains(index) },
                    set: { isOpen in
                        if isOpen { open.insert(index) } else { open.remove(index) }
                    }))
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .background {
            shape.fill(Color.white.opacity(0.03))
                .overlay(shape.strokeBorder(Color.white.opacity(0.05), lineWidth: 1))
        }
        .accessibilityElement(children: .contain)
    }
}

/// One topic: its number, its title and when it came up, a seal with how
/// many of its points were agreed, its gist, and its points when open. The
/// title opens and closes it; the time goes to the transcript.
private struct CallNotesTopicRow: View {
    let call: CallNotesLibrary.Call?
    let section: MeetingPage.Section
    /// Its place in the card, for a heading that has no number.
    let place: Int
    @Binding var open: Bool

    var body: some View {
        let topic = MeetingPage.topic(section.heading ?? "")
        let points = section.lines.filter { if case .item = $0.block { true } else { false } }
        let paragraphs = section.lines.compactMap { line -> String? in
            if case .paragraph(let text) = line.block { return text }
            return nil
        }
        let decided = points.filter { line in
            if case .item(let text, _, _, _) = line.block { return MeetingPage.point(text).decided }
            return false
        }.count
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button(action: toggle) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(topic?.number ?? place)")
                            .font(Theme.chrome(11, .bold))
                            .monospacedDigit()
                            .foregroundStyle(CallsLook.topics)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(CallsLook.topics.opacity(0.14)))
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                        Text(topic?.title ?? section.heading ?? "")
                            .font(Theme.chrome(13.5, .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if decided > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("\(decided)")
                                    .font(Theme.chrome(11, .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(CallsLook.decisions)
                            .fixedSize()
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(decided == 1 ? "1 decision" : "\(decided) decisions")
                        }
                        if !points.isEmpty {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.textTertiary)
                                .rotationEffect(.degrees(open ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .clickable()
                .accessibilityHint(points.isEmpty ? "" : (open ? "Hides its points" : "Shows its points"))
                if let at = topic?.at {
                    let said = call.map { CallsCard.time(at, into: $0.record.startedAt) }
                        ?? MeetingFiles.clock(at)
                    if let call {
                        CallNotesJump(call: call, at: at) { CallNotesTimeChip(time: said) }
                    } else {
                        CallNotesTimeChip(time: said)
                    }
                }
            }
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, text in
                Text(CallNotesItem.inline(text))
                    .font(Theme.chrome(13))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 30)
            }
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, line in
                        point(line)
                    }
                }
                .padding(.leading, 30)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private func point(_ line: MeetingPage.Placed) -> some View {
        if case .item(let text, _, _, let at) = line.block {
            let point = MeetingPage.point(text)
            let words = point.lead.map { "**\($0):** \(point.rest)" } ?? point.rest
            let said = call.flatMap { call in at.map { CallsCard.time($0, into: call.record.startedAt) } }
            let item = CallNotesItem(text: words, checked: nil, owner: nil, said: said,
                                     look: CallNotesCardLook(MeetingFiles.topicsHeading), yours: line.changed,
                                     people: [], decided: point.decided)
            CallNotesEditableLine(call: call, line: line, look: CallNotesCardLook(MeetingFiles.topicsHeading)) {
                if let at, let call {
                    CallNotesJump(call: call, at: at) { item }
                } else {
                    item
                }
            }
        }
    }

    private func toggle() {
        withAnimation(MotionEffect.pointer) { open.toggle() }
    }
}

/// The closing line under the cards: how the notes were made, under a lock,
/// or a chip for notes the Mac wrote. Beside those, on a plan that doesn't
/// write notes online, "See what Pro writes"; under them, "Redo with
/// better notes" (`CallNotesOffers`).
private struct CallNotesClosing: View {
    @Environment(CallNotesLibrary.self) private var library
    let call: CallNotesLibrary.Call
    let lines: [MeetingPage.Placed]
    let offers: CallNotesOffers

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: Self.byTheMac(lines) ? "cpu" : "lock.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        if case .paragraph(let text) = line.block {
                            Group {
                                if index == 0, offers.seePro {
                                    Text(CallNotesItem.inline(MeetingNotesShown.line(text))) + Text("  ") + seePro
                                } else {
                                    Text(CallNotesItem.inline(MeetingNotesShown.line(text)))
                                }
                            }
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .font(Theme.chrome(11.5))
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                guard url == Self.seeProLink else {
                    return LinkPolicy.isAllowed(url) ? .systemAction : .discarded
                }
                library.offering?.showComparison()
                return .handled
            })
            if offers.redo != nil {
                CallNotesRedoButton(call: call, offers: offers)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 4)
    }

    /// "See what Pro writes ›", a link inside the line so it wraps with it.
    private var seePro: Text {
        var link = AttributedString(localized: "See what Pro writes ›")
        link.link = Self.seeProLink
        link.foregroundColor = PlanTag.pro
        link.font = Theme.chrome(11.5, .semibold)
        return Text(link)
    }

    private static let seeProLink = URL(string: "airlock-notes://see-what-pro-writes")!

    /// Whether the foot says the Mac wrote them.
    static func byTheMac(_ lines: [MeetingPage.Placed]) -> Bool {
        lines.contains { line in
            guard case .paragraph(let text) = line.block else { return false }
            let plain = CallNotesNotice.plain(text)
            return plain.hasPrefix(MeetingFiles.basicModelFooter) || plain.hasPrefix(MeetingFiles.serviceDownFooter)
        }
    }
}

/// "Redo with better notes": a Pro tag where it opens the plans, the
/// words "Writing them again…" while it is asked, and what came of it below.
private struct CallNotesRedoButton: View {
    @Environment(CallNotesLibrary.self) private var library
    let call: CallNotesLibrary.Call
    let offers: CallNotesOffers
    var title = String(localized: "Redo with better notes")
    @State private var asking = false

    var body: some View {
        let busy = library.redoing == call.id
        VStack(alignment: .trailing, spacing: 6) {
            Button {
                // Notes the person changed are asked about first.
                if call.hasEdits { asking = true } else { library.redo(call) }
            } label: {
                HStack(spacing: 7) {
                    if busy {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    Text(busy ? String(localized: "Writing them again…") : title)
                        .font(Theme.chrome(12, .medium))
                    if offers.redoTagged { PlanTag(.pro) }
                }
                .foregroundStyle(CallsLook.quietText)
                .padding(.leading, 11)
                .padding(.trailing, offers.redoTagged ? 6 : 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.04)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(library.redoing != nil)
            .help(offers.redoTagged ? "Pro writes better notes online."
                                    : "Writes these notes again online. Counts toward this month's online notes.")
            .confirmationDialog("Write these notes again?", isPresented: $asking) {
                Button("Write them again") { library.redo(call) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You changed these notes. The new notes take their place, and your version is kept in the call's folder as \u{201C}Notes (earlier version)\u{201D}.")
            }
            if let kept = library.keptEdits, kept.call == call.id {
                Button {
                    library.openKeptEdits()
                } label: {
                    Text("Open your earlier version")
                        .font(Theme.chrome(11.5, .medium))
                        .foregroundStyle(CallsLook.takeText)
                        .underline()
                }
                .buttonStyle(.plain)
                .clickable()
            }
            if let redone = library.redone, redone.call == call.id {
                Text(redone.said)
                    .font(Theme.chrome(11))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A line under the date that says how the notes came to be, as a notice:
/// how much of the call they cover, why the Mac wrote them, why there are
/// none yet, with what can be done about it.
private struct CallNotesNoticeBanner: View {
    @Environment(CallNotesLibrary.self) private var library
    let call: CallNotesLibrary.Call
    let notice: CallNotesNotice
    let offers: CallNotesOffers

    var body: some View {
        if let look {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: look.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(look.warning ? Theme.needs : Theme.textSecondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(look.text)
                    .font(Theme.chrome(12.5))
                    .foregroundStyle(look.warning ? CallsLook.todoText : Theme.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(shape.fill(look.warning ? Theme.needs.opacity(0.07) : Color.white.opacity(0.025)))
            .overlay(shape.strokeBorder(look.warning ? Theme.needs.opacity(0.3) : Color.white.opacity(0.08),
                                        lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }

    private struct Look {
        let symbol: String
        let text: AttributedString
        var warning = false
    }

    private var look: Look? {
        switch notice {
        case .cover(let text):
            var said = Self.bold(MeetingNotesShown.line(text), from: ["first ", "primer"], to: [" of a", " de una", "."],
                                 keepingStart: true)
            if let locked = lockedLine { said += AttributedString(" ") + locked }
            return Look(symbol: "clock", text: said)
        case .allowanceUsed(let text):
            return Look(symbol: "cloud", text: Self.bold(MeetingNotesShown.line(text), from: ["back on ", "vuelven el "],
                                                         to: ["."]))
        case .waitingForAllowance(let text):
            return Look(symbol: "clock.badge.exclamationmark",
                        text: Self.bold(MeetingNotesShown.afterNoNotesYet(text), from: ["written on ", "escribirán el "],
                                        to: ["."]),
                        warning: true)
        case .waitingForService(let text), .waitingForNetwork(let text):
            return Look(symbol: "wifi.slash", text: AttributedString(MeetingNotesShown.afterNoNotesYet(text)))
        case .waitingForPayment(let text):
            return Look(symbol: "creditcard", text: AttributedString(MeetingNotesShown.afterNoNotesYet(text)),
                        warning: true)
        case .improvedOnline(let text):
            return Look(symbol: "wifi.slash", text: AttributedString(MeetingNotesShown.line(text)))
        case .gaveUp(let text):
            return Look(symbol: "exclamationmark.triangle", text: AttributedString(MeetingNotesShown.line(text)),
                        warning: true)
        case .freeTry(let text):
            return Look(symbol: "gift", text: AttributedString(MeetingNotesShown.line(text)))
        case .noModel:
            return nil
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch notice {
        case .allowanceUsed:
            EmptyView()
        case .waitingForAllowance:
            CallNotesOfferButton("Read the transcript") { library.tab = .transcript }
        case .waitingForPayment:
            // The page with "Check my plan now"; the notes follow by
            // themselves once the licence is good again.
            if let offering = library.offering {
                CallNotesOfferButton("See my plan") { offering.showPlans() }
            }
        case .waitingForService, .gaveUp:
            if library.offering != nil {
                if library.redoing == call.id {
                    ProgressView().controlSize(.small)
                } else {
                    CallNotesOfferButton("Try again") { library.tryAgain(call) }
                        .disabled(library.redoing != nil)
                }
            }
        case .cover:
            if let part = call.record.locked, part.removedAt == nil, library.offering != nil {
                // On a paid plan that hasn't opened it, the way on is not
                // "See Pro": the person already has it.
                if let problem = library.lockedProblem(of: call) {
                    switch problem.button {
                    case .tryAgain:
                        if library.openingLocked {
                            ProgressView().controlSize(.small)
                        } else {
                            CallNotesOfferButton("Try again") { library.openLocked() }
                        }
                    case .plans:
                        seePlan("See plans")
                    case nil:
                        EmptyView()
                    }
                } else {
                    seePlan("See Pro")
                }
            }
        case .freeTry:
            // Somebody who has Pro since is sold nothing.
            if library.offering?.plan().limits.writesNotesOnline == false {
                seePlan("Get Pro")
            }
        case .waitingForNetwork, .improvedOnline, .noModel:
            EmptyView()
        }
    }

    /// After the cover line of a Free call heard past its limit: until when
    /// the rest is kept, or that it was removed, with the day in bold.
    private var lockedLine: AttributedString? {
        guard let part = call.record.locked, let minutes = call.record.lockedMinutes else { return nil }
        if let removed = part.removedAt {
            return Self.bold(LockedCallWords.removed(minutes: minutes, on: removed),
                             from: ["removed on ", "eliminaron el ", "eliminó el "], to: ["."])
        }
        // A paid plan that hasn't opened it is told why, never "Pro opens
        // them".
        if let problem = library.lockedProblem(of: call) { return AttributedString(problem.line) }
        return Self.bold(LockedCallWords.kept(minutes: minutes, until: part.keptUntil), from: ["until ", "hasta el "], to: ["."])
    }

    private func seePlan(_ said: LocalizedStringKey) -> some View {
        Button {
            library.offering?.showPlans()
        } label: {
            HStack(spacing: 3) {
                Text(said)
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
            }
            .font(Theme.chrome(12.5, .semibold))
            .foregroundStyle(PlanTag.pro)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    /// `text` with the words after the first of `starts` it holds, up to the
    /// first of `ends`, in bold and in the brighter grey: the minutes, the
    /// day. The starts are the same words in each language the app speaks.
    static func bold(_ text: String, from starts: [String], to ends: [String],
                     keepingStart: Bool = false) -> AttributedString {
        var said = AttributedString(text)
        guard let opening = starts.lazy.compactMap({ said.range(of: $0) }).first else { return said }
        let rest = said[opening.upperBound...]
        guard let closing = ends.compactMap({ rest.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound })
        else { return said }
        let from = keepingStart ? opening.lowerBound : opening.upperBound
        said[from..<closing.lowerBound].font = Theme.chrome(12.5, .semibold)
        said[from..<closing.lowerBound].foregroundColor = Theme.textPrimary
        return said
    }
}

/// The card that stands in for notes nothing was to write: on Free, what
/// Pro does, and on Pro, that this call has none yet; turn Apple
/// Intelligence on; or, on a Mac that can't run it, what Pro does there.
private struct CallNotesNoModel: View {
    @Environment(CallNotesLibrary.self) private var library
    let call: CallNotesLibrary.Call
    let empty: CallNotesOffers.Empty
    let offers: CallNotesOffers

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: empty == .notesOnPro ? "text.bubble" : "apple.intelligence")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(empty == .turnOnAppleIntelligence ? CallsLook.saidText : Theme.textSecondary)
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(empty == .turnOnAppleIntelligence ? Theme.assistant.opacity(0.14) : Color.white.opacity(0.06)))
                .padding(.bottom, 20)
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.chrome(16, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 8)
            Text(detail)
                .font(Theme.chrome(12.5))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
                .padding(.bottom, 18)
            buttons
            if empty != .turnOnAppleIntelligence, offers.seePro {
                Text("Your transcripts are always kept, on every plan.")
                    .font(Theme.chrome(11))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
        .padding(.bottom, 24)
        .padding(.horizontal, 24)
    }

    /// A call kept on Free, looked at on a plan that writes notes online:
    /// nothing is "on Pro" for somebody who is on it.
    private var onPro: Bool {
        empty == .notesOnPro && library.offering?.plan().limits.writesNotesOnline == true
    }

    private var title: String {
        switch empty {
        case .notesOnPro where onPro: String(localized: "No notes yet for this call")
        case .notesOnPro: String(localized: "Notes and to-dos are on Pro")
        case .turnOnAppleIntelligence: String(localized: "Turn on Apple Intelligence to get notes and to-dos")
        case .cantWriteNotes: String(localized: "This Mac can't write notes itself")
        }
    }

    private var detail: String {
        switch empty {
        case .notesOnPro where onPro && offers.redo == .rewritesOnline:
            String(localized: "Airlock kept this call's transcript and gave it a title. Its notes and to-dos can be written online now, and count toward this month's notes.")
        case .notesOnPro where onPro:
            String(localized: "Airlock kept this call's transcript and gave it a title.")
        case .notesOnPro:
            String(localized: "Airlock kept this call's transcript and gave it a title. Pro writes the notes and to-dos online, with the best model we've tested, on any Mac.")
        case .turnOnAppleIntelligence:
            String(localized: "Airlock writes call notes with Apple Intelligence, and it's switched off. The transcript of this call is ready.")
        case .cantWriteNotes where offers.seePro:
            String(localized: "Apple Intelligence isn't available on this Mac, for example because of its region or language. Pro writes notes online, on any Mac. The transcript is ready.")
        case .cantWriteNotes:
            String(localized: "Apple Intelligence isn't available on this Mac, for example because of its region or language. The transcript is ready.")
        }
    }

    @ViewBuilder
    private var buttons: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                switch empty {
                case .turnOnAppleIntelligence:
                    CallNotesOfferButton("Open System Settings", tone: .light) {
                        if let url = AppleIntelligenceSetup.Button.openSystemSettings.url {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    CallNotesOfferButton("Read the transcript") { library.tab = .transcript }
                case .cantWriteNotes, .notesOnPro:
                    if offers.seePro, let offering = library.offering {
                        CallNotesOfferButton("See what Pro writes") { offering.showComparison() }
                        CallNotesOfferButton("See Pro", tone: .pro) { offering.showPlans() }
                    } else {
                        CallNotesOfferButton("Read the transcript") { library.tab = .transcript }
                    }
                }
            }
            // A plan that writes notes online can have this call's now.
            if offers.redo == .rewritesOnline {
                CallNotesRedoButton(call: call, offers: offers, title: String(localized: "Write the notes online"))
            }
            if empty == .notesOnPro, !onPro {
                CallNotesFreeTry(call: call, offered: offers.freeTry)
            }
        }
    }
}

/// "Try Pro notes on this call, free", under the "Notes and to-dos are on
/// Pro" card while this Mac has never had its one free try (`FreeNotesTry`),
/// with what it sends said under it; then what came of it, which stays
/// after the offer has gone ("This Mac has already used its free try…").
private struct CallNotesFreeTry: View {
    @Environment(CallNotesLibrary.self) private var library
    let call: CallNotesLibrary.Call
    let offered: Bool

    var body: some View {
        let busy = library.redoing == call.id
        VStack(spacing: 8) {
            if offered || busy {
                Button {
                    library.tryFree(call)
                } label: {
                    HStack(spacing: 7) {
                        if busy {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        Text(busy ? String(localized: "Writing the notes…")
                                  : String(localized: "Try Pro notes on this call, free"))
                            .font(Theme.chrome(12.5, .semibold))
                    }
                    .foregroundStyle(PlanTag.pro)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(PlanTag.pro.opacity(0.1)))
                    .overlay(Capsule().strokeBorder(PlanTag.pro.opacity(0.45), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.airlock)
                .clickable()
                .disabled(library.redoing != nil)
                Text("You can do this once, on one call. Its transcript is sent to be written online and isn't kept.")
                    .font(Theme.chrome(11))
                    .foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }
            if let redone = library.redone, redone.call == call.id {
                Text(redone.said)
                    .font(Theme.chrome(11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }
        }
        .padding(.top, 6)
    }
}

/// A button on the notes window's notices and cards: an outline, a light
/// fill for the one thing to do, or Pro's gold.
struct CallNotesOfferButton: View {
    enum Tone { case outline, light, pro }

    let title: LocalizedStringKey
    let tone: Tone
    let action: () -> Void

    @State private var hovered = false

    init(_ title: LocalizedStringKey, tone: Tone = .outline, action: @escaping () -> Void) {
        self.title = title
        self.tone = tone
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.chrome(12.5, .medium))
                .foregroundStyle(ink)
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(Capsule().fill(fill))
                .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovered = $0 }
    }

    private var ink: Color {
        switch tone {
        case .outline: CallsLook.quietText
        case .light: Color.black.opacity(0.85)
        case .pro: PlanTag.onPro
        }
    }

    private var fill: Color {
        switch tone {
        case .outline: Color.white.opacity(hovered ? 0.08 : 0.03)
        case .light: Color.white.opacity(hovered ? 1 : 0.92)
        case .pro: PlanTag.pro.opacity(hovered ? 1 : 0.9)
        }
    }

    private var stroke: Color {
        switch tone {
        case .outline: Color.white.opacity(0.14)
        case .light, .pro: .clear
        }
    }
}

/// A stretch of the call the model wrote no notes for, said plainly in
/// Airlock's grey. Tappable like any line with a time, since what is
/// missing is right there in the transcript.
private struct CallNotesUnwritten: View {
    let stretch: MeetingNotes.Stretch
    /// When the call began, to say the stretch in times of day; nil says
    /// it as the page does.
    var start: Date?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "text.badge.xmark")
                .font(Theme.chrome(11))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(MeetingNotesShown.unwritten(stretch, clock: start.map { start in { CallsCard.time($0, into: start) } }
                                                ?? MeetingFiles.clock))
                .font(Theme.chrome(12.5).italic())
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One list line of the notes: its marker (a dot in the card's colour, an
/// empty circle for a to-do, a yellow bar for the person's own line, a green
/// seal for a topic's point that was agreed), the words, who it is for, and
/// when it was said ("20:58"). Under the words, in grey, what an open
/// question came up in or who else a to-do is for.
private struct CallNotesItem: View {
    let text: String
    let checked: Bool?
    let owner: String?
    let said: String?
    let look: CallNotesCardLook
    let yours: Bool
    let people: [CallPeople.Person]
    var detail: String?
    var decided = false
    /// Ticks or unticks the to-do, when it can be.
    var tick: (() -> Void)? = nil

    /// Half the cap height of 13.5pt text: how far above the baseline a
    /// marker's middle sits, so it lines up with the first line.
    private nonisolated static let capMiddle: CGFloat = 4.8

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            marker
                // A to-do ticked settles, the one "done" a person does by
                // hand many times a day (motion item 10).
                .confirmSettle(when: checked == true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.inline(text))
                    .font(Theme.chrome(13.5))
                    .foregroundStyle(yours ? Theme.textPrimary : CallsLook.noteText)
                    .strikethrough(checked == true, color: Theme.textTertiary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(Self.inline(detail))
                        .font(Theme.chrome(12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let owner {
                HStack(spacing: 5) {
                    CallPersonAvatar(name: owner, seat: CallPeople.seat(of: owner, in: people), size: 16)
                    Text(MeetingRecord.shownLabel(owner))
                        .font(Theme.chrome(11.5, .semibold))
                        .foregroundStyle(CallsLook.quietText)
                        .lineLimit(1)
                }
                .fixedSize()
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            if let said {
                CallNotesTimeChip(time: said)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var marker: some View {
        if yours {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(CallsLook.yours)
                .frame(width: 3, height: 16)
                .padding(.leading, 3)
                .padding(.trailing, 2)
                .alignmentGuide(.firstTextBaseline) { $0.height / 2 + Self.capMiddle }
                .accessibilityHidden(true)
        } else if decided {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(CallsLook.decisions)
                .frame(width: 14, height: 14)
                .alignmentGuide(.firstTextBaseline) { $0.height / 2 + Self.capMiddle }
                .accessibilityLabel("Decided")
        } else {
            switch checked {
            case nil:
                Circle()
                    .fill(look.tint)
                    .frame(width: 6, height: 6)
                    .padding(.horizontal, 4)
                    .alignmentGuide(.firstTextBaseline) { $0.height / 2 + Self.capMiddle }
                    .accessibilityHidden(true)
            case false?:
                box(Circle()
                    .strokeBorder(CallsLook.openBox, lineWidth: 1.5)
                    .frame(width: 15, height: 15), done: false)
            case true?:
                box(Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.done)
                    .frame(width: 15, height: 15), done: true)
            }
        }
    }

    /// A to-do's circle: a click ticks it, ahead of the line's own click
    /// that opens the transcript.
    @ViewBuilder private func box(_ mark: some View, done: Bool) -> some View {
        let shown = mark
            .contentShape(Rectangle().inset(by: -4))
            .alignmentGuide(.firstTextBaseline) { $0.height / 2 + Self.capMiddle }
        if let tick {
            shown
                .highPriorityGesture(TapGesture().onEnded { tick() })
                .clickable()
                .help(done ? "Mark as not done" : "Mark as done")
                .accessibilityLabel(done ? "Done" : "To-do")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: done ? "Mark as not done" : "Mark as done", tick)
        } else {
            shown.accessibilityLabel(done ? "Done" : "To-do")
        }
    }

    /// Bold and italics inside a line; the words as written when that fails.
    static func inline(_ text: String) -> AttributedString {
        // Notes are written by a model from what was said: only web and mail
        // links stay clickable.
        (try? AttributedString(markdown: text, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { LinkPolicy.strippingDisallowedLinks($0) } ?? AttributedString(text)
    }
}

/// A line of the notes the person can change: a pencil and a bin show
/// beside it under the pointer; the pencil turns it into a field with its
/// words. Enter keeps them, Esc leaves it as it was, nothing takes it off.
/// Without a call, while the notes are being written, or on "Check these
/// words" (its own buttons change a word there), it is the line.
private struct CallNotesEditableLine<Content: View>: View {
    let call: CallNotesLibrary.Call?
    let line: MeetingPage.Placed
    let look: CallNotesCardLook
    @ViewBuilder var content: Content
    @Environment(CallNotesLibrary.self) private var library: CallNotesLibrary?
    @State private var hovered = false
    /// A line takes keyboard focus on its own (review A11Y-11): Tab walks
    /// the lines, the pencil and the bin show on the one with focus as they
    /// do under the pointer, Return edits it and Delete takes it off (⌘Z
    /// puts it back). The two buttons were there at opacity 0 before, so
    /// somebody Tabbing landed on things they could not see.
    @FocusState private var focused: Bool

    private var showsTools: Bool { hovered || focused }

    var body: some View {
        if look.kind != .words, let library, let call, let lines = line.lines,
           let words = MeetingPageEdit.editable(line.block), library.canEdit(call) {
            if library.editing == .line(call: call.id, lines: lines) {
                CallNotesLineField(initial: words, prompt: String(localized: "Write the line, or leave it empty to take it off"),
                                   summary: look.kind == .summary) { text in
                    if let text { library.replace(call, lines: lines, with: text) } else { library.editing = nil }
                }
                .padding(.vertical, 4)
            } else {
                HStack(alignment: .top, spacing: 4) {
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 2) {
                        CallNotesLineTool(symbol: "pencil", help: String(localized: "Edit this line")) {
                            library.editing = .line(call: call.id, lines: lines)
                        }
                        CallNotesLineTool(symbol: "trash", help: String(localized: "Delete this line")) {
                            library.delete(call, lines: lines)
                        }
                    }
                    .padding(.top, look.kind == .summary ? 0 : 4)
                    .opacity(showsTools ? 1 : 0)
                    .accessibilityHidden(!showsTools)
                }
                .onHover { inside in
                    withAnimation(MotionEffect.pointer) { hovered = inside }
                }
                .focusable()
                .focused($focused)
                .keyboardFocusRing(focused, cornerRadius: 7, inset: 3)
                .onKeyPress(.return) {
                    library.editing = .line(call: call.id, lines: lines)
                    return .handled
                }
                .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                    library.delete(call, lines: lines)
                    return .handled
                }
                .accessibilityAction(named: "Edit this line") {
                    library.editing = .line(call: call.id, lines: lines)
                }
                .accessibilityAction(named: "Delete this line") { library.delete(call, lines: lines) }
            }
        } else {
            content
        }
    }
}

/// A small icon button beside a line of notes.
private struct CallNotesLineTool: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovered ? Theme.textPrimary : Theme.textTertiary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(hovered ? 0.08 : 0)))
                .hitArea(drawn: CGSize(width: 22, height: 22))
        }
        .buttonStyle(.plain)
        // The line is the Tab stop, with Return and Delete (see
        // `CallNotesEditableLine`); two more stops a line would triple Tab.
        .focusable(false)
        .onHover { hovered = $0 }
        .clickable()
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The field a line of notes is written in. `done` is given the words on
/// Enter or when the field is left, nil on Esc.
private struct CallNotesLineField: View {
    let initial: String
    let prompt: String
    var summary = false
    let done: (String?) -> Void
    @State private var text = ""
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField(prompt, text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(Theme.chrome(summary ? 14 : 13.5))
            .foregroundStyle(Theme.textPrimary)
            .lineSpacing(3)
            .focused($focused)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(CallsLook.yours.opacity(0.55), lineWidth: 1))
            .onSubmit { finish(text) }
            .onExitCommand { finish(nil) }
            .onChange(of: focused) { _, now in
                if !now { finish(text) }
            }
            .onAppear {
                text = initial
                focused = true
            }
    }

    private func finish(_ words: String?) {
        guard !finished else { return }
        finished = true
        done(words)
    }
}

/// "Add a line" at the end of a card, or "Add a to-do" on the to-dos:
/// the person's own line, with no time to jump to, marked as theirs.
private struct CallNotesAddLine: View {
    let call: CallNotesLibrary.Call
    let at: Int
    let todo: Bool
    @Environment(CallNotesLibrary.self) private var library: CallNotesLibrary?
    @State private var hovered = false

    var body: some View {
        if let library, library.canEdit(call) {
            if library.editing == .adding(call: call.id, at: at) {
                CallNotesLineField(initial: "", prompt: todo ? String(localized: "A to-do of your own")
                                                             : String(localized: "A line of your own")) { text in
                    if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        library.add(call, at: at, text: text, todo: todo)
                    } else {
                        library.editing = nil
                    }
                }
                .padding(.vertical, 6)
            } else {
                Button {
                    library.editing = .adding(call: call.id, at: at)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(todo ? "Add a to-do" : "Add a line")
                            .font(Theme.chrome(12.5, .medium))
                    }
                    .foregroundStyle(hovered ? Theme.textPrimary : Theme.textTertiary)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .clickable()
            }
        }
    }
}

/// When a line of notes was said, in Airlock's purple: "20:58".
private struct CallNotesTimeChip: View {
    let time: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "text.quote")
                .font(.system(size: 9, weight: .semibold))
                .accessibilityHidden(true)
            Text(time)
                .font(Theme.chrome(11, .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(CallsLook.saidText)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(Capsule().fill(Theme.assistant.opacity(0.13)))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Said at \(time)")
    }
}

/// A line of notes that says when it was said, made tappable: the pointer
/// becomes a hand, the line lights faintly under it, and a click (or the
/// accessibility action) opens the transcript at that moment.
private struct CallNotesJump<Label: View>: View {
    let call: CallNotesLibrary.Call
    let at: TimeInterval
    @ViewBuilder var label: Label
    @Environment(CallNotesLibrary.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: jump) {
            // Not selectable: a click here means "go there".
            label.textSelection(.disabled)
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(hovered ? 0.05 : 0))
                .padding(.horizontal, -8)
                .allowsHitTesting(false)
        }
        .onHover { inside in
            withAnimation(MotionEffect.pointer) { hovered = inside }
        }
        .clickable()
        .help("Show where this was said")
        .accessibilityHint("Shows where this was said, in the transcript")
        .accessibilityAction(named: "Show in transcript", jump)
    }

    private func jump() {
        library.showSaid(at: at, in: call, reduceMotion: reduceMotion)
    }
}

/// Each turn as the person's round letter in their colour, their name and
/// when, then what they said; the person's typed notes on paper yellow and
/// the pauses as a line across. A turn a mark reaches says "Marked"; the
/// turn a tapped line points to is lit in blue. While the call goes on, the
/// words being said follow in grey until they are a line.
private struct CallTranscript: View {
    let call: CallNotesLibrary.Call
    /// Being written down now: "just now" on the newest line, the words
    /// being said, and "Listening…" under them.
    let live: Bool
    @Environment(CallNotesLibrary.self) private var library

    var body: some View {
        let entries = MeetingTimeline.shown(of: call.record)
        let people = CallPeople.people(of: call.record)
        let hearing = live ? CallLive.speaking(library.live?.call.hearing ?? [:], paused: library.isPaused,
                                                  in: call.record) : []
        if entries.isEmpty, hearing.isEmpty {
            CallNotesEmpty(title: "Nothing written down",
                           detail: call.record.endedAt == nil
                               ? "Words appear here as they are said."
                               : "No words were heard on this call.")
        } else {
            // Lazy: a long call has hundreds of turns, each name a button with
            // its own pop-up, and making them all at once held the window for
            // a second on every tab or call change.
            let newest = live ? entries.lastIndex(where: \.isSpeech) : nil
            let carried = hearing.first { CallLive.continues($0, after: entries, startedAt: call.record.startedAt) }
            let others = hearing.filter { $0 != carried }
            let headed = CallLive.headed(entries, hearing: others, in: call.record)
            // Asked once for the whole call: it reads every line, so asked
            // for each turn as it scrolled in, a long call stuttered.
            let ended = CallNotesLibrary.canName(call.record)
            let liveNaming = live ? library.live : nil
            let nameable: (Int) -> Bool = { voice in ended || (liveNaming?.canName(voice) ?? false) }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    row(entry, index: index, people: people, newest: index == newest,
                        headed: headed.entries[index], nameable: nameable,
                        carryingOn: index == entries.count - 1 ? carried?.text : nil)
                        .id(index)
                }
                ForEach(Array(others.enumerated()), id: \.element.speaker) { index, heard in
                    hearingRow(heard, people: people, headed: headed.hearing[index])
                }
                if !live, let part = call.record.locked, part.removedAt == nil,
                   let minutes = call.record.lockedMinutes, let endedAt = call.record.endedAt {
                    CallTranscriptWaiting(minutes: minutes,
                                          from: call.record.startedAt.addingTimeInterval(part.from),
                                          to: endedAt, until: part.keptUntil,
                                          problem: library.lockedProblem(of: call),
                                          opening: library.openingLocked,
                                          tryAgain: { library.openLocked() },
                                          showPlans: library.offering?.showPlans)
                }
                if live {
                    CallLiveListening(paused: library.isPaused, size: 12.5)
                        .padding(.leading, 35)
                        .padding(.top, 10)
                }
            }
        }
    }

    /// Someone saying something that is not a line yet: as a turn, without
    /// the time, the words in grey as they come. Only the words when the
    /// line above is theirs.
    @ViewBuilder
    private func hearingRow(_ hearing: CallLive.Hearing, people: [CallPeople.Person], headed: Bool) -> some View {
        let name = call.record.label(for: hearing.speaker)
        let seat = CallPeople.seat(of: name, in: people)
        if headed {
            hearingTurn(hearing, name: name, seat: seat)
        } else {
            Text(hearing.text)
                .font(Theme.chrome(14))
                .foregroundStyle(LiveLook.hearing)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Self.underName)
                .padding(.bottom, 9)
                .accessibilityLabel("\(name): \(hearing.text)")
        }
    }

    /// Where the words under a name start: past the face (24) and its gap.
    private static let underName: CGFloat = 35

    private func hearingTurn(_ hearing: CallLive.Hearing, name: String, seat: CallPeople.Seat) -> some View {
        HStack(alignment: .top, spacing: 11) {
            CallPersonAvatar(name: name, seat: seat, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(MeetingRecord.shownLabel(name))
                    .font(Theme.chrome(12.5, .semibold))
                    .foregroundStyle(CallsLook.colour(for: seat))
                    .lineLimit(1)
                Text(hearing.text)
                    .font(Theme.chrome(14))
                    .foregroundStyle(LiveLook.hearing)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    /// `headed`: with the face, name and time; only the words when the line
    /// above is the same person's (`CallLive.headed`). `nameable`: a tap on
    /// the name says who it is (`CallNotesLibrary.canName`). `carryingOn`:
    /// what the same person is saying now, at the end of their turn.
    @ViewBuilder
    private func row(_ entry: MeetingTimeline.Entry, index: Int, people: [CallPeople.Person],
                     newest: Bool, headed: Bool, nameable: (Int) -> Bool, carryingOn: String? = nil) -> some View {
        switch entry {
        case .speech(let turn, let marked) where !headed:
            VStack(alignment: .leading, spacing: 4) {
                if marked { CallTranscriptMarked() }
                (Text(turn.text) + Text(carryingOn.map { " " + $0 } ?? "").foregroundStyle(LiveLook.hearing))
                    .font(Theme.chrome(14))
                    .foregroundStyle(CallsLook.spokenText)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Self.underName)
            .padding(.horizontal, 10)
            .padding(.bottom, 9)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.running.opacity(isLit(index) ? 0.1 : 0))
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, -10)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(MeetingRecord.shownLabel(call.record.label(for: turn))): \(turn.text)")
            .accessibilityValue(marked ? "Marked" : "")
        case .speech(let turn, let marked):
            let name = call.record.label(for: turn)
            let seat = CallPeople.seat(of: name, in: people)
            HStack(alignment: .top, spacing: 11) {
                CallPersonAvatar(name: name, seat: seat, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let voice = call.record.voice(of: turn), nameable(voice) {
                            CallTranscriptName(call: call, voice: voice, entry: index, name: name, seat: seat)
                        } else {
                            Text(MeetingRecord.shownLabel(name))
                                .font(Theme.chrome(12.5, .semibold))
                                .foregroundStyle(CallsLook.colour(for: seat))
                                .lineLimit(1)
                        }
                        if newest {
                            // "· just now" goes by itself once the line is a
                            // few seconds old, with no new line to redraw it.
                            TimelineView(.periodic(from: .now, by: 5)) { context in
                                time(turn, justNow: CallLive.isJustSaid(turn, in: call.record, now: context.date))
                            }
                        } else {
                            time(turn, justNow: false)
                        }
                        if marked { CallTranscriptMarked() }
                    }
                    (Text(turn.text) + Text(carryingOn.map { " " + $0 } ?? "").foregroundStyle(LiveLook.hearing))
                        .font(Theme.chrome(14))
                        .foregroundStyle(CallsLook.spokenText)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.running.opacity(isLit(index) ? 0.1 : 0))
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, -10)
            .accessibilityElement(children: .combine)
            .accessibilityValue(marked ? "Marked" : "")
        case .jot(let jot):
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "pencil")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CallsLook.yours)
                    .accessibilityHidden(true)
                Text("Your note")
                    .font(Theme.chrome(12, .semibold))
                    .foregroundStyle(CallsLook.yours)
                Text(clock(jot.at))
                    .font(Theme.chrome(11, .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
                Text(jot.text)
                    .font(Theme.chrome(13))
                    .foregroundStyle(Theme.textPrimary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(shape.fill(CallsLook.yours.opacity(0.07)))
            .overlay(shape.strokeBorder(CallsLook.yours.opacity(0.16), lineWidth: 1))
            .padding(.leading, 35)
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        case .pause(let pause):
            divider("pause.fill", MeetingTimeline.pauseLabel(pause, clock: clock))
        case .language(let listening):
            // Quiet, like a pause: the lines below it say the rest.
            divider("globe", MeetingTimeline.languageLabel(listening, clock: clock))
        }
    }

    /// When a moment of the call was, as the clock said it: "20:58".
    private func clock(_ seconds: TimeInterval) -> String {
        CallsCard.time(seconds, into: call.record.startedAt)
    }

    /// "20:58", and "20:58 · just now" on a line just said.
    private func time(_ turn: MeetingSegment, justNow: Bool) -> some View {
        Text(justNow ? String(localized: "\(clock(turn.start)) · just now") : clock(turn.start))
            .font(Theme.chrome(11, .medium))
            .monospacedDigit()
            .foregroundStyle(Theme.textTertiary)
    }

    /// A pause or a change of language: a word between two hairlines.
    private func divider(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
                Text(text)
                    .font(Theme.chrome(11.5, .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Theme.textTertiary)
            .fixedSize()
            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func isLit(_ index: Int) -> Bool {
        guard let spotlight = library.spotlight else { return false }
        return spotlight.lit && spotlight.call == call.id && spotlight.entry == index
    }
}

/// At the end of a Free call's transcript, where the part heard past its
/// limit would be: how long it is, until when it is kept, and Pro.
private struct CallTranscriptWaiting: View {
    let minutes: Int
    let from: Date
    let to: Date
    let until: Date
    /// Why a paid plan hasn't opened them (`LockedCallWords.problem`): said
    /// in place of "Pro opens them", with its own button.
    var problem: (line: String, button: LockedCallWords.ProblemButton?)?
    var opening = false
    var tryAgain: @MainActor () -> Void = {}
    let showPlans: (@MainActor () -> Void)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "lock.fill")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(PlanTag.pro)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(LockedCallWords.waitingTitle(minutes: minutes))
                        .font(Theme.chrome(13.5, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    if problem == nil { PlanTag(.pro) }
                }
                Text(problem?.line ?? LockedCallWords.waitingDetail(from: from, to: to, until: until))
                    .font(Theme.chrome(12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let problem {
                switch problem.button {
                case .tryAgain:
                    if opening {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(action: tryAgain) {
                            Text("Try again")
                                .font(Theme.chrome(12.5, .semibold))
                                .foregroundStyle(PlanTag.pro)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .clickable()
                        .help("Asks Airlock's server to open them now")
                    }
                case .plans:
                    if let showPlans {
                        Button(action: showPlans) {
                            Text("See plans")
                                .font(Theme.chrome(12.5, .semibold))
                                .foregroundStyle(PlanTag.pro)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .clickable()
                        .help("Opens Airlock's plans")
                    }
                case nil:
                    EmptyView()
                }
            } else if let showPlans {
                Button(action: showPlans) {
                    HStack(spacing: 3) {
                        Text("See Pro")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .font(Theme.chrome(12.5, .semibold))
                    .foregroundStyle(PlanTag.pro)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .clickable()
                .help("Opens Airlock's plans")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(shape.fill(PlanTag.pro.opacity(0.06)))
        .overlay(shape.strokeBorder(PlanTag.pro.opacity(0.28), lineWidth: 1))
        .padding(.top, 14)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }
}

/// "Marked", beside the time of a turn a mark reaches, in Airlock's purple.
/// The window beside the call has it too.
struct CallTranscriptMarked: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 8, weight: .semibold))
            Text("Marked")
                .font(Theme.chrome(10.5, .semibold))
        }
        .foregroundStyle(CallsLook.saidText)
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(Capsule().fill(Theme.assistant.opacity(0.13)))
        .fixedSize()
        .accessibilityHidden(true)
    }
}

private struct CallNotesEmpty: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    /// The character above the words, asleep: only for the window with no
    /// call in it at all. Over a call's notes still being written, the call
    /// is what is shown, and nothing there is empty for good.
    var bloub = false

    var body: some View {
        VStack(spacing: 6) {
            if bloub {
                // In the resting grey: nothing is happening here, and nothing
                // is wrong. Hidden from VoiceOver and still under Reduce
                // Motion by `BloubView` itself.
                BloubView(expression: .sleepy, motion: .breathing, tint: BloubTint.resting.color)
                    .frame(width: 34, height: 34)
            }
            Text(title)
                .font(Theme.chrome(14, .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(Theme.chrome(12))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 24)
    }
}
