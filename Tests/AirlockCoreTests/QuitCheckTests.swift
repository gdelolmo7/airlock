import CoreServices
import XCTest
@testable import AirlockCore

final class QuitCheckTests: XCTestCase {
    func testNotTakingNotesNeverAsks() {
        for reason in [QuitCheck.Reason.asked, .macEnding, .updating] {
            XCTAssertFalse(QuitCheck.asks(takingNotes: false, reason: reason))
        }
    }

    func testAQuitDuringNotesAsks() {
        XCTAssertTrue(QuitCheck.asks(takingNotes: true, reason: .asked))
    }

    /// A question at log out holds up the whole Mac.
    func testTheMacEndingIsNeverHeldUp() {
        XCTAssertFalse(QuitCheck.asks(takingNotes: true, reason: .macEnding))
    }

    /// "Install and Relaunch" restarts Airlock, which would cut the call
    /// being written down. It used to go straight through; it asks now.
    func testAnUpdateRelaunchDuringNotesAsks() {
        XCTAssertTrue(QuitCheck.asks(takingNotes: true, reason: .updating))
    }

    // MARK: - Reading the reason

    /// ⌘Q has no event at all; the Dock's Quit and a script send one with
    /// no reason in it.
    func testNoReasonIsAPersonAsking() {
        XCTAssertEqual(QuitCheck.reason(quitReasonCode: nil, updating: false), .asked)
        XCTAssertEqual(QuitCheck.reason(quitReasonCode: 0, updating: false), .asked)
    }

    /// The codes are spelled out in Core, which cannot see the system's
    /// constants; this pins them to the real ones.
    func testEveryEndOfSessionCodeIsRecognised() {
        let system: [AEEventID] = [AEEventID(kAELogOut), AEEventID(kAEReallyLogOut),
                                   AEEventID(kAEShowRestartDialog), AEEventID(kAEShowShutdownDialog),
                                   AEEventID(kAERestart), AEEventID(kAEShutDown)]
        XCTAssertEqual(QuitCheck.macEndingCodes, Set(system))
        for code in system {
            XCTAssertEqual(QuitCheck.reason(quitReasonCode: code, updating: false), .macEnding)
        }
    }

    func testAnUnknownCodeStillAsks() {
        XCTAssertEqual(QuitCheck.reason(quitReasonCode: QuitCheck.fourCharCode("quit"), updating: false), .asked)
    }

    func testAnUpdateRelaunchIsReadAsUpdating() {
        XCTAssertEqual(QuitCheck.reason(quitReasonCode: nil, updating: true), .updating)
        XCTAssertEqual(QuitCheck.reason(quitReasonCode: QuitCheck.fourCharCode("quit"), updating: true), .updating)
    }

    /// The Mac shutting down still wins: nothing holds up a restart, even
    /// with an update on its way.
    func testTheMacEndingWinsOverAnUpdate() {
        XCTAssertEqual(QuitCheck.reason(quitReasonCode: AEEventID(kAEShutDown), updating: true), .macEnding)
    }

    // MARK: - The words

    func testTheQuestionNamesWhatStops() {
        let call = QuitCheck.question(inPerson: false)
        XCTAssertEqual(call.title, "Airlock is taking notes")
        XCTAssertTrue(call.message.contains("this call"))
        XCTAssertTrue(call.message.contains("kept"))
        XCTAssertEqual(call.keep, "Keep taking notes")
        XCTAssertEqual(call.quit, "Quit anyway")
        XCTAssertTrue(QuitCheck.question(inPerson: true).message.contains("this meeting"))
    }

    /// The update's question says it is the update that would stop the
    /// notes, and what happens to the update if the notes carry on.
    func testTheUpdateQuestionSaysWhatHappensToTheUpdate() {
        let call = QuitCheck.question(inPerson: false, updating: true)
        XCTAssertEqual(call.title, "Airlock is taking notes")
        XCTAssertTrue(call.message.hasPrefix("Updating now restarts Airlock"))
        XCTAssertTrue(call.message.contains("this call"))
        XCTAssertTrue(call.message.contains("kept"))
        XCTAssertTrue(call.message.contains("next time it quits"))
        XCTAssertEqual(call.keep, "Keep taking notes")
        XCTAssertEqual(call.quit, "Update now")
        XCTAssertTrue(QuitCheck.question(inPerson: true, updating: true).message.contains("this meeting"))
        XCTAssertEqual(QuitCheck.question(inPerson: false, updating: false), QuitCheck.question(inPerson: false))
    }
}
