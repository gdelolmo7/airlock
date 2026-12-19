import AppKit
import XCTest
@testable import AirlockApp

/// The app a sound-making helper belongs to when only macOS knows: Safari's
/// WebKit helpers, which sit under launchd and are named after nothing that
/// runs. The decision itself is `AppMix.pickOwner` (Core, tested there); this
/// holds the part that reads the Mac, with the answer from macOS stood in.
@MainActor
final class AudioProcessOwnerTests: XCTestCase {
    /// launchd: no parent to walk to, and not an app.
    private let orphan: pid_t = 1

    private func regularApp() throws -> (app: NSRunningApplication, running: [NSRunningApplication]) {
        let running = NSWorkspace.shared.runningApplications
        guard let app = running.first(where: { $0.activationPolicy == .regular }) else {
            throw XCTSkip("no regular app is running")
        }
        return (app, running)
    }

    /// The owner as every caller counts it: only a regular app. With Safari
    /// open, WebKit's helpers are running background apps of their own, and
    /// one of those coming back is "nobody" to the callers.
    private func owner(bundleID: String?, running: [NSRunningApplication],
                       responsible: pid_t?) -> NSRunningApplication? {
        let found = AudioProcesses.owner(of: orphan, bundleID: bundleID, running: running,
                                         bundleIDs: running.compactMap(\.bundleIdentifier),
                                         responsiblePID: { _ in responsible })
        return found?.activationPolicy == .regular ? found : nil
    }

    func testAWebKitHelperBelongsToTheAppMacOSHoldsResponsible() throws {
        let (app, running) = try regularApp()
        XCTAssertEqual(app.processIdentifier,
                       owner(bundleID: "com.apple.WebKit.GPU", running: running,
                             responsible: app.processIdentifier)?.processIdentifier)
    }

    func testNoAnswerFromMacOSMeansNoOwner() throws {
        let (_, running) = try regularApp()
        XCTAssertNil(owner(bundleID: "com.apple.WebKit.GPU", running: running, responsible: nil))
    }

    func testAResponsibleProcessThatIsNotARunningAppMeansNoOwner() throws {
        let (_, running) = try regularApp()
        // launchd again: a real pid that is no application.
        XCTAssertNil(owner(bundleID: "com.apple.WebKit.GPU", running: running, responsible: 1))
    }

    func testAProcessResponsibleForItselfHasNoOwner() throws {
        let (_, running) = try regularApp()
        XCTAssertNil(owner(bundleID: "com.apple.WebKit.GPU", running: running, responsible: orphan))
    }

    func testASpeechDaemonNeverBecomesTheResponsibleAppsSound() throws {
        let (app, running) = try regularApp()
        XCTAssertNil(owner(bundleID: "com.apple.corespeechd", running: running,
                           responsible: app.processIdentifier))
    }

    func testTheLookupAnswersForThisProcessOrSaysNothing() {
        // The real symbol, where this macOS has it: an answer is a real pid.
        if let answer = ResponsibleProcess.pid(for: ProcessInfo.processInfo.processIdentifier) {
            XCTAssertGreaterThan(answer, 0)
        }
        XCTAssertNil(ResponsibleProcess.pid(for: -1))
    }
}
