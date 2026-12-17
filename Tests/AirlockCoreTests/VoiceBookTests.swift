import XCTest
@testable import AirlockCore

/// Remembered voices: a voice named by hand in one meeting is known in the
/// next, sure only when clearly so, "maybe" one or two people when close,
/// and nothing a guess said is ever learnt.
final class VoiceBookTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_791_468_600)

    /// A print made of `parts` (axis, weight): axes stand for voices, so
    /// how alike two prints are is easy to set.
    private func print(_ parts: [(Int, Float)]) -> [Float] {
        var vector = [Float](repeating: 0, count: 256)
        for (axis, weight) in parts { vector[axis] = weight }
        return VoiceBook.normalised(vector)
    }

    private let ana = VoiceBook.Who(name: "Ana")
    private let bo = VoiceBook.Who(name: "Bo")

    /// Ana (axis 0) and Bo (axis 1) named by hand in meeting "one", and you
    /// (axis 2) in the room.
    private func book() -> VoiceBook {
        var book = VoiceBook()
        book.hear([1: (print([(0, 1)]), 20), 2: (print([(1, 1)]), 20), 3: (print([(2, 1)]), 20)], in: "one",
                  names: [MeetingVoiceName(voice: 1, name: "Ana"), MeetingVoiceName(voice: 2, name: "Bo"),
                          MeetingVoiceName(voice: 3, name: "", isYou: true)],
                  at: day)
        return book
    }

    // MARK: - Recognising

    func testAVoiceNamedOnceIsKnownInTheNextMeeting() {
        let matches = book().recognise([4: print([(0, 1), (9, 0.3)]), 7: print([(2, 1), (8, 0.2)])], in: "two")
        XCTAssertEqual(matches, [4: .sure(ana), 7: .sure(.you)])
    }

    func testAVoiceIsNeverRecognisedFromItsOwnMeeting() {
        XCTAssertEqual(book().recognise([1: print([(0, 1)])], in: "one"), [:])
    }

    func testCloseButNotSureAsksAboutOnePerson() {
        // About 0.62 like Ana: worth asking, not worth a name.
        let matches = book().recognise([1: print([(0, 0.62), (9, 0.785)])], in: "two")
        XCTAssertEqual(matches, [1: .maybe([ana])])
    }

    func testSoundingLikeTwoPeopleAsksAboutBoth() {
        // 0.72 like Ana and 0.69 like Bo: close to both, too close to pick.
        let matches = book().recognise([1: print([(0, 0.72), (1, 0.69)])], in: "two")
        XCTAssertEqual(matches, [1: .maybe([ana, bo])])
    }

    func testAFarVoiceIsNobody() {
        XCTAssertEqual(book().recognise([1: print([(9, 1), (0, 0.4)])], in: "two"), [:])
    }

    func testOnlyTheClosestOfTwoVoicesIsSurelyThatPerson() {
        let matches = book().recognise([1: print([(0, 1), (9, 0.2)]), 2: print([(0, 1), (9, 0.5)])], in: "two")
        XCTAssertEqual(matches[1], .sure(ana))
        XCTAssertNil(matches[2])
    }

    func testNamesWrittenDifferentlyAreOnePerson() {
        var book = book()
        book.hear([1: (print([(0, 1)]), 20)], in: "two", names: [MeetingVoiceName(voice: 1, name: "ana")], at: day)
        XCTAssertEqual(book.people.count, 3)
        XCTAssertEqual(book.people.first, .you)
        XCTAssertEqual(book.recognise([5: print([(0, 1)])], in: "three").count, 1)
    }

    // MARK: - Learning

    func testAGuessIsNeverLearnt() {
        var book = VoiceBook()
        book.hear([1: (print([(0, 1)]), 20), 2: (print([(1, 1)]), 20)], in: "one",
                  names: [MeetingVoiceName(voice: 1, name: "Ana", guessed: true),
                          MeetingVoiceName(voice: 2, name: "", isYou: true, guessed: true)],
                  at: day)
        XCTAssertTrue(book.people.isEmpty)
        XCTAssertEqual(book.heard.count, 2)
    }

    func testANameGivenAfterTheMeetingIsLearnt() {
        var book = VoiceBook()
        book.hear([1: (print([(0, 1)]), 20)], in: "one", names: [], at: day)
        XCTAssertTrue(book.people.isEmpty)
        book.name([MeetingVoiceName(voice: 1, name: "Ana")], in: "one")
        XCTAssertEqual(book.people, [ana])
        book.name([], in: "one")
        XCTAssertTrue(book.people.isEmpty)
    }

    func testTooLittleTalkIsNotKept() {
        var book = VoiceBook()
        book.hear([1: (print([(0, 1)]), 2)], in: "one", names: [MeetingVoiceName(voice: 1, name: "Ana")], at: day)
        XCTAssertTrue(book.heard.isEmpty)
    }

    func testAVoiceHeardAgainInTheSameMeetingAddsToItsPrint() throws {
        var book = VoiceBook()
        book.hear([1: (print([(0, 1)]), 10)], in: "one", names: [], at: day)
        book.hear([1: (print([(1, 1)]), 30)], in: "one", names: [], at: day)
        let entry = try XCTUnwrap(book.heard.first)
        XCTAssertEqual(book.heard.count, 1)
        XCTAssertEqual(entry.seconds, 40)
        XCTAssertGreaterThan(entry.print[1], entry.print[0])
    }

    func testForgettingSomeoneTakesEveryPrintOfThem() {
        var book = book()
        book.forget(ana)
        XCTAssertEqual(book.people, [.you, bo])
        XCTAssertEqual(book.recognise([1: print([(0, 1)])], in: "two"), [:])
        book.forgetEveryone()
        XCTAssertTrue(book.heard.isEmpty)
    }

    func testOnlyRecentUnnamedVoicesAndAFewPrintsEachAreKept() {
        var book = VoiceBook()
        for meeting in 0..<30 {
            book.hear([1: (print([(0, 1)]), 10), 2: (print([(1, 1)]), 10)], in: "m\(meeting)",
                      names: [MeetingVoiceName(voice: 1, name: "Ana")], at: day.addingTimeInterval(Double(meeting)))
        }
        XCTAssertEqual(book.heard.filter { $0.who == ana }.count, VoiceBook.printsPerPerson)
        let unnamed = book.heard.filter { $0.who == nil }
        XCTAssertEqual(unnamed.count, VoiceBook.meetingsKept)
        XCTAssertFalse(unnamed.contains { $0.meeting == "m0" })
    }

    // MARK: - Naming a meeting

    private func room() -> MeetingRecord {
        MeetingRecord(bundleID: OngoingCall.inPersonBundleID, appName: "In person", startedAt: day)
    }

    func testASureMatchIsAGuessedName() {
        var record = room()
        let named = VoiceBook.name(&record, as: [1: .sure(ana), 2: .maybe([bo])])
        XCTAssertEqual(named, [1: ana])
        XCTAssertEqual(record.names, [MeetingVoiceName(voice: 1, name: "Ana", guessed: true)])
    }

    func testAMatchNeverReplacesANameGivenByHand() {
        var record = room()
        record.name(1, as: "Carla")
        record.name(3, as: "Ana")
        VoiceBook.name(&record, as: [1: .sure(bo), 2: .sure(ana)])
        XCTAssertEqual(record.names, [MeetingVoiceName(voice: 1, name: "Carla"), MeetingVoiceName(voice: 3, name: "Ana")])
    }

    func testYourVoiceOutweighsTheLoudnessGuess() {
        var record = room()
        record.give(1, nil, isYou: true, guessed: true)
        VoiceBook.name(&record, as: [2: .sure(.you)])
        XCTAssertEqual(record.names, [MeetingVoiceName(voice: 2, name: "", isYou: true, guessed: true)])
    }

    func testAPrintReplacesAGuessedYouOnItsVoice() {
        var record = room()
        record.give(1, nil, isYou: true, guessed: true)
        VoiceBook.name(&record, as: [1: .sure(ana)])
        XCTAssertEqual(record.names, [MeetingVoiceName(voice: 1, name: "Ana", guessed: true)])
    }

    func testYouIsNeverGuessedOnACall() {
        var record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: day)
        VoiceBook.name(&record, as: [1: .sure(.you)])
        XCTAssertTrue(record.names.isEmpty)
    }

    func testThatsMeByHandLeavesGuessedNamesAlone() {
        var record = room()
        VoiceBook.name(&record, as: [1: .sure(ana)])
        record.name(2, as: nil, isYou: true)
        XCTAssertEqual(record.names, [MeetingVoiceName(voice: 1, name: "Ana", guessed: true),
                                      MeetingVoiceName(voice: 2, name: "", isYou: true)])
    }

    func testAGuessedNameIsSavedAsAGuess() throws {
        let guessed = MeetingVoiceName(voice: 1, name: "Ana", guessed: true)
        XCTAssertEqual(try JSONDecoder().decode(MeetingVoiceName.self, from: JSONEncoder().encode(guessed)), guessed)
        XCTAssertFalse(guessed.isGuessedYou)
    }

    // MARK: - Clips

    private func span(_ voice: Int, _ start: Double, _ end: Double) -> CallVoices.Span {
        CallVoices.Span(voice: voice, start: start, end: end)
    }

    func testAClipLeavesOutTheEdgesAndKeepsTheLatestTenSeconds() {
        let talk = span(1, 0, 30)
        XCTAssertEqual(VoiceBook.clip(of: talk, among: [talk], within: 0...100), 19.5...29.5)
        XCTAssertEqual(VoiceBook.clip(of: span(1, 0, 5), among: [], within: 0...100), 0.5...4.5)
    }

    func testAClipStaysInsideTheAudioAtHand() {
        XCTAssertEqual(VoiceBook.clip(of: span(1, 0, 30), among: [], within: 12...20), 12...20)
        XCTAssertNil(VoiceBook.clip(of: span(1, 0, 30), among: [], within: 40...60))
    }

    func testTalkOverSomebodyElseIsLeftOut() {
        let talk = span(1, 0, 20)
        // Voice 2 cuts in from 8 to 16: 0.5–8 is the longest clean piece.
        XCTAssertEqual(VoiceBook.clip(of: talk, among: [talk, span(2, 8, 16)], within: 0...100), 0.5...8)
        // Cut into pieces too short to trust.
        XCTAssertNil(VoiceBook.clip(of: talk, among: [span(2, 3, 6), span(3, 8, 11), span(2, 13, 17)],
                                    within: 0...100))
    }

    func testTooShortATurnMakesNoClip() {
        XCTAssertNil(VoiceBook.clip(of: span(1, 0, 3.5), among: [], within: 0...100))
    }

    // MARK: - On disk

    func testTheBookIsKeptForThisUserAloneAndGoesWhenEmpty() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("voices.json")
        var book = book()
        try book.save(to: file)
        XCTAssertEqual(VoiceBook.load(from: file), book)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)

        book.forgetEveryone()
        try book.save(to: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(VoiceBook.load(from: file), VoiceBook())
    }
}
