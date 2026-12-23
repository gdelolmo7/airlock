import AirlockTestSupport
import XCTest
@testable import AirlockCore

/// A project can carry rules in its own folder (`<project>/.airlock/policy.yaml`).
/// Only their Never runs count, and wherever one refuses something, the
/// person is told it came from the project, not from their own rules.
final class ProjectFolderRulesTests: XCTestCase {
    private let scratch = TestScratch("an-pfr")

    override func tearDownWithError() throws { scratch.remove() }

    private func writeProjectRules(_ yaml: String, in project: URL) throws -> URL {
        let folder = project.appendingPathComponent(".airlock", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("policy.yaml")
        try yaml.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    private func bash(_ command: String) -> PermissionRequest {
        PermissionRequest(id: "r", toolName: "Bash", summary: command, command: command,
                          target: command, createdAt: Date())
    }

    // MARK: - What the Rules pane reads

    func testTheProjectsOwnRulesAreReadWithWhatIsIgnored() throws {
        let store = PolicyStore(globalFileURL: scratch.file("home/policy.yaml"))
        let project = scratch.folder("web")
        let file = try writeProjectRules("""
            allow:
              - Read
            deny:
              - Bash(git push*)
              - Write
            """, in: project)

        let rules = try XCTUnwrap(store.projectFolderRules(projectRoot: project.path))
        XCTAssertEqual(rules.path, file.path)
        XCTAssertEqual(rules.deny.map(\.text), ["Bash(git push*)", "Write"])
        XCTAssertEqual(rules.ignoredAllow.map(\.text), ["Read"], "shown as ignored, never in force")
        XCTAssertTrue(rules.problems.isEmpty)
    }

    func testNoFileMeansNothingToShow() {
        let store = PolicyStore(globalFileURL: scratch.file("home/policy.yaml"))
        XCTAssertNil(store.projectFolderRules(projectRoot: scratch.folder("empty").path))
    }

    func testABrokenFileSaysSoRatherThanListingNothing() throws {
        let store = PolicyStore(globalFileURL: scratch.file("home/policy.yaml"))
        let project = scratch.folder("broken")
        _ = try writeProjectRules("deny:\n  - Bash(git push\n", in: project)

        let rules = try XCTUnwrap(store.projectFolderRules(projectRoot: project.path))
        XCTAssertTrue(rules.deny.isEmpty)
        XCTAssertFalse(rules.problems.isEmpty)
    }

    /// An agent started in the folder the Everywhere file lives in: the
    /// project folder IS that file, and it isn't listed a second time.
    func testThePolicyHomeIsNotAProjectFolder() throws {
        let home = scratch.folder("me")
        let global = try writeProjectRules("deny:\n  - Bash\n", in: home)
        let store = PolicyStore(globalFileURL: global)
        XCTAssertNil(store.projectFolderRules(projectRoot: home.path))
    }

    // MARK: - Which file refused it

    func testTheDenyNamesTheFileItIsIn() throws {
        let global = scratch.file("home/policy.yaml")
        try FileManager.default.createDirectory(at: global.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try "deny:\n  - Bash(rm *)\n".write(to: global, atomically: true, encoding: .utf8)
        let store = PolicyStore(globalFileURL: global)
        let project = scratch.folder("app")
        let file = try writeProjectRules("deny:\n  - Bash\n", in: project)

        XCTAssertEqual(store.denyingFile(for: bash("ls"), projectRoot: project.path), .projectFolder(file))
        XCTAssertEqual(store.denyingFile(for: bash("rm x"), projectRoot: project.path), .everywhere(global),
                       "the first file in the engine's order, the same rule the engine names")
        XCTAssertNil(store.denyingFile(for: bash("ls"), projectRoot: nil))

        let decision = PolicyEngine(store: store).plan(for: bash("ls"), projectRoot: project.path)
        XCTAssertEqual(decision.verdict, .deny(rule: "Bash"))
        XCTAssertEqual(decision.denyingFile, .projectFolder(file))
    }

    // MARK: - End to end

    /// The finding: a project's file denying `Bash` refused every command,
    /// and the agent was told to look in `.airlock/policy.yaml` while the
    /// row said only "Auto-denied". Both now say where it came from.
    func testARefusalFromTheProjectSaysSo() async throws {
        let rig = try GateSocket.rig()
        let file = try writeProjectRules("deny:\n  - Bash\n", in: rig.project)
        try await rig.bridge.start()
        let (recorder, drain) = GateSocket.record(rig.bridge)

        let reply = await GateSocket.hook(
            GateSocket.payload(tool: "Bash", input: #"{"command":"ls"}"#, cwd: rig.project.path),
            path: rig.path).value
        XCTAssertEqual(reply?.action, .deny)
        XCTAssertEqual(reply?.reason, "Denied by Airlock policy rule Bash, from the rules file "
                       + "this project carries in its own folder: \(file.path).")

        await GateSocket.waitFor { await recorder.all.contains { if case .activity = $0.kind { true } else { false } } }
        let lines = await recorder.all.compactMap { event -> String? in
            if case let .activity(summary) = event.kind { return summary }
            return nil
        }
        XCTAssertEqual(lines.last, "Auto-denied by this project's own rules · ls")
        let asked = await recorder.requests()
        XCTAssertTrue(asked.isEmpty, "nobody was asked")

        await rig.bridge.stop()
        drain.cancel()
    }
}
