import XCTest
@testable import AirlockCore

final class HostAppTests: XCTestCase {
    func testNamesTheBundleACommandRunsFrom() {
        XCTAssertEqual(HostApp.name(ofCommand: "/Applications/Orca.app/Contents/MacOS/orca-provider-exec --x"), "Orca")
        XCTAssertEqual(HostApp.name(ofCommand: "/Applications/Claude.app/Contents/MacOS/Claude"), "Claude")
    }

    func testAHelperBelongsToTheOutermostApp() {
        let helper = "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper"
        XCTAssertEqual(HostApp.name(ofCommand: helper), "Visual Studio Code")
    }

    func testAProgramOutsideAnyBundleHasNoHost() {
        XCTAssertNil(HostApp.name(ofCommand: "/Users/me/.local/bin/claude"))
        XCTAssertNil(HostApp.name(ofCommand: "-zsh"))
        XCTAssertNil(HostApp.name(ofCommand: "node /Applications/Foo.app/Contents/Resources/x.js"))
    }

    /// The chain seen on a real Mac: the hook, the agent, the host's helper,
    /// and a background host process that lives outside the bundle.
    func testFindsTheNearestAncestorInsideAnApp() {
        let snapshot = ProcessSnapshot(entries: [
            .init(pid: 10, ppid: 1, tty: nil, command: "/Users/me/Library/Application Support/orca/daemon-host/Orca"),
            .init(pid: 20, ppid: 10, tty: nil, command: "/Applications/Orca.app/Contents/MacOS/orca-provider-exec"),
            .init(pid: 30, ppid: 20, tty: "/dev/ttys004", command: "/Users/me/.local/bin/claude"),
            .init(pid: 40, ppid: 30, tty: "/dev/ttys004", command: "/Users/me/.airlock/bin/airlock-hook --event Stop"),
        ])
        XCTAssertEqual(HostApp.name(above: 40, in: snapshot), "Orca")
    }

    func testNoAppAboveMeansNoHost() {
        let snapshot = ProcessSnapshot(entries: [
            .init(pid: 30, ppid: 1, tty: nil, command: "/usr/sbin/sshd"),
            .init(pid: 40, ppid: 30, tty: nil, command: "/Users/me/.airlock/bin/airlock-hook"),
        ])
        XCTAssertNil(HostApp.name(above: 40, in: snapshot))
    }
}
