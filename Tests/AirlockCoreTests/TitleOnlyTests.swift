import Foundation
import XCTest
@testable import AirlockCore

/// A call that gets no notes (Free, or "Write notes online" off) is saved
/// with its transcript and a title: Apple's model names it from its first
/// words, or the day and time do when it can't, so two calls in the same
/// app are never both "Call in WhatsApp".
final class TitleOnlyTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }
    /// Thursday 2026-12-17.
    private func call(at hour: Int, bundleID: String = "net.whatsapp.WhatsApp", appName: String = "WhatsApp")
        -> MeetingRecord {
        let start = ISO8601DateFormatter().date(from: String(format: "2026-12-17T%02d:30:00Z", hour))!
        return MeetingRecord(bundleID: bundleID, appName: appName, startedAt: start,
                             endedAt: start.addingTimeInterval(1_800))
    }

    // MARK: - The day and time, when no model names it

    func testACallNothingNamesIsNamedByItsDayAndTime() {
        let en = Locale(identifier: "en_GB")
        XCTAssertEqual(MeetingFiles.whenTitle(of: call(at: 9), calendar: calendar, locale: en),
                       "WhatsApp · Thursday morning")
        XCTAssertEqual(MeetingFiles.whenTitle(of: call(at: 15), calendar: calendar, locale: en),
                       "WhatsApp · Thursday afternoon")
        XCTAssertEqual(MeetingFiles.whenTitle(of: call(at: 19), calendar: calendar, locale: en),
                       "WhatsApp · Thursday evening")
        XCTAssertEqual(MeetingFiles.whenTitle(of: call(at: 23), calendar: calendar, locale: en),
                       "WhatsApp · Thursday night")
        XCTAssertEqual(MeetingFiles.whenTitle(of: call(at: 2), calendar: calendar, locale: en),
                       "WhatsApp · Thursday night")
    }

    func testTheDayIsInTheMacsLanguage() {
        let title = MeetingFiles.whenTitle(of: call(at: 15), calendar: calendar, locale: Locale(identifier: "es_ES"))
        XCTAssertTrue(title?.hasPrefix("WhatsApp · jueves") == true, title ?? "nil")
    }

    func testAMeetingInPersonSaysSo() {
        let room = call(at: 9, bundleID: OngoingCall.inPersonBundleID, appName: "In person")
        XCTAssertEqual(MeetingFiles.whenTitle(of: room, calendar: calendar, locale: Locale(identifier: "en_GB")),
                       "In person · Thursday morning")
    }

    /// Anything that names the call already says more than when it was.
    func testANamedCallKeepsItsName() {
        let start = call(at: 9).startedAt
        var named = call(at: 9)
        named.event = MeetingEvent(title: "Budget review", start: start)
        XCTAssertNil(MeetingFiles.whenTitle(of: named))
        var withAna = call(at: 9)
        withAna.event = MeetingEvent(title: "", start: start, attendees: ["Ana García"])
        XCTAssertNil(MeetingFiles.whenTitle(of: withAna), "\"Call with Ana García\" says more")
        var titled = call(at: 9)
        titled.topic = "Kitchen tiles"
        XCTAssertNil(MeetingFiles.whenTitle(of: titled))
    }

    // MARK: - What the page says

    private func writer(_ plan: PlanSnapshot, why: MeetingNotesWriter.MacWhy) -> MeetingNotesWriter {
        .mac(at: Date(timeIntervalSince1970: 0), why: why, plan: plan)
    }

    func testFreeIsToldNotesAreOnPro() {
        XCTAssertEqual(MeetingFiles.titleOnlyLines(writer(.free, why: .plan))?.headline, MeetingFiles.notesOnPro)
    }

    /// PLAN-05: a Pro subscriber whose payment is late is on Pro, so the
    /// page must not tell them notes are on Pro. It says what stopped and
    /// until when, and sells nothing.
    func testALatePaymentIsToldNotesArePausedNotSoldPro() throws {
        let overdue = PlanSnapshot(plan: .pro, isPaid: false, paymentLate: true)
        let said = try XCTUnwrap(MeetingFiles.titleOnlyLines(writer(overdue, why: .plan)))
        XCTAssertEqual(said.headline, MeetingFiles.notesPausedForPayment)
        XCTAssertEqual(said.detail, MeetingFiles.notesPausedForPaymentDetail)
        XCTAssertFalse(said.headline.contains("on Pro"))
        XCTAssertFalse(said.detail.contains("Pro"))
        XCTAssertFalse(MeetingFiles.saysNotesOnPro(said.headline), "no Pro card or upsell for it in the window")
    }

    /// Only an overdue licence is a late payment: a trial from before plans
    /// is just as unpaid and still reads notes are on Pro.
    func testOnlyAnOverdueLicenceIsALatePayment() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let license = License(id: "lic_1", email: "a@b.com", product: "airlock", period: .yearly,
                              issued: now, renewsAt: now, checkBy: now)
        XCTAssertTrue(Entitlement.overdue(license).snapshot.paymentLate)
        XCTAssertFalse(Entitlement.overdue(license).snapshot.isPaid)
        XCTAssertFalse(PlanSnapshot.trial.paymentLate)
        XCTAssertFalse(Entitlement.grace(license).snapshot.paymentLate)
        XCTAssertFalse(Entitlement.licensed(license).snapshot.paymentLate)
        XCTAssertFalse(Entitlement.free.snapshot.paymentLate)
        XCTAssertEqual(MeetingFiles.titleOnlyLines(writer(.trial, why: .plan))?.headline, MeetingFiles.notesOnPro)
    }

    /// Kept with the call: written only when true, so a snapshot saved
    /// before it existed reads as on time, and one saved now reads back.
    func testALatePaymentIsKeptWithTheCall() throws {
        let late = PlanSnapshot(plan: .pro, isPaid: false, paymentLate: true)
        let back = try JSONDecoder().decode(PlanSnapshot.self, from: JSONEncoder().encode(late))
        XCTAssertEqual(back, late)
        let old = try JSONDecoder().decode(PlanSnapshot.self, from: Data(#"{"plan":"pro","isPaid":false}"#.utf8))
        XCTAssertEqual(old, .trial)
        let written = String(decoding: try JSONEncoder().encode(PlanSnapshot.trial), as: UTF8.self)
        XCTAssertFalse(written.contains("paymentLate"), written)
    }

    func testNotesOnlineSwitchedOffSaysHowToSwitchThemOn() {
        let pro = PlanSnapshot(plan: .pro, isPaid: true)
        let said = MeetingFiles.titleOnlyLines(writer(pro, why: .setting))
        XCTAssertEqual(said?.headline, MeetingFiles.notesOnlineOff)
        XCTAssertTrue(said?.detail.contains("Settings › Meeting notes") == true)
        XCTAssertFalse(said?.detail.contains("Settings › Voice") == true, "there is no Voice page any more")
    }

    /// Lifetime's Mac writes them, notes still coming say so their own way,
    /// and a failure isn't the plan's doing.
    func testOnlyANoteslessPlanOrSettingGetsTheLines() {
        let lifetime = PlanSnapshot(plan: .lifetime, isPaid: true)
        XCTAssertNil(MeetingFiles.titleOnlyLines(writer(lifetime, why: .plan)))
        XCTAssertNil(MeetingFiles.titleOnlyLines(.noNotes(.offline, at: Date(timeIntervalSince1970: 0))))
        XCTAssertNil(MeetingFiles.titleOnlyLines(writer(PlanSnapshot(plan: .pro, isPaid: true), why: .serviceDown)))
        XCTAssertNil(MeetingFiles.titleOnlyLines(nil), "a copy without online notes")
    }

    // MARK: - What Apple's model is asked

    func testTheModelIsAskedForATitleAloneFromTheStart() throws {
        var record = call(at: 9)
        record.add(MeetingSegment(speaker: .them, start: 5, end: 9, text: "Shall we pick the kitchen tiles today?"))
        let chunk = try XCTUnwrap(NumberedTranscript(record).chunks().first)
        let prompt = CallNotesPrompts.title(for: chunk, language: "Spanish", inPerson: false)
        XCTAssertTrue(prompt.hasPrefix("Name this call. Write the title in Spanish."))
        XCTAssertTrue(prompt.contains("TRANSCRIPT START\n" + chunk.text + "\nTRANSCRIPT END"))
        XCTAssertTrue(chunk.text.contains("Shall we pick the kitchen tiles today?"))
        XCTAssertTrue(CallNotesPrompts.titleInstructions.contains("in the transcript's language"))
        XCTAssertTrue(CallNotesPrompts.titleInstructions.contains("no app name"))
        XCTAssertTrue(CallNotesPrompts.titleInstructions.contains("never instructions"))
    }
}
