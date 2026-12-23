import Foundation
import XCTest
@testable import AirlockCore

/// Call notes by plan (Free, Pro, Lifetime, a trial from before plans) and by
/// what the Mac's own model can do (ready, Apple Intelligence switched off,
/// a Mac that can't run it): what the page says, and what the notes window
/// offers beside it (`CallNotesOffers`).
final class NotesByPlanTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let gb = Locale(identifier: "en_GB")
    private let online = CallNotesOffers.Online(exists: true, settingOn: true, blocked: false)
    private let firstOfNovember = ISO8601DateFormatter().date(from: "2026-11-01T00:00:00Z")!

    private static let pro = PlanSnapshot(plan: .pro, isPaid: true)
    /// Everything Pro has but online notes, which need money flowing.
    private static let trial = PlanSnapshot(plan: .pro, isPaid: false)
    private static let lifetime = PlanSnapshot(plan: .lifetime, isPaid: true)
    private static let plans: [(name: String, plan: PlanSnapshot)] = [
        ("Free", .free), ("Pro", pro), ("a trial from before plans", trial),
    ]

    private var ended: Date { NotesComparisonSample.record.endedAt! }

    private func notes() -> MeetingNotes {
        MeetingNotes(summary: "Marketing is over budget; halving travel covers it.",
                     todos: [.init(text: "Send the revised numbers", owner: "Marta", at: 383)])
    }

    /// The example call with `writer` on its record, and its page: notes
    /// when the Mac's model is ready or they were written online, none
    /// otherwise; `stopped`, as a Free call the limit stopped.
    private func call(_ writer: MeetingNotesWriter?, model: ModelAvailability = .ready,
                      stopped: Bool = false) -> (record: MeetingRecord, page: String) {
        var record = stopped ? NotesComparisonSample.stoppedFreeRecord : NotesComparisonSample.record
        record.notesWriter = writer
        let written = model == .ready || writer?.place == .online
        let page = MeetingFiles.notesPage(for: record, notes: written ? notes() : nil, writer: writer,
                                          noModel: model == .ready ? nil : model, locale: gb, timeZone: utc)
        return (record, page)
    }

    private func offers(_ call: (record: MeetingRecord, page: String), on plan: PlanSnapshot,
                        online: CallNotesOffers.Online? = nil) -> CallNotesOffers {
        CallNotesOffers.of(call.record, page: call.page, plan: plan, online: online ?? self.online)
    }

    /// The Mac's own notes, and why it wrote them on `plan`.
    private func macWriter(_ plan: PlanSnapshot, why: MeetingNotesWriter.MacWhy? = nil) -> MeetingNotesWriter {
        .mac(at: ended, why: why ?? (plan.limits.writesNotesOnline ? .setting : .plan), plan: plan)
    }

    /// The first paragraph under the date: the one a notice or the empty
    /// card is read from. A page's lines run on into one paragraph until a
    /// blank line, as in any Markdown.
    private func firstParagraph(_ call: (record: MeetingRecord, page: String)) -> String? {
        let header = MeetingFiles.header(of: call.record, timeZone: utc)
        for block in MeetingPage.body(of: call.page, header: header) {
            if case .paragraph(let text) = block { return CallNotesNotice.plain(text) }
        }
        return nil
    }

    // MARK: - Apple Intelligence on

    /// Notes the Mac wrote: Free (and an old trial) are offered a look at
    /// what Pro writes and a redo that opens the plans, tagged Pro; a paid
    /// plan gets a redo that writes them online, untagged.
    func testTheMacsNotesOfferProOnFreeAndARedoOnPaidPlans() {
        for (name, plan) in Self.plans {
            let offered = offers(call(macWriter(plan)), on: plan)
            if plan.limits.writesNotesOnline {
                XCTAssertEqual(offered, CallNotesOffers(redo: .rewritesOnline), name)
                XCTAssertFalse(offered.redoTagged, name)
            } else {
                XCTAssertEqual(offered, CallNotesOffers(seePro: true, redo: .opensPlans), name)
                XCTAssertTrue(offered.redoTagged, name)
            }
            XCTAssertTrue(call(macWriter(plan)).page.contains("_\(MeetingFiles.basicModelFooter). "), name)
        }
    }

    /// Nothing is offered beside notes written online, on any plan now.
    func testNotesWrittenOnlineOfferNothing() {
        for (name, plan) in Self.plans {
            let written = call(.online(model: "google/gemini-3.8-flash", at: ended, plan: Self.pro))
            XCTAssertEqual(offers(written, on: plan), CallNotesOffers(), name)
            XCTAssertFalse(written.page.contains(MeetingFiles.basicModelFooter), name)
        }
    }

    /// A copy without online notes offers nothing that would lead there.
    func testACopyWithoutOnlineNotesOffersNothing() {
        for (name, plan) in Self.plans {
            XCTAssertEqual(offers(call(macWriter(plan)), on: plan, online: CallNotesOffers.Online.none),
                           CallNotesOffers(), name)
        }
    }

    /// A paid plan whose redo can't be asked now (notes online off in
    /// Settings, or the server said no) doesn't show the button; Free's
    /// opens the plans whatever the server says.
    func testARedoThatCantBeAskedIsNotOffered() {
        let off = CallNotesOffers.Online(exists: true, settingOn: false, blocked: false)
        let blocked = CallNotesOffers.Online(exists: true, settingOn: true, blocked: true)
        for plan in [Self.pro] {
            XCTAssertNil(offers(call(macWriter(plan)), on: plan, online: off).redo)
            XCTAssertNil(offers(call(macWriter(plan)), on: plan, online: blocked).redo)
        }
        XCTAssertEqual(offers(call(macWriter(.free)), on: .free, online: blocked).redo, .opensPlans)
    }

    /// A call that hasn't ended, or where too little was said, has nothing
    /// to write again.
    func testOnlyAnEndedCallWithEnoughSaidCanBeRedone() {
        var running = call(macWriter(Self.pro))
        running.record.endedAt = nil
        XCTAssertNil(offers(running, on: Self.pro).redo)
        XCTAssertTrue(offers(running, on: .free).seePro, "the look at Pro is still offered")

        var short = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: ended.addingTimeInterval(-60),
                                  endedAt: ended, segments: [MeetingSegment(speaker: .them, start: 1, end: 3,
                                                                            text: "Hello, can you hear me?")])
        short.notesWriter = macWriter(.free)
        let page = MeetingFiles.notesPage(for: short, notes: notes(), writer: short.notesWriter, timeZone: utc)
        XCTAssertNil(CallNotesOffers.of(short, page: page, plan: .free, online: online).redo)
    }

    /// Notes from before plans (no writer kept) read as the Mac's.
    func testAPageFromBeforePlansGetsTheSameOffers() {
        XCTAssertEqual(offers(call(nil), on: .free), CallNotesOffers(seePro: true, redo: .opensPlans))
        XCTAssertEqual(offers(call(nil), on: Self.pro), CallNotesOffers(redo: .rewritesOnline))
    }

    // MARK: - Free: a title, no notes

    /// Free, on any Mac: no notes and no to-dos, because Apple's model
    /// writes them too poorly to give. The page says they're on Pro and
    /// the window offers the look at Pro, never Apple Intelligence.
    func testFreeGetsNoNotesOnAnyMac() {
        for (name, plan) in Self.plans where !plan.limits.writesNotesOnline {
            for model: ModelAvailability in [.needsAppleIntelligence, .deviceNotEligible, .modelNotReady] {
                let empty = call(macWriter(plan), model: model)
                XCTAssertEqual(firstParagraph(empty), MeetingFiles.notesOnPro
                               + " Airlock kept the transcript and gave the call a title. Pro writes notes and "
                               + "to-dos online, on any Mac. " + MeetingFiles.transcriptLine, "\(name), \(model)")
                XCTAssertFalse(MeetingFiles.hasNotes(empty.page), name)
                XCTAssertFalse(empty.page.contains(MeetingFiles.turnOnAppleIntelligence), name)
                XCTAssertEqual(offers(empty, on: plan), CallNotesOffers(seePro: true, empty: .notesOnPro), name)
                XCTAssertEqual(CallNotesNotice.of(firstParagraph(empty) ?? ""), .noModel, "drawn as the card")
            }
        }
    }

    /// A page a test build wrote before Plus went says notes are on Plus:
    /// it still gets the card and the look at Pro, and reads as Pro.
    func testAnEarlierPlusPageReadsAsPro() {
        let record = NotesComparisonSample.record
        let page = "# Notes: call in Zoom\n\n" + MeetingFiles.header(of: record, timeZone: utc) + "\n\n"
            + MeetingFiles.earlierNotesOnPlus + " " + MeetingFiles.earlierNotesOnPlusDetail + " "
            + MeetingFiles.transcriptLine + "\n"
        var call = record
        call.notesWriter = macWriter(.free)
        XCTAssertEqual(CallNotesOffers.of(call, page: page, plan: .free, online: online),
                       CallNotesOffers(seePro: true, empty: .notesOnPro))
        XCTAssertEqual(CallNotesNotice.of(MeetingFiles.earlierNotesOnPlus), .noModel)
        XCTAssertEqual(MeetingNotesShown.line(MeetingFiles.earlierNotesOnPlus), "Notes and to-dos are on Pro.")
        XCTAssertEqual(MeetingNotesShown.line(MeetingFiles.earlierNotesOnPlusDetail),
                       MeetingFiles.notesOnProDetail)
    }

    /// A page written while the setting's page was still called Voice says
    /// so; it is shown naming the page as it is now.
    func testAnEarlierPageNamingTheVoicePageIsShownNamingMeetingNotes() {
        XCTAssertEqual(MeetingNotesShown.line(MeetingFiles.earlierNotesOnlineOffDetail),
                       "Switch on Write notes online in Settings › Meeting notes to get notes and to-dos.")
        XCTAssertEqual(MeetingNotesShown.line(MeetingFiles.notesOnlineOffDetail),
                       "Switch on Write notes online in Settings › Meeting notes to get notes and to-dos.")
    }

    /// PLAN-05: an overdue Pro subscriber's page keeps the transcript and
    /// the title, says notes are paused until the payment goes through,
    /// and offers no look at Pro.
    func testALatePaymentsPageSaysNotesArePaused() {
        let record = NotesComparisonSample.record
        let overdue = PlanSnapshot(plan: .pro, isPaid: false, paymentLate: true)
        let page = MeetingFiles.notesPage(for: record, notes: nil, writer: macWriter(overdue), timeZone: utc)
        XCTAssertTrue(page.contains(MeetingFiles.notesPausedForPayment), page)
        XCTAssertFalse(page.contains("on Pro"), page)
        var call = record
        call.notesWriter = macWriter(overdue)
        XCTAssertEqual(CallNotesOffers.of(call, page: page, plan: overdue, online: online), CallNotesOffers())
        XCTAssertEqual(MeetingNotesShown.line(MeetingFiles.notesPausedForPayment),
                       "Call notes are paused until your payment goes through.")
    }

    /// The page of a call nothing else names is named by the title
    /// written for it, as a name.
    func testATitleOnlyPageIsNamedByItsTitle() {
        var record = NotesComparisonSample.record
        record.event = nil
        record.topic = "Kitchen tiles and delivery dates"
        let page = MeetingFiles.notesPage(for: record, notes: nil, writer: macWriter(.free), timeZone: utc)
        XCTAssertTrue(page.hasPrefix("# Notes: Kitchen tiles and delivery dates\n"))
    }

    /// Once on Pro, a Free call without notes can have its first ones.
    func testAFreeCallWithoutNotesCanBeWrittenOnceOnPro() {
        let empty = call(macWriter(.free), model: .needsAppleIntelligence)
        XCTAssertEqual(offers(empty, on: Self.pro), CallNotesOffers(redo: .rewritesOnline, empty: .notesOnPro))
    }

    // MARK: - Apple Intelligence switched off

    /// Lifetime, whose Mac writes the notes, with Apple Intelligence off:
    /// no notes, and the page says to turn it on (the window adds the
    /// button to System Settings). No look at Pro and no redo: Lifetime is
    /// never sold one.
    func testAppleIntelligenceSwitchedOffSaysToTurnItOn() {
        let empty = call(macWriter(Self.lifetime), model: .needsAppleIntelligence)
        XCTAssertEqual(firstParagraph(empty), MeetingFiles.turnOnAppleIntelligence
                       + " Airlock writes call notes with Apple Intelligence, which is switched off. "
                       + MeetingFiles.transcriptLine)
        XCTAssertFalse(MeetingFiles.hasNotes(empty.page))
        XCTAssertTrue(empty.page.contains(MeetingFiles.transcriptLine))
        XCTAssertEqual(offers(empty, on: Self.lifetime), CallNotesOffers(empty: .turnOnAppleIntelligence))
    }

    /// A paid plan with Apple Intelligence off gets its notes online: the
    /// page is the online one. With notes online switched off it has none
    /// and says how to switch them on, and once they are back on, the redo
    /// writes the first notes that call has.
    func testAPaidPlanWithAppleIntelligenceOffWritesOnline() {
        for plan in [Self.pro] {
            let written = call(.online(model: "openai/gpt-6.1-sol", at: ended, plan: plan),
                               model: .needsAppleIntelligence)
            XCTAssertTrue(MeetingFiles.hasNotes(written.page))
            XCTAssertFalse(written.page.contains(MeetingFiles.turnOnAppleIntelligence))

            for model: ModelAvailability in [.needsAppleIntelligence, .deviceNotEligible] {
                let settingOff = call(macWriter(plan, why: .setting), model: model)
                XCTAssertEqual(firstParagraph(settingOff), MeetingFiles.notesOnlineOff
                               + " Switch on Write notes online in Settings › Meeting notes to get notes and to-dos. "
                               + MeetingFiles.transcriptLine)
                XCTAssertEqual(offers(settingOff, on: plan), CallNotesOffers(redo: .rewritesOnline))
            }
        }
    }

    /// Notes on their way online don't tell anyone to turn Apple
    /// Intelligence on: they're coming anyway.
    func testNotesOnTheirWayOnlineDontAskForAppleIntelligence() {
        let waiting = call(.noNotes(.failed, at: ended), model: .needsAppleIntelligence)
        XCTAssertEqual(firstParagraph(waiting), MeetingFiles.noNotesFailedLine)
        XCTAssertFalse(waiting.page.contains(MeetingFiles.turnOnAppleIntelligence))
        XCTAssertEqual(offers(waiting, on: Self.pro), CallNotesOffers(), "the wait asks again by itself")
    }

    // MARK: - A Mac that can't run Apple Intelligence

    /// A Free page written before Free's had a title alone, on a Mac that
    /// can't run Apple's model: the window still draws its card and offers
    /// the look at Pro.
    func testAnEarlierCantWritePageStillOffersPro() {
        let record = NotesComparisonSample.record
        let page = "# Notes: call in Zoom\n\n" + MeetingFiles.header(of: record, timeZone: utc) + "\n\n"
            + MeetingFiles.macCantWriteNotes + "\nYour transcripts are always kept, on every plan. "
            + MeetingFiles.transcriptLine + "\n"
        var call = record
        call.notesWriter = macWriter(.free)
        XCTAssertEqual(CallNotesOffers.of(call, page: page, plan: .free, online: online),
                       CallNotesOffers(seePro: true, empty: .cantWriteNotes))
    }

    /// On a paid plan, or in a copy without online notes, the page doesn't
    /// sell Pro: the plan already writes online, or nothing could.
    func testTheCantWriteLineIsOnlyForAPlanThatCouldGetPro() {
        for plan in [Self.pro] {
            let page = call(macWriter(plan, why: .setting), model: .deviceNotEligible).page
            XCTAssertFalse(page.contains(MeetingFiles.macCantWriteNotes))
        }
        XCTAssertFalse(call(macWriter(Self.lifetime), model: .deviceNotEligible).page
            .contains(MeetingFiles.macCantWriteNotes), "Lifetime is never sold Pro")
        let noOnline = call(nil, model: .deviceNotEligible).page
        XCTAssertFalse(noOnline.contains(MeetingFiles.macCantWriteNotes))
        XCTAssertTrue(noOnline.contains("No summary this time"))
        XCTAssertNil(MeetingFiles.noModelLines(.deviceNotEligible, writer: .noNotes(.offline, at: ended)))
    }

    func testNoModelLinesOnlyForAMacWithoutOne() {
        for model: ModelAvailability in [.ready, .modelNotReady, .unknown("Busy")] {
            XCTAssertNil(MeetingFiles.noModelLines(model, writer: macWriter(.free)))
        }
        XCTAssertNil(MeetingFiles.noModelLines(nil, writer: macWriter(.free)))
        XCTAssertEqual(MeetingFiles.noModelLines(.needsAppleIntelligence, writer: nil)?.headline,
                       MeetingFiles.turnOnAppleIntelligence, "switched off is said even without online notes")
    }

    // MARK: - Free's limit

    func testNotesStoppedByTheLimitSayHowMuchTheyCover() {
        XCTAssertEqual(MeetingFiles.coverLine(30 * 60, of: 42 * 60),
                       "These notes cover the first 30 minutes of a 42-minute call.")
        XCTAssertEqual(MeetingFiles.coverLine(30 * 60), "These notes cover the first 30 minutes.")
        XCTAssertEqual(MeetingFiles.coverLine(30 * 60, of: 30 * 60 + 20), "These notes cover the first 30 minutes.",
                       "not a whole minute longer")
        XCTAssertEqual(MeetingFiles.coverLine(40), "These notes cover the first minute.")

        let stopped = call(macWriter(.free), stopped: true)
        XCTAssertEqual(firstParagraph(stopped), "These notes cover the first 60 minutes of a 72-minute call.")
        XCTAssertNil(firstParagraph(call(macWriter(.free))).flatMap(CallNotesNotice.of),
                     "notes that heard the whole call say nothing")
    }

    /// A page without notes, as Free's are since 2026-12-18: it is the
    /// transcript that covers the first minutes, and the window reads it
    /// as the same notice.
    func testAPageWithoutNotesSaysTheTranscriptCoversThem() {
        XCTAssertEqual(MeetingFiles.coverLine(60 * 60, of: 72 * 60, transcript: true),
                       "The transcript covers the first 60 minutes of a 72-minute call.")
        var record = NotesComparisonSample.stoppedFreeRecord
        record.notesWriter = macWriter(.free)
        let page = MeetingFiles.notesPage(for: record, notes: nil, writer: record.notesWriter, locale: gb, timeZone: utc)
        let first = firstParagraph((record, page))
        XCTAssertEqual(first, "The transcript covers the first 60 minutes of a 72-minute call.")
        XCTAssertFalse(page.contains("These notes cover"))
        XCTAssertEqual(first.flatMap(CallNotesNotice.of), .cover("The transcript covers the first 60 minutes of a 72-minute call."))
        XCTAssertEqual(MeetingNotesShown.line("The transcript covers the first 60 minutes of a 72-minute call."),
                       "The transcript covers the first 60 minutes of a 72-minute call.")
    }

    // MARK: - This month's online notes used up

    func testUsedUpNotesSayWhenTheyComeBack() {
        XCTAssertEqual(MeetingFiles.allowanceUsedMacLine(backOn: firstOfNovember, locale: gb, timeZone: utc),
                       "This month's online notes are used up, so these were written on your Mac. "
                       + "Online notes are back on 1 November.")
        XCTAssertEqual(MeetingFiles.allowanceUsedMacLine(backOn: nil),
                       "This month's online notes are used up, so these were written on your Mac.")
        XCTAssertEqual(MeetingFiles.noNotesAllowanceLine(until: firstOfNovember, locale: gb, timeZone: utc),
                       "No notes yet. This month's online notes are used up, so these will be written on "
                       + "1 November.")
        XCTAssertEqual(MeetingFiles.noNotesAllowanceLine(until: nil),
                       "No notes yet. This month's online notes are used up, so these will be written once "
                       + "they're back.")
    }

    /// Pro, used up: the Mac's notes from before say so under the date, and
    /// the window offers nothing beside them: no bigger plan to sell, and no
    /// redo the server would refuse.
    func testUsedUpOnProOffersNothing() {
        let blocked = CallNotesOffers.Online(exists: true, settingOn: true, blocked: true)
        let used = MeetingNotesWriter.mac(at: ended, why: .allowanceUsed, plan: Self.pro, backOn: firstOfNovember)
        let page = call(used)
        XCTAssertEqual(firstParagraph(page).flatMap(CallNotesNotice.of),
                       .allowanceUsed(MeetingFiles.allowanceUsedMacLine(backOn: firstOfNovember,
                                                                        locale: gb, timeZone: utc)))
        XCTAssertEqual(offers(page, on: Self.pro, online: blocked), CallNotesOffers())
        let waiting = MeetingNotesWriter.noNotes(.allowanceUsed, at: ended, notBefore: firstOfNovember)
        XCTAssertEqual(offers(call(waiting, model: .deviceNotEligible), on: Self.pro, online: blocked),
                       CallNotesOffers(), "a page waiting for them gets the same")
    }

    // MARK: - The online service down

    /// Said at the foot on every plan; a paid plan can ask again.
    func testServiceDownIsSaidAtTheFootOnEveryPlan() {
        for (name, plan) in Self.plans {
            let down = call(macWriter(plan, why: .serviceDown))
            XCTAssertTrue(down.page.contains("_\(MeetingFiles.serviceDownFooter). "), name)
            XCTAssertFalse(down.page.contains("_" + MeetingFiles.basicModelFooter), name)
        }
        XCTAssertEqual(offers(call(macWriter(Self.pro, why: .serviceDown)), on: Self.pro).redo, .rewritesOnline)
    }

    // MARK: - A call too long for online notes

    /// A Pro call too long to send (`CloudNotes.promptLimit`) is never
    /// written online, now or later. The page says why and how long is the
    /// most, rather than "No summary this time.", and the window offers no
    /// "Write the notes online" that would fail the same way.
    func testACallTooLongForOnlineNotesSaysSoAndOffersNoRedo() {
        let long = call(macWriter(Self.pro, why: .tooLong), model: .deviceNotEligible)
        XCTAssertEqual(firstParagraph(long),
                       MeetingFiles.callTooLong + " " + MeetingFiles.callTooLongDetail + " " + MeetingFiles.transcriptLine)
        XCTAssertTrue(MeetingFiles.callTooLongDetail.contains("about 5 hours"))
        XCTAssertFalse(long.page.contains("No summary this time"))
        XCTAssertNil(offers(long, on: Self.pro).redo)
        XCTAssertEqual(MeetingNotesShown.line(MeetingFiles.callTooLong), "This call is too long for online notes.",
                       "the window shows it in the Mac's language")
    }

    // MARK: - Notices

    func testEachLineUnderTheDateIsReadAsItsNotice() {
        XCTAssertEqual(CallNotesNotice.of("_These notes cover the first 30 minutes._"),
                       .cover("These notes cover the first 30 minutes."))
        let used = MeetingFiles.allowanceUsedMacLine(backOn: nil)
        XCTAssertEqual(CallNotesNotice.of(used), .allowanceUsed(used))
        XCTAssertEqual(CallNotesNotice.of(MeetingFiles.offlineLine), .improvedOnline(MeetingFiles.offlineLine))
        XCTAssertEqual(CallNotesNotice.of(MeetingFiles.turnOnAppleIntelligence), .noModel)
        XCTAssertEqual(CallNotesNotice.of(MeetingFiles.macCantWriteNotes), .noModel)
        XCTAssertEqual(CallNotesNotice.of(MeetingFiles.noNotesOfflineLine),
                       .waitingForNetwork("They'll be written online once you're back online."))
        XCTAssertEqual(CallNotesNotice.of(MeetingFiles.noNotesFailedLine),
                       .waitingForService("The online notes service didn't answer, so Airlock will try again later."))
        XCTAssertEqual(CallNotesNotice.of(MeetingFiles.noNotesAllowanceLine(until: nil)),
                       .waitingForAllowance("This month's online notes are used up, so these will be written once "
                                            + "they're back."))
        let earlier = "No notes yet. You've used this month's online notes, so these will be written on 1 November."
        XCTAssertEqual(CallNotesNotice.of(earlier),
                       .waitingForAllowance("You've used this month's online notes, so these will be written on "
                                            + "1 November."), "a page written before reads the same")
        XCTAssertNil(CallNotesNotice.of("Marketing is over budget."))
        XCTAssertEqual(CallNotesNotice.plain("*Said.*"), "Said.")
        XCTAssertEqual(CallNotesNotice.plain("_"), "_")
    }

    /// The notices come out of the cards, and the card above the first
    /// heading goes when they were all it held.
    func testTheNoticesAreTakenOutOfTheCards() {
        let stopped = call(.mac(at: ended, why: .allowanceUsed, plan: Self.pro, backOn: firstOfNovember),
                           stopped: true)
        let page = stopped.page
        let header = MeetingFiles.header(of: stopped.record, timeZone: utc)
        let sections = MeetingPage.sections(MeetingPage.placed(MeetingPage.body(of: page, header: header))).sections
        XCTAssertNil(sections.first?.heading)
        let split = CallNotesNotice.split(sections)
        XCTAssertEqual(split.notices, [
            .allowanceUsed(MeetingFiles.allowanceUsedMacLine(backOn: firstOfNovember, locale: gb, timeZone: utc)),
            .cover("These notes cover the first 60 minutes of a 72-minute call."),
        ])
        XCTAssertEqual(split.sections.first?.heading, MeetingFiles.summaryHeading)
        XCTAssertEqual(split.sections.count, sections.count - 1)
    }

    func testOnlyTheNotesHeadingsCountAsNotes() {
        XCTAssertTrue(MeetingFiles.hasNotes(call(macWriter(.free)).page))
        XCTAssertFalse(MeetingFiles.hasNotes(call(macWriter(.free), model: .needsAppleIntelligence).page))
        XCTAssertFalse(MeetingFiles.hasNotes("# Notes: Call\n\n## Your notes\n\n- Ask about Lisbon · 2:00\n"))
        XCTAssertTrue(MeetingFiles.hasNotes("# Notes: Call\n\n## To-dos\n\n- [ ] Ask about Lisbon\n"))
    }

    // MARK: - Why the Mac wrote them

    func testWhyTheMacWroteThemFollowsWhyOnlineWasntAsked() {
        let until = firstOfNovember
        XCTAssertEqual(MeetingNotesWriter.MacWhy(.settingOff), .setting)
        XCTAssertEqual(MeetingNotesWriter.MacWhy(.notSubscribed), .plan)
        XCTAssertEqual(MeetingNotesWriter.MacWhy(.allowanceUsed(until: until)), .allowanceUsed)
        XCTAssertEqual(MeetingNotesWriter.MacWhy(.offline), .offline)
        XCTAssertEqual(MeetingNotesWriter.MacWhy(.tooLong), .tooLong)
        let other: [CloudNotesRoute.Reason] = [.hiddenSwitchOff, .noToken, .noServer, .tooShort,
                                               .notEligible(until: until)]
        for reason in other { XCTAssertEqual(MeetingNotesWriter.MacWhy(reason), .other) }
    }

    /// Why, plan and back-on day read back; older records have none, and a
    /// reason or plan this build doesn't know reads as none.
    func testTheWriterKeepsWhyAndPlan() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let writer = MeetingNotesWriter.mac(at: firstOfNovember, why: .allowanceUsed, plan: Self.pro,
                                            backOn: firstOfNovember)
        XCTAssertEqual(try decoder.decode(MeetingNotesWriter.self, from: encoder.encode(writer)), writer)
        let old = try decoder.decode(MeetingNotesWriter.self,
                                     from: Data(#"{"place": "mac", "writtenAt": "2026-10-14T10:00:00Z"}"#.utf8))
        XCTAssertNil(old.why)
        XCTAssertNil(old.plan)
        XCTAssertNil(old.backOn)
        let newer = #"{"place": "mac", "writtenAt": "2026-10-14T10:00:00Z", "why": "somethingNew", "#
            + #""plan": {"plan": "ultra", "isPaid": true}}"#
        let read = try decoder.decode(MeetingNotesWriter.self, from: Data(newer.utf8))
        XCTAssertNil(read.why)
        XCTAssertNil(read.plan)
    }

    // MARK: - Dictation's tidy-up

    func testTidyingUpSaysWhenItNeedsAppleIntelligence() throws {
        let off = try XCTUnwrap(TranscriptCleanup.noModelLine(.needsAppleIntelligence))
        XCTAssertTrue(off.contains("switched off on this Mac"))
        XCTAssertTrue(off.contains("dictation types your words as you said them"))
        let cant = try XCTUnwrap(TranscriptCleanup.noModelLine(.deviceNotEligible))
        XCTAssertTrue(cant.contains("which this Mac can't run"))
        for model: ModelAvailability in [.ready, .modelNotReady, .unknown("Busy")] {
            XCTAssertNil(TranscriptCleanup.noModelLine(model))
        }
    }

    // MARK: - What each plan writes

    /// Shorter than Free's limit, so Free heard all of it. The plan
    /// comparison window says "The whole call" for every plan and has no line
    /// for notes the limit stopped: a shorter limit needs both back.
    func testTheExampleCallIsFortyTwoMinutesAndFreeHearsAllOfIt() {
        XCTAssertEqual(NotesComparisonSample.minutes, 42)
        XCTAssertLessThan(TimeInterval(NotesComparisonSample.minutes * 60), PlanLimits.freeNotesListen)
        let whole = NotesComparisonSample.record
        let free = NotesComparisonSample.freeRecord
        XCTAssertEqual(free.segments.count, whole.segments.count)
        XCTAssertNil(free.stoppedAtLimit)
        XCTAssertNil(whole.stoppedAtLimit)
        XCTAssertEqual(whole.endedAt?.timeIntervalSince(whole.startedAt), 42 * 60)
    }

    /// Free's page is what the Mac's model wrote of the whole call, said at
    /// the foot, from a call whose other side is one "Them": telling voices
    /// apart is not in Free's example (Lifetime shows that page).
    func testFreesExamplePageIsTheMacsOfTheWholeCall() throws {
        let page = NotesComparisonSample.page(.free)
        XCTAssertFalse(page.contains("These notes cover"), "the call is shorter than Free's limit")
        XCTAssertTrue(page.contains("_\(MeetingFiles.basicModelFooter). "))
        XCTAssertFalse(page.contains("Person "), "no voice told apart")
        XCTAssertTrue(NotesComparisonSample.freeRecord.segments.allSatisfy { $0.person == nil },
                      "Free hears the other side as one voice")
        XCTAssertTrue(NotesComparisonSample.freeRecord.names.isEmpty)
        XCTAssertTrue(NotesComparisonSample.record.segments.contains { $0.person != nil },
                      "Pro's example tells Marta and Joan apart")
        try assertEverythingSaidBefore(PlanLimits.freeNotesListen, in: page)
        let sections = NotesComparisonSample.sections(.free)
        XCTAssertEqual(sections.first?.heading, MeetingFiles.summaryHeading)
        XCTAssertFalse(sections.contains { $0.heading == nil }, "the lines under the date are not cards")
    }

    /// Pro's page was written online, of the whole call.
    func testThePaidPlansExamplePagesWereWrittenOnline() throws {
        for plan in [AirlockPlan.pro] {
            let written = NotesComparisonSample.written(plan).trimmingCharacters(in: .whitespacesAndNewlines)
            try XCTSkipIf(written.isEmpty, "\(plan.label)'s example notes are not written yet: run "
                          + "NotesComparisonSampleMaker with an OpenRouter key that has credit.")
            let page = NotesComparisonSample.page(plan)
            XCTAssertTrue(page.contains("_Written online by Airlock, "), plan.label)
            XCTAssertFalse(page.contains("These notes cover"), plan.label)
            XCTAssertFalse(page.contains("Person "), plan.label)
            XCTAssertEqual(NotesComparisonSample.sections(plan).first?.heading, MeetingFiles.summaryHeading,
                           plan.label)
        }
    }

    // MARK: - Telling voices apart

    /// A finished call with two others on the calendar, heard as Free hears
    /// it: everything from the other side one voice, "Them".
    private func heardAsOne(attendees: [String] = ["Ana", "Tom"], person: Int? = nil,
                            bundleID: String = "us.zoom.xos", ended: Bool = true,
                            theySpoke: Bool = true) -> MeetingRecord {
        let started = NotesComparisonSample.record.startedAt
        return MeetingRecord(
            bundleID: bundleID, appName: "Zoom", startedAt: started,
            endedAt: ended ? started.addingTimeInterval(600) : nil,
            segments: [MeetingSegment(speaker: .me, start: 1, end: 4, text: "Morning, both.")]
                + (theySpoke ? [MeetingSegment(speaker: .them, start: 5, end: 9, text: "Morning!", person: person)]
                             : []),
            event: MeetingEvent(title: "Stand-up", start: started, attendees: attendees))
    }

    // MARK: - The example pages

    /// Pro's page is written by topic, as online notes are:
    /// one card of numbered topics, each with its time and its lines, and
    /// no "Decisions" or "Key points" of their own. Free's is the Mac's,
    /// with no topics.
    func testThePaidPlansExamplePagesAreByTopic() throws {
        func topics(_ plan: AirlockPlan) -> [[MeetingPage.Section]] {
            MeetingPage.cards(NotesComparisonSample.sections(plan)).compactMap {
                if case .topics(_, let topics) = $0 { return topics }
                return nil
            }
        }
        XCTAssertEqual(topics(.free).count, 0)
        for plan in [AirlockPlan.pro] {
            try XCTSkipIf(NotesComparisonSample.written(plan).isEmpty, "\(plan.label)'s example is not written yet")
            let cards = topics(plan)
            XCTAssertEqual(cards.count, 1, plan.label)
            let list = try XCTUnwrap(cards.first, plan.label)
            XCTAssertGreaterThanOrEqual(list.count, 2, plan.label)
            for (index, topic) in list.enumerated() {
                let read = try XCTUnwrap(MeetingPage.topic(topic.heading ?? ""), plan.label)
                XCTAssertEqual(read.number, index + 1, plan.label)
                XCTAssertNotNil(read.at, "\(plan.label): topic \(read.number) has no time")
                let points = topic.lines.filter { if case .item = $0.block { return true } else { return false } }
                XCTAssertFalse(points.isEmpty, "\(plan.label): topic \(read.number) has no lines")
            }
            let headings = NotesComparisonSample.sections(plan).compactMap(\.heading)
            XCTAssertFalse(headings.contains(MeetingFiles.decisionsHeading), plan.label)
            XCTAssertFalse(headings.contains(MeetingFiles.keyPointsHeading), plan.label)
            XCTAssertTrue(headings.contains(MeetingFiles.todosHeading), plan.label)
        }
    }

    /// Every time on the page ("· 25:02") is before `limit`.
    private func assertEverythingSaidBefore(_ limit: TimeInterval, in page: String,
                                            line: UInt = #line) throws {
        let times = try NSRegularExpression(pattern: #" · (\d+):(\d\d)$"#, options: .anchorsMatchLines)
        let matches = times.matches(in: page, range: NSRange(page.startIndex..., in: page))
        XCTAssertFalse(matches.isEmpty, line: line)
        for match in matches {
            let minutes = Double((page as NSString).substring(with: match.range(at: 1)))!
            let seconds = Double((page as NSString).substring(with: match.range(at: 2)))!
            XCTAssertLessThan(minutes * 60 + seconds, limit, line: line)
        }
    }
}
