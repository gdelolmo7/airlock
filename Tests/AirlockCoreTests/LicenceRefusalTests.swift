import Foundation
import XCTest
@testable import AirlockCore

/// A licence refusal is shown in the Mac's language when the server names its
/// code, and as the server's own sentence when it doesn't (review PLAN-10).
final class LicenceRefusalTests: XCTestCase {
    func testEveryKnownCodeHasASentence() {
        for code in LicenceRefusal.known {
            let sentence = LicenceRefusal.sentence(for: code)
            XCTAssertNotNil(sentence, code)
            XCTAssertFalse(sentence?.isEmpty ?? true, code)
            // A sentence, never the code word itself.
            XCTAssertNotEqual(sentence, code)
            XCTAssertTrue(sentence?.contains(" ") ?? false, code)
        }
    }

    func testAnUnknownOrMissingCodeHasNone() {
        XCTAssertNil(LicenceRefusal.sentence(for: nil))
        XCTAssertNil(LicenceRefusal.sentence(for: ""))
        XCTAssertNil(LicenceRefusal.sentence(for: "something_added_later"))
    }

    func testTheCodeWinsOverTheServersSentence() {
        let payload = ["error": "Whatever the server said, in English.", "reason": "paused"]
        XCTAssertEqual(LicenceRefusal.message(in: payload), LicenceRefusal.sentence(for: "paused"))
    }

    func testAnUnknownCodeFallsBackToTheServersSentence() {
        let payload = ["error": "A sentence from a newer server.", "reason": "something_added_later"]
        XCTAssertEqual(LicenceRefusal.message(in: payload), "A sentence from a newer server.")
    }

    func testAnOldServerWithNoCodeIsShownAsItWas() {
        XCTAssertEqual(LicenceRefusal.message(in: ["error": "That key was not recognised."]),
                       "That key was not recognised.")
        XCTAssertNil(LicenceRefusal.message(in: [:]))
    }

    /// Every code the server can send has words here, and no word here is
    /// for a code the server never sends. The worker's source is private and
    /// left out of the public copy, so this only runs beside it.
    func testTheCodesMatchTheServers() throws {
        let worker = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("worker/src/refusals.js")
        guard let source = try? String(contentsOf: worker, encoding: .utf8) else {
            throw XCTSkip("the worker's source isn't here")
        }
        let block = try XCTUnwrap(source.range(of: "REASONS = Object.freeze({")
            .flatMap { start in source.range(of: "});", range: start.upperBound..<source.endIndex)
                .map { source[start.upperBound..<$0.lowerBound] } })
        let regex = try NSRegularExpression(pattern: #"^\s*([a-z_]+):\s*""#, options: .anchorsMatchLines)
        let text = String(block)
        var codes = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        // The sentences known by how they start (`BY_START`).
        let started = try NSRegularExpression(pattern: #"^\s*\["[^"]*",\s*"([a-z_]+)"\]"#, options: .anchorsMatchLines)
        codes += started.matches(in: source, range: NSRange(source.startIndex..., in: source))
            .compactMap { Range($0.range(at: 1), in: source).map { String(source[$0]) } }
        XCTAssertFalse(codes.isEmpty)
        XCTAssertEqual(Set(codes), Set(LicenceRefusal.known))
    }
}
