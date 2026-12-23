import AirlockCore
import Foundation
import Synchronization
import os

/// Does what a chip in the drop box says, off the main actor, and says how it
/// went (`DropWorkResult`). Each kind of file has its own worker
/// (`DropPictureWork`, `DropPDFWork`, `DropMediaWork`, `DropDocumentWork`,
/// `DropBundleWork`); this picks the one for each item and writes what it
/// makes.
///
/// The same promises as `PictureConverter`, for every kind: what was dragged
/// is read and nothing else, and a result is written whole somewhere private
/// and then moved onto a name nothing holds, so the shelf never shows half a
/// film and nothing on it is ever replaced.
enum DropWork {
    /// Why one item gave nothing, said through `DropWorkResult`'s sentences.
    enum Failure: Error {
        case unreadable, unwritable, noWords, noSpeech, noSubject, noSound, alreadySmall
        /// Nothing moved for `DropWorkWatch.stuckAfter` (`watched`).
        case stuck
    }

    private static let log = Logger(subsystem: "com.airlock.app", category: "shelf")

    /// `names` are `DropNames`', one per file or folder the choice writes.
    /// `progress` is each name's tile on the shelf: work that knows how far
    /// it has got says so there (review WID-04).
    ///
    /// Stopped from the shelf, the task running this is cancelled: the item
    /// being made is thrown away whole, the ones after it are never started,
    /// and what was already made stays.
    static func run(_ inputs: [PictureInput], choice: DropChoice, names: [String],
                    tray: URL, progress: [String: ShelfProgress] = [:]) async -> DropWorkResult {
        switch choice {
        case .picture(let format):
            return await BlockingWork.run {
                let result = PictureConverter.run(inputs, target: .format(format), names: names, tray: tray,
                                                  isStopped: { progress.values.contains { $0.isStopped } })
                return DropWorkResult(choice: choice, made: result.made, failures: result.failures)
            }
        case .onePDF:
            guard let name = names.first else { return DropWorkResult(choice: choice, made: 0, failures: []) }
            return await one(choice, name: name, tray: tray) { destination in
                try await BlockingWork.run { Result { try DropPDFWork.join(inputs, at: destination) } }.get()
            }
        case .zip:
            guard let name = names.first else { return DropWorkResult(choice: choice, made: 0, failures: []) }
            return await one(choice, name: name, tray: tray) { destination in
                try await BlockingWork.run { Result { try DropBundleWork.zip(inputs, at: destination) } }.get()
            }
        case .copyText:
            return await copyText(inputs)
        case .writeItOut:
            return await writeOut(inputs, names: names, tray: tray)
        default:
            return await each(inputs, choice: choice, names: names, tray: tray, progress: progress)
        }
    }

    /// One result made from every item: one PDF, one zip.
    private static func one(_ choice: DropChoice, name: String, tray: URL,
                            _ body: (URL) async throws -> Void) async -> DropWorkResult {
        do {
            try await write(to: tray.appendingPathComponent(name), body)
            return DropWorkResult(choice: choice, made: 1, failures: [])
        } catch {
            return DropWorkResult(choice: choice, made: 0, failures: [.init(name: name, reason: reason(error))])
        }
    }

    /// One result per item, each written on its own: a film that can't be
    /// read leaves the other two made.
    private static func each(_ inputs: [PictureInput], choice: DropChoice, names: [String],
                             tray: URL, progress: [String: ShelfProgress]) async -> DropWorkResult {
        var made = 0
        var failures: [TrayIngestResult.Failure] = []
        for (input, name) in zip(inputs, names) {
            if Task.isCancelled { break }
            do {
                try await write(to: tray.appendingPathComponent(name)) { destination in
                    try await make(choice, from: input, at: destination, progress: progress[name])
                }
                made += 1
            } catch {
                log.error("drop box: \(String(describing: choice), privacy: .public) gave nothing: \(String(describing: error), privacy: .public)")
                failures.append(.init(name: input.name, reason: reason(error)))
            }
        }
        return DropWorkResult(choice: choice, made: made, failures: failures)
    }

    /// What one item becomes, by what it is.
    private static func make(_ choice: DropChoice, from input: PictureInput, at destination: URL,
                             progress: ShelfProgress?) async throws {
        let kind = kind(of: input)
        switch (choice, kind) {
        case (.smaller, .picture):
            try await blocking { try DropPictureWork.smaller(input, at: destination) }
        case (.cutOut, .picture):
            try await blocking { try DropPictureWork.cutOut(input, at: destination) }
        case (.noLocation, .picture):
            try await blocking { try DropPictureWork.withoutLocation(input, at: destination) }
        case (.pages(let format), .pdf):
            try await blocking { try DropPDFWork.pages(of: url(input), as: format, into: destination) }
        case (.splitPages, .pdf):
            try await blocking { try DropPDFWork.split(url(input), into: destination) }
        case (.smaller, .pdf):
            try await blocking { try DropPDFWork.smaller(url(input), at: destination) }
        case (.textFile, .pdf):
            try await blocking { try plainText(DropPDFWork.text(of: url(input)), at: destination) }
        case (.textFile, .document):
            try await blocking { try plainText(DropDocumentWork.text(of: url(input)), at: destination) }
        case (.documentPDF, .document):
            try await blocking { try DropDocumentWork.pdf(of: url(input), at: destination) }
        case (.rtf, .document):
            try await blocking { try DropDocumentWork.rtf(of: url(input), at: destination) }
        case (.mp4, .video):
            try await DropMediaWork.mp4(url(input), at: destination, progress: progress)
        case (.smaller, .video):
            try await DropMediaWork.smaller(url(input), at: destination, progress: progress)
        case (.noSound, .video):
            try await DropMediaWork.withoutSound(url(input), at: destination, progress: progress)
        case (.gif, .video):
            try await DropMediaWork.gif(of: url(input), at: destination, progress: progress)
        case (.soundOnly, .video), (.audio(.m4a), .audio):
            try await DropMediaWork.m4a(url(input), at: destination, progress: progress)
        case (.audio(let format), .audio):
            try await DropMediaWork.pcm(url(input), as: format, at: destination)
        case (.nameInOrder, _):
            try FileManager.default.copyItem(at: url(input), to: destination)
        default:
            // The offer never puts a chip under a kind it can't serve; a
            // drag that changed between the box opening and the drop can.
            throw Failure.unreadable
        }
    }

    /// The words in everything dragged, for the clipboard, in drag order and
    /// a blank line apart.
    private static func copyText(_ inputs: [PictureInput]) async -> DropWorkResult {
        var parts: [String] = []
        var failures: [TrayIngestResult.Failure] = []
        for input in inputs {
            do {
                let words: String = try await BlockingWork.run {
                    Result { () throws -> String in
                        switch kind(of: input) {
                        case .picture: return try DropPictureWork.text(in: input)
                        case .pdf: return try DropPDFWork.text(of: url(input))
                        case .document: return try DropDocumentWork.text(of: url(input))
                        default: throw Failure.unreadable
                        }
                    }
                }.get()
                let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { parts.append(trimmed) }
            } catch {
                failures.append(.init(name: input.name, reason: reason(error)))
            }
        }
        if parts.isEmpty, failures.isEmpty, let first = inputs.first {
            failures.append(.init(name: first.name, reason: DropWorkResult.noWords))
        }
        return DropWorkResult(choice: .copyText, made: 0, failures: failures,
                              text: parts.isEmpty ? nil : parts.joined(separator: "\n\n"))
    }

    /// What is said in every recording or film dragged: a text file each on
    /// the shelf, named in `names`, and all of it for the clipboard, in drag
    /// order and a blank line apart. One that can't be heard leaves the
    /// others' words. Each is `watched`, so one stuck never hangs the rest.
    private static func writeOut(_ inputs: [PictureInput], names: [String], tray: URL) async -> DropWorkResult {
        var parts: [String] = []
        var made = 0
        var failures: [TrayIngestResult.Failure] = []
        for (input, name) in zip(inputs, names) {
            if Task.isCancelled { break }
            do {
                switch kind(of: input) {
                case .audio, .video: break
                default: throw Failure.unreadable
                }
                let file = try url(input)
                let words = try await watched { beat in try await DropMediaWork.writtenOut(file, beat: beat) }
                let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw Failure.noSpeech }
                try await write(to: tray.appendingPathComponent(name)) { destination in
                    try await blocking { try plainText(trimmed, at: destination) }
                }
                parts.append(trimmed)
                made += 1
            } catch {
                log.error("drop box: write it out gave nothing: \(String(describing: error), privacy: .public)")
                failures.append(.init(name: input.name, reason: reason(error)))
            }
        }
        return DropWorkResult(choice: .writeItOut, made: made, failures: failures,
                              text: parts.isEmpty ? nil : parts.joined(separator: "\n\n"))
    }

    /// `body`, given a beat to call as it moves, and given up with `.stuck`
    /// once nothing has moved for `DropWorkWatch.stuckAfter`. The work is
    /// cancelled then but not waited for: a call into Apple's speech engine
    /// that is stuck may never hear the cancel, and waiting for it is the
    /// hang this exists to end.
    ///
    /// Time is counted on the suspending clock, so a Mac asleep mid-job
    /// doesn't count as the job standing still. The limit is only ever
    /// changed by the tests.
    static func watched<T: Sendable>(
        stuckAfter limit: Duration = .seconds(DropWorkWatch.stuckAfter),
        _ body: @escaping @Sendable (_ beat: @escaping @Sendable () -> Void) async throws -> T
    ) async throws -> T {
        let watch = Watch()
        // Stopped from the shelf (review WID-04): the work is cancelled and
        // answered for at once, like a stuck one, and not waited for either.
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let work = Task {
                    do { watch.end(continuation, .success(try await body { watch.beat() })) }
                    catch { watch.end(continuation, .failure(error)) }
                }
                watch.onCancel {
                    work.cancel()
                    watch.end(continuation, .failure(CancellationError()))
                }
                // Sleeps until the limit after the last sign, and again while
                // signs keep coming; stopped as soon as the work answers.
                watch.keep(Task {
                    while !watch.isOver {
                        let deadline = watch.lastSign.advanced(by: limit)
                        if Watch.clock.now >= deadline {
                            log.error("drop box: nothing moved for \(DropWorkWatch.stuckMinutes, privacy: .public) minutes, stopped")
                            work.cancel()
                            watch.end(continuation, .failure(Failure.stuck))
                            return
                        }
                        try? await Watch.clock.sleep(until: deadline)
                    }
                })
            }
        } onCancel: {
            watch.cancel()
        }
    }

    /// When `watched` work last moved, and whether it has been answered.
    /// Only ever answered once: by the work or by the watch, whichever
    /// first, and the answer stops the watch's own task.
    private final class Watch: Sendable {
        static let clock = SuspendingClock()
        private let state = Mutex((lastSign: clock.now, over: false, watcher: Task<Void, Never>?.none,
                                   cancelled: false, cancelAction: (@Sendable () -> Void)?.none))

        var lastSign: SuspendingClock.Instant { state.withLock { $0.lastSign } }
        var isOver: Bool { state.withLock { $0.over } }

        func beat() { state.withLock { $0.lastSign = Self.clock.now } }

        func keep(_ watcher: Task<Void, Never>) {
            let over = state.withLock { state -> Bool in
                if !state.over { state.watcher = watcher }
                return state.over
            }
            if over { watcher.cancel() }
        }

        /// What a cancel does, once the work exists; at once if the cancel
        /// came first.
        func onCancel(_ action: @escaping @Sendable () -> Void) {
            let already = state.withLock { state -> Bool in
                if !state.cancelled { state.cancelAction = action }
                return state.cancelled
            }
            if already { action() }
        }

        func cancel() {
            let action = state.withLock { state -> (@Sendable () -> Void)? in
                defer { state.cancelled = true; state.cancelAction = nil }
                return state.cancelAction
            }
            action?()
        }

        func end<T: Sendable>(_ continuation: CheckedContinuation<T, any Error>, _ result: Result<T, any Error>) {
            let (first, watcher) = state.withLock { state in
                defer { state.over = true; state.watcher = nil; state.cancelAction = nil }
                return (!state.over, state.watcher)
            }
            guard first else { return }
            continuation.resume(with: result)
            watcher?.cancel()
        }
    }

    // MARK: - Shared

    static func kind(of input: PictureInput) -> DropSource {
        switch input {
        case .file(let url): return DropReader.source(of: url)
        case .data: return .picture(nil)
        }
    }

    /// Everything but a picture off a web page is a file.
    static func url(_ input: PictureInput) throws -> URL {
        guard case .file(let url) = input else { throw Failure.unreadable }
        return url
    }

    static func plainText(_ words: String, at destination: URL) throws {
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.noWords }
        try Data((trimmed + "\n").utf8).write(to: destination)
    }

    private static func blocking(_ body: @escaping @Sendable () throws -> Void) async throws {
        try await BlockingWork.run { Result { try body() } }.get()
    }

    /// `PictureConverter.write`, for work that waits on AVFoundation: written
    /// whole beside the shelf, then moved onto a name nothing holds.
    private static func write(to destination: URL, _ body: (URL) async throws -> Void) async throws {
        let manager = FileManager.default
        let scratch = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: destination, create: true)
        defer { try? manager.removeItem(at: scratch) }
        let temporary = scratch.appendingPathComponent(destination.lastPathComponent)
        try await body(temporary)
        // Stopped while it was being made: thrown away with the scratch
        // folder, never put on the shelf.
        try Task.checkCancellation()
        try manager.moveItem(at: temporary, to: destination)
    }

    private static func reason(_ error: any Error) -> String {
        switch error {
        case let failure as Failure:
            switch failure {
            case .unreadable: return DropWorkResult.unreadable
            case .unwritable: return DropWorkResult.unwritable
            case .noWords: return DropWorkResult.noWords
            case .noSpeech: return DropWorkResult.noSpeech
            case .noSubject: return DropWorkResult.noSubject
            case .noSound: return DropWorkResult.noSound
            case .alreadySmall: return DropWorkResult.alreadySmall
            case .stuck: return DropWorkResult.stuck
            }
        case let failure as PictureConverter.Failure:
            return failure == .unreadable ? DropWorkResult.unreadable : DropWorkResult.unwritable
        default:
            log.error("drop box: \(error.localizedDescription, privacy: .private)")
            return PlainProblem.file(error)
        }
    }
}
