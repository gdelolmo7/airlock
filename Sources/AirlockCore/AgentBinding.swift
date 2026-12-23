import Foundation

/// Which program may speak for a session (AGT-18). Pure; the bridge holds one.
///
/// A hook names the agent it runs under, and that agent is one of its parents
/// by construction: Claude Code runs its hooks as its own children. So:
///
/// - a named agent counts only when it is one of the connecting program's
///   parents, read from the kernel (`PeerIdentity`). Otherwise the session is
///   told nothing about an agent, which also keeps a made-up one out of the
///   app's liveness check, where a dead number would end a real session;
/// - once a session's agent is known and still running, anything said about
///   that session must come from under it. A program elsewhere can no longer
///   end a real session (handing back its cards), queue a card in it, or
///   take its terminal over with a session of its own.
///
/// A session whose agent has gone is open again, because that is what
/// `claude --resume` looks like: the same session, a new process. One the bridge
/// never learned an agent for stays as open as before; that is a session no
/// check can tie to a process.
public struct AgentBinding: Sendable {
    public enum Verdict: Equatable, Sendable {
        /// Go ahead, with the agent number that may be believed (nil when the
        /// hook named none or named one that is not its parent).
        case admit(agentPID: Int32?)
        /// From outside the session's agent: drop it.
        case refuse(agentPID: Int32)
    }

    private var agents: [String: Int32] = [:]

    public init() {}

    /// `peer` nil means the kernel could not say who connected; then the
    /// hook's word is taken, as it always was, rather than losing the card.
    public mutating func check(sessionID: String, claimedPID: Int32?, peer: PeerIdentity?,
                               isAlive: (Int32) -> Bool) -> Verdict {
        guard let peer else { return .admit(agentPID: claimedPID) }
        if let bound = agents[sessionID], !peer.descends(from: bound), isAlive(bound) {
            return .refuse(agentPID: bound)
        }
        let believed = claimedPID.flatMap { peer.descends(from: $0) ? $0 : nil }
        if let believed { agents[sessionID] = believed }
        return .admit(agentPID: believed)
    }

    /// The session ended or was replaced: whoever starts it again is new.
    public mutating func forget(_ sessionID: String) {
        agents[sessionID] = nil
    }

    public func agent(of sessionID: String) -> Int32? { agents[sessionID] }
}

/// How fast new sessions and cards may arrive, and how many may wait (AGT-18).
///
/// A loop of made-up requests used to open the notch, play the sound and pile
/// up cards without end, burying a real one. Past these, a new session is
/// dropped and a new card goes straight back to the agent, which asks in its
/// terminal as if Airlock were not running: nothing is approved and nothing
/// hangs. Far above what people and agents do: Claude asks one thing at a
/// time per session, and nobody answers sixty cards a minute.
public struct BridgeLimits: Sendable, Equatable {
    public var newSessionsPerMinute: Int
    public var cardsPerMinute: Int
    public var cardsWaitingPerSession: Int
    public var cardsWaiting: Int

    public init(newSessionsPerMinute: Int = 30, cardsPerMinute: Int = 60,
                cardsWaitingPerSession: Int = 20, cardsWaiting: Int = 100) {
        self.newSessionsPerMinute = newSessionsPerMinute
        self.cardsPerMinute = cardsPerMinute
        self.cardsWaitingPerSession = cardsWaitingPerSession
        self.cardsWaiting = cardsWaiting
    }

    public static let standard = BridgeLimits()
}

/// At most `limit` in any `span`. Pure; time is passed in.
public struct RateWindow: Sendable {
    public let limit: Int
    public let span: TimeInterval
    private var stamps: [Date] = []

    public init(limit: Int, span: TimeInterval = 60) {
        self.limit = limit
        self.span = span
    }

    /// Counts one if there is room, and says whether there was.
    public mutating func take(at now: Date) -> Bool {
        stamps.removeAll { now.timeIntervalSince($0) >= span }
        guard stamps.count < limit else { return false }
        stamps.append(now)
        return true
    }
}

/// Everything the bridge checks before it believes a connection (AGT-18).
public struct BridgeAdmission: Sendable {
    /// The signature a connecting program must carry. Nil: same user only.
    public var requirement: PeerRequirement?
    /// Whether a session is tied to its agent process (`AgentBinding`).
    public var bindsAgents: Bool
    public var limits: BridgeLimits
    /// Connections open at once; each is a thread. Above every card that may
    /// wait (`BridgeLimits.cardsWaiting`) with room for passing events.
    public var maxConnections: Int
    /// How long a new connection may stay silent before it is dropped.
    public var firstLineWithin: TimeInterval

    public init(requirement: PeerRequirement?, bindsAgents: Bool = true,
                limits: BridgeLimits = .standard, maxConnections: Int = 160,
                firstLineWithin: TimeInterval = 5) {
        self.requirement = requirement
        self.bindsAgents = bindsAgents
        self.limits = limits
        self.maxConnections = maxConnections
        self.firstLineWithin = firstLineWithin
    }

    /// The app's: Airlock's own signature when it has one, sessions tied to
    /// their agents, the standard limits.
    public static func standard() -> BridgeAdmission {
        BridgeAdmission(requirement: .forThisApp())
    }

    /// The same-user check alone, as before; the transport's default.
    public static let sameUserOnly = BridgeAdmission(requirement: nil, bindsAgents: false,
                                                     limits: BridgeLimits(newSessionsPerMinute: .max,
                                                                          cardsPerMinute: .max,
                                                                          cardsWaitingPerSession: .max,
                                                                          cardsWaiting: .max),
                                                     maxConnections: .max, firstLineWithin: .infinity)
}
