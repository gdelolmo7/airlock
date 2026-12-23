import AirlockTestSupport
import Darwin
import Foundation
import Security
import XCTest
@testable import AirlockCore

/// AGT-18: who may talk to the bridge, and how much.
///
/// The pure rules (`AgentBinding`, `RateWindow`, the requirement's text) are
/// checked first; then each over a real socket. A program outside the agent is
/// a real one too: `nc`, started so that it is nobody's child here (its parent
/// exits, so launchd adopts it), the way a stray script would be.
final class BridgeAdmissionTests: XCTestCase {

    // MARK: - AgentBinding

    private let alive: (Int32) -> Bool = { _ in true }

    func testANamedAgentCountsOnlyWhenItIsAParent() {
        var binding = AgentBinding()
        let peer = PeerIdentity(pid: 300, ancestors: [200, 100])
        XCTAssertEqual(binding.check(sessionID: "s", claimedPID: 999, peer: peer, isAlive: alive),
                       .admit(agentPID: nil), "a made-up agent is not believed")
        XCTAssertNil(binding.agent(of: "s"))
        XCTAssertEqual(binding.check(sessionID: "s", claimedPID: 200, peer: peer, isAlive: alive),
                       .admit(agentPID: 200))
        XCTAssertEqual(binding.agent(of: "s"), 200)
    }

    func testOnceBoundOnlyThatAgentsChildrenSpeakForTheSession() {
        var binding = AgentBinding()
        _ = binding.check(sessionID: "s", claimedPID: 200,
                          peer: PeerIdentity(pid: 300, ancestors: [200, 1]), isAlive: alive)
        let stranger = PeerIdentity(pid: 700, ancestors: [600])
        XCTAssertEqual(binding.check(sessionID: "s", claimedPID: nil, peer: stranger, isAlive: alive),
                       .refuse(agentPID: 200))
        XCTAssertEqual(binding.check(sessionID: "s", claimedPID: 600, peer: stranger, isAlive: alive),
                       .refuse(agentPID: 200), "claiming another agent does not get round it")
        XCTAssertEqual(binding.check(sessionID: "s", claimedPID: nil,
                                     peer: PeerIdentity(pid: 301, ancestors: [250, 200]), isAlive: alive),
                       .admit(agentPID: nil), "any child of the agent may speak, named or not")
        XCTAssertEqual(binding.check(sessionID: "other", claimedPID: 600, peer: stranger, isAlive: alive),
                       .admit(agentPID: 600), "other sessions are not affected")
    }

    /// `claude --resume`: the same session from a new process once the old
    /// one has gone.
    func testASessionWhoseAgentHasGoneIsOpenAgain() {
        var binding = AgentBinding()
        _ = binding.check(sessionID: "s", claimedPID: 200,
                          peer: PeerIdentity(pid: 300, ancestors: [200]), isAlive: alive)
        let resumed = PeerIdentity(pid: 900, ancestors: [800])
        XCTAssertEqual(binding.check(sessionID: "s", claimedPID: 800, peer: resumed, isAlive: { $0 != 200 }),
                       .admit(agentPID: 800))
        XCTAssertEqual(binding.agent(of: "s"), 800)
    }

    func testForgettingASessionUnbindsIt() {
        var binding = AgentBinding()
        _ = binding.check(sessionID: "s", claimedPID: 200,
                          peer: PeerIdentity(pid: 300, ancestors: [200]), isAlive: alive)
        binding.forget("s")
        XCTAssertEqual(binding.check(sessionID: "s", claimedPID: nil,
                                     peer: PeerIdentity(pid: 700, ancestors: [600]), isAlive: alive),
                       .admit(agentPID: nil))
    }

    func testWithNoReadingOfThePeerTheHookIsTakenAtItsWord() {
        var binding = AgentBinding()
        XCTAssertEqual(binding.check(sessionID: "s", claimedPID: 42, peer: nil, isAlive: alive),
                       .admit(agentPID: 42))
    }

    // MARK: - RateWindow

    func testARateWindowCountsWithinItsSpanOnly() {
        var window = RateWindow(limit: 2, span: 60)
        let t = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(window.take(at: t))
        XCTAssertTrue(window.take(at: t.addingTimeInterval(1)))
        XCTAssertFalse(window.take(at: t.addingTimeInterval(2)))
        XCTAssertTrue(window.take(at: t.addingTimeInterval(60)), "the first has aged out")
    }

    // MARK: - The signature requirement

    func testTheRequirementNamesTheTeamOrTheExactCertificate() {
        XCTAssertEqual(PeerRequirement.requirement(teamID: "ABCDE12345", leafSHA1: nil)?.text,
                       #"anchor apple generic and certificate leaf[subject.OU] = "ABCDE12345""#)
        let leaf = Data((0..<20).map { UInt8($0) })
        XCTAssertEqual(PeerRequirement.requirement(teamID: nil, leafSHA1: leaf)?.text,
                       #"certificate leaf = H"000102030405060708090A0B0C0D0E0F10111213""#)
        XCTAssertNil(PeerRequirement.requirement(teamID: nil, leafSHA1: nil), "ad hoc: nothing to compare")
        XCTAssertNil(PeerRequirement.requirement(teamID: #"X" or true or "Y"#, leafSHA1: nil),
                     "nothing odd reaches the requirement's text")
        XCTAssertNil(PeerRequirement.requirement(teamID: "ÀBCDE12345", leafSHA1: nil))
    }

    /// The tests are not a signed Airlock, so the app's own requirement is
    /// nil here, and the same-user check alone applies, as before.
    func testOutsideASignedAirlockThereIsNoRequirement() {
        XCTAssertNil(PeerRequirement.forThisApp())
    }

    func testAProgramMeetingTheRequirementIsHeard() async throws {
        let scratch = TestScratch("an-admit")
        let path = scratch.socket()
        let server = UnixSocketServer(path: path,
                                      admission: BridgeAdmission(requirement: try ownRequirement()))
        try server.start()
        defer { server.stop() }
        let heard = Task { () -> Bool in
            for await event in server.events {
                if case let .envelope(_, connection) = event {
                    XCTAssertEqual(connection.peer?.pid, getpid())
                    XCTAssertEqual(connection.peer?.ancestors.first, getppid())
                    connection.close()
                    return true
                }
            }
            return false
        }
        _ = try? UnixSocketClient.send(path: path, envelopes: [.hello(protocolVersion: 1)],
                                       awaitDirective: false, timeout: 2)
        let wasHeard = await heard.value
        XCTAssertTrue(wasHeard)
    }

    func testAProgramSignedByAnyoneElseIsRefused() async throws {
        let scratch = TestScratch("an-refuse")
        let path = scratch.socket()
        let other = try XCTUnwrap(PeerRequirement.requirement(teamID: "ZZZZZZZZZZ", leafSHA1: nil))
        let server = UnixSocketServer(path: path, admission: BridgeAdmission(requirement: other))
        try server.start()
        let heard = Task { () -> Bool in
            for await event in server.events {
                if case .envelope = event { return true }
            }
            return false
        }
        let started = Date()
        _ = try? UnixSocketClient.send(path: path, envelopes: [.hello(protocolVersion: 1)],
                                       awaitDirective: false, timeout: 3)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "refused at once: the connection is closed")
        server.stop()
        let wasHeard = await heard.value
        XCTAssertFalse(wasHeard, "nothing it wrote reaches the bridge")
    }

    /// This process's own designated requirement, which it meets by definition.
    private func ownRequirement() throws -> PeerRequirement {
        var code: SecCode?
        XCTAssertEqual(SecCodeCopySelf([], &code), errSecSuccess)
        var staticCode: SecStaticCode?
        XCTAssertEqual(SecCodeCopyStaticCode(try XCTUnwrap(code), [], &staticCode), errSecSuccess)
        var requirement: SecRequirement?
        XCTAssertEqual(SecCodeCopyDesignatedRequirement(try XCTUnwrap(staticCode), [], &requirement), errSecSuccess)
        var text: CFString?
        XCTAssertEqual(SecRequirementCopyString(try XCTUnwrap(requirement), [], &text), errSecSuccess)
        return PeerRequirement(text: try XCTUnwrap(text) as String)
    }

    // MARK: - Connections

    func testASilentConnectionIsDropped() async throws {
        let scratch = TestScratch("an-silent")
        let path = scratch.socket()
        let server = UnixSocketServer(path: path, admission: BridgeAdmission(requirement: nil,
                                                                            firstLineWithin: 0.3))
        try server.start()
        defer { server.stop() }
        let fd = try rawConnect(path)
        defer { close(fd) }
        XCTAssertTrue(closesWithin(fd, seconds: 3), "a connection that says nothing is let go")
    }

    func testConnectionsPastTheCapAreClosedAtOnce() async throws {
        let scratch = TestScratch("an-cap")
        let path = scratch.socket()
        let server = UnixSocketServer(path: path, admission: BridgeAdmission(requirement: nil,
                                                                            maxConnections: 2,
                                                                            firstLineWithin: 30))
        try server.start()
        defer { server.stop() }
        let first = try rawConnect(path), second = try rawConnect(path)
        defer { close(first); close(second) }
        try await Task.sleep(nanoseconds: 200_000_000)
        let third = try rawConnect(path)
        defer { close(third) }
        XCTAssertTrue(closesWithin(third, seconds: 2))
        XCTAssertFalse(closesWithin(first, seconds: 0.2), "the ones already open stay")
    }

    private func rawConnect(_ path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let result = try UnixSocketAddress.withAddress(path: path) { connect(fd, $0, $1) }
        XCTAssertEqual(result, 0)
        return fd
    }

    /// Whether the other side closes `fd` within the time.
    private func closesWithin(_ fd: Int32, seconds: TimeInterval) -> Bool {
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&pfd, 1, Int32(seconds * 1000)) > 0 else { return false }
        var byte: UInt8 = 0
        return read(fd, &byte, 1) <= 0
    }

    // MARK: - Over the bridge

    private func bridge(_ scratch: TestScratch, limits: BridgeLimits = .standard) -> (BridgeServer, String) {
        let path = scratch.socket()
        let policy = scratch.file("policy.yaml")
        try? "".write(to: policy, atomically: true, encoding: .utf8)
        let bridge = BridgeServer(registry: .shared, path: path,
                                  policy: PolicyEngine(store: PolicyStore(globalFileURL: policy)),
                                  admission: BridgeAdmission(requirement: nil, limits: limits))
        return (bridge, path)
    }

    private func gate(_ session: String, agent: Int32?) -> HookPayload {
        let json = Data("""
        {"session_id":"\(session)","hook_event_name":"PreToolUse","cwd":"/tmp/proj",\
        "tool_name":"Bash","tool_input":{"command":"npm test"}}
        """.utf8)
        return HookPayload(source: "claude-code", eventName: "PreToolUse", wantsDirective: true,
                           cwd: "/tmp/proj", terminal: nil, agentPID: agent, payload: json, receivedAt: Date())
    }

    private func event(_ session: String, _ name: String) -> HookPayload {
        let json = Data(#"{"session_id":"\#(session)","hook_event_name":"\#(name)","cwd":"/tmp/proj"}"#.utf8)
        return HookPayload(source: "claude-code", eventName: name, wantsDirective: false,
                           cwd: "/tmp/proj", terminal: nil, payload: json, receivedAt: Date())
    }

    private func send(_ payload: HookPayload, path: String) async {
        _ = await Task.detached {
            try? UnixSocketClient.send(path: path, envelopes: [.hello(protocolVersion: 1), .hookPayload(payload)],
                                       awaitDirective: false, timeout: 2)
        }.value
    }

    /// The finding's worst case: a forged `SessionEnd` with a real session's
    /// id handed back every card that session held.
    func testAProgramOutsideTheAgentCannotEndItsSession() async throws {
        let scratch = TestScratch("an-forge")
        let (bridge, path) = bridge(scratch)
        let (recorder, recording) = GateSocket.record(bridge)
        defer { recording.cancel() }
        try await bridge.start()

        // The real agent: this test's parent; the hook: this process.
        let held = GateSocket.hook(gate("real", agent: getppid()), path: path, timeout: 8)
        await GateSocket.waitFor { await !recorder.requests().isEmpty }
        let opened = await recorder.requests().count
        XCTAssertEqual(opened, 1)

        // From nobody's child, a session end for that session.
        let line = try BridgeCodec.encodeLine(BridgeEnvelope.hookPayload(event("real", "SessionEnd")))
        let file = scratch.file("forged.ndjson")
        try line.write(to: file)
        try runOrphaned("/usr/bin/nc", "-U", path, stdin: file.path)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let resolvedAfterForgery = await recorder.resolutions()
        XCTAssertTrue(resolvedAfterForgery.isEmpty, "the real card is still there")
        let endedByForgery = await recorder.all.contains { $0.kind.endsTheSession }
        XCTAssertFalse(endedByForgery, "the session was not ended")

        // The same message from under the agent is believed: proof the one
        // above was refused for where it came from, not for what it said.
        await send(event("real", "SessionEnd"), path: path)
        let reply = await held.value
        XCTAssertEqual(reply?.action, .deferToAgent)
        await bridge.stop()
    }

    func testNewSessionsPastTheLimitAreDropped() async throws {
        let scratch = TestScratch("an-sessions")
        let (bridge, path) = bridge(scratch, limits: BridgeLimits(newSessionsPerMinute: 2))
        let (recorder, recording) = GateSocket.record(bridge)
        defer { recording.cancel() }
        try await bridge.start()
        for session in ["a", "b", "c"] { await send(event(session, "UserPromptSubmit"), path: path) }
        await send(event("a", "Stop"), path: path)
        try await Task.sleep(nanoseconds: 300_000_000)
        let sessions = Set(await recorder.all.map(\.sessionID))
        XCTAssertEqual(sessions, ["a", "b"], "a third new session this minute is dropped; known ones carry on")
        await bridge.stop()
    }

    func testCardsPastTheLimitGoBackToTheTerminal() async throws {
        let scratch = TestScratch("an-cards")
        let (bridge, path) = bridge(scratch, limits: BridgeLimits(cardsWaitingPerSession: 2))
        let (recorder, recording) = GateSocket.record(bridge)
        defer { recording.cancel() }
        try await bridge.start()
        let first = GateSocket.hook(gate("s", agent: nil), path: path, timeout: 4)
        let second = GateSocket.hook(gate("s", agent: nil), path: path, timeout: 4)
        await GateSocket.waitFor { await recorder.requests().count == 2 }
        let third = await GateSocket.hook(gate("s", agent: nil), path: path, timeout: 4).value
        XCTAssertEqual(third?.action, .deferToAgent, "no card: the agent asks in its terminal")
        let cards = await recorder.requests().count
        XCTAssertEqual(cards, 2)
        await bridge.stop()
        _ = await first.value
        _ = await second.value
    }

    /// Starts `executable` so that its parent has already exited: launchd's
    /// child, as a program started anywhere else on the Mac would be.
    private func runOrphaned(_ executable: String, _ arguments: String..., stdin: String) throws {
        let quoted = ([executable] + arguments).map { "'\($0)'" }.joined(separator: " ")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "(sleep 0.3; exec \(quoted) < '\(stdin)') >/dev/null 2>&1 & exit 0"]
        try process.run()
        process.waitUntilExit()
    }
}
