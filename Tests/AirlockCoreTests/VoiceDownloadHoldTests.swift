import Foundation
import XCTest
@testable import AirlockCore

/// A voice model held back by the network says what it waits for
/// (`VoiceDownloadHold`), rather than "tries again by itself", which on
/// that network never brings it.
final class VoiceDownloadHoldTests: XCTestCase {
    private func refused(_ reason: URLError.NetworkUnavailableReason) -> URLError {
        URLError(.notConnectedToInternet,
                 userInfo: [NSURLErrorNetworkUnavailableReasonKey: NSNumber(value: reason.rawValue)])
    }

    func testANetworkThatChargesOrSavesDataIsAWaitNotAFailure() {
        XCTAssertEqual(VoiceDownloadHold(refused(.expensive)), .chargedNetwork)
        XCTAssertEqual(VoiceDownloadHold(refused(.constrained)), .lowDataMode)
    }

    func testEveryOtherFailureIsNotAWait() {
        XCTAssertNil(VoiceDownloadHold(URLError(.timedOut)))
        XCTAssertNil(VoiceDownloadHold(URLError(.notConnectedToInternet)))
        XCTAssertNil(VoiceDownloadHold(refused(.cellular)))
        XCTAssertNil(VoiceDownloadHold(CocoaError(.fileWriteNoPermission)))
    }

    func testItSaysWhatItWaitsForAndHowToGetItAnyway() {
        XCTAssertEqual(VoiceDownloadHold.chargedNetwork.sentence,
                       "The voice model is waiting for Wi-Fi, because this network may charge for data. "
                       + "Download now gets it anyway.")
        XCTAssertEqual(VoiceDownloadHold.lowDataMode.sentence,
                       "The voice model is waiting for a network that isn't in Low Data Mode. "
                       + "Download now gets it anyway.")
        XCTAssertEqual(VoiceDownloadHold.button, "Download now")
        for hold in [VoiceDownloadHold.chargedNetwork, .lowDataMode] {
            XCTAssertTrue(hold.sentence.contains(VoiceDownloadHold.button))
        }
    }
}
