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

    var id: String { url.path }
    var name: String { url.lastPathComponent }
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
    init(previewing items: [TrayItem], ingesting: [String] = [], lastError: String? = nil,
         lastErrorFix: TrayFix? = nil, layout: WorkspaceLayout) {
        self.layout = layout
        self.items = items
        self.ingesting = ingesting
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
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey],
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
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey])
            let modified = values?.contentModificationDate ?? .distantPast
            let isDirectory = values?.isDirectory ?? false
            // Folders are legitimate shelf items — a dropped folder should not
            // silently vanish — but `fileSize` is nil for them, which is why one
            // read "Zero KB" with files inside. Their size comes from a walk.
            let measured = isDirectory ? directorySizes[Self.sizeKey(url, modified)] : nil
            let size = isDirectory ? (measured ?? 0) : Int64(values?.fileSize ?? 0)
            return TrayItem(url: url, size: size, modified: modified, isDirectory: isDirectory,
                            sizeIsKnown: !isDirectory || measured != nil)
        }
        // Newest first: the thing you just dropped is the thing you want.
        .sorted { $0.modified > $1.modified }

        guard next != items else { return }
        items = next
        selection.keep(only: next.map(\.id))
        onChange?()
        measureDirectories()
    }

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
        problem(String(localized: "The picture couldn't go on the Shelf."), error)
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
            lastError = Self.problem(String(localized: "The picture couldn't go on the Shelf."), error)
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

    /// A file dragged onto the CUTOUT moves onto the shelf: drag something out
    /// of Downloads and it leaves Downloads, the way it would if you had
    /// dragged it into a folder. Hold Option and it copies instead, which is
    /// the same escape hatch Finder gives you. `TrayIngestDisposition.decide`
    /// is where that is written down, and `place(_:)` is what never lets a move
    /// lose the file. A drop on the open panel copies — that seam cannot see
    /// the source's operation mask, so it does not claim one
    /// (`gestureFromPanelDrop`).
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
            let problem = Self.problem(String(localized: "That couldn't go on the Shelf."), error)
            lastError = problem
            return .refused(problem)
        }

        let plan = TrayIngestPlan.plan(sources: urls, tray: layout.tray,
                                       existing: Set(items.map(\.name)).union(ingesting),
                                       gesture: gesture)
        // Only what the shelf already owns is left out of a plan.
        guard !plan.isEmpty else { return .refused(ShelfRefusal.alreadyThere(count: urls.count)) }

        ingesting.append(contentsOf: plan.names)
        Task { [weak self] in
            // A cross-volume move is a copy underneath, so a few GB blocks for
            // as long as the bytes take and a network mount for as long as the
            // mount does — never on the cooperative pool, and never on the main
            // actor, which is where it used to happen with the panel frozen
            // until it finished.
            let result = await BlockingWork.run { Self.ingest(plan) }
            self?.finish(plan, result)
            onDone?(result)
        }
        return .keeping
    }

    /// Runs on whatever thread `BlockingWork` hands it, so it touches nothing
    /// but the plan it was given and reports back as a value. Static and
    /// `nonisolated` for the same reason `directorySize(at:)` is.
    private nonisolated static func ingest(_ plan: TrayIngestPlan) -> TrayIngestResult {
        var added = 0
        var failures: [TrayIngestResult.Failure] = []
        for item in plan.items {
            do {
                try place(item)
                added += 1
            } catch {
                Self.log.error("shelf add: \(error.localizedDescription, privacy: .private)")
                failures.append(TrayIngestResult.Failure(name: item.source.lastPathComponent,
                                                         reason: PlainProblem.file(error)))
            }
        }
        return TrayIngestResult(added: added, failures: failures)
    }

    /// Move where it can, copy where it must, and never lose the file.
    ///
    /// `moveItem` fails for a source the user cannot remove — inside a mounted
    /// DMG, on a read-only volume, in somebody else's directory — and that is
    /// not a reason to refuse the drop. It falls back to copying and counts as
    /// a success with the original left where it was: the shelf gets the file
    /// either way, and the difference is only whether the source still has it.
    ///
    /// The recovery itself is decided in Core (`TrayMoveRecovery`), from what
    /// the two paths look like afterwards rather than from the error, because
    /// a cross-volume move is a copy-then-delete underneath and can fail in the
    /// middle. `predated` is sampled BEFORE the attempt for one reason: it is
    /// the only way to tell our own half-written debris, which is safe to
    /// clear, from a file that was already sitting there, which is not.
    private nonisolated static func place(_ item: TrayIngestPlan.Item) throws {
        let manager = FileManager.default
        guard item.disposition == .move else {
            try manager.copyItem(at: item.source, to: item.destination)
            return
        }
        let predated = manager.fileExists(atPath: item.destination.path)
        do {
            try manager.moveItem(at: item.source, to: item.destination)
        } catch let moveFailure {
            switch TrayMoveRecovery.after(
                sourceExists: manager.fileExists(atPath: item.source.path),
                destinationExists: manager.fileExists(atPath: item.destination.path),
                destinationPredated: predated) {
            case .succeeded:
                return
            case let .copy(clearingDestination):
                if clearingDestination { try? manager.removeItem(at: item.destination) }
                // The copy's own error, not the move's: it is the one that
                // actually stopped the file arriving.
                try manager.copyItem(at: item.source, to: item.destination)
            case .giveUp:
                throw moveFailure
            }
        }
    }

    /// SwiftUI's `onDrop` hands over providers and nothing else — no
    /// `NSDraggingInfo`, so no source operation mask. **So this path copies.**
    ///
    /// That is a real difference from the cutout, which moves, and it is the
    /// honest one. "The source will let this go" is not knowable here, and the
    /// old reading — Option is not held, therefore move — turned that gap into
    /// an assumption: a source offering copy only got a `.move` badge on the
    /// panel and had its file taken. `place(_:)` recovering from a refused
    /// `moveItem` does not undo that, because a move the source ALLOWS but the
    /// user never asked for succeeds, and the file is gone from where they left
    /// it. The shelf does not lose files, so unknown is copy.
    ///
    /// The modifier is read anyway, and passed on: it costs nothing, it keeps
    /// this the same question `DropCatcherView.gesture(of:)` asks, and it is
    /// the half that stays true if a future seam can see a mask.
    static func gestureFromPanelDrop() -> TrayIngestGesture {
        .fromPointerDrag(sourceAllowsMove: nil,
                         optionHeld: NSEvent.modifierFlags.contains(.option))
    }

    private func finish(_ plan: TrayIngestPlan, _ result: TrayIngestResult) {
        let landed = Set(plan.names)
        ingesting.removeAll { landed.contains($0) }
        // Set, not appended to: a drop that worked clears what the last one
        // complained about, so nobody is left staring at an error about a file
        // that has since arrived.
        lastError = result.message
        if result.added > 0 {
            UsageCounts.shared.record(.used(.shelfDropped))
            FirstStepsModel.shared.note(.dropFile)
        }
        reload()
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
            lastError = Self.problem(String(localized: "The copy couldn't go on the Shelf."), error)
            return false
        }

        let names = PictureCopyNames.names(for: inputs.map(\.name), target: target,
                                           existing: Set(items.map(\.name)).union(ingesting))
        ingesting.append(contentsOf: names)
        let tray = layout.tray
        Task { [weak self] in
            let result = await BlockingWork.run {
                PictureConverter.run(inputs, target: target, names: names, tray: tray)
            }
            self?.finishCopies(names, result)
        }
        return true
    }

    private func finishCopies(_ names: [String], _ result: PictureConversionResult) {
        let landed = Set(names)
        ingesting.removeAll { landed.contains($0) }
        lastError = result.message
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
        return perform(urls.map(PictureInput.file), choice: choice)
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
            lastError = Self.problem(String(localized: "That couldn't go on the Shelf."), error)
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
        ingesting.append(contentsOf: names)
        let tray = layout.tray
        Task { [weak self] in
            let result = await DropWork.run(inputs, choice: choice, names: names, tray: tray)
            self?.finishDrop(names, result, inputs: inputs)
            onDone?(result)
        }
        return true
    }

    private func finishDrop(_ names: [String], _ result: DropWorkResult, inputs: [PictureInput]) {
        let landed = Set(names)
        ingesting.removeAll { landed.contains($0) }
        lastError = result.message
        // A recording that couldn't be written out can still go to Calls.
        if result.choice == .writeItOut, let failed = result.failures.first,
           case .file(let url)? = inputs.first(where: { $0.name == failed.name }) {
            lastErrorFix = .sendToCalls(url)
        }
        if let text = result.text {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        reload()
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
        if owned.isEmpty && !urls.isEmpty { lastError = String(localized: "Only things on the Shelf can go there.") }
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
        let script = "tell application \"Finder\" to get POSIX path of (selection as alias list)"
        let outcome = await AppleScriptClient.perform(script)
        // Refused is not empty. Any OTHER failure still reads as nothing
        // selected, because that is what an empty selection looks like here:
        // Finder cannot take the POSIX path of an empty list, and says so.
        if outcome.isNotPermitted {
            lastError = Self.finderNotAllowed
            lastErrorFix = .finderAutomation
            return
        }
        guard case .ok(let output?) = outcome, !output.isEmpty else {
            lastError = Self.nothingSelectedInFinder
            return
        }
        let urls = output
            .components(separatedBy: ", ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else {
            lastError = Self.nothingSelectedInFinder
            return
        }
        _ = accept(urls: urls, gesture: .handoff)
    }

    func openFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([layout.tray])
        onNavigateAway?()
    }
}

