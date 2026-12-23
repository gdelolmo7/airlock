import AirlockCore
import XCTest

/// Searching inside calls (review CALL-13): which calls, how many places,
/// what the list shows under each, and where the transcript opens.
final class CallSearchTests: XCTestCase {
    private static let start = Date(timeIntervalSince1970: 1_791_000_000)

    private func document(title: String = "Weekly", page: String? = nil, said: [(TimeInterval, String)] = [],
                          typed: [(TimeInterval, String)] = []) -> CallSearch.Document {
        var record = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: Self.start,
                                   endedAt: Self.start.addingTimeInterval(7_200),
                                   segments: said.map { MeetingSegment(speaker: .them, start: $0.0, end: $0.0 + 4, text: $0.1) },
                                   event: MeetingEvent(title: title, start: Self.start))
        for (at, text) in typed { record.jot(text, at: at) }
        return CallSearch.Document(record: record, page: page)
    }

    func testEveryWordMustBeSomewhereInTheCall() {
        let doc = document(said: [(10, "Ana booked the room"), (6_000, "the budget is tight")])
        XCTAssertNotNil(CallSearch.find("budget ana", in: doc), "words from different lines still find the call")
        XCTAssertNil(CallSearch.find("budget giraffe", in: doc))
        XCTAssertNil(CallSearch.find("   ", in: doc), "nothing searched finds nothing inside")
    }

    func testCaseAndAccentsDoNotMatter() {
        let doc = document(said: [(30, "La reunión del presupuesto")])
        XCTAssertEqual(CallSearch.find("REUNION", in: doc)?.count, 1)
        XCTAssertNotNil(CallSearch.find("reunión", in: doc))
    }

    /// A word said once, late in a two-hour call: one place, and the
    /// transcript opens there.
    func testAWordSaidOnceLateOpensWhereItWasSaid() throws {
        var said: [(TimeInterval, String)] = (0..<500).map { (Double($0) * 10, "line number \($0) about nothing") }
        said.append((6_900, "and the budget goes to Marta"))
        let found = try XCTUnwrap(CallSearch.find("budget", in: document(said: said)))
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.moments, [6_900])
        XCTAssertEqual(found.best?.place, .said(6_900))
        XCTAssertEqual(found.best?.text, "and the budget goes to Marta")
    }

    /// The places are the lines holding every word when there are any;
    /// otherwise the lines holding some of them.
    func testPlacesAreLinesWithEveryWordElseAnyWord() throws {
        let together = document(said: [(10, "budget"), (20, "Ana and the budget"), (30, "Ana again")])
        let both = try XCTUnwrap(CallSearch.find("ana budget", in: together))
        XCTAssertEqual(both.count, 1)
        XCTAssertEqual(both.moments, [20])

        let apart = document(said: [(10, "budget"), (20, "nothing"), (30, "Ana")])
        let each = try XCTUnwrap(CallSearch.find("ana budget", in: apart))
        XCTAssertEqual(each.count, 2)
        XCTAssertEqual(each.moments, [10, 30])
    }

    func testTypedNotesAreMomentsAndTheNotesPageIsAPlace() throws {
        let doc = document(page: "# Weekly\n\n## Summary\n- The **press list** is late\n", said: [(40, "hello")],
                           typed: [(90, "Ask Tom about the press list")])
        let found = try XCTUnwrap(CallSearch.find("press list", in: doc))
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found.moments, [90])
        XCTAssertEqual(found.best?.place, .typed(90), "said or typed comes before the notes")

        let notesOnly = try XCTUnwrap(CallSearch.find("late", in: doc))
        XCTAssertEqual(notesOnly.best, CallSearch.Line(place: .notes, text: "The press list is late"))
        XCTAssertEqual(notesOnly.moments, [])
    }

    func testOnlyTheNameMatchingHasNothingToShowUnderIt() throws {
        let found = try XCTUnwrap(CallSearch.find("weekly", in: document(page: "# Weekly\n\nNothing.")))
        XCTAssertEqual(found.count, 1)
        XCTAssertNil(found.best, "the name is on the row already")
        XCTAssertEqual(found.moments, [])
    }

    func testTheSnippetIsShortAndAroundTheWord() {
        let long = "We talked for a long while about the summer plans and the office move before anybody mentioned that the budget for next year had been cut by ten per cent"
        let piece = CallSearch.snippet(of: long, for: "budget", width: 60)
        XCTAssertTrue(piece.contains("budget"), piece)
        XCTAssertTrue(piece.hasPrefix("…"), piece)
        XCTAssertLessThanOrEqual(piece.count, 62)
        XCTAssertEqual(CallSearch.snippet(of: "Short line", for: "short"), "Short line")
        XCTAssertTrue(CallSearch.snippet(of: long, for: "we", width: 30).hasSuffix("…"))
        XCTAssertFalse(CallSearch.snippet(of: long, for: "we", width: 30).hasPrefix("…"))
    }
}
