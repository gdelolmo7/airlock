import XCTest
@testable import AirlockCore

/// Sharing a call's notes (release F, row F1): what goes out is what the
/// call's page shows on the person's plan, and nothing it doesn't. Free
/// sends its title, transcript and the line that notes are on Pro; Pro its
/// notes, to-dos and, when asked, the transcript. A sealed part never goes.
final class CallNotesExportTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }
    /// 2026-10-08 14:30 UTC, a Thursday.
    private let start = ISO8601DateFormatter().date(from: "2026-10-08T14:30:00Z")!

    // MARK: Sample calls

    /// A one-to-one call with Ana, from the calendar's "Budget review".
    /// `later`: lines past the first, as a hand-made record may hold them.
    private func record(minutes: Double = 42, later: [MeetingSegment] = []) -> MeetingRecord {
        MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: start,
                      endedAt: start.addingTimeInterval(minutes * 60),
                      segments: [
                          MeetingSegment(speaker: .them, start: 5, end: 9,
                                         text: "Marketing is over budget by *ten* percent."),
                          MeetingSegment(speaker: .me, start: 30, end: 34, text: "Then let's halve travel, and keep the events and the new website exactly as they were planned in June."),
                      ] + later,
                      event: MeetingEvent(title: "Budget review", start: start, attendees: ["Ana"]))
    }

    private func proNotes(todos: Bool = true) -> MeetingNotes {
        MeetingNotes(summary: "Marketing is over budget; **halving travel** covers it.",
                     todos: todos ? [.init(text: "Send the revised numbers", owner: "Ana", sources: [1], at: 383),
                                     .init(text: "Book the room", sources: [2], at: 61)] : [],
                     decisions: [.init(text: "Travel is halved", sources: [2], at: 30)])
    }

    /// A Pro call: its notes written online.
    private func proCall(todos: Bool = true) -> (record: MeetingRecord, page: String) {
        var record = record()
        record.notesWriter = MeetingNotesWriter(place: .online, model: nil, writtenAt: start)
        let page = MeetingFiles.notesPage(for: record, notes: proNotes(todos: todos), writer: record.notesWriter,
                                          timeZone: utc)
        return (record, page)
    }

    /// A Free call: a title and the transcript; `locked` past 60 minutes.
    private func freeCall(locked: Bool = false) -> (record: MeetingRecord, page: String) {
        // Belt and braces: a line past the lock that found its way into the
        // plain words is still never shared.
        let past = locked ? [MeetingSegment(speaker: .them, start: 3_800, end: 3_810,
                                            text: "The secret number is 42.")] : []
        var record = record(minutes: locked ? 72 : 20, later: past)
        record.notesWriter = .mac(at: record.endedAt!, why: .plan, plan: .free)
        if locked {
            record.stoppedAtLimit = 3_600
            record.locked = LockedPart(from: 3_600, keptUntil: start.addingTimeInterval(7 * 86_400),
                                       machine: nil, key: nil,
                                       lines: [.init(speaker: .them, start: 3_700, end: 3_710,
                                                     sealed: "c2VhbGVk")])
        }
        let page = MeetingFiles.notesPage(for: record, notes: nil, writer: record.notesWriter, timeZone: utc)
        return (record, page)
    }

    private func content(_ call: (record: MeetingRecord, page: String), transcript: Bool,
                         onPro: Bool = false) -> CallNotesExport.Content {
        CallNotesExport.content(of: call.record, page: call.page, includeTranscript: transcript, onPro: onPro,
                                calendar: calendar)
    }

    // MARK: What is in it

    func testAProCallSharesItsNotesAndToDos() {
        let shared = content(proCall(), transcript: false)
        XCTAssertEqual(shared.title, "Budget review")
        XCTAssertTrue(shared.when.contains("2026"), shared.when)
        XCTAssertTrue(shared.when.contains("14:30–15:12 · 42 min"), shared.when)
        XCTAssertEqual(shared.people, "On the call: You and Ana")
        XCTAssertNil(shared.noNotes)
        XCTAssertEqual(shared.sections.map(\.heading), ["Summary", "To-dos", "Decisions"])
        XCTAssertEqual(shared.sections[1].kind, .todos)
        XCTAssertEqual(shared.sections[1].lines, [
            .item("Send the revised numbers", checked: false, owner: "Ana", time: "14:36"),
            .item("Book the room", checked: false, owner: nil, time: "14:31"),
        ])
        XCTAssertNil(shared.transcript, "left out unless asked for")
        XCTAssertEqual(shared.closing.count, 1, "who wrote them, and that AI can be wrong")
    }

    func testAProCallCanShareItsTranscriptToo() throws {
        let shared = content(proCall(), transcript: true)
        let transcript = try XCTUnwrap(shared.transcript)
        XCTAssertEqual(transcript, [
            .said(who: "Ana", time: "14:30", text: "Marketing is over budget by *ten* percent."),
            .said(who: "You", time: "14:30",
                  text: "Then let's halve travel, and keep the events and the new website exactly as they were planned in June."),
        ])
    }

    func testAProCallWithoutToDosHasNoToDoSection() {
        let shared = content(proCall(todos: false), transcript: false)
        XCTAssertEqual(shared.sections.map(\.heading), ["Summary", "Decisions"])
        XCTAssertFalse(CallNotesExport.markdown(shared).contains("To-dos"))
        XCTAssertFalse(CallNotesExport.slack(shared).contains("To-dos"))
    }

    /// Free: the title, the transcript and the line that notes are on Pro,
    /// and nothing that reads as notes.
    func testAFreeCallSharesItsTitleTranscriptAndTheProLine() throws {
        let shared = content(freeCall(), transcript: true)
        XCTAssertEqual(shared.title, "Budget review")
        XCTAssertEqual(shared.noNotes, "Notes and to-dos are on Pro")
        XCTAssertTrue(shared.sections.isEmpty, "\(shared.sections)")
        XCTAssertTrue(shared.closing.isEmpty, "the window draws no foot under the Pro card")
        XCTAssertEqual(try XCTUnwrap(shared.transcript).count, 2)
        let markdown = CallNotesExport.markdown(shared)
        XCTAssertFalse(markdown.contains("Transcript tab"), "the page's pointer to a tab means nothing in a file")
        XCTAssertFalse(markdown.contains("Summary"))
    }

    /// A Free call looked at on Pro says what the window says there.
    func testAFreeCallSeenOnProIsNotSoldPro() {
        XCTAssertEqual(content(freeCall(), transcript: true, onPro: true).noNotes, "No notes yet for this call")
    }

    /// Past Free's 60 minutes: the cover line says how much the transcript
    /// has, and the sealed part is never in it.
    func testTheLockedPartIsNeverShared() throws {
        let shared = content(freeCall(locked: true), transcript: true)
        XCTAssertEqual(shared.notices, ["The transcript covers the first 60 minutes of a 72-minute call."])
        let transcript = try XCTUnwrap(shared.transcript)
        XCTAssertEqual(transcript.count, 2)
        for text in [CallNotesExport.markdown(shared), CallNotesExport.slack(shared),
                     CallNotesExport.plainText(shared)] {
            XCTAssertFalse(text.contains("secret"), text)
            XCTAssertFalse(text.contains("c2VhbGVk"), text)
        }
    }

    /// The words the window asks the person to check are a question for
    /// them, with buttons, not notes to hand on.
    func testWordsToCheckStayOnTheMac() {
        var call = proCall()
        let notes = MeetingNotes(summary: "Fine.", words: [.init(best: "Mapa", heard: ["napa"], sources: [1], at: 5)])
        call.page = MeetingFiles.notesPage(for: call.record, notes: notes, writer: call.record.notesWriter, timeZone: utc)
        let shared = content(call, transcript: false)
        XCTAssertEqual(shared.sections.map(\.heading), ["Summary"])
    }

    /// Names given to the voices after the call are on the page, and go out
    /// as the page shows them.
    func testNamesAreAsThePageShowsThem() throws {
        var call = proCall()
        call.page = call.page.replacingOccurrences(of: "— Ana", with: "— Ana García")
        let shared = content(call, transcript: true)
        XCTAssertEqual(shared.sections[1].lines.first,
                       .item("Send the revised numbers", checked: false, owner: "Ana García", time: "14:36"))
        XCTAssertEqual(try XCTUnwrap(shared.transcript).first?.who, "Ana")
    }

    /// The person's own edits are the page: a ticked to-do goes out ticked.
    func testEditsOnThePageGoOut() {
        var call = proCall()
        call.page = call.page.replacingOccurrences(of: "- [ ] Book the room", with: "- [x] Book the room")
        XCTAssertEqual(content(call, transcript: false).sections[1].lines[1],
                       .item("Book the room", checked: true, owner: nil, time: "14:31"))
    }

    // MARK: The transcript choice

    func testTheTranscriptIsInByDefaultOnlyWhereItIsAllThereIs() {
        XCTAssertFalse(CallNotesExport.includesTranscriptByDefault(record: proCall().record, page: proCall().page))
        XCTAssertTrue(CallNotesExport.includesTranscriptByDefault(record: freeCall().record, page: freeCall().page))
        // Not read yet (a row of the list): what the record says of the page.
        XCTAssertFalse(CallNotesExport.includesTranscriptByDefault(record: proCall().record, page: nil))
        XCTAssertTrue(CallNotesExport.includesTranscriptByDefault(record: freeCall().record, page: nil))
    }

    // MARK: Markdown

    func testMarkdown() {
        let markdown = CallNotesExport.markdown(content(proCall(), transcript: true))
        XCTAssertTrue(markdown.hasPrefix("# Budget review\n\n"), markdown)
        XCTAssertTrue(markdown.contains("\n## Summary\n\nMarketing is over budget; **halving travel** covers it.\n"),
                      markdown)
        XCTAssertTrue(markdown.contains("\n## To-dos\n\n- [ ] Send the revised numbers — Ana · 14:36\n"
                                        + "- [ ] Book the room · 14:31\n"), markdown)
        XCTAssertTrue(markdown.contains("\n## Transcript\n\n**Ana** · 14:30  \n"
                                        + "Marketing is over budget by \\*ten\\* percent.\n"), markdown)
        XCTAssertTrue(markdown.contains("\n---\n"), "the foot under its rule")
        XCTAssertTrue(markdown.hasSuffix("\n"))
        XCTAssertFalse(markdown.contains("\n\n\n"), "one blank line between blocks")
    }

    func testAFreeCallInMarkdown() {
        let markdown = CallNotesExport.markdown(content(freeCall(), transcript: true))
        XCTAssertTrue(markdown.contains("\n_Notes and to-dos are on Pro_\n"), markdown)
        XCTAssertTrue(markdown.contains("\n## Transcript\n"), markdown)
    }

    /// A title is the person's words: a mark in it stays a character.
    func testTheTitleIsEscaped() {
        var call = proCall()
        call.record.givenTitle = "Q3 *draft*"
        XCTAssertTrue(CallNotesExport.markdown(content(call, transcript: false)).hasPrefix("# Q3 \\*draft\\*\n"))
    }

    // MARK: Slack

    /// Slack's own marks: one star for bold, no headings, no tables, a
    /// bullet for each to-do; the summary and the to-dos, nothing more.
    func testSlack() {
        let slack = CallNotesExport.slack(content(proCall(), transcript: false))
        let lines = slack.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "*Budget review*")
        XCTAssertTrue(slack.contains("\n*Summary*\nMarketing is over budget; *halving travel* covers it.\n"), slack)
        XCTAssertTrue(slack.contains("\n*To-dos*\n• Send the revised numbers — Ana\n• Book the room"), slack)
        XCTAssertFalse(slack.contains("**"), "Slack's bold is one star")
        XCTAssertFalse(slack.contains("#"), "Slack has no headings")
        XCTAssertFalse(slack.contains("|"), "no tables")
        XCTAssertFalse(slack.contains("- [ ]"))
        XCTAssertFalse(slack.contains("Decisions"), "short: the summary and the to-dos")
        XCTAssertFalse(slack.contains("Written online"), "no foot")
    }

    func testSlackStrikesOutADoneToDo() {
        var call = proCall()
        call.page = call.page.replacingOccurrences(of: "- [ ] Book the room", with: "- [x] Book the room")
        XCTAssertTrue(CallNotesExport.slack(content(call, transcript: false)).contains("• ~Book the room~"))
    }

    func testAFreeCallInSlack() {
        let slack = CallNotesExport.slack(content(freeCall(), transcript: true))
        XCTAssertTrue(slack.contains("\n_Notes and to-dos are on Pro_\n"), slack)
        XCTAssertTrue(slack.contains("\n*Transcript*\n*Ana* · 14:30\nMarketing is over budget by *ten* percent."),
                      slack)
    }

    func testSlackInlineMarks() {
        XCTAssertEqual(CallNotesExport.slackInline("**Price:** 40 € and _soon_"), "*Price:* 40 € and _soon_")
        XCTAssertEqual(CallNotesExport.slackInline("*maybe* `code` snake_case_name"), "_maybe_ `code` snake_case_name")
        XCTAssertEqual(CallNotesExport.slackInline("a \\* star"), "a * star")
        XCTAssertEqual(CallNotesExport.slackInline("a** bold **b"), "a *bold* b", "no space inside Slack's marks")
    }

    // MARK: Plain text (email)

    func testPlainTextHasNoMarks() {
        let text = CallNotesExport.plainText(content(proCall(), transcript: true))
        XCTAssertTrue(text.hasPrefix("Budget review\n"), text)
        XCTAssertTrue(text.contains("halving travel covers it."), text)
        XCTAssertTrue(text.contains("☐ Send the revised numbers — Ana · 14:36"), text)
        XCTAssertTrue(text.contains("Ana · 14:30\nMarketing is over budget by *ten* percent."),
                      "what was said is as it was said")
        XCTAssertFalse(text.contains("**"), text)
        XCTAssertFalse(text.contains("## "), text)
    }

    // MARK: Runs, for the PDF

    func testInlineRuns() {
        XCTAssertEqual(CallNotesExport.runs("**Price:** 40 € _soon_"), [
            .init("Price:", bold: true), .init(" 40 € "), .init("soon", italic: true),
        ])
        XCTAssertEqual(CallNotesExport.runs("snake_case and a lone * star"), [.init("snake_case and a lone * star")])
    }

    // MARK: File names

    func testFileName() {
        XCTAssertEqual(CallNotesExport.fileName(for: proCall().record, extension: "md", calendar: calendar),
                       "2026-10-08 – Budget review.md")
        var slashed = proCall().record
        slashed.givenTitle = "Q3/Q4: plan"
        XCTAssertEqual(CallNotesExport.fileName(for: slashed, extension: "pdf", calendar: calendar),
                       "2026-10-08 – Q3 Q4  plan.pdf")
    }
}
