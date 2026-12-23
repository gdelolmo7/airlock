import Foundation
import AirlockCore

// airlock-hook — the tiny CLI agents invoke.
//
// Contract: read the agent's JSON on stdin, forward it to the app over the
// bridge socket, and — only for a permission gate — wait for a decision and
// echo the agent-specific directive to stdout. EVERY failure path exits 0
// without output, so a missing or slow app can never wedge the agent.

func argument(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

/// One reading of our own parent chain yields all three enrichments: our
/// controlling TTY (inherited from the agent even though our stdio is piped),
/// the agent's PID, found by walking the chain for a process the integration
/// recognizes, and the app hosting it. Read from the kernel for just those few
/// processes (`ProcessSnapshot.lineage`), not by running `ps` over every
/// process on the Mac, which cost about a tenth of a second on every event
/// (AGT-23).
func processEnrichment(integration: (any AgentIntegration)?) -> (tty: String?, agentPID: Int32?, hostApp: String?) {
    let selfPID = Int32(ProcessInfo.processInfo.processIdentifier)
    guard let snapshot = ProcessSnapshot.lineage(of: selfPID) else { return (nil, nil, nil) }
    let tty = snapshot.entry(selfPID)?.tty
    let agent = integration.flatMap { integration in
        snapshot.ancestor(of: selfPID) { integration.matchesProcess(command: $0.command) }
    }
    return (tty ?? agent?.tty, agent?.pid, HostApp.name(above: selfPID, in: snapshot))
}

/// Where the session lives: tmux when inside it, else iTerm or Terminal by
/// name, else the app above us in the process tree (`TerminalDetection`).
func detectTerminal(tty: String?, hostApp: String?) -> TerminalInfo {
    TerminalDetection.detect(environment: ProcessInfo.processInfo.environment, tty: tty, hostApp: hostApp)
}

// Every stdin and stdout call below is the throwing kind. The legacy
// `readDataToEndOfFile()` and `write(_:)` raise an Objective-C exception on an
// I/O error instead, which Swift cannot catch — no `catch` here would ever see
// it, and the hook would crash rather than fail open.

// Status-line bridge mode: cache rate limits, chain the user's original
// status line, print its output. Shares the binary so installs stay one file.
if CommandLine.arguments.contains("--statusline") {
    // Unreadable stdin is treated exactly as empty stdin: nothing to cache,
    // and the user's own status line still runs and prints.
    let input = (try? FileHandle.standardInput.readToEnd()) ?? Data()
    let output = StatusLineBridge.process(
        input: input,
        cacheURL: UsageSnapshot.defaultCacheURL(),
        chainCommandB64: argument("--chain-b64")
    )
    try? FileHandle.standardOutput.write(contentsOf: output)
    exit(0)
}

// Fail-open: any thrown error ends here quietly with a success exit code.
do {
    let source = argument("--source") ?? AgentKind.claudeCode.rawValue
    let eventName = argument("--event")
    // A read error lands in the `catch` below: exit 0, nothing sent, nothing
    // printed. No stdin at all is still an empty payload, as it always was.
    let payload = try FileHandle.standardInput.readToEnd() ?? Data()

    // No app listening: nothing to tell, so nothing to look up either. The
    // agent goes straight on, as it does when the connect below fails.
    let socketPath = SocketPath.default()
    guard FileManager.default.fileExists(atPath: socketPath) else { exit(0) }

    let integration = AgentRegistry.shared.integration(source: source)
    let wantsDirective = integration?.isBlocking(eventName: eventName) ?? false

    let env = ProcessInfo.processInfo.environment
    let cwd = env["PWD"] ?? FileManager.default.currentDirectoryPath
    let enrichment = processEnrichment(integration: integration)

    let hookPayload = HookPayload(
        source: source,
        eventName: eventName,
        wantsDirective: wantsDirective,
        cwd: cwd,
        terminal: detectTerminal(tty: enrichment.tty, hostApp: enrichment.hostApp),
        agentPID: enrichment.agentPID,
        payload: payload,
        receivedAt: Date()
    )

    let directive = try UnixSocketClient.send(
        path: socketPath,
        envelopes: [.hello(protocolVersion: BridgeEnvelope.protocolVersion), .hookPayload(hookPayload)],
        awaitDirective: wantsDirective,
        // 24h for a permission gate. Otherwise a short beat for the app's
        // acknowledgement: the app checks who connected while we are still
        // running (`PeerRequirement`), so we stay until it has, and never
        // longer than this if it is slow.
        timeout: wantsDirective ? HookDirective.blockingWait : 1
    )

    if let directive, let output = integration?.directiveOutput(for: directive, eventName: eventName, payload: payload) {
        try FileHandle.standardOutput.write(contentsOf: output)
    }
    exit(0)
} catch {
    exit(0)
}
