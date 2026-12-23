import AVFoundation
import XCTest
@testable import AirlockApp

/// THE BUG THIS EXISTS FOR: Write it out handed a stereo file straight to
/// the recogniser and the voice model, and both kept only the first side,
/// so a recording with one person on each side lost the second person's
/// words entirely. `AVAudioConverter` never mixes channels; this does.
final class MixedDownTests: XCTestCase {
    private func buffer(_ channels: [[Float]]) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000,
                                                 channels: AVAudioChannelCount(channels.count)))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3))
        buffer.frameLength = 3
        for (index, samples) in channels.enumerated() {
            for (frame, sample) in samples.enumerated() { buffer.floatChannelData![index][frame] = sample }
        }
        return buffer
    }

    func testBothSidesAreHeard() throws {
        // One person on the left, then one on the right.
        let mixed = CallAudioTap.mixedDown(try buffer([[0.8, 0, 0], [0, 0, 0.6]]))
        XCTAssertEqual(mixed, [0.4, 0, 0.3])
    }

    func testOneChannelIsLeftAsItIs() throws {
        XCTAssertEqual(CallAudioTap.mixedDown(try buffer([[0.5, -0.25, 1]])), [0.5, -0.25, 1])
    }
}
