import Foundation

/// One call as a list needs it: what it is called, when it was, how long,
/// its app, how many to-dos and people, how much room it takes. None of
/// what was said is in it.
///
/// Lists are drawn from these (the notch's Calls tab, the calls window's
/// list, the count in Settings), so opening one reads a small index rather
/// than every call's whole `meeting.json` (review CALL-14). The whole record
/// is read for the call being looked at, and by search.
public struct CallListing: Codable, Equatable, Sendable, Identifiable {
    /// The call's folder name under the meetings folder.
    public let folder: String
    /// The record without its words, its voices or its sealed part: enough
    /// to name the call (`MeetingFiles.title(of:)`, worked out as it is
    /// drawn, so a change of the Mac's language reads right), to draw its
    /// tile and to say when it was.
    public let record: MeetingRecord
    /// The last line heard, sealed lines included (`MeetingRecord.lastHeard`):
    /// where a call the notes never finished ends on a list.
    public let lastHeard: Date
    /// How many people were on it (`CallPeople.count`).
    public let people: Int
    /// Unticked to-dos on the notes page (`CallsCard.openTodos`).
    public let todos: Int
    /// Whether the notes page is written.
    public let hasNotes: Bool
    /// Every file in the call's folder together, in bytes: what deleting it
    /// gives back.
    public var bytes: Int64
    /// Changes whenever the call's record or notes page does: what a copy
    /// read from them (search's) is told to be stale by. Empty outside the
    /// index.
    public var stamp: String = ""

    public var id: String { folder }

    /// From a whole record, as the index makes it, and as the gallery and
    /// tests do without a disk.
    public init(folder: String, record: MeetingRecord, page: String?, bytes: Int64 = 0) {
        self.folder = folder
        self.record = Self.skeleton(of: record)
        lastHeard = record.lastHeard
        people = CallPeople.count(of: record)
        todos = CallsCard.openTodos(in: page)
        hasNotes = page != nil
        self.bytes = bytes
    }

    /// The call's name, as the list and its header say it.
    public var title: String { MeetingFiles.title(of: record) }

    /// Where the call ends on a list: its end, a recording's length, or for
    /// one the notes never finished, its last line heard.
    public var shownEnd: Date { record.shownEnd ?? lastHeard }

    /// How long it lasted, in seconds, as the list sorts "Longest first".
    public var seconds: TimeInterval { max(0, shownEnd.timeIntervalSince(record.startedAt)) }

    /// What of a record a list keeps.
    static func skeleton(of record: MeetingRecord) -> MeetingRecord {
        var kept = MeetingRecord(bundleID: record.bundleID, appName: record.appName, site: record.site,
                                 startedAt: record.startedAt, endedAt: record.endedAt,
                                 event: record.event, droppedAt: record.droppedAt,
                                 recording: record.recording, topic: record.topic,
                                 startedOn: record.startedOn, stoppedAtLimit: record.stoppedAtLimit)
        kept.givenTitle = record.givenTitle
        return kept
    }
}

/// The index of the meetings folder: one `CallListing` per call, each kept
/// with the size and date of the two files it was read from. A call whose
/// files have not changed since is not read again; one that has, is.
///
/// Kept in a hidden folder inside the meetings folder (`folderName`),
/// readable only by you like everything else there. It holds names and
/// times, never what was said. Losing it costs one slow read, which writes
/// it again: it is a shortcut, never the record. The folders stay the truth.
///
/// A folder of its own, not a file beside the calls: the meetings folder is
/// watched (the notch's Calls tab, the desktop widget's to-dos), and a file
/// written there would be one more change to read the calls again for.
public enum MeetingIndex {
    public static let folderName = ".index"
    public static let fileName = "calls.json"

    /// Where the index of the calls in `root` is.
    public static func url(in root: URL) -> URL {
        root.appendingPathComponent(folderName, isDirectory: true).appendingPathComponent(fileName)
    }
    /// Bumped when what a listing holds changes: an index from another
    /// version is read again from the folders.
    static let version = 1

    /// The size and date of one file, which say whether it changed.
    struct FileStamp: Codable, Equatable, Sendable {
        let size: Int64
        let modified: Double
    }

    /// One folder in the index: the stamps of its record and notes page, and
    /// its listing, or nil for a record that can't be read (so it is not
    /// tried again until it changes).
    struct Entry: Codable, Equatable, Sendable {
        let record: FileStamp
        let notes: FileStamp?
        let listing: CallListing?

        var stampText: String {
            [record.size, Int64(record.modified * 1000), notes?.size ?? -1, Int64((notes?.modified ?? 0) * 1000)]
                .map(String.init).joined(separator: "-")
        }
    }

    struct File: Codable, Sendable {
        var version: Int
        var calls: [String: Entry]
    }

    /// Every call in `root` that a list shows (readable, and not a short
    /// call waiting to be removed), newest first, and how many records had
    /// to be read for it: none when nothing changed since the last look.
    static func refresh(root: URL) -> (listings: [CallListing], read: Int) {
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let indexURL = url(in: root)
        let old = load(indexURL)
        var fresh: [String: Entry] = [:]
        var listings: [CallListing] = []
        var read = 0
        let store = MeetingStore(root: root)
        for folder in folders {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let name = folder.lastPathComponent
            let files = (try? manager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [])) ?? []
            var bytes: Int64 = 0
            var recordStamp: FileStamp?
            var notesStamp: FileStamp?
            for file in files {
                let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = Int64(values?.fileSize ?? 0)
                bytes += size
                let stamp = FileStamp(size: size,
                                      modified: values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)
                switch file.lastPathComponent {
                case MeetingFiles.recordName: recordStamp = stamp
                case MeetingFiles.notesName: notesStamp = stamp
                default: break
                }
            }
            guard let recordStamp else { continue }
            var entry: Entry
            if let known = old[name], known.record == recordStamp, known.notes == notesStamp {
                entry = known
            } else {
                read += 1
                let listing = store.loadRecord(in: folder).map {
                    CallListing(folder: name, record: $0, page: store.notesPage(in: folder))
                }
                entry = Entry(record: recordStamp, notes: notesStamp, listing: listing)
            }
            fresh[name] = entry
            if var listing = entry.listing, listing.record.droppedAt == nil {
                listing.bytes = bytes
                listing.stamp = entry.stampText
                listings.append(listing)
            }
        }
        // Sizes and stamps are not kept: they are read fresh on every look.
        let kept = fresh.mapValues { entry in
            Entry(record: entry.record, notes: entry.notes, listing: entry.listing.map { listing in
                var listing = listing
                listing.bytes = 0
                listing.stamp = ""
                return listing
            })
        }
        if kept != old, manager.fileExists(atPath: root.path) { save(kept, to: indexURL) }
        return (newestFirst(listings), read)
    }

    /// Newest first by when the call began. Two calls begun in the same
    /// second keep a fixed order (the later folder name, "… 2", first).
    public static func newestFirst(_ listings: [CallListing]) -> [CallListing] {
        listings.sorted {
            $0.record.startedAt != $1.record.startedAt
                ? $0.record.startedAt > $1.record.startedAt
                : $0.folder > $1.folder
        }
    }

    private static func load(_ url: URL) -> [String: Entry] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(File.self, from: data), file.version == version else { return [:] }
        return file.calls
    }

    private static func save(_ calls: [String: Entry], to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(File(version: version, calls: calls)) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // A shortcut: the next look reads the folders again.
        }
    }
}

extension MeetingStore {
    /// Every call a list shows, newest first, from the index
    /// (`MeetingIndex`): only calls whose files changed since the last look
    /// are read again. The words are not in it; `loadRecord` reads them for
    /// the call being looked at.
    public func listings() -> [CallListing] {
        MeetingIndex.refresh(root: root).listings
    }

    /// What the meetings folder holds, for Settings: how many calls, and
    /// how much room they take.
    public struct Holding: Equatable, Sendable {
        public let calls: Int
        public let bytes: Int64

        public init(calls: Int, bytes: Int64) {
            self.calls = calls
            self.bytes = bytes
        }

        public init(_ listings: [CallListing]) {
            self.init(calls: listings.count, bytes: listings.reduce(0) { $0 + $1.bytes })
        }

        /// "214 calls, 38 MB, kept until you delete them."; "No calls yet."
        /// for none.
        public func line(locale: Locale = .current) -> String {
            guard calls > 0 else { return String(localized: "No calls yet.") }
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            return calls == 1
                ? String(localized: "1 call, \(size), kept until you delete it.")
                : String(localized: "\(calls) calls, \(size), kept until you delete them.")
        }
    }

    public func holding() -> Holding {
        Holding(listings())
    }

    /// Where the calls are, in words a person can follow in Finder: "your
    /// home folder › Airlock › Meetings", or the whole path when the folder
    /// is somewhere else.
    public func place(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let homePath = home.standardizedFileURL.path
        let path = root.standardizedFileURL.path
        guard path.hasPrefix(homePath + "/") else { return path }
        let parts = path.dropFirst(homePath.count + 1).split(separator: "/").map(String.init)
        return ([String(localized: "your home folder")] + parts).joined(separator: " › ")
    }
}
