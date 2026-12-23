import AirlockCore
import Foundation

/// A Free call's locked part (`LockedPart`), looked after: on Pro
/// its key is asked of the licence server's `/unlock` and the call is opened
/// on the Mac; on any plan, it is removed at the end of its week. What is
/// done is `CallUnlock`'s; this only carries it out.
///
/// What leaves the Mac is the licence token and the call's sealed key, never
/// a word: the lines are opened here, with the key that comes back. Neither
/// key is kept or logged, and the log (`MeetingDiagnostics`) says only what
/// kind of answer came.
///
/// It looks at launch, when the plan changes, and every hour, and never at a
/// call the notes still hold (`MeetingNotesModel.isHolding`): those are the
/// notes' to write, and the next look takes them.
///
/// **Nothing goes without a word.** The day before a part is removed the
/// Mac says so, once (`CallUnlock.warns`, kept as `LockedPart.warnedAt`),
/// and when one goes that was never warned about, it says that instead.
/// On a paid plan a part that hasn't opened keeps why on its page
/// (`LockedPart.problem`), and is kept past its week while the reason may
/// still clear (`CallUnlock.step`).
@MainActor
final class CallUnlockService {
    static let shared = CallUnlockService()

    /// Calls the server said won't open, by folder name, so they aren't
    /// asked about again. They are still removed at the end of their week.
    static let givenUpKey = "meetings.callLock.givenUp"
    /// How long one request may take.
    nonisolated static let timeout: TimeInterval = 30
    static let every: Duration = .seconds(3_600)

    var plan: () -> PlanSnapshot = { .free }
    var access: () -> (endpoint: URL, token: String)? = { nil }
    var isHolding: (URL) -> Bool = { _ in false }
    /// Calls were opened or removed: what shows them reads them again.
    var onChanged: () -> Void = {}
    var now: () -> Date = { Date() }
    /// Says a notice about the call in the folder of that name, which a
    /// click on it opens.
    var notify: (CallUnlock.Notice, String) -> Void = { notice, folder in
        Notifications.post(title: notice.title, body: notice.body,
                           identifier: Notifications.ID.callLock(folder), opensCall: folder)
    }

    typealias Transport = @Sendable (_ body: Data, _ endpoint: URL) async -> CallUnlockWire.Reply

    private let defaults: UserDefaults
    private let store: MeetingStore
    private let transport: Transport
    private var looking: Task<Void, Never>?
    private var again = false
    private var sweep: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, store: MeetingStore = MeetingStore(),
         transport: Transport? = nil) {
        self.defaults = defaults
        self.store = store
        self.transport = transport ?? { await CallUnlockService.send($0, to: $1) }
    }

    /// Looks now and then every hour.
    func start() {
        guard sweep == nil else { return }
        sweep = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: Self.every)
            }
        }
    }

    /// One look over every call, done by the time this returns. Asked for
    /// while one is going, one more follows it, so a plan bought meanwhile
    /// is seen.
    func look() async {
        if let looking {
            again = true
            await looking.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            repeat {
                again = false
                await round()
            } while again
        }
        looking = task
        await task.value
        looking = nil
    }

    private func round() async {
        let store = store
        let calls = await Task.detached(priority: .utility) { store.calls() }.value
        var givenUp = Set(defaults.stringArray(forKey: Self.givenUpKey) ?? [])
        var changed = false
        // Why the round stopped asking: the same is true of every call
        // after it, and each one's page says so.
        var stopped: CallUnlock.Problem?
        for (folder, found) in calls where found.locked != nil && !isHolding(folder) {
            var record = found
            let name = folder.lastPathComponent
            // The day before it goes: said once, and kept that it was.
            if CallUnlock.warns(record, plan: plan(), now: now()) {
                record.locked?.warnedAt = now()
                if save(record, in: folder, saying: "said it goes tomorrow") {
                    notify(CallUnlock.goesTomorrow(record), name)
                    changed = true
                } else {
                    record = found
                }
            }
            switch CallUnlock.step(for: record, plan: plan(), now: now(), givenUp: givenUp.contains(name)) {
            case .nothing:
                continue
            case .remove:
                let warned = record.locked?.warnedAt != nil
                record.locked?.removeIfDue(at: now())
                if save(record, in: folder, saying: "removed at the end of its week") {
                    changed = true
                    // Never both: the day before, or now.
                    if !warned { notify(CallUnlock.wasRemoved(record), name) }
                }
                givenUp.remove(name)
            case .ask:
                guard let part = record.locked else { continue }
                if let stopped {
                    changed = keep(stopped, on: record, in: folder) || changed
                    continue
                }
                guard let access = access() else { continue }
                let bodies = CallUnlockWire.requestBodies(token: access.token, part: part)
                guard !bodies.isEmpty else { continue }
                // One request per key: a call the app was relaunched during
                // has a key for each stretch (`LockedPart.moreKeys`). The
                // first answer that isn't a key decides.
                var keys: [Data] = []
                var refused: CallUnlockWire.Reply?
                for body in bodies {
                    let answer = await transport(body, access.endpoint)
                    MeetingDiagnostics.log("call lock: asked, \(answer.logName)")
                    guard case .key(let key) = answer else {
                        refused = answer
                        break
                    }
                    keys.append(key)
                }
                let reply = refused ?? .key(keys[0])
                // Read again: names may have been given while the server
                // answered, or the call taken up again.
                guard !isHolding(folder), let fresh = store.loadRecord(in: folder), fresh.locked == part else { continue }
                record = fresh
                let outcome = refused.map { CallUnlock.apply($0, to: &record) } ?? CallUnlock.apply(keys: keys, to: &record)
                let problem = CallUnlock.problem(after: reply, outcome: outcome)
                switch outcome {
                case .opened(let minutes):
                    if save(record, in: folder, saying: "opened, \(minutes) min") {
                        changed = true
                        // Whole now: its page stops saying it covers the
                        // first 60 minutes.
                        do { try store.dropCoverLine(in: folder) } catch {
                            MeetingDiagnostics.log("call lock: cover line not dropped: \(error.localizedDescription)")
                        }
                    }
                case .removed:
                    changed = save(record, in: folder, saying: "removed, the server says its week is over") || changed
                case .givenUp:
                    givenUp.insert(name)
                    if let problem { changed = keep(problem, on: record, in: folder) || changed }
                case .stop, .later:
                    stopped = problem
                    if let problem { changed = keep(problem, on: record, in: folder) || changed }
                }
            }
        }
        // Only folders still here are remembered.
        let names = Set(calls.map { $0.folder.lastPathComponent })
        defaults.set(givenUp.intersection(names).sorted(), forKey: Self.givenUpKey)
        if changed { onChanged() }
    }

    /// Keeps why the part didn't open, for the call's page. True when that
    /// is news.
    private func keep(_ problem: CallUnlock.Problem, on record: MeetingRecord, in folder: URL) -> Bool {
        guard record.locked != nil, record.locked?.problem != problem else { return false }
        var record = record
        record.locked?.problem = problem
        return save(record, in: folder, saying: "not opened (\(problem.rawValue)), said on its page")
    }

    private func save(_ record: MeetingRecord, in folder: URL, saying what: String) -> Bool {
        do {
            try store.saveTranscript(record, in: folder)
            MeetingDiagnostics.log("call lock: \(what)")
            return true
        } catch {
            MeetingDiagnostics.log("call lock: save FAILED: \(error.localizedDescription)")
            return false
        }
    }

    nonisolated static func send(_ body: Data, to endpoint: URL) async -> CallUnlockWire.Reply {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        // Nothing kept on disk: no cache, no cookies.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        PretendOutage.apply(to: configuration)
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unavailable }
            return CallUnlockWire.Reply.read(status: http.statusCode, body: data)
        } catch {
            return .unavailable
        }
    }
}
