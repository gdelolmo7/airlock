import Foundation

/// Reads and writes a call's folder under `~/Airlock/Meetings/`.
///
/// Every file is written whole and atomically, and readable only by you
/// (0600, folders 0700): what was said on a call is at least as private as
/// what is on the clipboard. `AIRLOCK_WORKSPACE` moves the root, for tests.
public struct MeetingStore: Sendable {
    public let root: URL

    public init(root: URL = WorkspaceLayout.resolve().meetings) {
        self.root = root
    }

    /// A new folder for a call, never one that already exists: two calls in
    /// the same minute in the same app get "… 2".
    public func makeFolder(for record: MeetingRecord, timeZone: TimeZone = .current) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let existing = Set((try? manager.contentsOfDirectory(atPath: root.path)) ?? [])
        let name = WorkspaceLayout.uniqueName(for: MeetingFiles.folderName(for: record, timeZone: timeZone),
                                              existing: existing)
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// The record and the readable transcript, together. Called after every
    /// new line, so what is on disk is never more than a sentence behind.
    public func saveTranscript(_ record: MeetingRecord, in folder: URL,
                               timeZone: TimeZone = .current) throws {
        try saveRecord(record, in: folder)
        try write(Data(MeetingFiles.transcript(of: record, timeZone: timeZone).utf8),
                  to: folder.appendingPathComponent(MeetingFiles.transcriptName))
    }

    private func saveRecord(_ record: MeetingRecord, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(encoder.encode(record), to: folder.appendingPathComponent(MeetingFiles.recordName))
    }

    /// Who wrote the notes (`MeetingNotesWriter`), put in the record on
    /// disk: the record in hand may be older than names given since.
    public func saveNotesWriter(_ writer: MeetingNotesWriter?, in folder: URL) throws {
        guard var record = loadRecord(in: folder), record.notesWriter != writer else { return }
        record.notesWriter = writer
        try saveRecord(record, in: folder)
    }

    /// The name the notes gave the meeting (`MeetingRecord.topic`), put in
    /// the record on disk and the transcript's heading. Nil leaves the one
    /// it has: notes that name nothing do not take a name away.
    public func saveTopic(_ topic: String?, in folder: URL, timeZone: TimeZone = .current) throws {
        guard let topic = MeetingNotes.title(topic), var record = loadRecord(in: folder),
              record.topic != topic else { return }
        record.topic = topic
        try saveTranscript(record, in: folder, timeZone: timeZone)
    }

    /// The notes page as it is now, kept beside the new one about to take
    /// its place, under a name of its own that is never written over
    /// (`MeetingFiles.earlierNotesName`). Its name, or nil when there were
    /// no notes to keep.
    @discardableResult
    public func keepEarlierNotes(in folder: URL) throws -> String? {
        guard let page = notesPage(in: folder) else { return nil }
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        let name = MeetingFiles.earlierNotesName(existing: existing)
        try write(Data(page.utf8), to: folder.appendingPathComponent(name))
        return name
    }

    /// The notes page, and the page as it was written, with the line that
    /// says they will be written online (`MeetingFiles.waitingLine`) put
    /// right for `writer`: changed, or gone when nothing waits any more.
    public func setWaitingLine(for writer: MeetingNotesWriter?, in folder: URL) throws {
        for name in [Self.notesAsWrittenName, MeetingFiles.notesName] {
            let url = folder.appendingPathComponent(name)
            guard let page = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let kept = MeetingFiles.withWaitingLine(page, for: writer)
            if kept != page { try write(Data(kept.utf8), to: url) }
        }
    }

    /// Both pages with the waiting line turned into the one that says the
    /// tries are over (`MeetingFiles.withGaveUpLine`).
    public func setGaveUpLine(in folder: URL) throws {
        for name in [Self.notesAsWrittenName, MeetingFiles.notesName] {
            let url = folder.appendingPathComponent(name)
            guard let page = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let kept = MeetingFiles.withGaveUpLine(page)
            if kept != page { try write(Data(kept.utf8), to: url) }
        }
    }

    /// Both pages without the line that says how much of the call the
    /// notes cover (`MeetingFiles.withoutCoverLine`): the call is whole now.
    public func dropCoverLine(in folder: URL) throws {
        for name in [Self.notesAsWrittenName, MeetingFiles.notesName] {
            let url = folder.appendingPathComponent(name)
            guard let page = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let kept = MeetingFiles.withoutCoverLine(page)
            if kept != page { try write(Data(kept.utf8), to: url) }
        }
    }

    /// Both pages without the line that says they will be written online.
    public func dropWaitingLine(in folder: URL) throws {
        try setWaitingLine(for: nil, in: folder)
    }

    /// The notes, with the names given to voices put in (`MeetingNaming`),
    /// from the record on disk rather than any copy of it in hand: names
    /// given while the notes were being written must not be lost. The page
    /// as it was written is kept beside it, hidden, for naming again.
    public func saveNotes(_ page: String, in folder: URL) throws {
        try write(Data(page.utf8), to: folder.appendingPathComponent(Self.notesAsWrittenName))
        let named = loadRecord(in: folder).map { MeetingNaming.apply($0, to: page) } ?? page
        try write(Data(named.utf8), to: folder.appendingPathComponent(MeetingFiles.notesName))
    }

    /// The notes as the model wrote them, before any names were put in.
    public static let notesAsWrittenName = ".Notes as written.md"

    /// Names given after the meeting (`MeetingRecord.name`), saved: the
    /// record, the transcript and the notes all call each voice by its name
    /// from now on. The notes are named again from the page as it was
    /// written; notes from before names existed are that page already.
    public func saveNames(of record: MeetingRecord, in folder: URL,
                          timeZone: TimeZone = .current) throws {
        // A record read before the notes were written has no writer and no
        // title from them yet: the ones on disk are kept.
        var record = record
        if record.notesWriter == nil || record.topic == nil, let saved = loadRecord(in: folder) {
            record.notesWriter = record.notesWriter ?? saved.notesWriter
            record.topic = record.topic ?? saved.topic
        }
        let before = loadRecord(in: folder)
        try saveTranscript(record, in: folder, timeZone: timeZone)
        let kept = folder.appendingPathComponent(Self.notesAsWrittenName)
        let page = notesPage(in: folder)
        let written = (try? String(contentsOf: kept, encoding: .utf8)) ?? page
        guard let written else { return }
        if !FileManager.default.fileExists(atPath: kept.path) {
            try write(Data(written.utf8), to: kept)
        }
        // The person's own edits are kept: only what Airlock wrote is
        // named again from the page as written (`MeetingPageEdit.renamed`).
        let named = if let page, let before {
            MeetingPageEdit.renamed(page, written: written, from: before, to: record)
        } else {
            MeetingNaming.apply(record, to: written)
        }
        try write(Data(named.utf8), to: folder.appendingPathComponent(MeetingFiles.notesName))
    }

    /// The page as Airlock wrote it, names not yet put in, or nil for notes
    /// from before it was kept.
    public func writtenNotes(in folder: URL) -> String? {
        try? String(contentsOf: folder.appendingPathComponent(Self.notesAsWrittenName), encoding: .utf8)
    }

    /// Whether the notes page is not the one Airlock wrote, with the names
    /// given since: the person changed it, here or in a text editor.
    public func notesWereEdited(in folder: URL) -> Bool {
        guard let page = notesPage(in: folder), let written = writtenNotes(in: folder) else { return false }
        return page != (loadRecord(in: folder).map { MeetingNaming.apply($0, to: written) } ?? written)
    }

    /// The page as the person changed it in the notes window: the notes
    /// file only. The page as written stays, for going back to it.
    public func saveEditedNotes(_ page: String, in folder: URL) throws {
        try write(Data(page.utf8), to: folder.appendingPathComponent(MeetingFiles.notesName))
    }

    /// "Back to what Airlock wrote": the page as written, with today's
    /// names put in, in place of the person's edits. The page with the edits
    /// is returned, for undoing it; nil when there is nothing to go back to.
    @discardableResult
    public func restoreWrittenNotes(in folder: URL) throws -> String? {
        guard let written = writtenNotes(in: folder), let page = notesPage(in: folder) else { return nil }
        let named = loadRecord(in: folder).map { MeetingNaming.apply($0, to: written) } ?? written
        try write(Data(named.utf8), to: folder.appendingPathComponent(MeetingFiles.notesName))
        return page
    }

    /// The name the person gave the call, in the record, the transcript's
    /// heading and both notes pages' title. Empty gives the call back the
    /// name it had.
    public func saveGivenTitle(_ title: String, in folder: URL, timeZone: TimeZone = .current) throws {
        guard var record = loadRecord(in: folder) else { return }
        let title = title.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        record.givenTitle = title.isEmpty ? nil : title
        try saveTranscript(record, in: folder, timeZone: timeZone)
        let heading = MeetingFiles.title(of: record, inFile: true)
        for name in [Self.notesAsWrittenName, MeetingFiles.notesName] {
            let url = folder.appendingPathComponent(name)
            guard let page = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let renamed = MeetingPageEdit.retitled(page, as: heading)
            if renamed != page { try write(Data(renamed.utf8), to: url) }
        }
    }

    /// A word on "Check these words" answered for the call in `folder`
    /// (`MeetingWordCheck`): its line comes off the list in both notes
    /// files, and with `use` every way it was heard reads `best`, in them
    /// and in the transcript. `listed` is the guess on the list when the
    /// person typed `best` instead. `record` is the one in hand when the
    /// app holds it, else the one on disk. Returns the record as saved.
    @discardableResult
    public func checkWord(_ best: String, heard: [String], use: Bool, listed: String? = nil,
                          in folder: URL, record held: MeetingRecord? = nil,
                          timeZone: TimeZone = .current) throws -> MeetingRecord? {
        var record = held ?? loadRecord(in: folder)
        let forms = MeetingWordCheck.forms(heard, listed: listed, best: best)
        if use, var changed = record, MeetingWordCheck.use(best, for: forms, in: &changed) > 0 {
            if changed.notesWriter == nil || changed.topic == nil, let saved = loadRecord(in: folder) {
                changed.notesWriter = changed.notesWriter ?? saved.notesWriter
                changed.topic = changed.topic ?? saved.topic
            }
            try saveTranscript(changed, in: folder, timeZone: timeZone)
            record = changed
        }
        for name in [Self.notesAsWrittenName, MeetingFiles.notesName] {
            let file = folder.appendingPathComponent(name)
            guard let page = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let answered = MeetingWordCheck.answer(page, best: best, heard: heard, use: use, listed: listed)
            if answered != page { try write(Data(answered.utf8), to: file) }
        }
        return record
    }

    /// The record in a folder, or nil when it is missing or unreadable.
    public func loadRecord(in folder: URL) -> MeetingRecord? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(MeetingFiles.recordName))
        else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MeetingRecord.self, from: data)
    }

    /// What the notes file says, or nil before it is written.
    public func notesPage(in folder: URL) -> String? {
        try? String(contentsOf: folder.appendingPathComponent(MeetingFiles.notesName), encoding: .utf8)
    }

    /// The record in a folder while it is kept: nil as well for a call that
    /// ended too short to keep (`MeetingRecord.droppedAt`), whose folder is
    /// on its way out.
    public func keptRecord(in folder: URL) -> MeetingRecord? {
        guard let record = loadRecord(in: folder), record.droppedAt == nil else { return nil }
        return record
    }

    /// Every call that has notes or a transcript, newest first, for the notes
    /// window. A folder without a readable record is not a call's, and one
    /// too short to keep is not listed while it waits to be removed.
    public func calls() -> [(folder: URL, record: MeetingRecord)] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { folder in keptRecord(in: folder).map { (folder, $0) } }
            .sorted { $0.record.startedAt > $1.record.startedAt }
    }

    /// A to-do ticked (or unticked) on the desktop widget, written into the
    /// call's page. Only when the box at that place still holds the same
    /// to-do: an edited page wins and the tick is dropped (`false`). The page
    /// as written gets the same box, so naming the voices later keeps it.
    @discardableResult
    public func tick(_ tick: DeskTick) throws -> Bool {
        guard tick.isPlainFolder else { return false }
        let folder = root.appendingPathComponent(tick.folder, isDirectory: true)
        guard keptRecord(in: folder) != nil, let page = notesPage(in: folder),
              let ticked = DeskTodos.ticking(page, index: tick.index, text: tick.text, done: tick.done)
        else { return false }
        if ticked != page {
            try write(Data(ticked.utf8), to: folder.appendingPathComponent(MeetingFiles.notesName))
        }
        let kept = folder.appendingPathComponent(Self.notesAsWrittenName)
        if let written = try? String(contentsOf: kept, encoding: .utf8),
           let keptTicked = DeskTodos.ticking(written, index: tick.index, text: nil, done: tick.done),
           keptTicked != written {
            try write(Data(keptTicked.utf8), to: kept)
        }
        return true
    }

    /// Removes a call's folder and everything in it. Only ever a folder right
    /// inside the root: anything else is refused, whatever path it is handed.
    public func remove(_ folder: URL) throws {
        let target = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard target.deletingLastPathComponent().path == root.standardizedFileURL.resolvingSymlinksInPath().path,
              !target.lastPathComponent.hasPrefix(".") else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.removeItem(at: target)
    }

    /// How a call's folder went (`trash`).
    public enum Removal: Equatable, Sendable {
        /// In the Mac's Trash, where it can be put back.
        case trashed
        /// The Trash wouldn't take it (a disk without one), so it was removed.
        case removed
    }

    /// Puts a call's folder in the Trash rather than deleting it: a short
    /// call dropped by rule still holds words somebody said, and "Keep it"
    /// is only offered for a couple of minutes. Removed outright only when
    /// the Trash can't take it. The same folders as `remove`, and no others.
    /// - `moveToTrash`: the Mac's Trash in the app, a stand-in in tests.
    @discardableResult
    public func trash(_ folder: URL,
                      moveToTrash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
        throws -> Removal {
        let target = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard target.deletingLastPathComponent().path == root.standardizedFileURL.resolvingSymlinksInPath().path,
              !target.lastPathComponent.hasPrefix(".") else {
            throw CocoaError(.fileWriteNoPermission)
        }
        do {
            try moveToTrash(target)
            return .trashed
        } catch {
            try FileManager.default.removeItem(at: target)
            return .removed
        }
    }

    /// Folders whose notes were never finished: the app quit or crashed with
    /// a call still being written down. Their transcripts are complete up to
    /// that moment and deserve a summary rather than being left half done.
    public func unfinishedFolders() -> [URL] {
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles])) ?? []
        return folders.filter { folder in
            guard let record = loadRecord(in: folder) else { return false }
            let hasNotes = manager.fileExists(atPath: folder.appendingPathComponent(MeetingFiles.notesName).path)
            return record.endedAt == nil || !hasNotes
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
