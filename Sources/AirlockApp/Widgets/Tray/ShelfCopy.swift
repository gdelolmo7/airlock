import AirlockCore
import Foundation
import Synchronization

/// How far one tile's work has got, and whether the person stopped it
/// (review WID-04). Written by the work, off the main actor, as often as it
/// likes; read by the shelf at most ten times a second.
final class ShelfProgress: Sendable {
    private struct State {
        var verb: ShelfArrival.Verb
        var total: Int64 = 0
        var fraction: Double?
        var stopped = false
    }

    private let state: Mutex<State>
    /// Told after every count of bytes landed, on the thread doing the
    /// copy. Only the tests listen, to stop a copy half way on cue.
    private let heard: (@Sendable (ShelfProgress) -> Void)?

    init(_ verb: ShelfArrival.Verb, heard: (@Sendable (ShelfProgress) -> Void)? = nil) {
        state = Mutex(State(verb: verb))
        self.heard = heard
    }

    /// What the tile says now.
    var arrival: ShelfArrival {
        state.withLock { ShelfArrival(verb: $0.verb, fraction: $0.fraction) }
    }

    var isStopped: Bool { state.withLock { $0.stopped } }

    /// The x on the tile. The work sees it at its next step and leaves
    /// nothing half made behind.
    func stop() { state.withLock { $0.stopped = true } }

    /// Bytes to come, once they are known.
    func expect(_ total: Int64) {
        state.withLock { state in
            state.total = max(total, 0)
            state.fraction = 0
        }
    }

    /// Bytes landed so far, out of `expect`'s.
    func landed(_ done: Int64) {
        state.withLock { state in
            guard state.total > 0 else { return }
            state.fraction = min(max(Double(done) / Double(state.total), 0), 1)
        }
        heard?(self)
    }

    /// Work that says how far it is in its own terms: a film's export.
    func reached(_ fraction: Double) {
        state.withLock { $0.fraction = min(max(fraction, 0), 1) }
    }
}

/// Copying a file or folder onto the shelf in a way that can say how far it
/// has got and be stopped half way, which `FileManager.copyItem` can do
/// neither of. `copyfile(3)`, as Finder's own copies are, with the same
/// result: a clone where the disk can, metadata kept, links copied as links.
///
/// **Written whole under a hidden name beside the shelf, then renamed onto
/// its own.** So the shelf never shows half a file: not while it copies (the
/// folder is watched), not after a stop, and not after a quit or a crash in
/// the middle, whose leftovers `sweep` clears at the next start.
enum ShelfCopy {
    enum Failure: Error, Equatable {
        /// The person pressed the x.
        case stopped
        /// The shelf's disk can't hold it: bytes needed and free.
        case noRoom(needed: Int64, free: Int64)
    }

    /// The hidden names a copy is written under.
    static let arrivingPrefix = ".airlock-arriving-"

    /// `source` to `destination`, which must not exist yet. Throws `.stopped`
    /// when `progress` is stopped, having removed everything it wrote.
    static func copy(_ source: URL, to destination: URL, progress: ShelfProgress,
                     clone: Bool = true) throws {
        let manager = FileManager.default
        guard !progress.isStopped else { throw Failure.stopped }
        let total = size(of: source)
        progress.expect(total)
        let shelf = destination.deletingLastPathComponent()
        if let free = freeSpace(at: shelf), total > free, !(clone && clonesFree(source, into: shelf)) {
            throw Failure.noRoom(needed: total, free: free)
        }

        let hidden = shelf.appendingPathComponent(arrivingPrefix + UUID().uuidString)
        let context = Context(progress)
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB),
                           unsafeBitCast(callback, to: UnsafeRawPointer.self))
        let opaque = Unmanaged.passRetained(context)
        defer { opaque.release() }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), opaque.toOpaque())

        var flags = COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL
        if clone { flags |= COPYFILE_CLONE }
        let result = copyfile(source.path, hidden.path, state, copyfile_flags_t(flags))
        let failure = errno

        // A stop is the person's, whatever copyfile answered: it reports
        // success for a copy its callback ended.
        if progress.isStopped {
            try? manager.removeItem(at: hidden)
            throw Failure.stopped
        }
        guard result == 0 else {
            try? manager.removeItem(at: hidden)
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        // Onto its own name, never over anything that took it meanwhile.
        guard renamex_np(hidden.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            let failure = errno
            try? manager.removeItem(at: hidden)
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        progress.landed(total)
    }

    /// Leftovers of copies a quit or a crash cut short. Only ever the hidden
    /// names `copy` writes, so nothing anybody put on the shelf is touched.
    static func sweep(_ shelf: URL) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: shelf.path) else { return }
        for name in names where name.hasPrefix(arrivingPrefix) {
            try? manager.removeItem(at: shelf.appendingPathComponent(name))
        }
    }

    /// Bytes in a file, or in every file inside a folder.
    static func size(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey])
        guard values?.isDirectory == true, values?.isSymbolicLink != true else {
            return Int64(values?.fileSize ?? 0)
        }
        guard let files = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let child as URL in files {
            let child = try? child.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard child?.isRegularFile == true else { continue }
            total += Int64(child?.fileSize ?? 0)
        }
        return total
    }

    /// A copy on the same disk as the shelf, where that disk clones files
    /// (APFS): it takes no room until either copy changes, so it is never
    /// refused for room the disk doesn't need.
    static func clonesFree(_ source: URL, into directory: URL) -> Bool {
        guard let from = try? source.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier,
              let to = try? directory.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsFileCloningKey]),
              to.volumeSupportsFileCloning == true, let shelfDisk = to.volumeIdentifier
        else { return false }
        return from.isEqual(shelfDisk)
    }

    /// What the disk holding `directory` has free for something the person
    /// asked for, or nil when it won't say.
    static func freeSpace(at directory: URL) -> Int64? {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// One copy's running count, for the C callback, which captures nothing.
    /// Only ever touched on the thread `copyfile` runs on.
    private final class Context {
        let progress: ShelfProgress
        /// Bytes in files already finished.
        var finished: Int64 = 0

        init(_ progress: ShelfProgress) { self.progress = progress }
    }

    /// Called by `copyfile` as it goes: a chunk of a file copied, or a file
    /// finished (inside a folder, or the one file). A cloned file sends no
    /// chunks, so a finished file counts its own size.
    private static let callback: copyfile_callback_t = { what, stage, state, source, _, context in
        guard let context else { return COPYFILE_CONTINUE }
        let copy = Unmanaged<Context>.fromOpaque(context).takeUnretainedValue()
        if copy.progress.isStopped { return COPYFILE_QUIT }
        switch (what, stage) {
        case (COPYFILE_COPY_DATA, COPYFILE_PROGRESS):
            var copied: off_t = 0
            copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
            copy.progress.landed(copy.finished + Int64(copied))
        case (COPYFILE_RECURSE_FILE, COPYFILE_FINISH):
            var info = stat()
            if let source, lstat(source, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG {
                copy.finished += Int64(info.st_size)
            }
            copy.progress.landed(copy.finished)
        default:
            break
        }
        return COPYFILE_CONTINUE
    }
}
