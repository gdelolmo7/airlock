import XCTest
@testable import AirlockApp

/// "Ask for what Airlock uses" on Settings › Permissions (SET-12).
///
/// Accessibility is offered, never pushed (the owner, 2026-12-16): its macOS
/// dialog reads like a security alarm, and dictation works without it. The
/// page's brightest button asked for it anyway.
@MainActor
final class PermissionSweepTests: XCTestCase {
    func testTheSweepNeverAsksForAccessibility() {
        let names = PermissionSweep.steps(dictation: DictationModel(),
                                          calendar: CalendarWidgetModel(previewing: .notDetermined))
            .map(\.name)
        XCTAssertEqual(names, ["Microphone", "Calendar", "Input Monitoring"])
    }

    /// The line under the button names what is left for the sweep, so it
    /// never sends somebody after Accessibility either, and with the rest
    /// allowed the row says it is done.
    func testAccessibilityIsNeverNamedAsStillToAllow() {
        let facts = PermissionFacts(calendar: .allowed, microphone: .allowed,
                                    inputMonitoring: .allowed, accessibility: .notAllowed)
        XCTAssertEqual(facts.missing, [])
        let some = PermissionFacts(calendar: .notAsked, microphone: .allowed,
                                   inputMonitoring: .notAllowed, accessibility: .notAllowed)
        XCTAssertEqual(some.missing, ["Calendar", "Input Monitoring"])
    }
}
