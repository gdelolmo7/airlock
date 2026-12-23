import Foundation

/// The in-app bridge. Owns all interactive-session routing state as an `actor`,
/// so the compiler proves data-race freedom — no `@unchecked Sendable`, no
/// hand-rolled re-entrancy guards. The blocking socket I/O lives in
/// `UnixSocketServer`; this actor only sees decoded envelopes and clean events.
///
/// Permission gates flow through the policy engine first, with the agent's
/// own settings beside it (`AgentIntegration.ownPermissions`):
///   Airlock deny rule → auto-deny · the agent's deny rule → left to the
///   agent, which refuses it · risk floor → ask · Airlock allow rule →
///   auto-approve · something the agent would run unasked → let through, no
///   card · otherwise → ask.
/// Gates that ask are held until the user decides or `ask_timeout` expires,
/// at which point the hook is told to defer to the agent's own prompt. Several
/// can wait in one session; they queue, oldest first, one card at a time.
/// `GateHolding.handBack` stops holding them at all; nothing sets it today.
/// Every session is held on every plan: the notch answers every agent.
public actor BridgeServer {
    /// Domain events, ready for `SessionState.apply`. Consumed by the app.
    public nonisolated let events: AsyncStream<AgentEvent>
    private let continuation: AsyncStream<AgentEvent>.Continuation

    private let server: UnixSocketServer
    private let registry: AgentRegistry
    private let policy: PolicyEngine
    /// Called for gates the policy settled without a human. The app writes them
    /// to the gate log; the actor stays off the filesystem.
    private var onAutoDecision: (@Sendable (GateRecord) -> Void)?
    /// Called when a request takes its card (with when it will go back) and
    /// when one runs out of time — see `GateClock`.
    private var onGateClock: (@Sendable (GateClock) -> Void)?

    /// One held permission gate: the blocked hook connection, the request it
    /// is waiting on, and enough to end it on its own — its clock, a rule
    /// written while it waited, its hook going away.
    private struct Gate {
        let connection: ClientConnection
        let request: PermissionRequest
        let agent: AgentKind
        /// The hook's working directory: where its policy was read on arrival,
        /// and where it is read again if "Always" re-checks the queue.
        let projectRoot: String?
        let arrivedAt: Date
        /// The policy's `ask_timeout` on arrival. Zero holds until answered.
        let askTimeout: TimeInterval
        /// When it took the card, which is when `ask_timeout` started. Nil
        /// while it waits behind others.
        var shownAt: Date?
        var timeout: Task<Void, Never>?

        var requestID: String { request.id }
    }

    /// Held gates by session, oldest first — the order the app shows them in,
    /// one card at a time.
    ///
    /// A newer gate used to take its session's slot and hand the older one back
    /// to the agent's own prompt. Parallel calls are not rare — Claude reads
    /// files in batches, and helpers run side by side — so what the user saw
    /// depended on which hook had reached the socket last, and the rest were
    /// answered in a window they were not looking at. Now each waits its turn,
    /// and each ends only by its own exit: an answer given for it, its
    /// `ask_timeout`, a rule, or its hook going away. Every one of those is
    /// addressed by request id, which is why the decoder makes ids unique.
    private var gates: [String: [Gate]] = [:]
    /// The calls the person allowed lately, by session (`callKey` and when),
    /// for Claude asking again about one (`answerAgain`).
    private var allowed: [String: [(key: String, at: Date)]] = [:]
    /// How long an Allow answers Claude asking again: the moment between the
    /// two, with room to spare.
    static let allowAnswersAgainFor: TimeInterval = 120

    /// Where the agents keep their own settings, read to let through what
    /// they would run without asking. Nil reads nothing, and every call that
    /// no Airlock rule settles gets a card, as before.
    private let agentSettings: AgentSettingsLocations?
    /// Calls let through on the agent's say-so lately, by session (`callKey`
    /// and when). If the agent asks about one after all, the notch asks
    /// instead of leaving it to the terminal — see `ingest`.
    private var passedQuietly: [String: [(key: String, at: Date)]] = [:]

    /// Whether a gate that asks is held for a card at all. Holding until the
    /// app says otherwise is what every copy did before it knew its licence,
    /// and it is the right side to be wrong on: a held gate can still be
    /// handed back, a handed-back one cannot be asked again.
    private var holding: GateHolding = .holdForPerson

    /// How long any gate may be held, from its arrival: a minute short of the
    /// hook's own wait (`HookDirective.blockingWait`, which is also what the
    /// installer writes as the hook's timeout). A gate behind a long queue — or
    /// under `ask_timeout: 0` — would otherwise outlive its hook, and the agent
    /// would kill the hook rather than hear from us. The minute is for the reply
    /// to get there.
    public static let longestHold: TimeInterval = HookDirective.blockingWait - 60

    /// `longestHold`, except in tests, which cannot wait a day to see it work.
    private let holdLimit: TimeInterval

    /// The newest sequence emitted for each session, so an event the bridge
    /// makes up itself can be stamped after everything already sent — see
    /// `stamp`. One entry per session seen, a few bytes each.
    private var emittedUpTo: [String: UInt64] = [:]

    /// The single drain of the transport stream. Stored so `stop()` can end it
    /// — and so there is exactly one, which is what makes ingest ordered.
    private var ingestTask: Task<Void, Never>?

    /// What a connection must be before it is believed (AGT-18): see
    /// `BridgeAdmission`, `AgentBinding`, `BridgeLimits`.
    private let admission: BridgeAdmission
    private var binding = AgentBinding()
    private var newSessions: RateWindow
    private var newCards: RateWindow

    public init(
        registry: AgentRegistry = .shared,
        path: String = SocketPath.default(),
        policy: PolicyEngine = PolicyEngine(),
        agentSettings: AgentSettingsLocations? = nil,
        holdLimit: TimeInterval = BridgeServer.longestHold,
        admission: BridgeAdmission = .standard()
    ) {
        (events, continuation) = AsyncStream.makeStream(of: AgentEvent.self)
        self.registry = registry
        self.policy = policy
        self.agentSettings = agentSettings
        self.holdLimit = holdLimit
        self.admission = admission
        newSessions = RateWindow(limit: admission.limits.newSessionsPerMinute)
        newCards = RateWindow(limit: admission.limits.cardsPerMinute)
        self.server = UnixSocketServer(path: path, admission: admission)
    }

    public func start() throws {
        // Drained by ONE task, so ingest is ordered. It used to be two
        // callbacks each spawning their own `Task`, and actors make no
        // cross-task FIFO promise — so a disconnect could be handled before the
        // payload that physically arrived first, registering a gate on a
        // connection already gone. The reducer's sequence guard absorbs most
        // reordering by design, but not that: `hold` would create a card for a
        // hook nobody is waiting on, and it would sit there until `ask_timeout`
        // — or forever, if the user set `ask_timeout: 0`, where no timer exists.
        //
        // Serialising costs nothing. `handle` and `ingest` contain no `await`,
        // so the actor already ran them one at a time; this only removes the
        // freedom to run them in the wrong order.
        //
        // Started BEFORE the listener, though the `.unbounded` buffer means the
        // reverse would also be safe. Cheap to be obvious about it.
        //
        // Once, however many times this is called: the app tries again when
        // the listener cannot open, and a second drain of the same stream
        // would bring back the unordered ingest this exists to prevent.
        if ingestTask == nil {
            ingestTask = Task { [weak self, events = server.events] in
                for await event in events {
                    guard let self else { return }
                    switch event {
                    case let .envelope(envelope, connection):
                        await self.handle(envelope, from: connection)
                    case let .disconnected(connection):
                        await self.forget(connection)
                    }
                }
            }
        }
        try server.start()
    }

    public func stop() {
        for (sessionID, queue) in gates {
            for gate in queue { deferGate(gate, sessionID: sessionID) }
        }
        gates.removeAll()
        // Before cancelling ingest: `server.stop()` closes the connections and
        // finishes the transport stream, which ends the `for await` on its own.
        // Cancelling first would abandon disconnects still in the buffer.
        server.stop()
        ingestTask?.cancel()
        ingestTask = nil
        continuation.finish()
    }

    /// Answer a question the agent asked: `HookDirective.answered`, which the
    /// hook hands Claude as the user's answer to its question. `choice` is the
    /// whole reply in one line, for the hook's fallback; `answers` the same by
    /// question, and empty sends only the fallback.
    /// `requestID` for the same reason as `resolve` — an answer is a decision
    /// too, and one delivered to another waiting question is worse than none.
    /// Returns whether the answer reached a waiting hook. False means the gate
    /// had already ended — its `ask_timeout`, its hook going away, a rule
    /// settling it — and nothing was delivered, which the caller needs to know
    /// before it writes down that the agent was answered.
    @discardableResult
    public func answer(sessionID: String, requestID: String, choice: String,
                       answers: [String: String] = [:]) -> Bool {
        guard let gate = release(sessionID: sessionID, requestID: requestID) else { return false }
        gate.connection.send(.directive(.answered(answers, reply: choice)))
        gate.connection.close()
        return true
    }

    /// Resolve a pending permission from the UI: route the decision to the
    /// waiting hook.
    ///
    /// **`requestID` is not optional and not decoration.** A session can hold
    /// several gates, so a decision addressed by session alone lands on
    /// whichever gate happens to be first when it reaches the actor, not the one
    /// the user was looking at. The click travels through an unstructured Task,
    /// so the window is real: approve gate A, it ends some other way on the
    /// way here, and the allow arrives at gate B — a command nobody ever saw,
    /// approved by a click meant for something else. On the surface this product
    /// exists to provide, that is the worst thing it could do.
    ///
    /// `expireGate` has always carried this guard. `resolve` and `answer` did
    /// not, and the asymmetry was the bug.
    ///
    /// A mismatch sends nothing, deliberately: that gate has already ended by
    /// its own exit, and every other one is still waiting for its own answer.
    ///
    /// **"Always" re-checks the queue.** The app writes the rule before it calls
    /// this, so any other gate waiting in the session that the rule now covers
    /// is settled as though it had just arrived under it — see
    /// `settleByPolicy`.
    /// Returns whether the decision reached a waiting hook — see `answer`. A
    /// mismatch sends nothing and answers `false`: that gate has already ended
    /// by its own exit, and the agent will never hear this.
    @discardableResult
    public func resolve(sessionID: String, requestID: String, decision: PermissionDecision) -> Bool {
        guard let gate = release(sessionID: sessionID, requestID: requestID) else { return false }
        gate.connection.send(.directive(.from(decision)))
        gate.connection.close()
        if decision == .allowOnce || decision == .alwaysAllow {
            allowed[sessionID] = recentAllows(sessionID) + [(gate.request.callKey, Date())]
        }
        if decision == .alwaysAllow { settleByPolicy(sessionID: sessionID) }
        return true
    }

    /// Claude asking again about a call PreToolUse gated: an Allow the person
    /// gave that very call in the last `allowAnswersAgainFor` answers it, once.
    /// Anything else is left to Claude's own window, as before: a question
    /// nobody saw in the notch is not answered for them.
    private func answerAgain(_ request: PermissionRequest, sessionID: String, wantsDirective: Bool,
                             connection: ClientConnection) {
        var recent = recentAllows(sessionID)
        let key = request.callKey
        if wantsDirective, let index = recent.firstIndex(where: { $0.key == key }) {
            recent.remove(at: index)
            connection.send(.directive(.from(.allowOnce)))
        } else {
            connection.send(.ack)
        }
        allowed[sessionID] = recent.isEmpty ? nil : recent
        connection.close()
    }

    /// The session's quiet passes still young enough to be asked about.
    private func recentQuietPasses(_ sessionID: String) -> [(key: String, at: Date)] {
        let now = Date()
        return (passedQuietly[sessionID] ?? []).filter { now.timeIntervalSince($0.at) < Self.allowAnswersAgainFor }
    }

    /// Whether `key` was let through lately; it is then forgotten, so one
    /// pass turns into one card at most.
    private func takeQuietPass(_ key: String, sessionID: String) -> Bool {
        var recent = recentQuietPasses(sessionID)
        defer { passedQuietly[sessionID] = recent.isEmpty ? nil : recent }
        guard let index = recent.firstIndex(where: { $0.key == key }) else { return false }
        recent.remove(at: index)
        return true
    }

    /// The session's Allows still young enough to answer Claude asking again.
    private func recentAllows(_ sessionID: String) -> [(key: String, at: Date)] {
        let now = Date()
        return (allowed[sessionID] ?? []).filter { now.timeIntervalSince($0.at) < Self.allowAnswersAgainFor }
    }

    /// Set once at startup. Separate from `init` because the app builds the
    /// bridge before it has anywhere to put the records.
    public func setAutoDecisionHandler(_ handler: @escaping @Sendable (GateRecord) -> Void) {
        onAutoDecision = handler
    }

    /// Set once at startup, like the handler above. The hook hears nothing
    /// new: this is between the bridge and the app.
    public func setGateClockHandler(_ handler: @escaping @Sendable (GateClock) -> Void) {
        onGateClock = handler
    }

    /// See `GateHolding`.
    ///
    /// Handing back also lets go of everything already held: a hook whose
    /// card can no longer be answered would otherwise wait out `ask_timeout`
    /// with the terminal showing nothing.
    public func setGateHolding(_ holding: GateHolding) {
        self.holding = holding
        guard holding == .handBack else { return }
        for sessionID in Array(gates.keys) { releaseSession(sessionID) }
    }

    /// A session ended, however the app found out: its gates go back.
    public func sessionEnded(_ sessionID: String) {
        releaseSession(sessionID)
        allowed[sessionID] = nil
        passedQuietly[sessionID] = nil
        binding.forget(sessionID)
    }

    /// A session was replaced by another in the same terminal (`/clear`, a
    /// resume): its gates go back.
    public func sessionSuperseded(_ sessionID: String) {
        releaseSession(sessionID)
        allowed[sessionID] = nil
        passedQuietly[sessionID] = nil
        binding.forget(sessionID)
    }

    // MARK: - Ingest

    /// The one way an event leaves the bridge, so `emittedUpTo` cannot miss one.
    private func emit(_ event: AgentEvent) {
        emittedUpTo[event.sessionID] = max(emittedUpTo[event.sessionID] ?? 0, event.sequence)
        continuation.yield(event)
    }

    private func handle(_ envelope: BridgeEnvelope, from connection: ClientConnection) {
        switch envelope {
        case .hookPayload(let payload):
            ingest(payload, from: connection)
        case .hello, .directive, .ack:
            break // the app is the server; it does not act on these
        }
    }

    private func ingest(_ payload: HookPayload, from connection: ClientConnection) {
        guard let integration = registry.integration(source: payload.source) else {
            connection.send(.ack)
            connection.close()
            return
        }

        // Decoders read the payload alone; the agent number in the context is
        // replaced below by the one that may be believed.
        let context = HookContext(
            source: payload.source,
            cwd: payload.cwd,
            terminal: payload.terminal,
            agentPID: nil,
            receivedAt: payload.receivedAt
        )
        var decoded = (try? integration.decodeEvents(from: payload.payload, context: context)) ?? []

        guard let agentPID = admit(decoded, payload: payload, from: connection) else {
            // Nothing is said back: the hook reads that as no answer, and the
            // agent goes on as if Airlock were not running.
            connection.close()
            return
        }

        // Transport-level enrichment: every hook invocation refreshes the
        // session's jump/liveness handle (TTY + agent PID), whatever the agent.
        // Idempotent under the reducer's merge; agent decoders stay vendor-only.
        if let first = decoded.first, agentPID != nil || payload.terminal?.tty != nil {
            decoded.insert(AgentEvent(
                sessionID: first.sessionID,
                agent: first.agent,
                sequence: first.sequence &- 1,
                timestamp: payload.receivedAt,
                kind: .jumpTargetUpdated(JumpTarget(
                    terminalApp: payload.terminal?.app,
                    tty: payload.terminal?.tty,
                    agentPID: agentPID
                ))
            ), at: 0)
        }

        if let again = decoded.last, case let .permissionAskedAgain(request) = again.kind {
            for event in decoded.dropLast() { emit(event) }
            // A call let through because the agent would not ask — and it is
            // asking. Whatever Airlock misread, the person sees a card rather
            // than a prompt in a terminal they may not be looking at.
            if payload.wantsDirective, takeQuietPass(request.callKey, sessionID: again.sessionID) {
                decide(request, gateEvent: again.replacing(kind: .permissionRequested(request)),
                       connection: connection, payload: payload, integration: nil)
                return
            }
            answerAgain(request, sessionID: again.sessionID, wantsDirective: payload.wantsDirective,
                        connection: connection)
            return
        }

        // Fast path: nothing is blocked on us.
        guard payload.wantsDirective,
              let gateEvent = decoded.last,
              case let .permissionRequested(request) = gateEvent.kind else {
            for event in decoded { emit(event) }
            // A session that has ended can answer nothing, and the reducer has
            // just taken its card away — so anything of its still held here
            // goes back to the agent now rather than in `ask_timeout`'s own
            // time. See `releaseSession`.
            for event in decoded where event.kind.endsTheSession {
                sessionEnded(event.sessionID)
            }
            connection.send(.ack)
            connection.close()
            return
        }

        for event in decoded.dropLast() { emit(event) }
        decide(request, gateEvent: gateEvent, connection: connection, payload: payload, integration: integration)
    }

    /// Settle a gate by rule, let it through, or hold it for a card.
    /// `integration` is whose own settings to consult; nil consults none,
    /// for a call the agent has just asked about after all.
    private func decide(_ request: PermissionRequest, gateEvent: AgentEvent, connection: ClientConnection,
                        payload: HookPayload, integration: (any AgentIntegration)?) {
        let decision = policy.plan(for: request, projectRoot: payload.cwd)
        let own: OwnPermissionVerdict = agentSettings.flatMap { settings in
            integration?.ownPermissions(for: request, settings: settings)
        } ?? .wouldAsk
        // The agent's own deny rules hold whatever a hook answers, so a card
        // would ask a question whose Allow changes nothing. Left to the agent,
        // which refuses it in its own words. Checked before Airlock's allow
        // rules and the floor: both of those can only say yes or ask.
        if case let .refused(rule) = own, !decision.verdict.isDeny {
            connection.send(.directive(HookDirective(action: .deferToAgent)))
            connection.close()
            let refused = request.refusal ?? request.command ?? request.summary
            emit(gateEvent.replacing(kind: .activity(summary: String(localized: "Refused by \(gateEvent.agent.displayName)'s own settings · \(refused)"))))
            Log.policy.info("Left to the agent's own deny rule \(rule, privacy: .private)")
            return
        }
        // The call in words, not the card's headline: nobody was asked, so
        // "Auto-approved · Allow Trello: write card?" would be a question
        // answered in the same breath. Not the raw command either — that is
        // shell text, and the row has Claude's description of it.
        let subject = request.activity ?? request.command ?? request.summary
        switch decision.verdict {
        case .allow(let rule):
            connection.send(.directive(.approved(byRule: rule)))
            connection.close()
            emit(gateEvent.replacing(kind: .activity(summary: String(localized: "Auto-approved · \(subject)"))))
            onAutoDecision?(GateRecord(request: request, outcome: .autoAllowed,
                                       agent: payload.source, projectRoot: payload.cwd,
                                       decidedAt: Date()))

        case .deny(let rule):
            connection.send(.directive(.denied(byRule: rule, in: decision.denyingFile)))
            connection.close()
            // NOT `subject`: that is the running phrase, and "Auto-denied ·
            // Running: rm -rf ./dist" says the blocked command is under way.
            // See `PermissionRequest.refusal`.
            let refused = request.refusal ?? request.command ?? request.summary
            // A rule the project brought with it says so: the person never
            // wrote it, and would look for it in their own rules.
            let line: String
            if case .projectFolder = decision.denyingFile {
                line = String(localized: "Auto-denied by this project's own rules · \(refused)")
            } else {
                line = String(localized: "Auto-denied · \(refused)")
            }
            emit(gateEvent.replacing(kind: .activity(summary: line)))
            onAutoDecision?(GateRecord(request: request, outcome: .autoDenied,
                                       agent: payload.source, projectRoot: payload.cwd,
                                       decidedAt: Date()))

        case .ask(let risk):
            // Nothing Airlock knows of settles it and nothing about it is
            // risky, and the agent would run it without asking anybody: a file
            // read in the project, a to-do list, one of the person's own allow
            // rules. Asking here would be asking more than the agent does.
            // No decision, so the agent's own flow runs it.
            if risk == nil, case .runsUnasked = own {
                connection.send(.directive(HookDirective(action: .deferToAgent)))
                connection.close()
                passedQuietly[gateEvent.sessionID] = recentQuietPasses(gateEvent.sessionID) + [(request.callKey, Date())]
                emit(gateEvent.replacing(kind: .activity(summary: subject)))
                return
            }
            guard holding == .holdForPerson, roomForACard(in: gateEvent.sessionID) else {
                // Nobody can answer it from the notch, so it goes straight
                // back with no decision and the agent asks in its own
                // terminal. No card, so nothing opens the island; the row
                // says where the question went, the same line a card handed
                // back leaves. Not logged, like a gate that ran out of time:
                // nobody decided it.
                connection.send(.directive(HookDirective(action: .deferToAgent)))
                connection.close()
                emit(gateEvent.replacing(kind: .activity(summary: SessionCardText.handedBack)))
                return
            }
            emit(gateEvent)
            hold(request: request, event: gateEvent, connection: connection,
                 askTimeout: decision.askTimeout, projectRoot: payload.cwd)
        }
    }

    // MARK: - Admission (AGT-18)

    /// Whether to believe this hook, and the agent number that may be believed
    /// (`.some(nil)` when none can be). `nil` drops the whole payload: it
    /// speaks for a session whose agent is running elsewhere, or it would
    /// start one session too many this minute.
    private func admit(_ decoded: [AgentEvent], payload: HookPayload,
                       from connection: ClientConnection) -> Int32?? {
        guard let sessionID = decoded.first?.sessionID else { return .some(payload.agentPID) }
        var agentPID = payload.agentPID
        if admission.bindsAgents {
            switch binding.check(sessionID: sessionID, claimedPID: payload.agentPID,
                                 peer: connection.peer, isAlive: ProcessLineage.isAlive) {
            case .admit(let believed):
                agentPID = believed
            case .refuse(let bound):
                Log.bridge.notice("refused a hook for a session whose agent (\(bound, privacy: .public)) is not its parent")
                return nil
            }
        }
        if emittedUpTo[sessionID] == nil, !newSessions.take(at: Date()) {
            Log.bridge.notice("refused a new session: more than \(self.admission.limits.newSessionsPerMinute, privacy: .public) this minute")
            binding.forget(sessionID)
            return nil
        }
        return .some(agentPID)
    }

    /// Whether one more card may wait. Past the limits, it goes straight back
    /// to the agent's own prompt, the same as a card nobody can answer: no
    /// decision is made and nothing hangs.
    private func roomForACard(in sessionID: String) -> Bool {
        let limits = admission.limits
        let waiting = gates.values.reduce(0) { $0 + $1.count }
        guard (gates[sessionID]?.count ?? 0) < limits.cardsWaitingPerSession,
              waiting < limits.cardsWaiting,
              newCards.take(at: Date()) else {
            Log.bridge.notice("handed a request back: too many cards waiting or arriving")
            return false
        }
        return true
    }

    // MARK: - Gates

    /// Behind whatever is already waiting in the session — never instead of it.
    private func hold(request: PermissionRequest, event: AgentEvent, connection: ClientConnection,
                      askTimeout: TimeInterval, projectRoot: String?) {
        let sessionID = event.sessionID
        gates[sessionID, default: []].append(Gate(
            connection: connection, request: request, agent: event.agent,
            projectRoot: projectRoot, arrivedAt: Date(), askTimeout: askTimeout,
            shownAt: nil, timeout: nil))
        startClock(sessionID: sessionID, requestID: request.id)
    }

    /// (Re)start one gate's clock.
    ///
    /// **`ask_timeout` runs from when a gate is shown, not from when it
    /// arrived.** It is how long a question waits on screen for an answer, and a
    /// gate behind others has not been asked yet: timed from arrival, three
    /// requests behind a card the user was still reading would all go back to
    /// the agent's prompt unseen — the very hand-back queueing exists to stop.
    /// So only the first gate in a session runs it, and the next starts its own
    /// the moment it takes the card.
    ///
    /// Every gate, shown or not, is also held no longer than `longestHold`
    /// from its arrival, so none can outlive its hook.
    private func startClock(sessionID: String, requestID: String) {
        guard var queue = gates[sessionID],
              let index = queue.firstIndex(where: { $0.requestID == requestID }) else { return }
        queue[index].timeout?.cancel()
        let gate = queue[index]
        let now = Date()
        var deadline = gate.arrivedAt.addingTimeInterval(holdLimit)
        if index == 0, gate.askTimeout > 0 {
            deadline = min(deadline, now.addingTimeInterval(gate.askTimeout))
        }
        let delay = max(0, deadline.timeIntervalSince(now))
        if index == 0 {
            queue[index].shownAt = now
            onGateClock?(.started(sessionID: sessionID, requestID: requestID, deadline: deadline))
        }
        queue[index].timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.expireGate(sessionID: sessionID, requestID: requestID)
        }
        gates[sessionID] = queue
    }

    /// Take ONE gate out of its session's queue and stop its clock — and, if it
    /// was the one on the card, start the clock of the one taking its place.
    /// Every exit comes through here, which is what keeps them per gate.
    private func release(sessionID: String, requestID: String) -> Gate? {
        guard var queue = gates[sessionID],
              let index = queue.firstIndex(where: { $0.requestID == requestID }) else { return nil }
        let gate = queue.remove(at: index)
        gate.timeout?.cancel()
        gates[sessionID] = queue.isEmpty ? nil : queue
        if index == 0, let next = queue.first {
            startClock(sessionID: sessionID, requestID: next.requestID)
        }
        return gate
    }

    /// Hand back every gate a session is holding.
    ///
    /// A card and its queue can leave the screen without anybody answering
    /// them: the session ends, a sibling in the same terminal supersedes it,
    /// or the user clears the list. The reducer drops them in all three cases —
    /// and the hooks went on waiting here, answerable by nobody, until
    /// `ask_timeout`. With `ask_timeout: 0`, which Settings offers as
    /// "never — it waits", that is the hook's own 24-hour limit: an agent
    /// blocked for a day over a card nothing can show. A queue the UI has
    /// stopped showing must not outlive the card.
    public func releaseSession(_ sessionID: String) {
        guard let queue = gates.removeValue(forKey: sessionID) else { return }
        for gate in queue { deferGate(gate, sessionID: sessionID) }
    }

    private func expireGate(sessionID: String, requestID: String) {
        guard let gate = release(sessionID: sessionID, requestID: requestID) else { return }
        deferGate(gate, sessionID: sessionID)
        // After the event, so whoever hears this finds the row already saying
        // where the request went.
        onGateClock?(.ranOut(sessionID: sessionID, requestID: requestID, agent: gate.agent,
                             waited: Date().timeIntervalSince(gate.shownAt ?? gate.arrivedAt)))
    }

    /// "Always" has just written an allow rule. Every other gate waiting in the
    /// session is checked against the policy again, exactly as on arrival, and
    /// one the rule now allows is settled the way it would have been had it
    /// arrived under it: approved, logged as a rule's decision, off the queue.
    ///
    /// Only an allow settles anything. A deny rule or the risk floor leaves the
    /// gate waiting — deny rules and the floor still win over the new rule, and
    /// "Always" is a yes; it must never turn into a no nobody gave.
    private func settleByPolicy(sessionID: String) {
        for gate in gates[sessionID] ?? [] {
            guard case let .allow(rule) = policy.plan(for: gate.request, projectRoot: gate.projectRoot).verdict,
                  let settled = release(sessionID: sessionID, requestID: gate.requestID) else { continue }
            settled.connection.send(.directive(.approved(byRule: rule)))
            settled.connection.close()
            emit(AgentEvent(sessionID: sessionID, agent: settled.agent, sequence: stamp(sessionID),
                            timestamp: Date(),
                            kind: .permissionResolved(requestID: settled.requestID, decision: .allowOnce)))
            onAutoDecision?(GateRecord(request: settled.request, outcome: .autoAllowed,
                                       agent: settled.agent.rawValue, projectRoot: settled.projectRoot,
                                       decidedAt: Date()))
        }
    }

    /// A sequence for an event the bridge makes up itself: now, or just after
    /// everything already emitted for the session, whichever is later.
    ///
    /// NOT just the clock. Two made in one millisecond — a gate ending and its
    /// neighbour's hook dying straight after — would share a reading; the
    /// reducer no longer drops a gate's end for that, but a stream whose
    /// numbers only ever rise is one every reader can trust.
    private func stamp(_ sessionID: String) -> UInt64 {
        max(UInt64(Date().timeIntervalSince1970 * 1000), (emittedUpTo[sessionID] ?? 0) &+ 1)
    }

    /// Release a held hook back to the agent's own permission flow and tell
    /// the UI the card is no longer pending.
    private func deferGate(_ gate: Gate, sessionID: String) {
        gate.timeout?.cancel()
        gate.connection.send(.directive(HookDirective(action: .deferToAgent)))
        gate.connection.close()
        emit(AgentEvent(
            sessionID: sessionID,
            agent: gate.agent,
            sequence: stamp(sessionID),
            timestamp: Date(),
            kind: .permissionResolved(requestID: gate.requestID, decision: .deferred)
        ))
    }

    /// A hook went away while we were still holding its gate.
    ///
    /// This used to cancel the ask_timeout and drop the gate in silence — the
    /// ONE removal path that never told the UI, where `deferGate` and
    /// `expireGate` both yield `.permissionResolved(.deferred)`. The reducer
    /// therefore never learned the card was over: `pendingPermission` stayed
    /// set and the status stayed `.needsAttention` PERMANENTLY, because the
    /// timer that would eventually have cleared it was the thing we had just
    /// cancelled, idle demotion only covers running sessions, and TTL eviction
    /// deliberately skips anything wanting attention. Clicking the stale card
    /// did nothing, since `resolve` finds no gate. Ctrl-C an agent sitting at a
    /// prompt, or just close its terminal window, and the island stayed amber
    /// until the agent's process itself died.
    ///
    /// It also falsified `SessionState`'s note that attention states are exempt
    /// from eviction *because* a held gate resolves via ask_timeout first. This
    /// was the path where that was not true.
    ///
    /// Sending on the dead connection is free: the reader closes it before
    /// signalling the disconnect, so `send` and `close` are already no-ops. What
    /// we are actually here for is the event.
    private func forget(_ connection: ClientConnection) {
        for (sessionID, queue) in gates {
            for gate in queue where gate.connection == connection {
                guard let released = release(sessionID: sessionID, requestID: gate.requestID) else { continue }
                deferGate(released, sessionID: sessionID)
            }
        }
    }
}

private extension PolicyVerdict {
    var isDeny: Bool {
        if case .deny = self { return true }
        return false
    }
}

private extension AgentEvent {
    func replacing(kind: Kind) -> AgentEvent {
        AgentEvent(sessionID: sessionID, agent: agent, sequence: sequence, timestamp: timestamp, kind: kind)
    }
}
