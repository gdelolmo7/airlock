import XCTest
@testable import AirlockCore

/// The licence server writes online notes with its own copy of the rules
/// (`worker/src/instructions.js`) and ignores the copy a request carries, so
/// the key to online notes buys call notes and nothing else. This keeps the
/// two copies the same: a change to `CallNotesPrompts.cloudInstructions` or
/// `cloudTopicsInstructions` goes into the server's file in the same commit.
///
/// The public copy of the source has no `worker/`, so there it is skipped.
final class ServerNotesInstructionsTests: XCTestCase {
    func testTheServerHoldsTheAppsRulesForEveryShape() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("worker/src/instructions.js")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            throw XCTSkip("no worker/ in this copy of the source")
        }
        let start = try XCTUnwrap(text.firstIndex(of: "{"))
        let end = try XCTUnwrap(text.lastIndex(of: "}"))
        let lines = try JSONDecoder().decode([String: [String]].self, from: Data(text[start...end].utf8))

        XCTAssertEqual(Set(lines.keys), ["notes", "topics"])
        XCTAssertEqual(lines["notes"]?.joined(separator: "\n"), CallNotesPrompts.cloudInstructions,
                       "the server's \"notes\" rules differ from the app's: copy them into worker/src/instructions.js")
        XCTAssertEqual(lines["topics"]?.joined(separator: "\n"), CallNotesPrompts.cloudTopicsInstructions,
                       "the server's \"topics\" rules differ from the app's: copy them into worker/src/instructions.js")
    }
}
