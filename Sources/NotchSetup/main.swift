import Foundation
import AirlockCore

// airlock-setup — installs/removes an agent's hook wiring.
//
//   airlock-setup install   [--agent claude-code] [--hook-path PATH]
//   airlock-setup status    [--agent claude-code]
//   airlock-setup uninstall [--agent claude-code]

func argument(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func resolveSourceHook(explicit: String?) -> URL? {
    if let explicit { return URL(fileURLWithPath: explicit) }
    return HookBinaryStager.locateSourceHook(near: URL(fileURLWithPath: CommandLine.arguments[0]))
}

let command = CommandLine.arguments.dropFirst().first

// Policy setup needs no agent resolution.
if command == "init-policy" {
    let store = PolicyStore()
    do {
        if try store.writeGlobalTemplateIfMissing() {
            print("Wrote starter policy → \(store.globalFileURL.path)")
        } else {
            print("Policy already exists: \(store.globalFileURL.path)")
        }
    } catch {
        fail("Could not write policy: \(error)")
    }
    exit(0)
}

let source = argument("--agent") ?? AgentKind.claudeCode.rawValue
guard let integration = AgentRegistry.shared.integration(source: source) else {
    fail("Unknown agent '\(source)'. Known: \(AgentRegistry.shared.all.map(\.source).joined(separator: ", "))")
}
let installer = integration.installer

switch command {
case "install":
    guard let sourceHook = resolveSourceHook(explicit: argument("--hook-path")) else {
        fail("Could not find the airlock-hook binary next to this tool. Pass --hook-path.")
    }
    let name = integration.kind.displayName
    do {
        let staged = try HookBinaryStager.stage(from: sourceHook)
        try installer.install(hookBinaryPath: staged.path)
        // Exactly what changed and where, file by file.
        let files = (installer as? ClaudeHookInstallers)?.configPaths ?? [installer.configPath]
        for file in files {
            print("\(name): Airlock's hooks are in \(file)")
            if integration.kind == .claudeCode {
                print("  events: \(ClaudeHookInstaller.subscribedEvents.joined(separator: ", "))")
            }
            if FileManager.default.fileExists(atPath: file + ".airlock.bak") {
                print("  the file as it was before Airlock first changed it: \(file).airlock.bak")
            }
        }
        print("Hook program → \(staged.path)")
        if integration.kind == .claudeCode {
            try ClaudeStatusLineInstaller().install(bridgeBinaryPath: staged.path)
            print("Status line: Airlock's reads the usage figures and runs your own status line, if you had one, unchanged")
        }
    } catch {
        fail("\(name) wasn't connected. \(PlainProblem.file(error))")
    }
    switch installer.status() {
    case .installed:
        print("\(name): connected")
    case .partlyInstalled(let why):
        fail("\(name): partly connected. \(why)")
    case .notInstalled, .conflict:
        fail("\(name): not connected")
    }

case "status":
    switch installer.status() {
    case .installed: print("\(integration.kind.displayName): installed")
    case .partlyInstalled(let why): print("\(integration.kind.displayName): partly installed — \(why)")
    case .notInstalled: print("\(integration.kind.displayName): not installed")
    case .conflict(let why): print("\(integration.kind.displayName): conflict — \(why)")
    }

case "uninstall":
    do {
        try installer.uninstall()
        if integration.kind == .claudeCode {
            try ClaudeStatusLineInstaller().uninstall()
        }
        print("Removed \(integration.kind.displayName) managed hooks from \(installer.configPath)")
    } catch {
        fail("Uninstall failed: \(error)")
    }

default:
    print("""
    airlock-setup — wire a coding agent's hooks to the notch

    USAGE:
      airlock-setup install     [--agent \(source)] [--hook-path PATH]
      airlock-setup status      [--agent \(source)]
      airlock-setup uninstall   [--agent \(source)]
      airlock-setup init-policy   write a starter ~/.airlock/policy.yaml
    """)
}
