import Foundation
import Darwin

/// A live client connection. Thread-safe writes; identity-comparable so the
/// bridge can route a directive back to the exact hook that is waiting.
public final class ClientConnection: @unchecked Sendable, Hashable {
    public let id: Int
    let fd: Int32
    /// Who connected, read from the kernel at accept (`PeerIdentity`). Set
    /// once, before any thread but the accept thread can see it. Nil when the
    /// kernel would not say.
    public let peer: PeerIdentity?
    private let writeLock = NSLock()
    /// Behind `writeLock`.
    private var closed = false

    init(id: Int, fd: Int32, peer: PeerIdentity? = nil) {
        self.id = id
        self.fd = fd
        self.peer = peer
    }

    public func send(_ envelope: BridgeEnvelope) {
        guard let data = try? BridgeCodec.encodeLine(envelope) else { return }
        writeLock.lock()
        defer { writeLock.unlock() }
        guard !closed else { return }
        writeAll(fd, data)
    }

    func close() {
        writeLock.lock()
        defer { writeLock.unlock() }
        guard !closed else { return }
        closed = true
        Darwin.close(fd)
    }

    public static func == (lhs: ClientConnection, rhs: ClientConnection) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What the transport saw. Bytes and identity, nothing else.
///
/// **Never give this a session id, a gate, or a verdict.** The moment it
/// carries domain meaning, this layer stops "moving bytes only" and the
/// `@unchecked Sendable` exemption CLAUDE.md grants it stops applying.
enum TransportEvent: Sendable {
    case envelope(BridgeEnvelope, ClientConnection)
    case disconnected(ClientConnection)
}

/// Unix-domain socket listener.
///
/// Transport isolation is lock/thread-based by necessity — blocking POSIX I/O
/// can't live on an actor's cooperative executor without starving it. Domain
/// state lives in `BridgeServer` (an actor); this class only moves bytes.
///
/// Every mutable field is behind `lock`. That is now true, and it was not: two
/// `var` callbacks used to sit outside it, written from the actor and read from
/// every reader thread. Nothing crashed, because `BridgeServer.start()` happened
/// to assign both before the first thread existed — thread creation supplied the
/// happens-before edge. That is a temporal argument, not a structural one, and
/// it made the comment above a claim about three of five properties.
///
/// A stream fixes more than the race. Two independent callbacks meant two
/// independent `Task`s on the actor with no ordering between them, so a
/// disconnect could be processed before the payload that arrived first —
/// registering a gate on a connection already gone. One stream, drained by one
/// task, makes ordering a property of the type rather than of the scheduler:
/// `readLoop` yields envelopes and then `drop` yields the disconnect, in program
/// order, on the same thread.
final class UnixSocketServer: @unchecked Sendable {
    let path: String
    /// Set once in `init`, read-only after.
    let admission: BridgeAdmission
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var connections: [Int: ClientConnection] = [:]
    private var nextID = 0

    /// **`.unbounded` deliberately.** Dropping a `.disconnected` strands the
    /// gate it belonged to, and a stranded gate is a card that never goes away —
    /// exactly the bug `BridgeServer.forget` was fixed for, minus the trail. The
    /// producer is a blocking POSIX thread that cannot be suspended for
    /// back-pressure without stalling the read loop mid-frame, so bounding this
    /// buffer can only ever mean silently discarding.
    let events: AsyncStream<TransportEvent>
    private let continuation: AsyncStream<TransportEvent>.Continuation

    init(path: String, admission: BridgeAdmission = .sameUserOnly) {
        self.path = path
        self.admission = admission
        (events, continuation) = AsyncStream.makeStream(
            of: TransportEvent.self, bufferingPolicy: .unbounded)
    }

    func start() throws {
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: dir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        unlink(path) // clear a stale socket from a previous run

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.create(errno) }

        let bound = try UnixSocketAddress.withAddress(path: path) { bind(fd, $0, $1) }
        guard bound == 0 else { Darwin.close(fd); throw SocketError.bind(errno) }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else { Darwin.close(fd); throw SocketError.listen(errno) }

        lock.lock(); listenFD = fd; lock.unlock()
        Thread.detachNewThread { [weak self] in self?.acceptLoop(fd) }
    }

    func stop() {
        lock.lock()
        let fd = listenFD; listenFD = -1
        let conns = Array(connections.values); connections.removeAll()
        lock.unlock()
        if fd >= 0 { Darwin.close(fd) }
        conns.forEach { $0.close() }
        // After the closes, so every reader thread's `drop` has somewhere to
        // deliver its `.disconnected` — finishing first would swallow exactly
        // the events that end held gates.
        continuation.finish()
        // Intentionally not unlink()-ing here: a newer instance may already own
        // the path. start() clears stale sockets before binding.
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                break // listener closed
            }
            // Peer-credential check: only same-uid processes may talk to a
            // channel that gates command-execution approvals.
            var uid = uid_t(); var gid = gid_t()
            if getpeereid(client, &uid, &gid) != 0 || uid != getuid() {
                Darwin.close(client)
                continue
            }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

            // Only Airlock's own hook (AGT-18). Closing is the whole refusal:
            // the hook reads that as no answer and the agent carries on as if
            // Airlock were not running. See `PeerRequirement` for what this
            // stops and what it cannot.
            if let requirement = admission.requirement, !requirement.admits(socket: client) {
                Log.bridge.notice("refused a connection from a program not signed as Airlock's")
                Darwin.close(client)
                continue
            }
            guard let conn = register(client, peer: PeerIdentity.read(socket: client)) else {
                Log.bridge.notice("refused a connection: \(self.admission.maxConnections, privacy: .public) already open")
                Darwin.close(client)
                continue
            }
            Thread.detachNewThread { [weak self] in self?.readLoop(conn) }
        }
    }

    /// Nil past `maxConnections`: every connection is a thread, and a loop of
    /// them used to be able to exhaust threads or memory (AGT-18).
    private func register(_ fd: Int32, peer: PeerIdentity?) -> ClientConnection? {
        lock.lock()
        defer { lock.unlock() }
        guard connections.count < admission.maxConnections else { return nil }
        let id = nextID; nextID += 1
        let conn = ClientConnection(id: id, fd: fd, peer: peer)
        connections[id] = conn
        return conn
    }

    /// Whether `fd` has something to read before `deadline`. The wait is in
    /// slices, so a wakeup by a signal just goes round again.
    private func readable(_ fd: Int32, before deadline: Date) -> Bool {
        while true {
            let remaining = Int32(min(max(0, deadline.timeIntervalSinceNow * 1000), 60_000))
            guard remaining > 0 else { return false }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, remaining)
            if ready > 0 { return true }
            if ready < 0, errno == EINTR { continue }
            return false
        }
    }

    private func readLoop(_ conn: ClientConnection) {
        var buffer = Data()
        let capacity = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: capacity)
        // A hook writes its request the moment it connects. A connection that
        // says nothing within `firstLineWithin` is dropped, so idle ones cannot
        // pile up (AGT-18). After the first line the wait is open-ended: a held
        // request sits silent until it is answered.
        var firstLineBy: Date? = admission.firstLineWithin.isFinite
            ? Date().addingTimeInterval(admission.firstLineWithin) : nil
        loop: while true {
            if let deadline = firstLineBy, !readable(conn.fd, before: deadline) { break loop }
            let n = chunk.withUnsafeMutableBytes { read(conn.fd, $0.baseAddress, capacity) }
            switch n {
            case let n where n > 0:
                buffer.append(contentsOf: chunk[0..<n])
                do {
                    let envelopes = try BridgeCodec.drainLines(BridgeEnvelope.self, from: &buffer)
                    if !envelopes.isEmpty { firstLineBy = nil }
                    for envelope in envelopes { continuation.yield(.envelope(envelope, conn)) }
                } catch {
                    break loop // framing violation → drop the connection
                }
            case 0:
                break loop // EOF
            default:
                if errno == EINTR { continue }
                break loop
            }
        }
        drop(conn)
    }

    /// Close BEFORE signalling, and keep it that way. `BridgeServer.deferGate`
    /// sends a directive to the departing connection and relies on that send
    /// being a no-op; `ClientConnection.send` is a no-op only once `close()` has
    /// set its flag. Signal first and the resolution starts writing to a dead
    /// fd instead.
    private func drop(_ conn: ClientConnection) {
        lock.lock(); connections.removeValue(forKey: conn.id); lock.unlock()
        conn.close()
        continuation.yield(.disconnected(conn))
    }
}
