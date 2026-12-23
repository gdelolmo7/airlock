import AppKit
import UniformTypeIdentifiers
import AirlockCore
import os

/// A shelf problem that a switch in System Settings fixes. The card then
/// offers that switch's pane instead of only naming it.
enum TrayFix: Equatable {
    /// Files and Folders › Downloads, for moving a file off the shelf.
    case downloadsAccess
    /// Automation › Finder, for "Add selection".
    case finderAutomation
    /// "Write it out" didn't work on this recording: Calls can try it, with
    /// its own way of hearing a recording and somewhere to keep it.
    case sendToCalls(URL)

    var button: String {
        switch self {
        case .downloadsAccess, .finderAutomation: String(localized: "Open Settings")
        case .sendToCalls: String(localized: "Send to Calls")
        }
    }

    var settingsURL: URL? {
        switch self {
        case .downloadsAccess:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
        case .finderAutomation:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        case .sendToCalls:
            nil
        }
    }
}

struct TrayItem: Identifiable, Equatable {
    let url: URL
    let size: Int64
    let modified: Date
    let isDirectory: Bool
    /// False for a folder whose size walk has not reported back. Its `size` is
    /// then a placeholder 0, and an empty folder is a real 0 — this is what
    /// tells the two apart, so neither is drawn as "0 bytes" forever.
    var sizeIsKnown = true
    /// When the file arrived in the shelf's folder: dropped, copied, made or
    /// put there by Finder. A move or a copy keeps the file's own modified
    /// date, so that one says nothing about when it came (review WID-10).
    /// Nil where the disk won't say, and the modified date stands in.
    var added: Date? = nil

    var id: String { url.path }
    var name: String { url.lastPathComponent }

    /// The shelf's order: the file that arrived last first, "the thing you
    /// just dropped is the thing you want". Then the newest change, then the
    /// name, so two files that came together never swap places on a reload.
    static func newestFirst(_ a: TrayItem, _ b: TrayItem) -> Bool {
        let (arrivedA, arrivedB) = (a.added ?? a.modified, b.added ?? b.modified)
        if arrivedA != arrivedB { return arrivedA > arrivedB }
        if a.modified != b.modified { return a.modified > b.modified }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
}

/// The tray's contents, backed directly by `WorkspaceLayout.tray`.
///
/// The folder IS the model. No database, no security-scoped bookmarks — this
/// app isn't sandboxed, so a plain path is enough, and anything that touches
/// the folder (Finder, a script, an agent) shows up without telling us. That
/// also means an item is always a real file on disk, so dragging one out needs
/// no file promises — and it means removing a tile removes a file, which is why
/// `finishedDragOut` will not do it on anything less than the destination
/// saying, in the drag protocol's own words, that it took the file.
@MainActor
@Observable
final class TrayModel {
    private(set) var items: [TrayItem] = []
    /// Every write replaces the fix with nothing; a caller whose problem has a
    /// switch in System Settings names it straight after.
    private(set) var lastError: String? {
        didSet {
            lastErrorFix = nil
            if lastError != nil { errorStamp += 1 }
        }
    }
    /// Goes up every time a problem is written, so a caller can tell a reason
    /// this call left from one an earlier call did (`problem(since:)`).
    @ObservationIgnored private(set) var errorStamp = 0

    /// The problem written since `stamp` was read, or nil when the call in
    /// between left none. Never an earlier one's.
    func problem(since stamp: Int) -> String? {
        errorStamp != stamp ? lastError : nil
    }
    /// The Settings pane that fixes `lastError`, when one does.
    private(set) var lastErrorFix: TrayFix?
    /// Names of files still landing on the shelf, in drop order. The file work
    /// runs off the main actor, so the shelf would otherwise sit unchanged for
    /// as long as a big file takes — which reads as a drop that missed the
    /// notch entirely. A same-volume move is instant; a cross-volume one costs
    /// exactly what a copy does, because underneath it is one.
    private(set) var ingesting: [String] = []
    /// What each of `ingesting` is doing, for its tile: moving, copying or
    /// making, and how far (review WID-04). It used to be three dots and
    /// "Adding…" for all of it, with no way to stop a 4 GB copy.
    private(set) var arrivals: [String: ShelfArrival] = [:]
    /// The work behind each arriving name, which writes its progress off the
    /// main actor and hears the x on its tile.
    @ObservationIgnored private var arrivalWork: [String: ShelfProgress] = [:]
    /// Drop box work, under every name it makes: the x on any of its tiles
    /// stops the whole of it, which is one task.
    @ObservationIgnored private var makingJobs: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var following: Task<Void, Never>?
    /// Names on their way to the Trash. `NSWorkspace.recycle` is asynchronous
    /// and the folder watcher does not wait for it: a reload in the gap between
    /// asking and the file actually going finds it still on disk and puts the
    /// tile straight back. Removing an item and watching it reappear reads as a
    /// click that missed — and on a drag out, as the file not having left.
    private(set) var departing: [String] = []
    /// Which tiles are selected, keyed by `TrayItem.id`. Finder's rules, in
    /// Core where they are tested.
    private(set) var selection = ShelfSelection()

    static let enabledKey = "tray.enabled"
    /// The Shelf's switch: its tab, and a file carried to the top of the
    /// screen opening anything. On unless switched off, which is what every
    /// install had before there was a switch.
    ///
    /// Off hides and stops; it never empties. The folder and everything in it
    /// stay, and the watcher keeps the list current, so switching back on
    /// finds the shelf exactly as it was left. A stored property seeded from
    /// defaults rather than a computed read of them, so Observation sees it
    /// move (see `WidgetToggle.stored`).
    var isEnabled: Bool = WidgetToggle.stored(TrayModel.enabledKey, default: true) {
        didSet {
            guard isEnabled != oldValue else { return }
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            onSwitch?()
        }
    }

    /// "When you drop a file" in Settings › Shelf: moved onto the shelf (the
    /// default) or copied, on both ways of dropping (`ShelfDropMode`). Stored
    /// like `isEnabled`, so Observation sees it move.
    var dropMode: ShelfDropMode = ShelfDropMode(dropsCopy: UserDefaults.standard.bool(forKey: ShelfDropMode.key)) {
        didSet {
            guard dropMode != oldValue else { return }
            UserDefaults.standard.set(dropMode.dropsCopy, forKey: ShelfDropMode.key)
        }
    }

    /// The same setting, read where a drag is decided: the catcher's
    /// `NSDraggingInfo` seam has no model at hand.
    nonisolated static var dropsCopy: Bool { UserDefaults.standard.bool(forKey: ShelfDropMode.key) }

    @ObservationIgnored var onChange: (() -> Void)?
    /// The switch moved. Apart from `onChange` because the controller does
    /// more than redraw for it: the drop catcher and the mouse watch follow.
    @ObservationIgnored var onSwitch: (() -> Void)?
    @ObservationIgnored var onNavigateAway: (() -> Void)?
    /// Hands a recording to Calls, for `TrayFix.sendToCalls`.
    @ObservationIgnored var sendToCalls: ((URL) -> Void)?
    /// What the drop box would offer files already on the shelf. Set by the
    /// notch, which knows what this Mac can do and Calls.
    @ObservationIgnored var shelfOffer: ((_ urls: [URL]) -> DropOffer)?
    /// Work on files already on the shelf started and ended. Set by the
    /// notch: no drop box is there to say "Making…", so the closed island
    /// says it, and how the work went.
    @ObservationIgnored var shelfWorkStarted: (() -> Void)?
    @ObservationIgnored var shelfWorkEnded: ((DropWorkResult) -> Void)?
    /// Dragging an item out means moving the pointer off the panel, which is
    /// exactly the gesture that collapses it. The controller pins it open.
    @ObservationIgnored var onDragOut: (([URL]) -> Void)?
    @ObservationIgnored private let layout: WorkspaceLayout
    @ObservationIgnored private var watch: DispatchSourceFileSystemObject?
    /// Measured folder sizes, keyed by path AND modification date so a folder
    /// whose contents changed gets measured again rather than reporting a stale
    /// total. Walking a directory is too slow to do on every reload.
    @ObservationIgnored private var directorySizes: [String: Int64] = [:]
    @ObservationIgnored private var measuring: Set<String> = []

    var directory: URL { layout.tray }

    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    init(layout: WorkspaceLayout = .resolve()) {
        self.layout = layout
    }

    /// A shelf for the state gallery: the tiles, arrivals and message it is
    /// handed, and no folder behind them. `start()` is never called on it, so
    /// nothing is created, watched or read — the URLs need not exist, and the
    /// user's real shelf never reaches a picture.
    init(previewing items: [TrayItem], ingesting: [String] = [], arrivals: [String: ShelfArrival] = [:],
         lastError: String? = nil, lastErrorFix: TrayFix? = nil, layout: WorkspaceLayout) {
        self.layout = layout
        self.items = items
        self.ingesting = ingesting
        self.arrivals = arrivals
        self.lastError = lastError
        self.lastErrorFix = lastErrorFix
    }

    /// The shelf's own emptiness, so the VIEW and the DROP ROUTER cannot
    /// disagree about whether the rail has destinations on it. Disagreeing means
    /// an inbound drop finding a Trash card that is not drawn.
    var isEmpty: Bool { items.isEmpty && ingesting.isEmpty }

    func start() {
        do {
            try layout.ensureExists()
        } catch {
            lastError = Self.couldNotCreate(layout.root, error)
        }
        // Copies a quit or a crash cut short, under their hidden names.
        ShelfCopy.sweep(layout.tray)
        reload()
        startWatching()
    }

    deinit {
        watch?.cancel()
    }

    // MARK: - Reading

    func reload() {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: layout.tray,
            includingPropertiesForKeys: Array(Self.readKeys),
            options: [.skipsHiddenFiles])) ?? []

        // Both `moveItem` and `copyItem` write straight to the destination, so
        // a file being ingested is already an entry in the folder — instantly
        // for a same-volume move, growing for everything else — and the watcher
        // reports it. It has a placeholder tile of its own; a second, half-
        // written one beside it — thumbnailing a truncated file — is not a
        // better answer. It appears when the file has fully landed.
        let inFlight = Set(ingesting)
        // The other direction, and the same reasoning: a file we have asked the
        // Trash for is gone as far as the shelf is concerned, from the instant
        // it is asked for rather than whenever the workspace gets round to it.
        let leaving = Set(departing)

        let next = contents.compactMap { url -> TrayItem? in
            guard !inFlight.contains(url.lastPathComponent) else { return nil }
            guard !leaving.contains(url.lastPathComponent) else { return nil }
            let values = try? url.resourceValues(forKeys: Self.readKeys)
            let modified = values?.contentModificationDate ?? .distantPast
            let isDirectory = values?.isDirectory ?? false
            // Folders are legitimate shelf items — a dropped folder should not
            // silently vanish — but `fileSize` is nil for them, which is why one
            // read "Zero KB" with files inside. Their size comes from a walk.
            let measured = isDirectory ? directorySizes[Self.sizeKey(url, modified)] : nil
            let size = isDirectory ? (measured ?? 0) : Int64(values?.fileSize ?? 0)
            return TrayItem(url: url, size: size, modified: modified, isDirectory: isDirectory,
                            sizeIsKnown: !isDirectory || measured != nil,
                            added: values?.addedToDirectoryDate)
        }
        // By when each file arrived, not when it last changed (WID-10).
        .sorted(by: TrayItem.newestFirst)

        guard next != items else { return }
        items = next
        selection.keep(only: next.map(\.id))
        onChange?()
        measureDirectories()
    }

    private static let readKeys: Set<URLResourceKey> = [
        .fileSizeKey, .contentModificationDateKey, .isDirectoryKey, .addedToDirectoryDateKey,
    ]

    private static func sizeKey(_ url: URL, _ modified: Date) -> String {
        "\(url.path)|\(modified.timeIntervalSince1970)"
    }

    /// Off the main actor and only once per folder-version: a deep tree would
    /// otherwise stall the panel every time the watch fires.
    private func measureDirectories() {
        for item in items where item.isDirectory {
            let key = Self.sizeKey(item.url, item.modified)
            guard directorySizes[key] == nil, !measuring.contains(key) else { continue }
            measuring.insert(key)
            let url = item.url
            Task { [weak self] in
                // A recursive directory walk on a network mount blocks for as
                // long as the mount does — never on the cooperative pool.
                let size = await BlockingWork.run { Self.directorySize(at: url) }
                await MainActor.run {
                    guard let self else { return }
                    self.measuring.remove(key)
                    self.directorySizes[key] = size
                    self.reload()
                }
            }
        }
    }

    private nonisolated static func directorySize(at url: URL) -> Int64 {
        guard let files = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let child as URL in files {
            let values = try? child.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }

    /// Anything touching the folder — Finder, a script, an agent writing output
    /// — refreshes the tray without a poll.
    private func startWatching() {
        // Qualified: `open(_ item:)` below shadows the POSIX one for every
        // member of this type, and the unqualified call resolves to it.
        let descriptor = Darwin.open(layout.tray.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.reload() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watch = source
    }

    // MARK: - Writing

    /// One entry point for a real drag: the pasteboard knows what it is, so it
    /// decides. Files move onto the shelf; a web image is written out as a
    /// file, because the pixels are already on the pasteboard and the person
    /// dragging a jpg out of a browser is, as far as they're concerned,
    /// dragging a jpg.
    ///
    /// `gesture` comes from the drag itself — see `NotchDropCatcher`, which is
    /// the only place that can read the source's operation mask.
    @discardableResult
    func accept(pasteboard: NSPasteboard, gesture: TrayIngestGesture) -> Bool {
        if case .refused = drop(pasteboard: pasteboard, gesture: gesture) { return false }
        return true
    }

    /// What became of a drop on the shelf, as far as is known when it lands.
    enum ShelfDrop: Equatable {
        /// On the shelf now (a picture with no file behind it, written out).
        case kept
        /// Files being copied or moved; `onDone` hears how it went.
        case keeping
        /// Not taken, and why: this drop's own reason, never an earlier one's.
        case refused(String)
    }

    /// The same drop, for a caller that says what happened: the drop box.
    /// `onDone` runs once the files are on the shelf, or have failed to get
    /// there; never for `.kept` or `.refused`, which are already the answer.
    func drop(pasteboard: NSPasteboard, gesture: TrayIngestGesture,
              onDone: (@MainActor (TrayIngestResult) -> Void)? = nil) -> ShelfDrop {
        let kind = TrayDropKind.classify(typeIdentifiers: pasteboard.types?.map(\.rawValue) ?? [])
        switch kind {
        case .files:
            let urls = pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            return take(urls: urls, gesture: gesture, onDone: onDone)
        case .imageData:
            let stamp = errorStamp
            return acceptImage(from: pasteboard) ? .kept
                : .refused(problem(since: stamp) ?? Self.unreadableImage)
        case .webLink, .text, .unknown:
            return .refused(ShelfRefusal.notAFile(kind) ?? Self.unreadableDrop)
        }
    }

    /// The image flavours worth writing out, best first. Ordered, and the order
    /// is the point: PNG is lossless and already what the shelf wants, JPEG is
    /// what most of the web is, and TIFF is the one AppKit synthesises for
    /// anything else — taking it first would re-encode a perfectly good JPEG.
    /// The format row reads the same list, so a picture is copied from the
    /// bytes the shelf would have kept.
    static let imageFlavours: [(identifier: String, extension: String)] = [
        ("public.png", "png"), ("public.jpeg", "jpg"), ("public.tiff", "tiff"),
    ]

    /// Browsers hand over TIFF as often as PNG. Normalising to PNG means the
    /// file you drag back out behaves like an image everywhere else. Idempotent
    /// — anything that isn't TIFF, and any TIFF that won't decode, comes back
    /// untouched — so both drop paths can call it without coordinating.
    private static func normalised(_ data: Data, _ ext: String) -> (Data, String) {
        guard ext == "tiff", let rep = NSBitmapImageRep(data: data),
              let png = rep.representation(using: .png, properties: [:]) else { return (data, ext) }
        return (png, "png")
    }

    private func imagePayload(on pasteboard: NSPasteboard) -> (Data, String)? {
        guard let payload = Self.imageFlavours.lazy
            .compactMap({ flavour in
                pasteboard.data(forType: NSPasteboard.PasteboardType(flavour.identifier))
                    .map { ($0, flavour.extension) }
            })
            .first else { return nil }
        return Self.normalised(payload.0, payload.1)
    }

    private func acceptImage(from pasteboard: NSPasteboard) -> Bool {
        guard let payload = imagePayload(on: pasteboard) else {
            lastError = Self.unreadableImage
            return false
        }
        return writeImage(payload.0, extension: payload.1, nameHint: nameHint(on: pasteboard))
    }

    /// The gap between "this is an image" and "these are bytes we can write":
    /// something advertised a flavour `TrayDropKind` recognises and then vended
    /// none of the three we know how to save. Rare, and it used to be silent on
    /// both paths — a drag that opened the notch, was classified as supported,
    /// and then simply did nothing.
    private nonisolated static let log = Logger(subsystem: "com.airlock.app", category: "shelf")
    private static let unreadableDrop = String(localized: "That couldn't be read. Try dragging it again.")

    /// What happened, then the plain cause. The system's own sentence goes to
    /// the log, never to the Shelf (`docs/how-airlock-talks.md`).
    private static func problem(_ what: String, _ error: any Error) -> String {
        log.error("\(what, privacy: .public) \(error.localizedDescription, privacy: .private)")
        return what + " " + PlainProblem.file(error)
    }

    private static let unreadableImage = String(localized: "That picture couldn't be read. Save it first, then drag the file.")

    // MARK: - Messages

    // Named, not inlined, so the state gallery prints the shipping words for
    // states it cannot cause.
    static func couldNotCreate(_ root: URL, _ error: Error) -> String {
        problem(String(localized: "The Shelf's folder couldn't be made, so nothing can go on it yet."), error)
    }
    static func couldNotSaveImage(_ error: Error) -> String {
        problem(String(localized: "The picture couldn't go on the shelf."), error)
    }
    static func couldNotTrash(_ error: Error) -> String {
        problem(String(localized: "That couldn't be moved to the Trash."), error)
    }
    nonisolated static let needsDownloadsAccess =
        String(localized: "Turn on Downloads for Airlock in System Settings › Privacy & Security › Files and Folders.")
    static let airDropNeedsAFile = String(localized: "AirDrop can only send files.")
    static func airDropUnavailable(_ description: String) -> String {
        String(localized: "AirDrop isn't available for \(description).")
    }
    static func couldNotOpen(_ name: String) -> String { String(localized: "Couldn't open \(name).") }
    static let nothingSelectedInFinder = String(localized: "Nothing is selected in Finder.")
    static let finderDidNotAnswer = String(localized: "Finder didn't say what's selected. Try again.")
    /// Finder refused the question. It used to be reported as an empty
    /// selection, which sent people to select files that were already selected.
    static let finderNotAllowed =
        String(localized: "Airlock isn't allowed to see what's selected in Finder. Turn on Finder for Airlock in Privacy & Security › Automation.")

    /// Bytes with no file behind them, turned into one on the shelf.
    ///
    /// Deliberately NOT routed through `TrayIngestPlan`. That machinery is about
    /// taking a file from where it lives, and its whole subtlety — move versus
    /// copy, the recovery when a move half-happens — is about not losing the
    /// original. There is no original here: the pixels exist only on the drag,
    /// so there is nothing a move could empty and nothing it could lose. Both
    /// drop paths land here, so a web image is written the same way whether it
    /// crossed the cutout or the open panel.
    @discardableResult
    private func writeImage(_ data: Data, extension ext: String, nameHint: String?) -> Bool {
        do {
            try layout.ensureExists()
        } catch {
            lastError = Self.problem(String(localized: "The picture couldn't go on the shelf."), error)
            return false
        }

        let payload = Self.normalised(data, ext)
        let name = WorkspaceLayout.uniqueName(
            for: WorkspaceLayout.droppedImageName(hint: nameHint, extension: payload.1),
            existing: Set(items.map(\.name)))
        do {
            try payload.0.write(to: layout.tray.appendingPathComponent(name), options: .atomic)
            // A drop that worked retires the last one's complaint.
            lastError = nil
            reload()
            return true
        } catch {
            lastError = Self.couldNotSaveImage(error)
            return false
        }
    }

    /// Borrow the name from the source URL when there is one — "puppy.jpg" is a
    /// better shelf item than "Dropped image.png".
    private func nameHint(on pasteboard: NSPasteboard) -> String? {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?
            .first?.lastPathComponent
    }

    /// The same decision as `accept(pasteboard:gesture:)`, for the drop path
    /// that has no pasteboard: SwiftUI hands over item providers and nothing
    /// else. `registeredTypeIdentifiers` is the same vocabulary the pasteboard
    /// speaks, so the classifier is the same one and the answer is the same
    /// answer — which is the whole point. This used to take file URLs only, so
    /// a browser image or a Mail attachment dropped on the OPEN panel did
    /// nothing while the identical drag onto the cutout worked.
    ///
    /// Flattened across providers deliberately: a multi-file drag is N
    /// providers all saying `public.file-url`, and `classify` ranks by kind
    /// rather than by count, so one file among them still makes it a file drop.
    @discardableResult
    func accept(providers: [NSItemProvider], gesture: TrayIngestGesture) -> Bool {
        switch TrayDropKind.classify(
            typeIdentifiers: providers.flatMap(\.registeredTypeIdentifiers)) {
        case .files:
            return acceptFiles(from: providers, gesture: gesture)
        case .imageData:
            return acceptImage(from: providers)
        case .webLink, .text, .unknown:
            return false
        }
    }

    /// Bytes off a drag that carries no file — the panel-side twin of
    /// `acceptImage(from pasteboard:)`, landing in the same `writeImage`.
    ///
    /// The data is read rather than the file representation, and that is not an
    /// accident. `loadFileRepresentation` materialises a temp file that AppKit
    /// deletes the moment the completion handler returns, so anything that took
    /// it as an ingest source would be racing the deletion — and the ingest path
    /// now MOVES its source, which turns that race into a lost file rather than
    /// a failed drop. There is no file here to move; there are pixels, and they
    /// get written.
    private func acceptImage(from providers: [NSItemProvider]) -> Bool {
        guard let (provider, flavour) = providers.lazy.compactMap({ provider in
            Self.imageFlavours.lazy
                .first { provider.hasItemConformingToTypeIdentifier($0.identifier) }
                .map { (provider, $0) }
        }).first else {
            lastError = Self.unreadableImage
            return false
        }

        let hint = provider.suggestedName
        let ext = flavour.extension
        provider.loadDataRepresentation(forTypeIdentifier: flavour.identifier) { [weak self] data, error in
            // The reason, not the error: `any Error` is not `Sendable`.
            let reason: String? = error?.localizedDescription
            Task { @MainActor in
                guard let self else { return }
                guard let data else {
                    if let reason { Self.log.error("shelf read: \(reason, privacy: .private)") }
                    self.lastError = Self.unreadableDrop
                    return
                }
                self.writeImage(data, extension: ext, nameHint: hint)
            }
        }
        return true
    }

    /// Finder hands files over as `public.file-url`, which SwiftUI's
    /// `dropDestination(for: URL.self)` does NOT accept — the window declines
    /// the drag and it falls through to whatever is behind the notch. Taking
    /// providers and reading that type explicitly is what actually works, and
    /// matches what the drop catcher registers.
    ///
    /// A provider will not say what it holds until it has loaded it, so the
    /// most AppKit can be told synchronously is "at least one of these is a
    /// file". What it must NOT be told is that the drop worked: this used to
    /// return an unconditional `true` while a provider that produced no URL
    /// returned silently, so a failed drop reported success, left nothing on
    /// the shelf and said nothing. Every load now ends in a tile or in
    /// `lastError`.
    ///
    /// `gesture` is sampled by the caller, at the instant of the drop, and
    /// carried into the completion — a provider answers whenever it feels like
    /// it, and by then the Option key has long since come up.
    private func acceptFiles(from providers: [NSItemProvider], gesture: TrayIngestGesture) -> Bool {
        let fileURL = UTType.fileURL.identifier
        let usable = providers.filter { $0.hasItemConformingToTypeIdentifier(fileURL) }
        guard !usable.isEmpty else { return false }

        for provider in usable {
            provider.loadItem(forTypeIdentifier: fileURL, options: nil) { [weak self] item, error in
                // The payload is a bookmark-style Data more often than a URL.
                let url = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    ?? (item as? URL)
                // The reason, not the error: `any Error` is not `Sendable` and
                // must not cross onto the main actor.
                let reason: String? = error?.localizedDescription
                Task { @MainActor in
                    guard let self else { return }
                    guard let url else {
                        if let reason { Self.log.error("shelf read: \(reason, privacy: .private)") }
                        self.lastError = Self.unreadableDrop
                        return
                    }
                    self.accept(urls: [url], gesture: gesture)
                }
            }
        }
        return true
    }

    /// A file dragged onto the notch or the open Shelf tab moves onto the
    /// shelf: drag something out of Downloads and it leaves Downloads, the way
    /// it would if you had dragged it into a folder. Hold Option and it copies
    /// instead, which is the same escape hatch Finder gives you, and "Copy it"
    /// in Settings › Shelf makes every drop copy (`ShelfDropMode`).
    /// `TrayIngestGesture.fromPointerDrag` and `TrayIngestDisposition.decide`
    /// are where that is written down, and `place(_:)` is what never lets a
    /// move lose the file.
    ///
    /// The seam: `gesture` defaults to `.handoff`, which copies. Non-drag entry
    /// points — `open -a Airlock <file>`, a share sheet, an agent handing us a
    /// path — have no gesture to read intent from and no Option key to escape
    /// with, so taking someone's file on the strength of "it was passed to
    /// Airlock" would be a guess with a destructive wrong answer. Only a caller
    /// that actually watched a drag says otherwise, and it has to say so.
    ///
    /// The answer is what AppKit is told about the drop, so it says only what
    /// is knowable at this instant: these are real file URLs and at least one
    /// of them is going onto the shelf. Whether it SUCCEEDS cannot be answered
    /// here — it runs off the main actor precisely because it can take seconds
    /// — so that half arrives where a person can see it: placeholder tiles
    /// while it runs, and `lastError` if it fails.
    @discardableResult
    func accept(urls: [URL], gesture: TrayIngestGesture = .handoff) -> Bool {
        take(urls: urls, gesture: gesture, onDone: nil) == .keeping
    }

    /// `accept(urls:)`, with the reason when it takes nothing and word of how
    /// the copy went when it does. Two of the refusals are not written to
    /// `lastError`, as they never were: a tile dragged out of the shelf and
    /// let go over it again is not a problem for the Shelf tab to report.
    private func take(urls: [URL], gesture: TrayIngestGesture,
                      onDone: (@MainActor (TrayIngestResult) -> Void)?) -> ShelfDrop {
        guard !urls.isEmpty else { return .refused(Self.unreadableDrop) }
        do {
            try layout.ensureExists()
        } catch {
            let problem = Self.problem(String(localized: "That couldn't go on the shelf."), error)
            lastError = problem
            return .refused(problem)
        }

        let plan = TrayIngestPlan.plan(sources: urls, tray: layout.tray,
                                       existing: Set(items.map(\.name)).union(ingesting),
                                       gesture: gesture)
        // Only what the shelf already owns is left out of a plan.
        guard !plan.isEmpty else { return .refused(ShelfRefusal.alreadyThere(count: urls.count)) }

        let progress = plan.items.map { ShelfProgress($0.disposition == .move ? .moving : .copying) }
        arrive(plan.names, progress)
        Task { [weak self] in
            // A cross-volume move is a copy underneath, so a few GB blocks for
            // as long as the bytes take and a network mount for as long as the
            // mount does — never on the cooperative pool, and never on the main
            // actor, which is where it used to happen with the panel frozen
            // until it finished.
            let result = await BlockingWork.run { Self.ingest(plan, progress: progress) }
            self?.finish(plan, result)
            onDone?(result)
        }
        return .keeping
    }

    /// Runs on whatever thread `BlockingWork` hands it, so it touches nothing
    /// but the plan it was given and reports back as a value. Static and
    /// `nonisolated` for the same reason `directorySize(at:)` is. `progress`
    /// is one per item, in plan order.
    private nonisolated static func ingest(_ plan: TrayIngestPlan, progress: [ShelfProgress]) -> TrayIngestResult {
        var added = 0
        var moved = 0
        var stopped = 0
        var failures: [TrayIngestResult.Failure] = []
        for (item, work) in zip(plan.items, progress) {
            let name = item.source.lastPathComponent
            do {
                if try place(item, progress: work) { moved += 1 }
                added += 1
            } catch ShelfCopy.Failure.stopped {
                stopped += 1
            } catch let ShelfCopy.Failure.noRoom(needed, free) {
                failures.append(.init(name: name, reason: ShelfRoom.refusal(needed: needed, free: free)
                                        ?? PlainProblem.file(POSIXError(.ENOSPC))))
            } catch {
                Self.log.error("shelf add: \(error.localizedDescription, privacy: .private)")
                failures.append(.init(name: name, reason: PlainProblem.file(error)))
            }
        }
        return TrayIngestResult(added: added, moved: moved, failures: failures, stopped: stopped)
    }

    /// Move where it can, copy where it must, and never lose the file.
    /// True when the file was moved, false when it was copied.
    ///
    /// A move on the same disk is a rename: instant, and never onto a name
    /// something already holds (`RENAME_EXCL`). Anything else, another disk
    /// above all, is a copy that can say how far it has got and be stopped
    /// (`ShelfCopy`, review WID-04), and only once every byte is on the shelf
    /// does a move take the original away. So a stop, a failure, a full disk
    /// or a quit half way always leaves the original where it was.
    ///
    /// A source that will not be let go of (inside a mounted DMG, on a
    /// read-only volume, in somebody else's folder) is not a reason to refuse
    /// the drop: it is copied and stays where it was, and the drop counts as
    /// a copy. The shelf gets the file either way.
    ///
    /// It used to be `moveItem`, whose cross-volume move is the same copy
    /// and delete with no way to watch it or stop it, and whose failure half
    /// way needed `TrayMoveRecovery` to tell what was left where. Copying
    /// first and removing after leaves nothing to recover.
    @discardableResult
    nonisolated static func place(_ item: TrayIngestPlan.Item, progress: ShelfProgress) throws -> Bool {
        guard !progress.isStopped else { throw ShelfCopy.Failure.stopped }
        if item.disposition == .move {
            if renamex_np(item.source.path, item.destination.path, UInt32(RENAME_EXCL)) == 0 {
                progress.reached(1)
                return true
            }
            let failure = errno
            // Something holds the name, or the source has gone: copying
            // would fail the same way, so it is said now.
            if failure == EEXIST || failure == ENOENT {
                throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
            }
            // Another disk (EXDEV), or a source this folder won't give up.
        }
        try ShelfCopy.copy(item.source, to: item.destination, progress: progress)
        guard item.disposition == .move else { return false }
        do {
            try FileManager.default.removeItem(at: item.source)
            return true
        } catch {
            Self.log.error("shelf add: original kept: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// SwiftUI's `onDrop` hands over providers and nothing else — no
    /// `NSDraggingInfo`, so no source operation mask.
    ///
    /// **This path used to copy for that reason while the notch above it
    /// moved**, so the same drag did two different things depending on whether
    /// the panel happened to be open (review WID-02). It now follows the same
    /// rule as the catcher: move unless Option is held or Settings › Shelf
    /// says copy (the owner, 2026-12-21). The one thing it still cannot see is
    /// a source that offers copy only, which the catcher copies and this
    /// moves; the badge under the cursor is computed from this same call, so
    /// it says "move" there too rather than promising a copy.
    static func gestureFromPanelDrop() -> TrayIngestGesture {
        .fromPointerDrag(sourceAllowsMove: nil,
                         optionHeld: NSEvent.modifierFlags.contains(.option),
                         dropsCopy: dropsCopy)
    }

    private func finish(_ plan: TrayIngestPlan, _ result: TrayIngestResult) {
        arrived(plan.names)
        // Set, not appended to: a drop that worked clears what the last one
        // complained about, so nobody is left staring at an error about a file
        // that has since arrived.
        lastError = result.message
        // "Moved to the shelf", "Copied to the shelf", or why not, to
        // VoiceOver (review A11Y-03): in the open tab a tile appearing is the
        // only sign. The drop box says the same line, and is said once.
        let note = DropPocketNote.shelfEnded(result)
        Spoken.say(SpokenLine(note.line, note.ok ? .medium : .high))
        if result.added > 0 {
            UsageCounts.shared.record(.used(.shelfDropped))
            FirstStepsModel.shared.note(.dropFile)
        }
        reload()
    }

    // MARK: - Arrivals (review WID-04)

    /// Tiles for `names`, each following its own work.
    private func arrive(_ names: [String], _ progress: [ShelfProgress]) {
        ingesting.append(contentsOf: names)
        for (name, work) in zip(names, progress) {
            arrivalWork[name] = work
            arrivals[name] = work.arrival
        }
        follow()
    }

    /// Their work ended or was stopped: the tiles go, and the file, if it
    /// made it, is the folder's to show.
    private func arrived(_ names: some Sequence<String>) {
        let landed = Set(names)
        ingesting.removeAll { landed.contains($0) }
        for name in landed {
            arrivalWork[name] = nil
            arrivals[name] = nil
            makingJobs[name] = nil
        }
    }

    /// Reads every tile's work at most ten times a second while any is
    /// arriving, and stops when none is.
    private func follow() {
        guard following == nil else { return }
        following = Task { [weak self] in
            while let self, self.followOnce() {
                try? await Task.sleep(for: ShelfArrival.refresh)
            }
        }
    }

    /// One look at the work. False once nothing is arriving.
    private func followOnce() -> Bool {
        guard !arrivalWork.isEmpty else {
            following = nil
            return false
        }
        for (name, work) in arrivalWork {
            let now = work.arrival
            if arrivals[name] != now { arrivals[name] = now }
        }
        return true
    }

    /// The x on a tile still arriving. A copy stops at its next chunk and
    /// leaves nothing behind, the original where it was; drop box work stops
    /// whole, keeping only what it had already made. The tile goes at once.
    func stopArriving(_ name: String) {
        guard let work = arrivalWork[name] else { return }
        work.stop()
        guard let job = makingJobs[name] else { return arrived([name]) }
        job.cancel()
        let together = makingJobs.filter { $0.value == job }.map(\.key)
        for other in together { arrivalWork[other]?.stop() }
        arrived(together)
    }

    // MARK: - Picture copies

    /// A picture dropped on a chip in the format row: a copy in that format
    /// lands on the shelf, and the picture itself stays exactly where it was.
    /// Nothing is moved: the person asked for a JPG of their HEIC, not for
    /// their HEIC to leave the Desktop.
    ///
    /// The same shape as `accept(urls:)`: placeholder tiles while the work runs
    /// off the main actor, then the tiles or a message.
    @discardableResult
    func convert(pasteboard: NSPasteboard, to target: PictureTarget) -> Bool {
        let inputs = PictureConverter.inputs(on: pasteboard)
        guard !inputs.isEmpty else {
            lastError = Self.unreadableDrop
            return false
        }
        do {
            try layout.ensureExists()
        } catch {
            lastError = Self.problem(String(localized: "The copy couldn't go on the shelf."), error)
            return false
        }

        let names = PictureCopyNames.names(for: inputs.map(\.name), target: target,
                                           existing: Set(items.map(\.name)).union(ingesting))
        let progress = names.map { _ in ShelfProgress(.making) }
        arrive(names, progress)
        let tray = layout.tray
        let job = Task { [weak self] in
            let result = await BlockingWork.run {
                PictureConverter.run(inputs, target: target, names: names, tray: tray,
                                     isStopped: { progress.contains { $0.isStopped } })
            }
            self?.finishCopies(names, result, stopped: progress.contains { $0.isStopped })
        }
        // One stop for all of them, as for drop box work.
        for name in names { makingJobs[name] = job }
        return true
    }

    private func finishCopies(_ names: [String], _ result: PictureConversionResult, stopped: Bool) {
        arrived(names)
        // Stopped: the person knows, and a copy not made is not a problem.
        lastError = stopped ? nil : result.message
        reload()
    }

    // MARK: - The drop box's choices

    /// A file dropped on a chip in the drop box: what the chip says lands on
    /// the shelf as new files (or, for "Copy text", on the clipboard), and
    /// what was dragged stays exactly where it was.
    ///
    /// The same shape as `convert`: placeholder tiles while the work runs,
    /// then the tiles or a message.
    /// `onDone` hears how the work went, once the files are on the shelf.
    @discardableResult
    func perform(pasteboard: NSPasteboard, choice: DropChoice,
                 onDone: (@MainActor @Sendable (DropWorkResult) -> Void)? = nil) -> Bool {
        perform(PictureConverter.inputs(on: pasteboard), choice: choice, onDone: onDone)
    }

    /// The drop box's `choice` made from files already on the shelf: what
    /// it makes lands here, and they stay. Notes go to Calls.
    @discardableResult
    func make(_ choice: DropChoice, from urls: [URL]) -> Bool {
        if choice == .notesFromIt {
            guard let url = urls.first, let sendToCalls else { return false }
            sendToCalls(url)
            return true
        }
        let accepted = perform(urls.map(PictureInput.file), choice: choice) { [weak self] result in
            self?.shelfWorkEnded?(result)
        }
        if accepted { shelfWorkStarted?() }
        return accepted
    }

    /// The same for files already on the shelf, or anything else in hand.
    @discardableResult
    func perform(_ inputs: [PictureInput], choice: DropChoice,
                 onDone: (@MainActor @Sendable (DropWorkResult) -> Void)? = nil) -> Bool {
        guard !inputs.isEmpty else {
            lastError = Self.unreadableDrop
            return false
        }
        do {
            try layout.ensureExists()
        } catch {
            lastError = Self.problem(String(localized: "That couldn't go on the shelf."), error)
            return false
        }

        // A copy of the same kind keeps its extension only where this Mac
        // writes that kind back.
        let keeps: Set<String>?, fallback: String
        switch DropWork.kind(of: inputs[0]) {
        case .picture: (keeps, fallback) = (DropReader.keptPictureExtensions, "jpg")
        case .video: (keeps, fallback) = (DropReader.keptVideoExtensions, "mp4")
        default: (keeps, fallback) = (nil, "")
        }
        let names = DropNames.names(for: inputs.map(\.name), choice: choice,
                                    existing: Set(items.map(\.name)).union(ingesting),
                                    keeps: keeps, fallback: fallback)
        let progress = names.map { _ in ShelfProgress(.making) }
        arrive(names, progress)
        let byName = Dictionary(zip(names, progress), uniquingKeysWith: { first, _ in first })
        let tray = layout.tray
        // Where the clipboard is now, so words finished minutes from now
        // don't replace something copied meanwhile (review WID-16).
        let clipboardMark = AirlockCopy.mark
        let job = Task { [weak self] in
            var result = await DropWork.run(inputs, choice: choice, names: names, tray: tray, progress: byName)
            // Stopped from a tile: what was made stays, the rest is not a
            // failure, and nothing goes on the clipboard.
            if progress.contains(where: \.isStopped) {
                result = DropWorkResult(choice: choice, made: result.made, failures: [], stopped: true)
            }
            if let self { result = self.finishDrop(names, result, inputs: inputs, clipboardMark: clipboardMark) }
            onDone?(result)
        }
        for name in names { makingJobs[name] = job }
        return true
    }

    /// The result as it finally landed: words that went into the clipboard
    /// history only say so (`DropWorkResult.keptInHistoryOnly`).
    private func finishDrop(_ names: [String], _ result: DropWorkResult, inputs: [PictureInput],
                            clipboardMark: Int) -> DropWorkResult {
        var result = result
        arrived(names)
        lastError = result.message
        // A recording that couldn't be written out can still go to Calls.
        if result.choice == .writeItOut, let failed = result.failures.first,
           case .file(let url)? = inputs.first(where: { $0.name == failed.name }) {
            lastErrorFix = .sendToCalls(url)
        }
        // Through `AirlockCopy`, the one way Airlock puts words on the
        // clipboard, so the history credits Airlock and not whichever app is
        // in front.
        if let text = result.text {
            result.keptInHistoryOnly = AirlockCopy.putWhenDone(text, since: clipboardMark)
        }
        reload()
        return result
    }

    /// The tray is visible for far longer than any one message is true for, so
    /// the message needs a way out that isn't "drop something else".
    // MARK: - The destinations rail

    /// Only what the shelf owns.
    ///
    /// TWO independent gates, and both are load-bearing:
    ///  1. REACHABILITY — `.trash` and `.downloads` are only ever returned by
    ///     `railDestination(at:)` while a drag-out is in progress, i.e. a drag
    ///     that began on a tile.
    ///  2. OWNERSHIP — every URL must be a direct child of the tray. This holds
    ///     even if (1) is wrong, and the drag-out flag getting stuck ON is a
    ///     failure this code has actually had. It is what makes the guarantee
    ///     structural rather than stateful.
    ///
    /// The shelf holds no references: every ingest is a `moveItem` or a
    /// `copyItem`, so a shelf file is either a duplicate or the user's ONLY
    /// copy — and nothing records which. Both rail verbs therefore treat every
    /// item as possibly-the-only-copy.
    private func shelfURLs(on pasteboard: NSPasteboard) -> [URL] {
        guard case .files = TrayDropKind.classify(
            typeIdentifiers: pasteboard.types?.map(\.rawValue) ?? []) else { return [] }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let owned = TrayShelfOwnership.filter(urls, tray: layout.tray)
        if owned.isEmpty && !urls.isEmpty { lastError = String(localized: "Only things on the shelf can go there.") }
        return owned
    }

    /// Straight to `recycle`, which is the whole point: it goes to the Finder
    /// Trash and never `removeItem`. There is no undo anywhere in this app, so
    /// the Trash IS the undo — a wrong drop is one drag back out of it.
    ///
    /// Never introduce `removeItem`, `trashItem`, or a "skip the Trash for large
    /// files" fast path here.
    @discardableResult
    func trashFromShelf(pasteboard: NSPasteboard) -> Bool {
        lastError = nil
        let urls = shelfURLs(on: pasteboard)
        guard !urls.isEmpty else { return false }
        recycle(urls)
        return true
    }

    @discardableResult
    func moveToDownloads(pasteboard: NSPasteboard) -> Bool {
        lastError = nil
        let urls = shelfURLs(on: pasteboard)
        guard !urls.isEmpty else { return false }
        moveOut(urls)
        return true
    }

    /// The context-menu and VoiceOver route to the same place.
    func moveToDownloads(_ item: TrayItem) {
        lastError = nil
        moveOut([item.url])
    }

    /// A click on a card in the rail (review WID-15). The cards were drawn
    /// as buttons and only ever took a drag, so a click did nothing at all.
    /// Now a click does what a drag there does, to the selected files: send,
    /// move to Downloads, or put in the Trash (recoverable, as the x is).
    /// With nothing selected it says so rather than doing nothing.
    func railPressed(_ destination: TrayRailDestination) {
        let files = chosen
        guard !files.isEmpty else {
            lastError = items.isEmpty ? Self.railNeedsAFile : Self.railNeedsASelection
            return
        }
        lastError = nil
        switch destination {
        case .airDrop: airDrop(files)
        case .downloads: moveOut(files.map(\.url))
        case .trash: remove(files)
        }
    }

    static let railNeedsASelection = String(localized: "Select a file on the shelf first.")
    /// An empty shelf has only the AirDrop card, and nothing to send yet.
    static let railNeedsAFile =
        String(localized: "Drop a file here to AirDrop it — it isn't shelved, and the original stays where it is.")

    private func moveOut(_ urls: [URL]) {
        guard let downloads = try? FileManager.default.url(
            for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        else {
            lastError = String(localized: "Your Downloads folder couldn't be found.")
            return
        }
        // The tile leaves at once and comes BACK if the move fails — the same
        // contract `recycle` has, so a failure is never a file that silently
        // vanished from the shelf.
        let names = urls.map(\.lastPathComponent)
        departing.append(contentsOf: names)
        reload()
        Task { [weak self] in
            let result = await BlockingWork.run { Self.relocate(urls, into: downloads) }
            guard let self else { return }
            let landed = Set(names)
            self.departing.removeAll { landed.contains($0) }
            self.lastError = result.message
            // The message carries the first failure's reason, so the button
            // follows the same one.
            if result.failures.first?.reason == Self.needsDownloadsAccess {
                self.lastErrorFix = .downloadsAccess
            }
            self.reload()
        }
    }

    /// Off the main actor, because this is file I/O.
    ///
    /// **This deliberately does NOT go through `place(_:)`.** That path calls
    /// `removeItem(at: item.destination)` under `.copy(clearingDestination:)`,
    /// which is sound inside a folder Airlock owns and wrong in `~/Downloads` —
    /// the one directory where browsers and mail clients create files at names
    /// they choose, asynchronously. Clearing a destination there can delete
    /// something the user is mid-download.
    ///
    /// The guarantee is `moveItem` itself: it THROWS on an existing file rather
    /// than clobbering. The unique name only avoids the error in the common
    /// case. There is no `replaceItemAt` and no `removeItem` on the destination
    /// anywhere in this function, and there must never be.
    private nonisolated static func relocate(_ urls: [URL],
                                             into directory: URL) -> TrayRelocationResult {
        let manager = FileManager.default
        var moved: [String] = []
        var failures: [TrayRelocationResult.Failure] = []

        for url in urls {
            let name = url.lastPathComponent
            var attempt = 0
            while true {
                attempt += 1
                // A FRESH listing each attempt, and hidden files included — a
                // failed listing does not mean "empty", it means fall through
                // with the plain name and let `moveItem` be the judge.
                let existing = Set((try? manager.contentsOfDirectory(atPath: directory.path)) ?? [])
                let unique = WorkspaceLayout.uniqueName(for: name, existing: existing)
                do {
                    try manager.moveItem(at: url, to: directory.appendingPathComponent(unique))
                    moved.append(name)
                    break
                } catch let error as NSError
                    where error.code == NSFileWriteFileExistsError && attempt < 5 {
                    // Something was created between the listing and the move.
                    // Bounded, so a directory churning faster than we can read it
                    // reports rather than spins.
                    continue
                } catch let error as NSError where error.code == NSFileWriteNoPermissionError {
                    failures.append(.init(name: name, reason: Self.needsDownloadsAccess))
                    break
                } catch {
                    // A cross-volume move can report failure after the rename
                    // landed, so ask the filesystem rather than the error.
                    // `destinationPredated` is false by construction: we only
                    // ever attempt a name the listing said was free, and a name
                    // that was taken throws fileExists above instead.
                    let recovery = TrayMoveRecovery.after(
                        sourceExists: manager.fileExists(atPath: url.path),
                        destinationExists: true,
                        destinationPredated: false)
                    if case .succeeded = recovery {
                        moved.append(name)
                    } else {
                        // `.copy` is REPORTED, never taken: completing a degraded
                        // move by deleting the shelf copy is how a file ends up
                        // in neither place.
                        Self.log.error("shelf move: \(error.localizedDescription, privacy: .private)")
                        failures.append(.init(name: name, reason: PlainProblem.file(error)))
                    }
                    break
                }
            }
        }
        return TrayRelocationResult(moved: moved, failures: failures, destination: String(localized: "Downloads"))
    }

    func dismissError() {
        lastError = nil
    }

    /// The card's button when the problem has a switch: open its pane, and put
    /// the card away — the person is now looking at System Settings.
    func openFix() {
        switch lastErrorFix {
        case .sendToCalls(let url):
            sendToCalls?(url)
        case let fix?:
            if let url = fix.settingsURL { NSWorkspace.shared.open(url) }
        case nil:
            break
        }
        lastError = nil
        onNavigateAway?()
    }

    /// To the Trash, never unlinked — recoverable matters when the same tree is
    /// a workspace you might be mid-thought in.
    func remove(_ item: TrayItem) {
        recycle([item.url])
    }

    func remove(_ items: [TrayItem]) {
        guard !items.isEmpty else { return }
        recycle(items.map(\.url))
    }

    func clear() {
        guard !items.isEmpty else { return }
        recycle(items.map(\.url))
    }

    /// The tile goes first and the file follows. Names are enough to key it:
    /// one folder cannot hold two of them.
    ///
    /// A failure puts the item back rather than leaving a tile that is gone from
    /// the shelf and present on disk — the shelf IS the folder, so the two
    /// disagreeing is the one state it must never be left in.
    private func recycle(_ urls: [URL]) {
        let names = urls.map(\.lastPathComponent)
        departing.append(contentsOf: names)
        reload()
        NSWorkspace.shared.recycle(urls) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                let landed = Set(names)
                self.departing.removeAll { landed.contains($0) }
                // A file that has already gone has left the shelf, which is all
                // this was for: that is not a problem to report.
                if let error, urls.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                    self.lastError = Self.couldNotTrash(error)
                }
                self.reload()
            }
        }
    }

    // MARK: - Selection

    private var order: [String] { items.map(\.id) }

    func press(_ item: TrayItem, modifier: ShelfSelection.Modifier) {
        selection.press(item.id, in: order, modifier: modifier)
    }

    func released(_ item: TrayItem, modifier: ShelfSelection.Modifier) {
        selection.released(item.id, modifier: modifier)
    }

    func clearSelection() {
        guard !selection.selected.isEmpty else { return }
        selection.clear()
    }

    // MARK: - Keys (review WID-08)

    /// The arrow keys on the Shelf: one file chosen, moved like the Finder's
    /// icons, from the last one clicked or chosen.
    func moveSelection(_ direction: PanelKeys.Direction, columns: Int) {
        let ids = order
        let from = selection.anchor.flatMap { ids.firstIndex(of: $0) }
        guard let next = GridCursor.move(from: from, count: ids.count, columns: columns, direction) else { return }
        // A press and a release with no modifier: the selection becomes
        // that one file, whatever was chosen with the pointer before.
        selection.press(ids[next], in: ids, modifier: .none)
        selection.released(ids[next], modifier: .none)
    }

    /// What Return, ⌘⌫ and ⌘C act on: every chosen file, in shelf order.
    var chosen: [TrayItem] {
        items(for: order.filter { selection.contains($0) })
    }

    /// ⌘C: the files themselves on the clipboard, as the Finder copies them,
    /// so ⌘V in a Finder window or a mail pastes the file.
    func copyToClipboard(_ items: [TrayItem]) {
        guard !items.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(items.map { $0.url as NSURL })
    }

    /// A box dragged over the shelf touches `ids`; see `ShelfSelection.boxed`.
    func boxed(_ ids: Set<String>, startingFrom before: Set<String>,
               modifier: ShelfSelection.Modifier) {
        var next = selection
        next.boxed(ids, startingFrom: before, in: order, modifier: modifier)
        // Every pointer move lands here, and most change nothing.
        if next != selection { selection = next }
    }

    /// The files a drag from `item` carries: the whole selection when `item`
    /// is in it, with `item` first.
    func dragged(from item: TrayItem) -> [TrayItem] {
        items(for: selection.dragged(from: item.id, in: order))
    }

    /// The files a menu opened on `item` acts on.
    func targets(for item: TrayItem) -> [TrayItem] {
        items(for: selection.targets(for: item.id, in: order))
    }

    private func items(for ids: [String]) -> [TrayItem] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    func beganDragOut(_ urls: [URL]) {
        onDragOut?(urls)
    }

    /// The end of a drag that started on a tile, and the ONLY route by which a
    /// drag removes anything.
    ///
    /// `operation` is what the destination chose, reported by AppKit once the
    /// drag has resolved — see `TrayTileDragSource`. SwiftUI's `.onDrag` cannot
    /// produce it, which is why the tile no longer uses `.onDrag`: it hands back
    /// an item provider and never says whether the drop happened, so a drag
    /// abandoned over the desktop and a file filed into a folder look identical
    /// from here. Guessing between them deletes files.
    ///
    /// The rule itself is `TrayDragOutcome.decide`, in Core, where it can be
    /// tested. This half is only the two things it needs from the filesystem:
    /// whether the file is still there, and the Trash.
    ///
    /// The file is NOT looked at when the drag ends. Finder answers `move` and
    /// then does the move itself, a few milliseconds later, so a check made at
    /// once finds the file still here, and the Trash step that follows races
    /// Finder for it. Finder usually won, and the shelf said "That couldn't be
    /// moved to the Trash. It's no longer where it was." about a drop that
    /// worked. Had the Trash won, Finder's move would have failed instead.
    ///
    /// Several files dragged together share one answer, and each is checked on
    /// its own: a destination may take some and refuse others.
    func finishedDragOut(_ urls: [URL], operation: TrayDragOperation) {
        // Every answer but move and delete keeps the file, whatever is on disk,
        // so only those two wait.
        guard !urls.isEmpty,
              TrayDragOutcome.decide(operation: operation, sourceExists: true) != .keep else { return }
        let names = urls.map(\.lastPathComponent)
        departing.append(contentsOf: names)
        reload()
        Task { [weak self] in
            try? await Task.sleep(for: Self.destinationSettle)
            let stillHere = await BlockingWork.run { urls.filter { Self.existsOnceReleased($0) } }
            guard let self else { return }
            let leaving = Set(names)
            self.departing.removeAll { leaving.contains($0) }
            // The operation was already found to be move or delete, so a file
            // still here is one the destination copied and expects us to let go.
            if stillHere.isEmpty {
                self.reload()
            } else {
                // Through `recycle`, so a file that left by drag is recoverable
                // from exactly where a file removed by the x is.
                self.recycle(stillHere)
            }
        }
    }

    /// Long enough for a destination to start its own file work after the drag
    /// ends. Finder took 15 to 20 ms on the Mac where the race was seen.
    private static let destinationSettle = Duration.milliseconds(500)

    /// Whether the file is still on the shelf once nobody is moving it.
    ///
    /// Finder holds a coordinated write on a file for as long as it moves it, a
    /// cross-volume copy included, so asking for one of our own waits that out.
    /// If coordination itself fails, the plain answer is the best there is.
    nonisolated static func existsOnceReleased(_ url: URL) -> Bool {
        var exists = false
        var failure: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forDeleting, error: &failure) { settled in
            exists = FileManager.default.fileExists(atPath: settled.path)
        }
        return failure == nil ? exists : FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - Navigation

    /// AirDrop only, not the whole share picker. Every other share destination
    /// is reachable by dragging the item into the app you want, which is the
    /// tray's whole premise — sending to another device is the one thing a drag
    /// genuinely can't do.
    ///
    /// Invoked directly rather than through `NSSharingServicePicker`: the picker
    /// is a popover needing an `NSView` anchor inside a panel that collapses on
    /// hover-out, which would orphan it. AirDrop presents its own window and
    /// needs no anchor.
    /// Dropped straight onto the AirDrop box — send it without shelving it, and
    /// without touching where it came from. Passing through the tray first
    /// would now MOVE something you were only ever routing to another device:
    /// the file would leave its folder as a side effect of sending it.
    @discardableResult
    func airDrop(pasteboard: NSPasteboard) -> Bool {
        let urls: [URL]
        switch TrayDropKind.classify(typeIdentifiers: pasteboard.types?.map(\.rawValue) ?? []) {
        case .files:
            urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        case .imageData:
            // Nothing on disk to send yet, so stage it outside the tray.
            urls = stageImageForSending(from: pasteboard).map { [$0] } ?? []
        case .webLink, .text, .unknown:
            lastError = Self.airDropNeedsAFile
            return false
        }
        guard !urls.isEmpty else { return false }
        return send(urls, describedAs: urls.count == 1 ? urls[0].lastPathComponent : String(localized: "\(urls.count) items"))

    }

    private func stageImageForSending(from pasteboard: NSPasteboard) -> URL? {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentic-notch-airdrop", isDirectory: true)
        guard let (data, ext) = imagePayload(on: pasteboard),
              (try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)) != nil
        else { return nil }
        let url = staging.appendingPathComponent(
            WorkspaceLayout.droppedImageName(hint: nameHint(on: pasteboard), extension: ext))
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    func airDrop(_ item: TrayItem) {
        send([item.url], describedAs: item.name)
    }

    func airDrop(_ items: [TrayItem]) {
        guard let first = items.first else { return }
        guard items.count > 1 else { return airDrop(first) }
        send(items.map(\.url), describedAs: String(localized: "these files"))
    }

    @discardableResult
    private func send(_ urls: [URL], describedAs description: String) -> Bool {
        guard let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else {
            lastError = Self.airDropUnavailable(description)
            return false
        }
        // An accessory app is never frontmost, so without this the AirDrop
        // window opens behind whatever you were looking at.
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
        onNavigateAway?()
        return true
    }

    /// Opens the item in whatever owns its type — a folder opens in Finder.
    /// `onNavigateAway` for the same reason the other two have it: the app that
    /// comes forward would otherwise leave the panel pinned behind it.
    func open(_ item: TrayItem) {
        guard NSWorkspace.shared.open(item.url) else {
            lastError = Self.couldNotOpen(item.name)
            return
        }
        onNavigateAway?()
    }

    func reveal(_ item: TrayItem) {
        reveal([item])
    }

    func reveal(_ items: [TrayItem]) {
        guard !items.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url))
        onNavigateAway?()
    }

    /// Each file in whatever owns its type, as a double-click on a Finder
    /// selection does. One that will not open says so and the rest still do.
    func open(_ items: [TrayItem]) {
        var opened = false
        for item in items {
            if NSWorkspace.shared.open(item.url) {
                opened = true
            } else {
                lastError = Self.couldNotOpen(item.name)
            }
        }
        if opened { onNavigateAway?() }
    }

    /// Take whatever is selected in Finder, without a drag.
    ///
    /// **The shelf had exactly one way in.** A drag is fine when your hand is
    /// already on the file, and useless when the panel is open and Finder is
    /// behind it — the drop target is a 640pt panel that collapses when you
    /// leave it, so the gesture you need is the one you cannot perform. This is
    /// the same ingest path a drop takes (`accept(urls:)`), so nothing about
    /// what lands on the shelf differs by how it got there.
    ///
    /// `.handoff` rather than `.move`: a selection you did not drag is one you
    /// probably did not mean to remove from where it was.
    func addFinderSelection() async {
        switch Self.finderPick(await AppleScriptClient.performList(Self.finderSelectionScript)) {
        case .files(let urls):
            _ = accept(urls: urls, gesture: .handoff)
        case let .problem(sentence, fix):
            lastError = sentence
            lastErrorFix = fix
        }
    }

    /// Every file selected in Finder, as a list of paths, one item each.
    ///
    /// **It used to ask for `POSIX path of (selection as alias list)`**, which
    /// Finder can answer for one file only: with two or more it is an error,
    /// and the shelf said "Nothing is selected in Finder" over files plainly
    /// selected (review WID-01). And it read the answer as one string split
    /// on ", ", which would have cut "Report, final.pdf" in two. Now each
    /// path is its own item in a list, read item by item.
    static let finderSelectionScript =
        "tell application \"Finder\" to set picked to selection as alias list\n" + pathsOfPicked

    /// The half of `finderSelectionScript` that needs no Finder, so a test
    /// can run it on files of its own.
    static let pathsOfPicked = """
        set paths to {}
        repeat with pickedItem in picked
            set end of paths to POSIX path of (contents of pickedItem)
        end repeat
        return paths
        """

    /// What "Add selection" does with Finder's answer.
    enum FinderPick: Equatable {
        case files([URL])
        case problem(String, TrayFix?)
    }

    static func finderPick(_ outcome: AppleScriptClient.ListOutcome) -> FinderPick {
        switch outcome {
        case .ok(let paths):
            let urls = paths.filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0) }
            return urls.isEmpty ? .problem(nothingSelectedInFinder, nil) : .files(urls)
        case .failed(let code) where code == AppleScriptClient.notPermitted:
            // Refused is not empty.
            return .problem(finderNotAllowed, .finderAutomation)
        case .failed:
            // An empty selection is an empty list now, so any other failure
            // is Finder's, never the person's.
            return .problem(finderDidNotAnswer, nil)
        }
    }

    func openFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([layout.tray])
        onNavigateAway?()
    }
}

