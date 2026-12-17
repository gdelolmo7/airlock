import AirlockCore
import XCTest
@testable import AirlockApp

/// Naming voices: typing a name another voice already has warns that the
/// two will show as one person, and two voices with one name can still be
/// told apart by their numbers.
@MainActor
final class CallNotesNamingTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_791_468_600)

    private func room(names: [MeetingVoiceName]) -> MeetingRecord {
        var record = MeetingRecord(
            bundleID: OngoingCall.inPersonBundleID, appName: "In person", startedAt: start,
            segments: (1...3).map { person in
                var line = MeetingSegment(speaker: .them, start: Double(person) * 10, end: Double(person) * 10 + 5,
                                          text: "Line from voice \(person)")
                line.person = person
                return line
            })
        record.replaceNames(with: names)
        return record
    }

    // MARK: - The warning

    func testANameAnotherVoiceHasIsCaught() {
        let drafts: [Int: CallNotesNameDraft] = [1: .init(name: "  jórge "), 2: .init(name: "Alex"),
                                                 3: .init(name: "Jorge")]
        XCTAssertEqual(CallNotesNameDraft.sharer(of: 1, in: drafts), 3)
        XCTAssertEqual(CallNotesNameDraft.sharer(of: 3, in: drafts), 1)
        XCTAssertNil(CallNotesNameDraft.sharer(of: 2, in: drafts))
    }

    func testBlankNamesAndYouAreNeverShared() {
        let drafts: [Int: CallNotesNameDraft] = [1: .init(isYou: true), 2: .init(isYou: true),
                                                 3: .init(name: " "), 4: .init(name: "")]
        XCTAssertNil(CallNotesNameDraft.sharer(of: 1, in: drafts))
        XCTAssertNil(CallNotesNameDraft.sharer(of: 3, in: drafts))
    }

    // MARK: - Telling two of the same name apart

    func testTwoVoicesWithOneNameShowTheirNumbers() {
        let record = room(names: [MeetingVoiceName(voice: 1, name: "Jorge"), MeetingVoiceName(voice: 3, name: "Jorge"),
                                  MeetingVoiceName(voice: 2, name: "Alex")])
        XCTAssertEqual(CallNotesNaming.label("Jorge", of: 1, in: record), "Jorge (Person 1)")
        XCTAssertEqual(CallNotesNaming.label("Jorge", of: 3, in: record), "Jorge (Person 3)")
        XCTAssertEqual(CallNotesNaming.label("Alex", of: 2, in: record), "Alex")
    }

    func testRenamingOneBackSplitsThem() {
        var record = room(names: [MeetingVoiceName(voice: 1, name: "Jorge"), MeetingVoiceName(voice: 3, name: "Jorge")])
        XCTAssertEqual(record.segments.map { record.label(for: $0) }, ["Jorge", "Person 2", "Jorge"])
        record.replaceNames(with: [MeetingVoiceName(voice: 1, name: "", isYou: true),
                                   MeetingVoiceName(voice: 3, name: "Jorge")])
        XCTAssertEqual(record.segments.map { record.label(for: $0) }, ["You", "Person 2", "Jorge"])
        XCTAssertEqual(CallNotesNaming.label("Jorge", of: 3, in: record), "Jorge")
    }
}
