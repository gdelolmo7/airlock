import XCTest
import AirlockCore
@testable import AirlockApp

/// `DropWork.watched`: a long job that keeps moving is left to finish, and
/// one that stops moving ends with `.stuck` even when it never hears the
/// cancel, which is how Apple's speech engine once held a recording until
/// Airlock quit.
final class DropWorkWatchTests: XCTestCase {
    func testWorkThatNeverMovesIsStoppedWithoutWaitingForIt() async {
        let started = Date()
        do {
            _ = try await DropWork.watched(stuckAfter: .milliseconds(200)) { _ -> String in
                // Ignores cancellation, as a stuck framework call would.
                await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
                return "never"
            }
            XCTFail("a job that never moves must not finish")
        } catch DropWork.Failure.stuck {
            // Generous: the point is that it doesn't wait for the job, and a
            // busy Mac running the whole suite can be slow to wake the watch.
            XCTAssertLessThan(Date().timeIntervalSince(started), 5, "given up soon after the limit")
        } catch {
            XCTFail("expected stuck, got \(error)")
        }
    }

    func testWorkThatKeepsMovingIsLeftToFinish() async throws {
        let words = try await DropWork.watched(stuckAfter: .seconds(1)) { beat in
            // Longer than the limit in all, a beat every 50 ms. The limit is
            // twenty beats wide so a busy Mac (the full suite at background
            // priority once stalled a 50 ms sleep past a 200 ms limit) can't
            // read as stuck.
            for _ in 0..<30 {
                try await Task.sleep(for: .milliseconds(50))
                beat()
            }
            return "hola"
        }
        XCTAssertEqual(words, "hola")
    }

    func testAFailureIsPassedOnAsItIs() async {
        do {
            _ = try await DropWork.watched(stuckAfter: .seconds(5)) { _ -> String in
                throw DropWork.Failure.noSpeech
            }
            XCTFail("the failure must come through")
        } catch DropWork.Failure.noSpeech {
        } catch {
            XCTFail("expected noSpeech, got \(error)")
        }
    }
}
