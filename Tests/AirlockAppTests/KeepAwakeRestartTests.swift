import XCTest
import IOKit.pwr_mgt
import AirlockCore
@testable import AirlockApp

/// Keep awake survives Airlock restarting (review WID-18): an update's
/// relaunch, a crash or a quit used to end the hold with nothing said.
///
/// Two models over one defaults suite stand for two runs of the app. The
/// assertions are stand-ins, so nothing here keeps the Mac awake.
@MainActor
final class KeepAwakeRestartTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "KeepAwakeRestartTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        UserDefaults.standard.removeObject(forKey: "keepAwake.untilMinute")
        super.tearDown()
    }

    @MainActor private final class Ledger {
        var held: Set<IOPMAssertionID> = []
        var taken = 0
    }

    /// A run of the app.
    private func launch() -> (SystemControlsModel, Ledger) {
        let ledger = Ledger()
        let model = SystemControlsModel(power: PowerAssertions(
            create: { _, _ in
                ledger.taken += 1
                let id = IOPMAssertionID(ledger.taken)
                ledger.held.insert(id)
                return (kIOReturnSuccess, id)
            },
            release: { id in
                ledger.held.remove(id)
                return kIOReturnSuccess
            }), defaults: defaults)
        return (model, ledger)
    }

    func testATimedHoldIsTakenAgainWithTheSameEnd() {
        let now = Date()
        let (first, _) = launch()
        first.keepAwake(.lasting(minutes: 240), now: now)
        let end = first.awakeUntil

        let (second, ledger) = launch()
        second.resumeSavedHold(now: now.addingTimeInterval(3600))
        XCTAssertTrue(second.isAwake)
        XCTAssertEqual(ledger.held.count, 1)
        XCTAssertEqual(second.awakeUntil, end)
        XCTAssertNil(second.failure)
    }

    func testAHoldWithNoEndIsTakenAgain() {
        let (first, _) = launch()
        first.keepAwake(.untilTurnedOff)

        let (second, _) = launch()
        second.resumeSavedHold()
        XCTAssertTrue(second.isAwake)
        XCTAssertNil(second.awakeUntil)
    }

    func testAnEndThatPassedMeanwhileSaysSoQuietly() {
        let now = Date()
        let (first, _) = launch()
        first.keepAwake(.lasting(minutes: 30), now: now)

        let (second, ledger) = launch()
        second.resumeSavedHold(now: now.addingTimeInterval(2 * 3600))
        XCTAssertFalse(second.isAwake)
        XCTAssertTrue(ledger.held.isEmpty)
        XCTAssertEqual(second.failure, .init(sentence: KeepAwakeTimer.endedMessage, isNote: true))

        // Said once: the launch after that has nothing to say.
        let (third, _) = launch()
        third.resumeSavedHold(now: now.addingTimeInterval(3 * 3600))
        XCTAssertNil(third.failure)
    }

    func testTurningItOffLeavesNothingForTheNextLaunch() {
        let (first, _) = launch()
        first.keepAwake(.lasting(minutes: 60))
        first.activate(.awake)
        XCTAssertFalse(first.isAwake)

        let (second, _) = launch()
        second.resumeSavedHold()
        XCTAssertFalse(second.isAwake)
        XCTAssertNil(second.failure)
    }

    func testAddedTimeIsWhatTheNextLaunchKeeps() {
        let now = Date()
        let (first, _) = launch()
        first.keepAwake(.lasting(minutes: 30), now: now)
        first.addAwakeTime(now: now)
        let end = first.awakeUntil

        let (second, _) = launch()
        second.resumeSavedHold(now: now.addingTimeInterval(45 * 60))
        XCTAssertTrue(second.isAwake)
        XCTAssertEqual(second.awakeUntil, end)
    }

    func testATimeThatRanOutWhileRunningLeavesNothingBehind() {
        let now = Date()
        let (first, _) = launch()
        first.keepAwake(.lasting(minutes: 30), now: now)
        XCTAssertTrue(first.endAwakeIfDue(now: now.addingTimeInterval(30 * 60)))

        let (second, _) = launch()
        second.resumeSavedHold(now: now.addingTimeInterval(31 * 60))
        XCTAssertFalse(second.isAwake)
        XCTAssertNil(second.failure, "the ended line was already said by the run it ended in")
    }
}
