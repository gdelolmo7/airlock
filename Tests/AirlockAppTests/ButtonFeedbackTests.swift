import SwiftUI
import XCTest
@testable import AirlockApp

/// Review MOT-01 and MOT-03: buttons answer a hover and a press, the same
/// way everywhere, and the pointing hand is never left behind.
final class ButtonFeedbackTests: XCTestCase {

    func testAPressDipsAndDims() {
        XCTAssertEqual(ButtonFeedback.scale(pressed: true, reduceMotion: false), 0.97, accuracy: 0.0001)
        XCTAssertEqual(ButtonFeedback.opacity(pressed: true), 0.8, accuracy: 0.0001)
    }

    func testAtRestNothingChanges() {
        XCTAssertEqual(ButtonFeedback.scale(pressed: false, reduceMotion: false), 1)
        XCTAssertEqual(ButtonFeedback.opacity(pressed: false), 1)
        XCTAssertEqual(ButtonFeedback.brightness(hovered: false), 0)
    }

    /// Reduce Motion: nothing shrinks; the press is said by the dim alone.
    func testReduceMotionKeepsTheSizeAndTheDim() {
        XCTAssertEqual(ButtonFeedback.scale(pressed: true, reduceMotion: true), 1)
        XCTAssertEqual(ButtonFeedback.opacity(pressed: true), 0.8, accuracy: 0.0001)
    }

    func testAHoverBrightensBySixPercent() {
        XCTAssertEqual(ButtonFeedback.brightness(hovered: true), 0.06, accuracy: 0.0001)
    }

    /// A disabled button draws its own disabled look, and answers nothing.
    func testADisabledButtonAnswersNothing() {
        XCTAssertEqual(ButtonFeedback.scale(pressed: true, enabled: false, reduceMotion: false), 1)
        XCTAssertEqual(ButtonFeedback.opacity(pressed: true, enabled: false), 1)
        XCTAssertEqual(ButtonFeedback.brightness(hovered: true, enabled: false), 0)
    }

    /// "Approved" or "Denied" holds for a beat before the card goes, never
    /// long enough to slow a queue of requests (motion item 2).
    func testTheAnswerBeatIsShort() {
        XCTAssertGreaterThan(PermissionCardView.answerBeat, .zero)
        XCTAssertLessThanOrEqual(PermissionCardView.answerBeat, .milliseconds(400))
    }

    // MARK: - Read from the sources

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // AirlockAppTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // repo root
        .appendingPathComponent("Sources/AirlockApp")

    private func code(_ relative: String) throws -> String {
        let text = try String(contentsOf: Self.sources.appendingPathComponent(relative), encoding: .utf8)
        return text.components(separatedBy: "\n")
            .map { $0.components(separatedBy: "//").first ?? "" }
            .joined(separator: "\n")
    }

    /// The buttons clicked most (the request card, the tab strip, every
    /// button in Settings, the music controls and dictation's card) use the
    /// shared style, not the plain one that answers nothing.
    func testTheMostClickedButtonsUseTheSharedStyle() throws {
        for file in ["Views/PermissionCardView.swift", "Views/NotchTopBar.swift",
                     "Widgets/Media/MediaViews.swift", "Dictation/DictationOverlayView.swift"] {
            XCTAssertFalse(try code(file).contains(".buttonStyle(.plain)"), "\(file) still has a plain button")
        }
        let look = try code("Settings/SettingsLook.swift")
        for component in ["struct LookButton", "struct LookMoreButton"] {
            let start = try XCTUnwrap(look.range(of: component))
            let rest = look[start.upperBound...]
            let body = rest[..<(rest.range(of: "\nstruct ")?.lowerBound ?? rest.endIndex)]
            XCTAssertTrue(body.contains(".buttonStyle(") && body.contains(".airlock"),
                          "\(component) should use the shared style")
            XCTAssertFalse(body.contains(".buttonStyle(.plain)"), "\(component) still has a plain button")
        }
    }

    /// MOT-03: the pointing hand is pushed in one place, `Clickable`, which
    /// remembers whether it pushed and pops when its view goes. A raw push
    /// anywhere else can leave the whole Mac with a hand for a cursor.
    func testThePointingHandIsPushedOnlyByClickable() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
        var found: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let relative = String(url.path.dropFirst(Self.sources.path.count + 1))
            if relative == "Views/DesignTokens.swift" { continue }
            let lines = try code(relative).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains("NSCursor.pointingHand.push") {
                found.append("\(relative):\(index + 1)")
            }
        }
        XCTAssertEqual(found, [], "use .clickable(), which pops the hand when its view goes")
    }
}
