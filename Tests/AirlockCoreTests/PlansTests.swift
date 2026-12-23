import XCTest
@testable import AirlockCore

/// Free and Pro: what each may do, what a task keeps when the plan
/// changes under it, and the "You're on Free now" card built from both.
final class PlansTests: XCTestCase {
    private let pro = PlanSnapshot(plan: .pro, isPaid: true)
    private let lifetime = PlanSnapshot(plan: .lifetime, isPaid: true)
    /// A trial from before plans: everything Pro has, never paid.
    private let trial = PlanSnapshot(plan: .pro, isPaid: false)

    /// 15 November 2026, 09:00 UTC.
    private let ended = Date(timeIntervalSince1970: 1_794_733_200)
    private let gb = Locale(identifier: "en_GB")
    private let utc = TimeZone(identifier: "UTC")!

    private func license(renewsAt: Date, plan: License.Plan = .pro) -> License {
        License(id: "lic_1", email: "a@b.com", product: "airlock", period: .monthly,
                issued: renewsAt.addingTimeInterval(-30 * 86_400), renewsAt: renewsAt,
                checkBy: renewsAt.addingTimeInterval(14 * 86_400), plan: plan)
    }

    // MARK: - Plans

    func testAPlanIsWhatTheLicencePaidFor() {
        XCTAssertEqual(AirlockPlan(License.Plan.pro), .pro)
        XCTAssertEqual(AirlockPlan(License.Plan.lifetime), .lifetime)
        XCTAssertEqual(AirlockPlan.allCases.map(\.label), ["Free", "Pro", "Lifetime"])
    }

    /// Plus is gone: a key bought as Plus, and a call or a card remembered
    /// as on Plus, read as Pro.
    func testPlusReadsAsPro() throws {
        XCTAssertEqual(AirlockPlan(License.Plan.plus), .pro)
        XCTAssertEqual(AirlockPlan(rawValue: "plus"), .pro)
        let old = try JSONDecoder().decode(PlanSnapshot.self, from: Data(#"{"plan":"plus","isPaid":true}"#.utf8))
        XCTAssertEqual(old, pro)
    }

    /// The plans the app shows: Lifetime is sold only on AppSumo.
    func testOnlyFreeAndProAreOffered() {
        XCTAssertEqual(AirlockPlan.offered, [.free, .pro])
    }

    /// Notes go online only on a paid plan with money known to be flowing.
    func testOnlyAPaidPlanWritesNotesOnline() {
        XCTAssertFalse(PlanSnapshot.free.limits.writesNotesOnline)
        XCTAssertFalse(PlanSnapshot(plan: .free, isPaid: true).limits.writesNotesOnline)
        XCTAssertFalse(trial.limits.writesNotesOnline, "a trial has no token to ask with")
        XCTAssertFalse(PlanSnapshot(plan: .pro, isPaid: false).limits.writesNotesOnline, "overdue")
        XCTAssertTrue(pro.limits.writesNotesOnline)
        XCTAssertFalse(lifetime.limits.writesNotesOnline, "a one-off payment can't carry a monthly cost")
    }

    /// Apple's model writes notes too poor to give: only Lifetime, which
    /// never has them online, has its Mac write them.
    func testOnlyLifetimeWritesNotesOnTheMac() {
        XCTAssertTrue(lifetime.limits.writesNotesOnMac)
        for other in [PlanSnapshot.free, pro, trial, PlanSnapshot(plan: .pro, isPaid: false)] {
            XCTAssertFalse(other.limits.writesNotesOnMac, "\(other)")
        }
    }

    func testWhatIsLostGoingToFree() {
        let free = PlanSnapshot.free.limits
        let limits: [PlanLimits.Difference] = [.shorterCallNotes]
        XCTAssertEqual(pro.limits.lost(goingTo: free), limits + [.transcriptOnly])
        XCTAssertEqual(lifetime.limits.lost(goingTo: free),
                       limits + [.transcriptOnly], "Lifetime's Mac wrote notes")
        XCTAssertEqual(trial.limits.lost(goingTo: free), limits, "a trial never wrote notes online")
        XCTAssertEqual(free.lost(goingTo: free), [])
        XCTAssertEqual(free.lost(goingTo: pro.limits), [], "nothing is lost going up")
    }

    /// Free's limits, one table, read wherever they apply: how long call
    /// notes listen, and whether notes are written. Nothing else.
    func testFreesLimits() {
        let free = PlanSnapshot.free.limits
        XCTAssertEqual(free.notesListenFor, 60 * 60)
        XCTAssertFalse(free.writesNotes)
        for paid in [pro, lifetime, trial, PlanSnapshot(plan: .pro, isPaid: false)] {
            XCTAssertNil(paid.limits.notesListenFor)
        }
    }

    /// The owner's call, 2026-12-18: everything but whole calls and written
    /// notes is free. Free with those two set as Pro has them IS Pro, so a
    /// limit added to Free later has to be added to this test too.
    ///
    /// **The one exception** (the owner's call, 2026-12-21): with no trial,
    /// a Mac on Free may have Pro's online notes once, on one call heard
    /// live (`FreeNotesTry`). It is not a plan limit, so Free's table still
    /// writes no notes; it is named here so a second exception is a
    /// decision too.
    func testFreeDiffersFromProOnlyInCallNotes() {
        let free = PlanSnapshot.free.limits
        let lifted = PlanLimits(writesNotesOnline: pro.limits.writesNotesOnline,
                                writesNotesOnMac: free.writesNotesOnMac,
                                notesListenFor: pro.limits.notesListenFor)
        XCTAssertEqual(lifted, pro.limits)
        XCTAssertEqual(pro.limits.lost(goingTo: free), [.shorterCallNotes, .transcriptOnly])

        // The exception: once per Mac, on Free only, and only what Free keeps.
        XCTAssertFalse(free.writesNotes, "the free try does not change Free's table")
        XCTAssertEqual(FreeNotesTry.timesPerMac, 1)
        XCTAssertEqual(FreeNotesTry.longest, free.notesListenFor)
        var call = NotesComparisonSample.record
        call.notesWriter = .mac(at: call.endedAt!, why: .plan, plan: .free)
        let page = MeetingFiles.notesPage(for: call, notes: nil, writer: call.notesWriter)
        let online = CallNotesOffers.Online(exists: true, settingOn: true, blocked: true)
        XCTAssertTrue(FreeNotesTry.offered(call, page: page, plan: .free, used: false, online: online))
        XCTAssertFalse(FreeNotesTry.offered(call, page: page, plan: .free, used: true, online: online))
        for other in [pro, lifetime, trial] {
            XCTAssertFalse(FreeNotesTry.offered(call, page: page, plan: other, used: false, online: online), "\(other)")
        }
    }

    func testTheLimitsAreSaidPlainly() {
        XCTAssertEqual(PlanLimits.Difference.shorterCallNotes.sentence,
                       "The transcript covers the first 60 minutes of each call.")
        for change in [PlanLimits.Difference.shorterCallNotes, .transcriptOnly] {
            XCTAssertFalse(change.symbol.isEmpty)
        }
    }

    /// Free writes no notes on any Mac, so the row says what is kept
    /// instead of promising notes that never come.
    func testTheNotesChangeSaysWhatIsKept() {
        let change = PlanLimits.Difference.transcriptOnly
        XCTAssertEqual(change.sentence,
                       "Calls keep their transcript and a title. Notes and to-dos come with Pro.")
        XCTAssertFalse(change.symbol.isEmpty)
    }

    // MARK: - A task keeps the plan it started on

    func testATaskNeverLosesWhatItStartedWith() {
        XCTAssertEqual(PlanSnapshot.kept(startedOn: pro, now: .free), pro)
        XCTAssertEqual(PlanSnapshot.kept(startedOn: lifetime, now: .free), lifetime)
        XCTAssertEqual(PlanSnapshot.kept(startedOn: pro, now: PlanSnapshot(plan: .pro, isPaid: false)), pro)
    }

    func testABiggerPlanBoughtSinceCounts() {
        XCTAssertEqual(PlanSnapshot.kept(startedOn: .free, now: pro), pro)
        XCTAssertEqual(PlanSnapshot.kept(startedOn: lifetime, now: pro), pro)
        XCTAssertEqual(PlanSnapshot.kept(startedOn: trial, now: pro), pro, "paid outranks unpaid")
    }

    func testATaskFromBeforePlansGoesByThePlanNow() {
        XCTAssertEqual(PlanSnapshot.kept(startedOn: nil, now: .free), .free)
        XCTAssertEqual(PlanSnapshot.kept(startedOn: nil, now: pro), pro)
    }

    /// Kept in `meeting.json`, and a call from before plans still opens.
    func testACallRemembersItsPlan() throws {
        let record = MeetingRecord(bundleID: "a", appName: "A", startedAt: ended, startedOn: pro)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(MeetingRecord.self, from: encoder.encode(record)).startedOn, pro)

        let old = #"{"bundleID":"a","appName":"A","startedAt":"2026-10-08T14:10:00Z"}"#
        XCTAssertNil(try decoder.decode(MeetingRecord.self, from: Data(old.utf8)).startedOn)
    }

    // MARK: - What is remembered before Free

    func testWhatIsRememberedAboutEachEntitlement() {
        XCTAssertNil(PlanBefore(.free))

        let key = license(renewsAt: ended, plan: .pro)
        for entitlement: Entitlement in [.licensed(key), .grace(key), .overdue(key)] {
            XCTAssertEqual(PlanBefore(entitlement),
                           PlanBefore(plan: pro, ending: .subscription, endedOn: ended),
                           "as it was bought, not as it limped along: \(entitlement)")
        }
    }

    /// Started mid-afternoon on the 1st, the last trial day is the 14th, so
    /// the 15th at midnight is when it ended.
    func testATrialEndsAtTheStartOfItsFirstDayWithNoneLeft() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let started = Date(timeIntervalSince1970: 1_793_545_200)  // 1 Nov 2026, 15:00 UTC
        XCTAssertEqual(PlanBefore.trialEnds(started: started, calendar: calendar),
                       Date(timeIntervalSince1970: 1_794_700_800))  // 15 Nov 2026, 00:00 UTC
    }

    func testWhatIsRememberedSurvivesARestart() throws {
        let before = PlanBefore(plan: pro, ending: .subscription, endedOn: ended)
        XCTAssertEqual(try JSONDecoder().decode(PlanBefore.self, from: JSONEncoder().encode(before)), before)
    }

    // MARK: - The card

    func testTheCardIsDueOnceOnFreeAfterAnotherPlan() {
        let before = PlanBefore(plan: pro, ending: .subscription, endedOn: ended)
        XCTAssertNotNil(FreeCard.due(entitlement: .free, before: before, seen: false))
        XCTAssertNil(FreeCard.due(entitlement: .free, before: before, seen: true), "seen")
        XCTAssertNil(FreeCard.due(entitlement: .free, before: nil, seen: false), "a new install: nothing ended")
        let key = license(renewsAt: ended.addingTimeInterval(30 * 86_400))
        for entitlement: Entitlement in [.licensed(key), .grace(key), .overdue(key)] {
            XCTAssertNil(FreeCard.due(entitlement: entitlement, before: before, seen: false), "\(entitlement)")
        }
    }

    func testTheCardListsOnlyWhatTheLimitsTakeAway() throws {
        let afterTrial = try XCTUnwrap(FreeCard.due(entitlement: .free,
                                                    before: PlanBefore(plan: trial, ending: .trial, endedOn: ended),
                                                    seen: false))
        XCTAssertEqual(afterTrial.changes, [.shorterCallNotes])
        let afterPro = try XCTUnwrap(FreeCard.due(entitlement: .free,
                                                  before: PlanBefore(plan: pro, ending: .subscription, endedOn: ended),
                                                  seen: false))
        XCTAssertEqual(afterPro.changes, [.shorterCallNotes, .transcriptOnly])
    }

    private func message(_ before: PlanBefore, now: Date) -> String {
        FreeCard.due(entitlement: .free, before: before, seen: false)!.message(now: now, locale: gb, timeZone: utc)
    }

    func testTheCardSaysWhatEndedAndThatNothingIsGone() {
        let later = ended.addingTimeInterval(86_400)
        XCTAssertEqual(message(PlanBefore(plan: trial, ending: .trial, endedOn: ended), now: later),
                       "Your trial ended on 15 November. Airlock keeps working, and nothing you made is gone. "
                           + "What changes:")
        XCTAssertEqual(message(PlanBefore(plan: trial, ending: .trial, endedOn: nil), now: later),
                       "Your trial has ended. Airlock keeps working, and nothing you made is gone. What changes:")
        XCTAssertEqual(message(PlanBefore(plan: pro, ending: .subscription, endedOn: ended), now: later),
                       "Your Pro subscription ended on 15 November. Airlock keeps working, and nothing you "
                           + "made is gone. What changes:")
    }

    /// A paid-up date still ahead, or none: the key stopped working here
    /// rather than running out, and the card does not claim it "ended".
    func testAKeyThatStoppedWorkingIsNotCalledEnded() {
        let earlier = ended.addingTimeInterval(-86_400)
        for endedOn in [ended, nil] {
            XCTAssertTrue(message(PlanBefore(plan: pro, ending: .subscription, endedOn: endedOn), now: earlier)
                .hasPrefix("Your Pro licence no longer works on this Mac. Airlock keeps working"))
        }
    }

    func testTheCardNamesNoTrialAndBothPrices() {
        XCTAssertEqual(FreeCard.title, "You're on Free now")
        XCTAssertTrue(FreeCard.prices.contains(License.Period.monthly.price))
        XCTAssertTrue(FreeCard.prices.contains(License.Period.yearly.price))
    }

    // MARK: - First-run setup

    /// Setup promises no trial, and names only what Pro is known to add.
    func testSetupSaysThereIsNoTrial() {
        XCTAssertEqual(PlanSetupNote.title, "You start on Free")
        XCTAssertTrue(PlanSetupNote.detail.hasPrefix("No trial and no card."))
        XCTAssertTrue(PlanSetupNote.detail.contains("writes their notes and to-dos"))
        XCTAssertTrue(PlanSetupNote.detail.contains(License.Period.monthly.price))
        XCTAssertTrue(PlanSetupNote.detail.hasSuffix("See Settings › Plans whenever you like."))
        XCTAssertFalse(PlanSetupNote.detail.lowercased().contains("days"), "no countdown")
    }

    /// Free's limits are said before anybody meets them, with the numbers
    /// the app enforces, so the two cannot drift apart.
    func testSetupNamesFreesLimitsWithTheirOwnNumbers() throws {
        let detail = PlanSetupNote.detail
        XCTAssertTrue(detail.contains("every part of Airlock works"))
        XCTAssertTrue(detail.contains("first \(Int(PlanLimits.freeNotesListen / 60)) minutes"))
        XCTAssertTrue(detail.contains("a transcript and a title"))
        XCTAssertTrue(detail.contains("whole calls"))
        for gone in ["clipboard", "one coding agent", "every agent", "voices", "windows"] {
            XCTAssertFalse(detail.contains(gone), "\(gone) is no longer a limit")
        }
        // Free's sentence comes before Pro's, so it reads as what you have, then what more costs.
        let free = try XCTUnwrap(detail.range(of: "On Free"))
        let pro = try XCTUnwrap(detail.range(of: "Pro covers"))
        XCTAssertLessThan(free.lowerBound, pro.lowerBound)
    }
}

/// The Apple Intelligence row in first-run setup.
final class AppleIntelligenceSetupTests: XCTestCase {
    func testOnIsTickedAndOffersNothing() {
        let row = AppleIntelligenceSetup.row(.ready)
        XCTAssertTrue(row.isOn)
        XCTAssertNil(row.button)
        XCTAssertTrue(row.detail.hasPrefix("On."))
    }

    /// Switched off: one button to the pane with the switch, and what to do
    /// when the switch is not there.
    func testSwitchedOffOpensSystemSettings() {
        let row = AppleIntelligenceSetup.row(.needsAppleIntelligence)
        XCTAssertFalse(row.isOn)
        XCTAssertTrue(row.detail.hasPrefix("Off."))
        XCTAssertEqual(row.button, .openSystemSettings)
        XCTAssertTrue(row.detail.contains("Turn it on in System Settings"))
        XCTAssertTrue(row.detail.contains("language or region"))
    }

    /// Can't be turned on: no button to a dead end, and what the plans mean
    /// for this Mac.
    func testAMacThatCannotRunItIsToldWhatThatMeans() {
        let row = AppleIntelligenceSetup.row(.deviceNotEligible)
        XCTAssertFalse(row.isOn)
        XCTAssertNil(row.button)
        XCTAssertTrue(row.detail.contains("named by the app and the time"))
        XCTAssertTrue(row.detail.contains("Pro writes notes and to-dos online without it."))
    }

    func testStillDownloadingWorksOnceItFinishes() {
        let row = AppleIntelligenceSetup.row(.modelNotReady)
        XCTAssertFalse(row.isOn)
        XCTAssertNil(row.button, "nothing to do but wait")
        XCTAssertTrue(row.detail.contains("once it finishes"))
    }

    func testAReasonThisBuildDoesNotKnowGuessesNothing() {
        let row = AppleIntelligenceSetup.row(.unknown("something new"))
        XCTAssertFalse(row.isOn)
        XCTAssertEqual(row.button, .openSystemSettings)
        XCTAssertFalse(row.detail.contains("something new"))
    }

    func testTheButtonOpensAppleIntelligenceAndSiri() throws {
        let button = AppleIntelligenceSetup.Button.openSystemSettings
        XCTAssertEqual(button.title, "Open System Settings")
        let url = try XCTUnwrap(button.url)
        XCTAssertEqual(url.scheme, "x-apple.systempreferences")
        XCTAssertTrue(url.absoluteString.contains("Siri-Settings"))
    }

    /// Every line leads with what it is for, bar the one for a Mac that
    /// cannot run it, which leads with that.
    func testEveryLineSaysWhatItIsFor() {
        for availability: ModelAvailability in [.ready, .needsAppleIntelligence, .modelNotReady, .unknown("x")] {
            XCTAssertTrue(AppleIntelligenceSetup.row(availability).detail.contains(AppleIntelligenceSetup.purpose),
                          "\(availability)")
        }
    }

    /// SET-03: Free has not had notes written on the Mac since 2026-12-18,
    /// so no line may promise them. On Free it names the call, and says so.
    func testNoLinePromisesNotesOnTheMac() {
        XCTAssertTrue(AppleIntelligenceSetup.purpose.contains("Names each call"))
        let all: [ModelAvailability] = [.ready, .needsAppleIntelligence, .deviceNotEligible,
                                        .modelNotReady, .unknown("x")]
        for availability in all {
            let detail = AppleIntelligenceSetup.row(availability).detail
            XCTAssertFalse(detail.contains("Writes your call notes"), "\(availability)")
            XCTAssertFalse(detail.contains("call notes work"), "\(availability)")
            XCTAssertFalse(detail.contains("any Mac"), "\(availability): reads as more than one Mac")
        }
    }
}
