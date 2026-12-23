@testable import AirlockCore
import XCTest

/// A Pro call taken while the payment can't be confirmed (`.overdue`) is
/// kept waiting for its notes, like a call in a month whose notes are used
/// up, and they are written once the licence is good again (the owner's
/// call, 2026-12-21). Before, it got a title alone, its page said "Notes
/// and to-dos are on Pro" to somebody on Pro, and nothing came back to it.
final class PaymentLateNotesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_468_600)

    private func license(_ plan: License.Plan = .pro) -> License {
        License(id: "lic_1", email: "a@b.com", product: "airlock", period: .yearly,
                issued: now.addingTimeInterval(-400 * 86_400),
                renewsAt: now.addingTimeInterval(-30 * 86_400),
                checkBy: now.addingTimeInterval(-16 * 86_400), plan: plan)
    }

    private func conditions(_ entitlement: Entitlement, hasToken: Bool = true) -> CloudNotesConditions {
        CloudNotesConditions(hiddenSwitch: true, setting: nil, plan: entitlement.snapshot, hasToken: hasToken,
                             hasServer: true, online: true, words: 200, promptSize: 5_000,
                             paymentLate: entitlement.isOverdue, now: now)
    }

    // MARK: Where the notes go

    func testOnlyAnOverdueLicenceIsPaymentLate() {
        XCTAssertTrue(Entitlement.overdue(license()).isOverdue)
        XCTAssertFalse(Entitlement.grace(license()).isOverdue)
        XCTAssertFalse(Entitlement.licensed(license()).isOverdue)
        XCTAssertFalse(Entitlement.free.isOverdue)
    }

    func testAnOverdueProCallIsHeldForThePayment() {
        XCTAssertEqual(CloudNotesRoute.decide(conditions(.overdue(license(.pro)))), .mac(.paymentLate))
        XCTAssertEqual(CloudNotesRoute.decide(conditions(.overdue(license(.plus)))), .mac(.paymentLate),
                       "an old Plus key reads as Pro")
    }

    /// Only a plan that writes notes online when paid waits for the
    /// payment: Free and Lifetime are what they were.
    func testEveryoneElseIsAsBefore() {
        XCTAssertEqual(CloudNotesRoute.decide(conditions(.free)), .mac(.notSubscribed))
        XCTAssertEqual(CloudNotesRoute.decide(conditions(.overdue(license(.lifetime)))), .mac(.notSubscribed),
                       "Lifetime never writes online, late or not")
        XCTAssertEqual(CloudNotesRoute.decide(conditions(.grace(license(.pro)))), .online, "grace is still paid")
    }

    /// The settings that come first still come first.
    func testSwitchedOffStillWins() {
        var off = conditions(.overdue(license(.pro)))
        off.setting = false
        XCTAssertEqual(CloudNotesRoute.decide(off), .mac(.settingOff))
    }

    // MARK: Waiting

    func testTheCallWaitsWithNoDate() throws {
        let waiting = try XCTUnwrap(CloudNotesRedo.withoutNotes(.mac(.paymentLate), now: now))
        XCTAssertEqual(waiting.noNotesYet, .paymentLate)
        XCTAssertTrue(waiting.waitsForOnline)
        XCTAssertNil(waiting.notBefore, "it waits for the licence, not a day")
        XCTAssertEqual(waiting.onlineTries, 0)
        XCTAssertTrue(CloudNotesRedo.isDue(waiting, now: now))
        XCTAssertEqual(MeetingNotesWriter.MacWhy(.paymentLate), .plan)
    }

    /// Still late: it keeps waiting, no try spent. Paid again: sent. On
    /// Free (the shop said the subscription ended): it stops waiting.
    func testWhatTheWaitDoesNext() throws {
        let waiting = try XCTUnwrap(CloudNotesRedo.withoutNotes(.mac(.paymentLate), now: now))
        XCTAssertEqual(CloudNotesRedo.step(for: .mac(.paymentLate), writer: waiting), .stop)
        XCTAssertEqual(CloudNotesRedo.step(for: .online, writer: waiting), .send)
        XCTAssertEqual(CloudNotesRedo.step(for: .mac(.notSubscribed), writer: waiting), .leave)
        // Any other wait on Free is as it was.
        let offline = try XCTUnwrap(CloudNotesRedo.withoutNotes(.mac(.offline), now: now))
        XCTAssertEqual(CloudNotesRedo.step(for: .mac(.notSubscribed), writer: offline), .stop)
    }

    /// Kept in the call's file, and read back; an older build reads it as
    /// nothing waiting rather than failing.
    func testTheWaitIsKept() throws {
        let waiting = try XCTUnwrap(CloudNotesRedo.withoutNotes(.mac(.paymentLate), now: now))
        let data = try JSONEncoder().encode(waiting)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"paymentLate\""))
        XCTAssertEqual(try JSONDecoder().decode(MeetingNotesWriter.self, from: data), waiting)
    }

    // MARK: What the page says

    func testThePageSaysWhyAndThatTheyAreComing() throws {
        let waiting = try XCTUnwrap(CloudNotesRedo.withoutNotes(.mac(.paymentLate), now: now))
        XCTAssertEqual(MeetingFiles.waitingLine(for: waiting), MeetingFiles.noNotesPaymentLine)
        XCTAssertTrue(MeetingFiles.noNotesPaymentLine.hasPrefix(MeetingFiles.noNotesYet + " "))
        XCTAssertFalse(MeetingFiles.noNotesPaymentLine.contains("didn't go through"),
                       "the Mac only knows it couldn't confirm the payment")

        let page = MeetingFiles.notesPage(for: record(), notes: nil, writer: waiting)
        XCTAssertTrue(page.contains("_\(MeetingFiles.noNotesPaymentLine)_"))
        XCTAssertFalse(page.contains(MeetingFiles.notesOnPro), "never 'on Pro' to somebody on Pro")
        XCTAssertNil(MeetingFiles.titleOnlyLines(waiting))

        let rest = String(MeetingFiles.noNotesPaymentLine.dropFirst(MeetingFiles.noNotesYet.count + 1))
        XCTAssertEqual(CallNotesNotice.of("_\(MeetingFiles.noNotesPaymentLine)_"), .waitingForPayment(rest))
        XCTAssertNotNil(MeetingNotesShown.shown(MeetingFiles.noNotesPaymentLine), "shown in the app's language")
    }

    /// The line goes once the notes are written, like every waiting line.
    func testTheLineGoesWhenNothingWaits() throws {
        let waiting = try XCTUnwrap(CloudNotesRedo.withoutNotes(.mac(.paymentLate), now: now))
        let page = MeetingFiles.notesPage(for: record(), notes: nil, writer: waiting)
        XCTAssertFalse(MeetingFiles.withoutWaitingLine(page).contains(MeetingFiles.noNotesPaymentLine))
    }

    /// The panel and the island say "Call saved, notes later", never
    /// "Transcript saved" with "Notes and to-dos are on Pro".
    func testThePanelSaysNotesLater() throws {
        let waiting = try XCTUnwrap(CloudNotesRedo.withoutNotes(.mac(.paymentLate), now: now))
        XCTAssertEqual(CallNotesPanel.ready(of: record(), notes: nil, writer: waiting), .later)
        XCTAssertNil(CallNotesPanel.savedWhy(.later, writer: waiting))
    }

    private func record() -> MeetingRecord {
        let lines = ["Can you send me the budget by Friday?", "Sure, I'll send it on Thursday.",
                     "Good. Then we launch on the twentieth.", "Agreed. Who pays for the venue, though?",
                     "No idea yet. The old hall might be free again.",
                     "The catering quote came in lower than last year."]
        let segments = lines.enumerated().map { index, text in
            MeetingSegment(speaker: index.isMultiple(of: 2) ? .them : .me,
                           start: Double(index * 10), end: Double(index * 10 + 8), text: text)
        }
        return MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: now,
                             endedAt: now.addingTimeInterval(90), segments: segments)
    }
}
