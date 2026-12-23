import AppKit
import CryptoKit
import ImageIO
import Observation
import AirlockCore

/// Watches the pasteboard and owns the history.
///
/// Polling, not observing: macOS posts no notification when the pasteboard
/// changes. `changeCount` incrementing is the only signal there is, which is why
/// every clipboard manager on the platform runs a timer.
///
/// The model does the I/O — timer, `NSPasteboard`, files. What the list *is*
/// stays in `ClipboardHistory`, which is pure and tested.
@MainActor
@Observable
final class ClipboardWidgetModel {
    private(set) var history = ClipboardHistory()

    /// Seeded history, for tests.
    ///
    /// The selection rules — nothing highlighted until you pick, arrows entering
    /// from either end, a query clearing the highlight — are the part of this
    /// model worth asserting about, and they are meaningless against an empty
    /// list. Everything else here reaches the pasteboard or the disk, so this is
    /// the one seam that buys coverage rather than ceremony.
    ///
    /// The pasteboard and the app in front are seams too: a test writes to a
    /// pasteboard of its own, never the one the person is using.
    init(history: ClipboardHistory = ClipboardHistory(), pasteboard: NSPasteboard = .general,
         frontmostApp: @escaping @MainActor () -> NSRunningApplication? = {
             NSWorkspace.shared.frontmostApplication
         }) {
        self.history = history
        self.pasteboard = pasteboard
        self.frontmostApp = frontmostApp
        lastChangeCount = pasteboard.changeCount
    }

    /// A model for the state gallery: made-up items and settings, and nothing
    /// that reaches the Mac.
    ///
    /// Every setting is written to its BACKING storage, because assigning the
    /// property from an `@Observable` init still runs its `didSet` — and those
    /// write preferences, start the pasteboard timer, register the hotkey, and
    /// for auto-paste put up the Accessibility prompt. The user's own ignored
    /// apps are left out of the picture, and so is the real Accessibility
    /// answer: `pasteTrusted` stands in for it. Nothing calls `start()`, so the
    /// history on disk is never read.
    init(previewing history: ClipboardHistory, filter: ClipboardFilter = .all, query: String = "",
         isEnabled: Bool = true, pastesAutomatically: Bool = false, pasteTrusted: Bool = true,
         lastSkip: ClipboardSkipReason? = nil, keptNotice: ClipboardNotice? = nil,
         hotkeyError: String? = nil,
         missingPictures: Set<String> = [], missingFiles: Set<String> = [],
         pictureGoneNotice: Bool = false, pause: ClipboardPause? = nil,
         forgetting: ClipboardForgetting = .default) {
        self.history = history
        pasteboard = .general
        frontmostApp = { nil }
        lastChangeCount = 0
        self.filter = filter
        self.query = query
        self.lastSkip = lastSkip
        notice = ClipboardNotice(lastSkip) ?? keptNotice
        self.hotkeyError = hotkeyError
        _isEnabled = isEnabled
        _pastesAutomatically = pastesAutomatically
        _capacity = ClipboardHistory.defaultCapacity
        _hotkeyEnabled = true
        _hotkey = .commandShiftC
        _ignoresPasswordManagerTypes = true
        _pause = pause
        _forgetting = forgetting
        extraIgnoredApps = []
        previewPasteTrusted = pasteTrusted
        previewMissingPictures = missingPictures
        previewMissingFiles = missingFiles
        if pictureGoneNotice {
            itemGone = history.items.first {
                $0.imageFile.map(missingPictures.contains) == true
                    || $0.filePath.map(missingFiles.contains) == true
            }?.id
        }
    }

    /// Set only by the gallery's init. Its presence is also what keeps the
    /// key monitor and the image store out of a preview.
    @ObservationIgnored private var previewPasteTrusted: Bool?
    private var isPreview: Bool { previewPasteTrusted != nil }

    /// Whether ⌘V can be posted — what the auto-paste warning is drawn from.
    var pasteIsTrusted: Bool { previewPasteTrusted ?? PasteService.isTrusted }
    /// Search text. Not persisted — a query is about the next few seconds.
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            // Cleared, not moved to the top hit. A highlight the user did not
            // ask for is one Return can act on by surprise, and the rows under
            // it change with every keystroke.
            selection = nil
            scrollTarget = nil
        }
    }
    /// The highlighted row, or nil for "the user has not chosen one".
    ///
    /// **Nil is the opening state, deliberately.** This used to preselect the
    /// first row whenever the panel opened, which put a highlight on whatever
    /// happened to be pinned first and made Return act on it — a paste nobody
    /// aimed. A selection now only exists once the pointer is over a row or the
    /// arrow keys have moved to one.
    ///
    /// Model state rather than view state because the key monitor below needs
    /// it, and a monitor closure capturing SwiftUI @State captures a snapshot
    /// that goes stale on the first keystroke.
    var selection: UUID?
    /// Only ever set by the keyboard, so moving the mouse cannot move the list.
    private(set) var scrollTarget: UUID?
    /// Briefly set on the row a shortcut fired, so pressing ⌘4 shows you which
    /// row ⌘4 was before the panel goes.
    private(set) var flashing: UUID?
    /// Why the last change was not kept. Shown in Settings so "it didn't record
    /// my copy" has an answer.
    private(set) var lastSkip: ClipboardSkipReason? {
        didSet {
            // A skip worth a card replaces whatever card was waiting. A copy
            // that WAS kept clears the reason here, never the card: that is
            // the point of `notice` (review WID-14).
            if let raised = ClipboardNotice(lastSkip) { notice = raised }
        }
    }

    /// What the clipboard tab says about a copy (`ClipboardNotice`): too
    /// large to keep, a picture that couldn't be saved, files left out of a
    /// big copy, older pictures let go. The other skip reasons are either
    /// private by design (a password manager's copy is SUPPOSED to vanish) or
    /// not worth a card, and Settings still names every one of them.
    ///
    /// **Kept until it has been seen**, not until the next copy (review
    /// WID-14). It used to be cleared by the next copy, and copies happen
    /// with the tab closed: copy a long log, copy one more word, and there
    /// was no trace that the log was never kept. It goes when its Close is
    /// pressed, when the tab that showed it closes (`tabClosed`), or when a
    /// newer notice takes its place.
    private(set) var notice: ClipboardNotice?

    /// The notice's sentence, for the card above the list.
    var skipNotice: String? { notice?.sentence }

    func dismissSkipNotice() { notice = nil }

    /// The clipboard tab, which showed any waiting notice, has closed.
    func tabClosed() { notice = nil }

    // MARK: Rows whose picture or file is gone

    /// The row picked when its picture or file had gone. Nil once the row is
    /// removed, the card is closed, or something else is picked.
    private(set) var itemGone: UUID?

    /// What the card says when a row's picture or file has gone. The
    /// clipboard is left as it was: emptying it and then having nothing to
    /// put there is the bug this replaced.
    static let pictureGoneSentence = String(localized: "That picture is no longer saved, so the clipboard wasn't changed.")
    /// A copied file that was deleted, moved or is on a disk that isn't
    /// plugged in (review WID-20). Picking it used to close the notch and
    /// put a dead reference on the clipboard.
    static let fileGoneSentence = String(localized: "That file is no longer there, so the clipboard wasn't changed.")
    static let pictureGoneButton = String(localized: "Remove it")
    /// The row's own words in place of the picture's.
    static let missingPictureRowText = String(localized: "Picture no longer saved")
    /// The row's own words for a file that has gone, with its name, since a
    /// row that only said "gone" would not say which.
    static func missingFileRowText(_ name: String) -> String {
        String(localized: "\(name) is no longer there")
    }

    /// The card's sentence for the row picked, by what it was.
    var itemGoneSentence: String? {
        guard let id = itemGone else { return nil }
        return history.item(id: id)?.isFile == true ? Self.fileGoneSentence : Self.pictureGoneSentence
    }

    /// The gallery's stand-in for the image folder. Nil outside a preview.
    @ObservationIgnored private var previewMissingPictures: Set<String>?
    /// The gallery's stand-in for the disk, for copied files.
    @ObservationIgnored private var previewMissingFiles: Set<String>?

    /// Whether this row is a picture whose saved file is no longer there.
    func pictureIsMissing(_ item: ClipboardItem) -> Bool {
        guard let file = item.imageFile else { return false }
        if let previewMissingPictures { return previewMissingPictures.contains(file) }
        return !FileManager.default.fileExists(atPath: store.imageURL(for: file).path)
    }

    /// Whether this row is a copied file that is no longer where it was.
    /// Asked off the main thread: the path may be on a network disk, and a
    /// slow one must not stall the list.
    func fileIsMissing(_ item: ClipboardItem) async -> Bool {
        guard let path = item.filePath else { return false }
        if let previewMissingFiles { return previewMissingFiles.contains(path) }
        return await BlockingWork.run { !FileManager.default.fileExists(atPath: path) }
    }

    /// The gallery's answer, at once, so its picture never catches the row
    /// before the check above has run. False outside a preview.
    func previewFileIsMissing(_ item: ClipboardItem) -> Bool {
        guard let path = item.filePath, let previewMissingFiles else { return false }
        return previewMissingFiles.contains(path)
    }

    func removeGoneItem() {
        guard let id = itemGone else { return }
        itemGone = nil
        if let item = history.item(id: id) { delete(item) }
    }
    private(set) var hotkeyError: String?

    /// Named so the add-on list (`AddOnSwitches`) reads the same key this does.
    static let enabledKey = "widget.clipboard.enabled"

    var isEnabled: Bool = WidgetToggle.stored(ClipboardWidgetModel.enabledKey, default: true) {
        didSet {
            guard isEnabled != oldValue else { return }
            toggle.value = isEnabled
            // Start from the pasteboard as it is now. The count was last read
            // before history went off, so the first look after it came back on
            // found a change and kept whatever had been copied in between —
            // the one thing Settings says does not happen with history off.
            if isEnabled {
                lastChangeCount = pasteboard.changeCount
                settlePause(now: Date())
            }
            isEnabled ? startPolling() : stopPolling()
            // The hotkey's only job is to open the panel on the clipboard tab,
            // and a switched-off widget has no such tab — the key still fired
            // and landed on Home, with nothing on screen to say why. Note that
            // `hotkeyEnabled` is deliberately not written here: the preference
            // is the user's stated choice and has to come back intact when the
            // widget does. Registration is a function of both flags instead.
            applyHotkey()
        }
    }

    /// The person's own setting, the same on every plan.
    var capacity: Int = Defaults.int("clipboard.capacity", default: ClipboardHistory.defaultCapacity) {
        didSet {
            guard capacity != oldValue else { return }
            Defaults.set(capacity, "clipboard.capacity")
            fit()
            prune()
            save()
        }
    }

    // MARK: - Pause and forget (release F, row F3)

    /// History paused for a while: nothing new is kept until it ends or the
    /// person resumes. Copying still works in every app. Written down
    /// (`ClipboardPause.key`) so a restart keeps it until its end.
    private(set) var pause: ClipboardPause? = ClipboardWidgetModel.savedPause(now: Date())

    var isPaused: Bool { pause != nil }

    /// "Paused until 14:30", "Paused until tomorrow" or "Paused".
    var pauseSentence: String? { pause?.sentence(now: Date()) }

    /// Starts a pause. Whatever is on the clipboard now was copied before it
    /// and is already kept (or skipped); nothing after it is looked at.
    func pauseHistory(_ length: ClipboardPause.Length, now: Date = Date()) {
        pause = .start(length, now: now)
        writePause()
    }

    /// Ends the pause by hand. History starts again from the next copy:
    /// what was copied during the pause stays out.
    func resumeHistory() {
        lastChangeCount = pasteboard.changeCount
        pause = nil
        writePause()
    }

    /// Ends a pause whose time has come, quietly. Whatever is on the
    /// clipboard then was copied during it, so it is claimed and never kept.
    private func settlePause(now: Date) {
        guard let pause, pause.hasEnded(at: now) else { return }
        lastChangeCount = pasteboard.changeCount
        self.pause = nil
        writePause()
    }

    private func writePause() {
        guard !isPreview else { return }
        if let pause, let data = try? JSONEncoder().encode(pause) {
            UserDefaults.standard.set(data, forKey: ClipboardPause.key)
        } else {
            UserDefaults.standard.removeObject(forKey: ClipboardPause.key)
        }
    }

    /// The pause the last run left, if it is still on. Only read here: one
    /// that ended while Airlock was not running is wiped by `start()`.
    private static func savedPause(now: Date) -> ClipboardPause? {
        let saved = UserDefaults.standard.data(forKey: ClipboardPause.key)
            .flatMap { try? JSONDecoder().decode(ClipboardPause.self, from: $0) }
        return ClipboardPause.resume(saved, now: now)
    }

    /// "Forget copies older than" in Settings. Never by default.
    var forgetting: ClipboardForgetting =
        ClipboardForgetting(storedDays: UserDefaults.standard.object(forKey: ClipboardForgetting.key) as? Int) {
        didSet {
            guard forgetting != oldValue else { return }
            Defaults.set(forgetting.rawValue, ClipboardForgetting.key)
            forgetOld()
        }
    }

    /// Lets go of unpinned copies older than the setting, at launch, about
    /// hourly, and when the setting changes. Deciding which is a walk over
    /// the list in memory; the pictures are deleted and the history written
    /// on `writeQueue`, never on the main thread (review WID-13).
    func forgetOld(now: Date = Date()) {
        guard !isPreview, let cutoff = forgetting.cutoff(now: now) else { return }
        let forgotten = history.forget(copiedBefore: cutoff)
        guard forgotten.count > 0 else { return }
        if let id = itemGone, history.item(id: id) == nil { itemGone = nil }
        if !forgotten.files.isEmpty {
            let store = store, files = forgotten.files
            Self.writeQueue.async { store.deleteFiles(files) }
        }
        save()
    }

    private func startForgetting() {
        forgetTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: ClipboardForgetting.checkEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.forgetOld() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        forgetTimer = timer
    }

    /// Fits the history to the setting, and brings back any copies an older
    /// version put out of sight for Free's limit (`ClipboardHistory.fit`).
    private func fit() {
        history.fit(capacity: capacity, now: Date())
    }

    /// Opt-in, because it is the only part of this that needs Accessibility.
    var pastesAutomatically: Bool = Defaults.bool("clipboard.autoPaste", default: false) {
        didSet {
            guard pastesAutomatically != oldValue else { return }
            Defaults.set(pastesAutomatically, "clipboard.autoPaste")
            if pastesAutomatically && !PasteService.isTrusted { PasteService.requestTrust() }
        }
    }

    var hotkeyEnabled: Bool = Defaults.bool("clipboard.hotkeyEnabled", default: true) {
        didSet {
            guard hotkeyEnabled != oldValue else { return }
            Defaults.set(hotkeyEnabled, "clipboard.hotkeyEnabled")
            applyHotkey()
        }
    }

    var hotkey: GlobalHotkey.Binding = Defaults.binding("clipboard.hotkey",
                                                        default: .commandShiftC) {
        didSet {
            guard hotkey != oldValue else { return }
            Defaults.setBinding(hotkey, "clipboard.hotkey")
            applyHotkey()
        }
    }

    /// Ignoring a vendor marker is the user's call; the always-ignored set in
    /// `PasteboardClassifier` is not, and is not represented here.
    var ignoresPasswordManagerTypes: Bool = Defaults.bool("clipboard.ignoreVendorTypes", default: true) {
        didSet {
            Defaults.set(ignoresPasswordManagerTypes, "clipboard.ignoreVendorTypes")
            rebuildClassifier()
        }
    }

    /// Raised when the hotkey fires, so the controller can open the panel on
    /// this tab. Set by whoever owns both.
    var onHotkey: (() -> Void)?
    /// Taking an item is an exit — you have what you came for and are heading
    /// back to whatever you were typing in. Same contract the tray and the
    /// terminal jump already use.
    var onNavigateAway: (() -> Void)?

    @ObservationIgnored private let store = ClipboardStore()
    @ObservationIgnored private let toggle = WidgetToggle(key: ClipboardWidgetModel.enabledKey, defaultValue: true)
    @ObservationIgnored private let hotkeyRegistration = GlobalHotkey()
    @ObservationIgnored private var classifier = PasteboardClassifier()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var forgetTimer: Timer?
    @ObservationIgnored private let pasteboard: NSPasteboard
    /// The pasteboard this history watches, for `AirlockCopy`.
    var board: NSPasteboard { pasteboard }
    @ObservationIgnored private let frontmostApp: @MainActor () -> NSRunningApplication?
    @ObservationIgnored private var lastChangeCount: Int
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var keyMonitor: Any?
    /// Files named for a picture still being saved off the main thread. The
    /// sweep leaves them alone: no row points at them until the save lands.
    @ObservationIgnored private var pendingFiles: Set<String> = []
    /// Bumped by Clear all, so a picture still being saved when the history
    /// was wiped is thrown away rather than landing in the empty list.
    @ObservationIgnored private var clearGeneration = 0
    /// The picture being saved, if one is. Tests wait on it.
    @ObservationIgnored private(set) var pictureWork: Task<Void, Never>?

    /// One queue for every write of the history file, in order. The whole
    /// history was encoded and written on the main actor a second after
    /// every copy; with a thousand long copies kept that is hundreds of MB
    /// of JSON while the notch tries to animate (review WID-13). Serial, so
    /// an older snapshot can never land after a newer one.
    private static let writeQueue = DispatchQueue(label: "airlock.clipboard.save", qos: .utility)

    /// Maccy's default, and about right: fast enough that the panel is current
    /// by the time you have moved the mouse, slow enough to be free.
    private static let pollInterval: TimeInterval = 0.5

    /// Not persisted, deliberately. A filter is a thing you do to the list you
    /// are looking at now; finding the panel still showing only images tomorrow,
    /// with no memory of having chosen that, reads as a broken clipboard.
    var filter: ClipboardFilter = .all

    /// Worked out once per change, not once per read. The view reads this about
    /// eight times a redraw (list, footer, shortcuts, the pinned divider, the
    /// animation key), and it used to filter the whole history every time.
    /// The comparison is cheap: an unchanged history shares its storage, and
    /// arrays that share storage compare equal without reading anything.
    ///
    var items: [ClipboardItem] {
        let history = history, query = query, filter = filter
        if let cached = shownCache, cached.filter == filter, cached.query == query,
           cached.history == history {
            return cached.items
        }
        let shown = history.matching(query).filter(filter.matches)
        shownCache = (history, query, filter, shown)
        return shown
    }
    @ObservationIgnored private var shownCache: (history: ClipboardHistory, query: String,
                                                 filter: ClipboardFilter, items: [ClipboardItem])?

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// What Settings prints under "Stored at". Asked of the store that actually
    /// writes the files, so the two cannot drift — the hardcoded copy there did,
    /// and named a directory that has not existed since the rename.
    var storageDirectory: String { store.displayDirectory }

    func start() {
        history = store.load()
        history.mergeRepeatedText()
        fit()
        forgetOld()
        // Writes down the pause as it stands, which wipes one that ended
        // while Airlock was not running.
        writePause()
        rebuildClassifier()
        prune()
        applyHotkey()
        startForgetting()
        if isEnabled { startPolling() }
    }

    // MARK: - Capture

    private func startPolling() {
        stopPolling()
        // `.common` so the timer keeps firing while a menu is open or a window
        // is being dragged — the default mode stalls in exactly the moments
        // people copy things.
        let timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    /// One look at the pasteboard. The timer's tick; called directly by tests.
    ///
    /// While paused, a change is claimed and never read: what was copied
    /// then is not looked at, now or after the pause.
    func poll(now: Date = Date()) {
        settlePause(now: now)
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        guard pause == nil else { return }
        capture(from: pasteboard)
    }

    /// Text Airlock puts on the clipboard for the person, kept as row one at
    /// once and credited to Airlock. Reached through `AirlockCopy`.
    ///
    /// The poll cannot do this part. The notch is a `.nonactivatingPanel`, so
    /// it is never the app in front, and a copy made from it would be credited
    /// to whatever app is. The change is claimed here, as `copy(_:)` claims
    /// its own, so the poll does not keep it a second time.
    ///
    /// Asked of the classifier like any copy, so a person who added Airlock to
    /// the apps to ignore is listened to.
    ///
    /// `formatted` goes on beside the text, as HTML and RTF, for apps that
    /// paste formatting, and the history keeps it too, so picking the row
    /// later pastes it formatted again.
    func keepOwnCopy(_ text: String, formatted: AirlockCopy.Formatted? = nil) {
        AirlockCopy.write(text, formatted: formatted, to: pasteboard)
        lastChangeCount = pasteboard.changeCount
        keepOwnText(text, formatted: formatted)
    }

    /// Words Airlock made for the person, kept in the history WITHOUT
    /// touching the clipboard: something else was copied since the work
    /// that made them started (`AirlockCopy.putWhenDone`). False when the
    /// history isn't keeping them (switched off, Airlock ignored, too
    /// large), so the caller can put them on the clipboard rather than
    /// lose them.
    @discardableResult
    func keepInHistoryOnly(_ text: String) -> Bool {
        keepOwnText(text, formatted: nil)
    }

    @discardableResult
    private func keepOwnText(_ text: String, formatted: AirlockCopy.Formatted?) -> Bool {
        guard isEnabled, pause == nil else { return false }
        let airlock = NSRunningApplication.current
        switch classifier.decide(types: [NSPasteboard.PasteboardType.string.rawValue],
                                 sourceBundleID: airlock.bundleIdentifier) {
        case .skip(let reason):
            lastSkip = reason
            return false
        case .takeText:
            var formats: [String: Data] = [:]
            if let formatted {
                formats[NSPasteboard.PasteboardType.html.rawValue] = Data(formatted.html.utf8)
                if let rtf = formatted.rtf { formats[NSPasteboard.PasteboardType.rtf.rawValue] = rtf }
            }
            let types = Array(formats.keys)
            return keepText(text, formats: ClipboardFlavours.formatting(among: types) { formats[$0] },
                            source: airlock)
        case .takeImage, .takeFile:
            return false
        }
    }

    private func capture(from pasteboard: NSPasteboard) {
        let types = pasteboard.types?.map(\.rawValue) ?? []
        // Airlock in front is a copy like any other: ⌘C in a past call's notes
        // or in Settings is the person's own. What Airlock writes itself never
        // gets this far, because `copy(_:)` and `keepOwnCopy(_:)` claim the
        // change before the next tick.
        let source = frontmostApp()

        switch classifier.decide(types: types, sourceBundleID: source?.bundleIdentifier) {
        case .skip(let reason):
            lastSkip = reason
        case .takeText:
            let value = pasteboard.string(forType: .string) ?? ""
            // The formatting is read only for words the history will keep:
            // never for a copy too large to keep, which is never touched.
            let keeps = !value.isEmpty && ClipboardLimits.acceptsText(byteCount: value.utf8.count)
            let formats = keeps
                ? ClipboardFlavours.formatting(among: types) { pasteboard.data(forType: .init($0)) }
                : [:]
            keepText(value, formats: formats, source: source)
        case .takeImage:
            captureImage(from: pasteboard, types: types, source: source)
        case .takeFile:
            captureFiles(from: pasteboard, source: source)
        }
    }

    /// `formats`: the formatting offered beside the words, kept in a file of
    /// its own (`ClipboardFlavours`). Small by then: the cap was applied
    /// when it was read.
    @discardableResult
    private func keepText(_ value: String, formats: [String: Data] = [:],
                          source: NSRunningApplication?) -> Bool {
        guard !value.isEmpty else { lastSkip = .empty; return false }
        // Before hashing, not after: SHA-256 over a 50 MB paste blocks the
        // main actor, and the whole point is never to touch something that
        // size.
        let byteCount = value.utf8.count
        guard ClipboardLimits.acceptsText(byteCount: byteCount) else {
            lastSkip = .tooLarge(bytes: byteCount)
            return false
        }
        lastSkip = nil
        // The words are kept even if their formatting can't be: they are
        // what was always kept.
        let formatsFile = formats.isEmpty || isPreview ? nil : try? store.writeFormats(formats)
        insert(ClipboardItem(payload: .text(value),
                             fingerprint: ClipboardItem.fingerprint(forText: value),
                             copiedAt: Date(),
                             sourceBundleID: source?.bundleIdentifier,
                             sourceAppName: source?.localizedName,
                             formatsFile: formatsFile))
        return true
    }

    /// A Finder copy of three files is ONE pasteboard change and three things
    /// you copied. Recording only the first would lose two silently, so every
    /// URL on the board becomes a row — capped, because copying a folder's
    /// contents should not become a folder's worth of history.
    private static let maxFilesPerCopy = 10

    private func captureFiles(from pasteboard: NSPasteboard, source: NSRunningApplication?) {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]) ?? []
        let copied = urls.filter(\.isFileURL)
        let files = Array(copied.prefix(Self.maxFilesPerCopy))
        guard !files.isEmpty else { lastSkip = .empty; return }
        lastSkip = nil
        // The rest are not in the history, and the list alone would not say so.
        if let capped = ClipboardNotice.files(copied: copied.count, limit: Self.maxFilesPerCopy) {
            notice = capped
        }
        // Reversed so the first file you selected ends up on top: each insert
        // goes to the head of the history, so the last one inserted wins.
        for url in files.reversed() {
            let path = url.path
            insert(ClipboardItem(payload: .file(path: path),
                                 fingerprint: "f:" + Self.digest(Data(path.utf8)),
                                 copiedAt: Date(),
                                 sourceBundleID: source?.bundleIdentifier,
                                 sourceAppName: source?.localizedName))
        }
    }

    /// A copied picture, saved without stalling the notch (review WID-13).
    ///
    /// Its size is read before anything is decoded, as text's is read before
    /// hashing: a 50 MB picture used to be decoded to TIFF and re-encoded as
    /// PNG on the main actor, freezing every animation and the pointer's
    /// hover, only to be refused as too large afterwards. Now a form that is
    /// kept as it came (PNG, GIF) is judged by its own byte count and
    /// refused unread, and the decoding, hashing and saving that remain run
    /// off the main actor. Only reading the bytes from the pasteboard stays
    /// here.
    ///
    /// A GIF is kept as a GIF, so one that moves still moves when it is
    /// picked (review WID-11); before, every picture was re-saved as a still
    /// PNG.
    private func captureImage(from pasteboard: NSPasteboard, types: [String],
                              source: NSRunningApplication?) {
        guard let flavour = ClipboardFlavours.picture(among: types),
              let data = pasteboard.data(forType: .init(flavour.type)) else {
            lastSkip = .empty
            return
        }
        guard ClipboardLimits.acceptsPictureSource(byteCount: data.count, keepsBytes: flavour.keepsBytes,
                                                   isTIFF: flavour.type == "public.tiff") else {
            lastSkip = .tooLarge(bytes: data.count)
            return
        }
        let copiedAt = Date()
        let name = ClipboardStore.newFileName(extension: flavour.fileExtension)
        let store = store, generation = clearGeneration
        let from = (bundleID: source?.bundleIdentifier, name: source?.localizedName)
        pendingFiles.insert(name)
        let previous = pictureWork
        pictureWork = Task { [weak self] in
            // One at a time, in the order they were copied.
            await previous?.value
            let saved = await BlockingWork.run(qos: .userInitiated) {
                SavedPicture.make(from: data, flavour: flavour, name: name, store: store)
            }
            self?.pictureSaved(saved, name: name, generation: generation, copiedAt: copiedAt, from: from)
        }
    }

    private func pictureSaved(_ saved: SavedPicture, name: String, generation: Int, copiedAt: Date,
                              from: (bundleID: String?, name: String?)) {
        pendingFiles.remove(name)
        let picture: SavedPicture.Picture
        switch saved {
        case .tooLarge(let bytes): lastSkip = .tooLarge(bytes: bytes); return
        case .notSaved: lastSkip = .pictureNotSaved; return
        case .saved(let made): picture = made
        }
        // Everything was cleared while this was being saved.
        guard generation == clearGeneration, isEnabled else {
            store.deleteImage(name)
            return
        }
        lastSkip = nil
        let before = history.referencedImageFiles
        let item = ClipboardItem(payload: .image(file: name, width: picture.width, height: picture.height),
                                 fingerprint: picture.fingerprint,
                                 copiedAt: copiedAt,
                                 sourceBundleID: from.bundleID,
                                 sourceAppName: from.name)
        // Written before the insert, deleted straight after if the content was
        // already there. Cheaper than hashing twice against the whole history.
        if case .merged = history.insert(item, capacity: capacity) {
            store.deleteImage(name)
        }
        fit()
        pruneIfFilesChanged(since: before)
        save()
        Moments.shared.announce(.copied, "image")
    }

    private func insert(_ item: ClipboardItem) {
        let before = history.referencedImageFiles
        history.insert(item, capacity: capacity)
        fit()
        pruneIfFilesChanged(since: before)
        save()
        // The kind only: what was copied never reaches the log.
        Moments.shared.announce(.copied, { if case .file = item.payload { "file" } else { "text" } }())
        FirstStepsModel.shared.note(.copyTwice)
    }

    // MARK: - Actions

    /// Take an item: pasteboard now, a beat of visible confirmation, then out of
    /// the way.
    ///
    /// The order is load-bearing. The clipboard is written immediately so the
    /// result is never in doubt. The flash exists because a keyboard shortcut is
    /// otherwise invisible — press ⌘4 and you deserve to see *which* row ⌘4 was.
    /// And the paste has to come after the collapse, because collapsing is what
    /// hands the keyboard back: fire ⌘V while our panel still holds focus and it
    /// lands on us rather than on your editor.
    ///
    /// `plainText` leaves the row's formatting behind: ⇧↩, or "as plain
    /// text" from the row's menu.
    func activate(_ item: ClipboardItem, plainText: Bool = false) {
        // Nothing to put on the clipboard: stay open and say so, rather than
        // collapsing over an emptied clipboard and pasting nothing.
        guard copy(item, plainText: plainText) else {
            itemGone = item.id
            return
        }
        itemGone = nil
        Moments.shared.announce(.pastedFromHistory)
        Spoken.say(SpokenMoments.picked(pasted: pastesAutomatically && PasteService.isTrusted))
        UsageCounts.shared.record(.used(.clipboardPasted))
        // Stamped now, not when the promotion finally runs. If a real copy lands
        // from another app during the wait below, that one is genuinely newer
        // and has to sort above this one.
        let copiedAt = Date()

        flashing = item.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 170_000_000)
            guard let self else { return }
            self.flashing = nil
            self.onNavigateAway?()
            self.pasteIfEnabled()

            // Reorder only once the panel is off screen. Promoting on the click
            // was correct but unreadable: the row you just chose leapt to the
            // top while the panel was still collapsing around it, so the last
            // thing you saw was the list moving for no visible reason.
            //
            // 0.45s because the kit settles its transitions at 0.4 — see the
            // sleeps at the end of `expand`, `compact` and `hide`.
            try? await Task.sleep(nanoseconds: 450_000_000)
            // Picking it IS copying it, so it becomes the most recent item. The
            // poller cannot do this for us — `copy` deliberately claims the
            // change count so our own writes are not re-recorded — which is
            // exactly why it has to be explicit.
            self.history.promote(id: item.id, at: copiedAt)
            self.save()
        }
    }

    /// Returns false only when auto-paste is on but untrusted, so the UI can say
    /// why nothing appeared.
    @discardableResult
    private func pasteIfEnabled() -> Bool {
        guard pastesAutomatically else { return true }
        guard PasteService.isTrusted else { return false }
        // Short, and after the collapse above rather than racing it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { PasteService.paste() }
        return true
    }

    // MARK: - Keyboard

    /// Installed while the clipboard tab is on screen.
    ///
    /// A local `NSEvent` monitor rather than SwiftUI's `.onKeyPress`, because
    /// ⌘-modified keys are dispatched as *key equivalents* and never reach it.
    /// That is not a theory — ⌘4 was going straight past us to whatever was
    /// frontmost, switching Chrome tabs and WhatsApp chats. A local monitor sees
    /// every key event routed to this app, equivalents included.
    ///
    /// It only ever sees anything at all when our panel holds the keyboard,
    /// which is why `NotchController` has to make it key on expand.
    func beginKeyboardSession() {
        // Nothing highlighted until the user picks — see `selection`.
        selection = nil
        scrollTarget = nil
        // A picture must not take keystrokes: Return here pastes.
        guard keyMonitor == nil, !isPreview else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Only a Bool crosses the isolation boundary — `NSEvent` is not
            // Sendable, so returning it from inside `assumeIsolated` will not
            // compile. The event itself never leaves this closure.
            let handled = MainActor.assumeIsolated {
                ClipboardKeyRouter.shared?.handle(event) ?? false
            }
            return handled ? nil : event
        }
        ClipboardKeyRouter.shared = self
    }

    func endKeyboardSession() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        flashing = nil
        // So a highlight left by the pointer cannot be on screen the next time
        // the panel opens.
        selection = nil
        scrollTarget = nil
        if ClipboardKeyRouter.shared === self { ClipboardKeyRouter.shared = nil }
    }

    /// True when we consumed the event. Everything else falls through untouched
    /// so plain letters keep typing into the search field and ⌘V keeps pasting
    /// into it.
    fileprivate func handle(_ event: NSEvent) -> Bool {
        // Typing into the call notes, above the list: Return there keeps a
        // line in the notes, and must not paste the row under the pointer.
        if CallNotesTyping.isActive { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // `charactersIgnoringModifiers` and not `characters`: with Option held
        // the keyboard produces π for P and ¡ for 1, so matching on the composed
        // character would silently never fire.
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()

        switch event.keyCode {
        case 126: moveSelection(-1); return true            // ↑
        case 125: moveSelection(1); return true             // ↓
        case 36, 76:                                        // ↩ / enter
            // ⇧↩ leaves the formatting behind (review WID-11).
            if let item = selected { activate(item, plainText: flags.contains(.shift)) }
            return true
        case 53:                                            // esc
            // Two-stage, the way Spotlight does it: the first Escape undoes your
            // typing, the second closes the panel. Going straight to close would
            // throw away a long query on a keystroke people press reflexively.
            if query.isEmpty { onNavigateAway?() } else { query = "" }
            return true
        default: break
        }

        if flags.contains(.option) {
            if key == "p" {
                if let item = selected { togglePin(item) }
                return true
            }
            if event.keyCode == 51 {                        // ⌫
                if let item = selected {
                    moveSelection(1) // move the highlight before the row goes
                    delete(item)
                }
                return true
            }
            if let n = Int(key), (1...9).contains(n) { return fire(.pinned(n)) }
        }

        if flags.contains(.command), let n = Int(key), (1...9).contains(n) {
            return fire(.recent(n))
        }

        return false
    }

    /// Always consumes the key, even when nothing is bound to it. Letting an
    /// unbound ⌘7 fall through would send it to the app behind us — which is
    /// the exact bug this replaced.
    private func fire(_ shortcut: ClipboardShortcut) -> Bool {
        if let item = ClipboardShortcuts.item(for: shortcut, in: items) { activate(item) }
        return true
    }

    var selected: ClipboardItem? { items.first { $0.id == selection } }

    func moveSelection(_ delta: Int) {
        let rows = items
        guard !rows.isEmpty else { return }
        guard let current = rows.firstIndex(where: { $0.id == selection }) else {
            // Entering the list from nothing selected: down lands on the first
            // row, up on the last, the way any menu behaves. Without this both
            // arrows landed on the first row, so reaching the bottom of a long
            // history meant holding ↓ through all of it.
            let entry = delta < 0 ? rows.count - 1 : 0
            selection = rows[entry].id
            scrollTarget = rows[entry].id
            return
        }
        let next = min(max(0, current + delta), rows.count - 1)
        selection = rows[next].id
        scrollTarget = rows[next].id
    }

    /// False, with the clipboard untouched, when the row is a picture whose
    /// file has gone. It used to clear the clipboard first and then find
    /// nothing to write, so picking the row emptied the clipboard in silence.
    /// The same for a copied file that is no longer there (review WID-20):
    /// it used to put a dead reference on the clipboard.
    ///
    /// Text goes back with the formatting it was copied with (review
    /// WID-11), unless `plainText`.
    @discardableResult
    func copy(_ item: ClipboardItem, plainText: Bool = false) -> Bool {
        var pictureData: Data?
        if case .image(let file, _, _) = item.payload {
            guard !isPreview,
                  let data = try? Data(contentsOf: store.imageURL(for: file)) else { return false }
            pictureData = data
        }
        if case .file(let path) = item.payload {
            guard !isPreview, FileManager.default.fileExists(atPath: path) else { return false }
        }
        let formats = plainText || isPreview ? [:] : item.formatsFile.map(store.readFormats) ?? [:]
        pasteboard.clearContents()
        switch item.payload {
        case .text(let value):
            pasteboard.setString(value, forType: .string)
            for (type, data) in formats { pasteboard.setData(data, forType: .init(type)) }
        case .image(let file, _, _):
            if let pictureData {
                let type = ClipboardFlavours.pasteboardType(forFile: file)
                pasteboard.setData(pictureData, forType: .init(type))
                // A GIF goes back as a GIF, for the apps that play one, and
                // as a still picture beside it for every app that reads only
                // PNG or TIFF.
                if type != NSPasteboard.PasteboardType.png.rawValue,
                   let still = NSImage(data: pictureData)?.tiffRepresentation {
                    pasteboard.setData(still, forType: .tiff)
                }
            }
        case .file(let path):
            // The reference, exactly as Finder put it there. Pasting into Finder
            // then copies the original file, and pasting into a text field gives
            // the path — both of which are what a file on the pasteboard means.
            // Writing the bytes instead would turn ⌘V in Finder into a duplicate
            // with a new name.
            pasteboard.writeObjects([URL(fileURLWithPath: path) as NSURL])
        }
        // Claim the change now so the poller does not treat our own write as a
        // fresh copy from another app.
        lastChangeCount = pasteboard.changeCount
        return true
    }

    /// Put a row back on the pasteboard by id. False when it is no longer there.
    ///
    /// The spoken/typed counterpart of `activate(_:)`, and deliberately only the
    /// half of it that is about the clipboard: no flash (there is no row on
    /// screen to flash), no `onNavigateAway` (that would collapse the panel out
    /// from under the card reporting the outcome), and no `pasteIfEnabled` —
    /// auto-paste is opt-in for the click gesture, and a voice command must not
    /// inherit it.
    ///
    /// It DOES promote, for the reason `activate(_:)` gives at the same line:
    /// picking a row is copying it, so it becomes the most recent entry, and
    /// `copy(_:)` claiming the change count is precisely why the poller cannot
    /// work that out for itself. Promoted immediately rather than after the
    /// 0.45s `activate` waits — that delay exists so the list does not visibly
    /// reorder while the panel collapses, and answering a card collapses nothing.
    @discardableResult
    func recopy(id: UUID) -> Bool {
        // Re-resolved here, at the moment of use: the gap between proposing and
        // approving is as long as the user wants, and the row can be deleted or
        // pushed out of history inside it.
        guard let item = history.item(id: id), copy(item) else { return false }
        history.promote(id: item.id, at: Date())
        save()
        return true
    }

    func togglePin(_ item: ClipboardItem) {
        history.setPinned(!item.pinned, id: item.id)
        save()
    }

    func delete(_ item: ClipboardItem) {
        history.remove(id: item.id)
        if itemGone == item.id { itemGone = nil }
        prune()
        save()
    }

    func clearUnpinned() {
        history.clearUnpinned()
        prune()
        save()
    }

    func clearAll() {
        history.clearAll()
        clearGeneration += 1
        store.deleteAllImages()
        save()
    }

    func imageURL(for item: ClipboardItem) -> URL? {
        // The gallery's images are made up; the folder holds the user's real ones.
        guard !isPreview else { return nil }
        return item.imageFile.map(store.imageURL(for:))
    }

    /// Settings › Clipboard at "Keep", from the count at the cap, and the
    /// notch out of the way since Settings takes the keyboard.
    func openCapacitySetting() {
        Notifications.openSettings?(.clipboard, .clipboardHistory)
        onNavigateAway?()
    }

    /// The key that opens the clipboard, as printed, while it is registered:
    /// pressing it again closes it (`ClipboardKeys`).
    var openerKeyName: String? {
        isEnabled && hotkeyEnabled ? hotkey.displayName : nil
    }

    // MARK: - Hotkey

    /// Registered only when there is somewhere for it to go: switching the
    /// widget off takes the clipboard tab out of the strip, so a key that still
    /// fired would open the panel on Home for no stated reason.
    private func applyHotkey() {
        hotkeyRegistration.unregister()
        hotkeyError = nil
        guard isEnabled, hotkeyEnabled else { return }
        hotkeyRegistration.register(hotkey) { [weak self] in self?.onHotkey?() }
        hotkeyError = hotkeyRegistration.lastError
    }

    // MARK: - Persistence

    /// Trailing-debounced, like the session registry: a burst of copies while
    /// you work through a file should not be a burst of disk writes.
    ///
    /// Encoded and written on `writeQueue`, never on the main actor.
    private func save() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            let snapshot = self.history, store = self.store
            Self.writeQueue.async { Self.write(snapshot, to: store) }
        }
    }

    /// Now, and waiting for it: at quit, after any write already queued.
    func persistNow() {
        saveTask?.cancel()
        let snapshot = history, store = store
        Self.writeQueue.sync { Self.write(snapshot, to: store) }
    }

    private nonisolated static func write(_ history: ClipboardHistory, to store: ClipboardStore) {
        do {
            try store.save(history)
        } catch {
            Log.widgets.error("could not save clipboard history — \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Drops orphaned image files, then evicts the oldest images if the
    /// directory has outgrown its budget.
    ///
    /// The item cap bounds how many things are stored, never how large they
    /// are — two hundred retina screenshots is gigabytes that nothing would
    /// otherwise reclaim.
    ///
    /// Files still being saved (`pendingFiles`) are left alone.
    private func prune() {
        guard !isPreview else { return }
        store.pruneOrphanedImages(keeping: history.referencedImageFiles.union(pendingFiles))
        let evicted = history.imageItemsToEvict(sizes: store.imageSizes())
        guard !evicted.isEmpty else { return }
        for id in evicted { history.remove(id: id) }
        store.pruneOrphanedImages(keeping: history.referencedImageFiles.union(pendingFiles))
        // Said in the tab: they were in the list a moment ago and are not now.
        notice = .olderPicturesLetGo(count: evicted.count)
    }

    /// `prune`, but only when a copy changed which files the history points
    /// at: a picture or some formatting came or went. It listed the whole
    /// pictures folder after every copy, words included (review WID-13).
    private func pruneIfFilesChanged(since before: Set<String>) {
        guard history.referencedImageFiles != before else { return }
        prune()
    }

    /// Apps the USER added, on top of the built-in list.
    ///
    /// The built-ins are governed by `ignoresPasswordManagerTypes` and cover the
    /// password managers everybody has heard of. This is for the rest: an
    /// internal tool, a banking app, a notes app somebody keeps recovery codes
    /// in. Nothing but the person using it can know what belongs here.
    ///
    /// Kept SEPARATE from the built-ins rather than seeding a single editable
    /// list from them, so switching the built-ins off cannot silently take away
    /// an app somebody added by hand — the two are different statements and
    /// only one of them is theirs.
    private(set) var extraIgnoredApps: [String] =
        Defaults.stringArray("clipboard.ignoredApps")

    func ignoreApp(_ bundleID: String) {
        guard !bundleID.isEmpty, !extraIgnoredApps.contains(bundleID) else { return }
        extraIgnoredApps.append(bundleID)
        Defaults.setStringArray(extraIgnoredApps, "clipboard.ignoredApps")
        rebuildClassifier()
    }

    func stopIgnoringApp(_ bundleID: String) {
        guard let index = extraIgnoredApps.firstIndex(of: bundleID) else { return }
        extraIgnoredApps.remove(at: index)
        Defaults.setStringArray(extraIgnoredApps, "clipboard.ignoredApps")
        rebuildClassifier()
    }

    private func rebuildClassifier() {
        // The user's own list applies whatever the built-in switch says. They
        // named those apps; a toggle about password managers is not consent to
        // start recording them again.
        let builtIn = ignoresPasswordManagerTypes ? PasteboardClassifier.defaultIgnoredApps : []
        classifier = PasteboardClassifier(
            ignoredTypes: ignoresPasswordManagerTypes ? PasteboardClassifier.defaultIgnoredTypes : [],
            ignoredApps: builtIn.union(extraIgnoredApps))
    }

    // MARK: - Helpers

    private static func digest(_ data: Data) -> String {
        SavedPicture.digest(data)
    }
}

/// A copied picture, saved off the main actor (review WID-13): measured
/// from its header, turned into a PNG if it came as an unpacked bitmap or a
/// JPEG, held to the size cap, fingerprinted and written to the name picked
/// for it. ImageIO only, which is safe on any thread.
enum SavedPicture: Sendable {
    struct Picture: Sendable {
        let width: Int
        let height: Int
        let fingerprint: String
    }

    case saved(Picture)
    case tooLarge(bytes: Int)
    /// There was a picture, and it could not be read or written.
    case notSaved

    nonisolated static func make(from data: Data, flavour: ClipboardFlavours.Picture, name: String,
                                 store: ClipboardStore) -> SavedPicture {
        // The size in pixels, from the header: nothing is decoded for it.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return .notSaved }
        let bytes: Data
        if flavour.keepsBytes {
            bytes = data
        } else {
            guard let png = png(from: source) else { return .notSaved }
            bytes = png
        }
        guard ClipboardLimits.acceptsImage(byteCount: bytes.count) else { return .tooLarge(bytes: bytes.count) }
        do {
            try store.writeFile(bytes, named: name)
        } catch {
            return .notSaved
        }
        return .saved(Picture(width: width, height: height, fingerprint: "i:" + digest(bytes)))
    }

    nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func png(from source: CGImageSource) -> Data? {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}

/// The local monitor closure cannot safely capture the model under Swift 6
/// concurrency, so it goes through here. Exactly one clipboard tab is on screen
/// at a time, which is what makes a single slot correct rather than a shortcut.
@MainActor
enum ClipboardKeyRouter {
    weak static var shared: ClipboardWidgetModel?
}

/// The one way Airlock puts text on the clipboard for the person: a call's
/// notes or transcript, an answer, a dictation with nowhere to land, the
/// diagnostics. Through the history rather than beside it, so the copy is row
/// one straight away and says it came from Airlock.
///
/// Writing `NSPasteboard.general` directly leaves the copy to the poll, which
/// credits whatever app is in front: never Airlock from the notch, and before
/// this, nothing at all from Airlock's own windows.
@MainActor
enum AirlockCopy {
    /// Set at launch once the history exists. Without it a copy is only
    /// written, as in tests.
    weak static var history: ClipboardWidgetModel?

    static func put(_ text: String) {
        if let history {
            history.keepOwnCopy(text)
        } else {
            write(text, formatted: nil, to: .general)
        }
    }

    /// Markdown onto the clipboard as itself and formatted: the plain text
    /// stays Markdown, and HTML and RTF beside it make Mail, Pages and Google
    /// Docs paste headings, bullets and bold rather than the marks.
    static func putMarkdown(_ markdown: String) {
        let formatted = Formatted(markdown: markdown)
        if let history {
            history.keepOwnCopy(markdown, formatted: formatted)
        } else {
            write(markdown, formatted: formatted, to: .general)
        }
    }

    /// Where the clipboard is now, for work that puts words there later
    /// (`putWhenDone`).
    static var mark: Int { (history?.board ?? .general).changeCount }

    /// Words from work that started at `mark` and finished now: "Copy text"
    /// on a page, "Write it out" on a recording (review WID-16).
    ///
    /// If nothing was copied meanwhile they go on the clipboard, as before.
    /// If something was, the clipboard keeps it and the words go into the
    /// history only: a transcript landing minutes later used to replace the
    /// address copied since, so the next ⌘V pasted thousands of words. When
    /// the history isn't keeping anything (switched off, or Airlock is on
    /// the apps it ignores) they go on the clipboard after all, since there
    /// would be nowhere else for them. True when they went to the history only.
    @discardableResult
    static func putWhenDone(_ text: String, since mark: Int) -> Bool {
        if let history, history.board.changeCount != mark, history.keepInHistoryOnly(text) {
            return true
        }
        put(text)
        return false
    }

    /// The same words as HTML and, read from it, RTF.
    struct Formatted {
        let html: String
        let rtf: Data?

        init(markdown: String) {
            html = MarkdownCopy.htmlPage(from: markdown)
            // AppKit's HTML reader drops a list's bottom margin, so in the RTF
            // a list ran straight into the next heading. A line break after
            // each list stands in for it there; the HTML keeps its margins.
            let spaced = html.replacingOccurrences(of: "</ul>", with: "</ul><br>")
            let read = try? NSAttributedString(
                data: Data(spaced.utf8),
                options: [.documentType: NSAttributedString.DocumentType.html,
                          .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil)
            rtf = read.flatMap { try? $0.data(from: NSRange(location: 0, length: $0.length),
                                              documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) }
        }
    }

    static func write(_ text: String, formatted: Formatted?, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        guard let formatted else { return }
        pasteboard.setString(formatted.html, forType: .html)
        if let rtf = formatted.rtf { pasteboard.setData(rtf, forType: .rtf) }
    }
}

/// Small typed wrappers so the `didSet` bodies above stay readable.

