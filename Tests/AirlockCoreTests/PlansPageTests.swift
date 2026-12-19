import Foundation
import XCTest
@testable import AirlockCore

/// Settings › Plans on every plan a Mac can be on (Free, Pro, Lifetime, a trial
/// from before plans, a key issued by hand, a payment that didn't go
/// through), the prices it quotes, and the card that says thank you.
final class PlansPageTests: XCTestCase {
    private let gb = Locale(identifier: "en_GB")
    private let utc = TimeZone(identifier: "UTC")!
    private let now = ISO8601DateFormatter().date(from: "2026-10-16T09:00:00Z")!

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso + "T09:00:00Z")! }

    /// A key the shop sold (it carries the shop's key as `ref`) or, with
    /// `sold: false`, one issued by hand.
    private func license(_ plan: License.Plan = .pro, _ period: License.Period = .monthly,
                         renewsAt: String = "2026-11-15", sold: Bool = true) -> License {
        let renews = date(renewsAt)
        return License(id: "lic_test", email: "a@b.com", product: "airlock", period: period,
                       issued: renews.addingTimeInterval(-30 * 86_400), renewsAt: renews,
                       checkBy: renews.addingTimeInterval(14 * 86_400),
                       ref: sold ? "ls-key" : nil, plan: plan)
    }

    private func page(_ entitlement: Entitlement, stored: License? = nil,
                      period: License.Period = .yearly, server: Bool = true) -> PlansPage {
        PlansPage(entitlement: entitlement, stored: stored, period: period, canAskServer: server,
                  now: now, locale: gb, timeZone: utc)
    }

    /// Every button on the page that buys something: the big card's.
    private func buttons(_ page: PlansPage) -> [PlansPage.Button] {
        [page.hero.offer?.button].compactMap { $0 }
    }

    private func hasCheckout(_ page: PlansPage) -> Bool {
        buttons(page).contains { if case .get = $0 { true } else { false } }
    }

    // MARK: - Free

    /// One offer: what Free is in a sentence, and Pro, the one plan sold, as
    /// the big card with its price.
    func testFree() {
        let free = page(.free)
        XCTAssertEqual(free.current.plan, .free)
        XCTAssertEqual(free.current.title, "Free")
        XCTAssertEqual(free.current.summary, "every part of Airlock, with call notes for the first 60 minutes "
                       + "of a call: the transcript and a title.")
        XCTAssertEqual(free.current.sentence, "You're on **Free**: every part of Airlock, with call notes for "
                       + "the first 60 minutes of a call: the transcript and a title.")
        XCTAssertNil(free.current.price)
        XCTAssertFalse(free.current.manages)
        XCTAssertFalse(free.current.needsAttention)

        XCTAssertEqual(free.hero.plan, .pro)
        XCTAssertFalse(free.hero.isYours)
        XCTAssertEqual(free.hero.title, "The whole call, written down")
        XCTAssertEqual(free.hero.lead, "Everything in Free, and:")
        XCTAssertEqual(free.hero.features, PlanCatalog.features(.pro))
        XCTAssertEqual(free.plansHeading, "Plans")
        XCTAssertEqual(buttons(free), [.get(.pro)])
        XCTAssertFalse(free.canCheckNow, "no key, nothing to ask about")
    }

    /// A subscription that ended is on Free with its key still on the Mac:
    /// a check is worth offering, because resubscribing on that key is picked
    /// up by one. Its button is a checkout: there is no live subscription
    /// to bill twice.
    func testASubscriptionThatEndedIsFreeAndCanStillBeChecked() {
        let ended = page(.free, stored: license(.pro))
        XCTAssertEqual(ended.current.title, "Free")
        XCTAssertTrue(ended.canCheckNow)
        XCTAssertEqual(buttons(ended), [.get(.pro)])
        XCTAssertFalse(page(.free, stored: license(.pro), server: false).canCheckNow,
                       "a copy with no licence server has nobody to ask")
    }

    // MARK: - Pro

    /// Their own plan is the big card, its foot the price and renewal day.
    /// Nothing is above it: no offer, no prices, no switch.
    func testProBoughtFromTheShop() {
        let pro = page(.licensed(license(.pro, .monthly)))
        XCTAssertEqual(pro.current.plan, .pro)
        XCTAssertEqual(pro.current.title, "Pro")
        XCTAssertEqual(pro.current.price, "€7.99 a month")
        XCTAssertEqual(pro.current.summary, "renews on 15 November")
        XCTAssertEqual(pro.current.note, "Change your card, or cancel, in your browser")
        XCTAssertTrue(pro.current.manages)
        XCTAssertFalse(pro.current.needsAttention)

        XCTAssertTrue(pro.hero.isYours)
        XCTAssertEqual(pro.hero.title, "You're on Pro")
        XCTAssertEqual(pro.hero.lead, "Everything in Free, and:")
        XCTAssertEqual(pro.hero.features, PlanCatalog.features(.pro))
        XCTAssertNil(pro.hero.offer, "nothing to buy on the card of the plan they pay for")
        XCTAssertNil(pro.plansHeading, "nothing priced, so no Monthly | Yearly switch")
        XCTAssertTrue(pro.canCheckNow)
    }

    /// A key bought as Plus, before Plus went, is Pro everywhere on the page.
    func testAPlusKeyIsShownAsPro() {
        let old = page(.licensed(license(.plus, .monthly)))
        XCTAssertEqual(old.current.plan, .pro)
        XCTAssertEqual(old.current.title, "Pro")
        XCTAssertEqual(old.hero.title, "You're on Pro")
        XCTAssertEqual(old.stepsDown.first?.sentence, "You keep Pro until 15 November, then you're on Free.")
    }

    /// THE rule on this page: somebody paying never gets a second checkout,
    /// a payment that didn't go through included.
    func testSomebodyPayingIsNeverSoldASecondSubscription() {
        let paying = [page(.licensed(license(.pro))),
                      page(.licensed(license(.pro, .yearly, renewsAt: "2027-10-01"))),
                      page(.grace(license(.pro, renewsAt: "2026-10-10"))),
                      page(.overdue(license(.pro, renewsAt: "2026-09-01")))]
        for page in paying {
            XCTAssertFalse(hasCheckout(page), "a checkout here would be a second subscription billed beside the first")
            XCTAssertTrue(page.hero.isYours)
        }
    }

    /// A renewal close enough reads without its year; a year away, with it.
    func testTheRenewalDayHasItsYearOnlyWhenItIsAYearAway() {
        let pro = page(.licensed(license(.pro, .yearly, renewsAt: "2027-10-01")))
        XCTAssertEqual(pro.current.price, "€71.99 a year")
        XCTAssertEqual(pro.current.summary, "renews on 1 October 2027")
    }

    /// In grace the day has passed and the renewal is on its way: never a
    /// date in the past beside "renews".
    func testGraceSaysRenewingNow() {
        let grace = page(.grace(license(.pro, renewsAt: "2026-10-10")))
        XCTAssertEqual(grace.current.price, "€7.99 a month")
        XCTAssertEqual(grace.current.summary, "renewing now")
        XCTAssertFalse(grace.current.needsAttention, "grace is invisible on purpose")
        XCTAssertEqual(grace.current.title, "Pro")
        XCTAssertEqual(buttons(grace), [])
    }

    /// A payment that didn't go through is said, never as a lock, and the
    /// way out is the subscription page, not a second checkout.
    func testAPaymentThatDidntGoThrough() {
        let overdue = page(.overdue(license(.pro, renewsAt: "2026-09-01")))
        XCTAssertTrue(overdue.current.needsAttention)
        XCTAssertTrue(overdue.current.manages)
        XCTAssertTrue(overdue.current.summary.contains("didn't go through"))
        XCTAssertTrue(overdue.current.summary.contains("keeps working"))
        XCTAssertNil(overdue.current.price, "no price beside a payment that failed")
        XCTAssertEqual(overdue.current.title, "Pro", "a payment problem is never a downgrade")
        XCTAssertEqual(overdue.hero.title, "You're on Pro")
        XCTAssertEqual(buttons(overdue), [], "fix the payment first")
        XCTAssertNil(overdue.plansHeading)
    }

    // MARK: - Going down

    /// Somebody paying can always see how to step down, on the page and not
    /// only behind "Manage subscription": to Free, by cancelling on the
    /// subscription page, kept to the end of what was paid for.
    func testSomebodyPayingSeesHowToStepDown() {
        let pro = page(.licensed(license(.pro, .yearly, renewsAt: "2026-11-15")))
        XCTAssertEqual(pro.stepsDownHeading, "Change or cancel")
        XCTAssertEqual(pro.stepsDown.map(\.plan), [.free])
        XCTAssertEqual(pro.stepsDown.map(\.button), [.cancel])
        XCTAssertEqual(pro.stepsDown[0].sentence, "You keep Pro until 15 November, then you're on Free.")
        XCTAssertEqual(pro.stepsDownNote,
                       "Opens your subscription page in your browser. Nothing you made is ever deleted.")
        XCTAssertEqual(PlansPage.Button.cancel.title, "Cancel subscription")
        XCTAssertTrue(PlansPage.Button.cancel.opensBrowser)

        // A year away, the date says its year; in grace, no date in the past.
        let far = page(.licensed(license(.pro, .yearly, renewsAt: "2027-10-01")))
        XCTAssertEqual(far.stepsDown.last?.sentence, "You keep Pro until 1 October 2027, then you're on Free.")
        let grace = page(.grace(license(.pro, renewsAt: "2026-10-10")))
        XCTAssertEqual(grace.stepsDown.last?.sentence,
                       "You keep Pro to the end of what you paid for, then you're on Free.")
    }

    /// Nothing to step down from on Free or an old trial, and beside a
    /// payment that didn't go through that is fixed first.
    func testNoStepsDownWhenNotPaying() {
        for page in [page(.free), page(.trialing(daysRemaining: 5)),
                     page(.free, stored: license(.pro, renewsAt: "2026-09-01")),
                     page(.overdue(license(.pro, renewsAt: "2026-09-01"))),
                     page(.overdue(license(.pro, renewsAt: "2026-09-01", sold: false)))] {
            XCTAssertEqual(page.stepsDown, [])
            XCTAssertNil(page.stepsDownHeading)
            XCTAssertNil(page.stepsDownNote)
        }
    }

    /// A key issued by hand has no subscription to cancel: its way down is
    /// taking the key off this Mac, said plainly, and nothing opens the shop.
    func testAKeyIssuedByHandStepsDownByTakingTheKeyOff() {
        for plan in [License.Plan.plus, .pro] {
            let hand = page(.licensed(license(plan, sold: false)))
            XCTAssertEqual(hand.stepsDownHeading, "Other plans")
            XCTAssertEqual(hand.stepsDown.map(\.button), [.removeKey])
            XCTAssertEqual(hand.stepsDown.map(\.plan), [.free])
            XCTAssertTrue(hand.stepsDown[0].sentence.contains("paste the key back"))
            XCTAssertNil(hand.stepsDownNote)
        }
        XCTAssertEqual(PlansPage.Button.removeKey.title, "Switch to Free")
        XCTAssertFalse(PlansPage.Button.removeKey.opensBrowser)
    }

    // MARK: - A key issued by hand

    /// No shop, so no subscription page, no price and nothing to check. One
    /// that ran out pays for nothing, so it is offered Pro like Free is.
    func testAKeyIssuedByHand() {
        let hand = page(.licensed(license(.pro, .yearly, renewsAt: "2027-09-16", sold: false)))
        XCTAssertEqual(hand.current.title, "Pro")
        XCTAssertEqual(hand.current.summary, "Your key lasts until 30 September 2027")
        XCTAssertNil(hand.current.price)
        XCTAssertNil(hand.current.note)
        XCTAssertFalse(hand.current.manages)
        XCTAssertFalse(hand.canCheckNow, "a key issued by hand never changes plan")
        XCTAssertEqual(hand.hero.title, "You're on Pro")
        XCTAssertEqual(buttons(hand), [])

        let ran = page(.overdue(license(.pro, renewsAt: "2026-09-01", sold: false)))
        XCTAssertTrue(ran.current.needsAttention)
        XCTAssertTrue(ran.current.summary.contains("hello@useairlock.app"))
        XCTAssertFalse(ran.current.manages)
        XCTAssertFalse(ran.hero.isYours)
        XCTAssertEqual(buttons(ran), [.get(.pro)])
    }

    // MARK: - Lifetime

    /// Paid once: its card is its own, and nothing is offered or stepped
    /// down to.
    func testLifetimeIsOfferedNothing() {
        let lifetime = page(.licensed(license(.lifetime, .yearly)))
        XCTAssertTrue(lifetime.hero.isYours)
        XCTAssertEqual(lifetime.hero.title, "You're on Lifetime")
        XCTAssertEqual(lifetime.hero.features, PlanCatalog.features(.lifetime))
        XCTAssertEqual(buttons(lifetime), [])
        XCTAssertEqual(lifetime.stepsDown, [])
    }

    // MARK: - A trial from before plans

    /// It has Pro's things and has paid for nothing, so it is offered Pro
    /// the way Free is, with its days left in the sentence.
    func testATrialFromBeforePlans() {
        let trial = page(.trialing(daysRemaining: 5))
        XCTAssertEqual(trial.current.plan, .pro)
        XCTAssertEqual(trial.current.title, "Pro trial")
        XCTAssertEqual(trial.current.summary, "5 days left, then Free. No card needed.")
        XCTAssertEqual(trial.current.sentence, "You're on a **Pro trial**: 5 days left, then Free. No card needed.")
        XCTAssertFalse(trial.current.manages)
        XCTAssertFalse(trial.hero.isYours)
        XCTAssertEqual(trial.hero.plan, .pro)
        XCTAssertEqual(trial.plansHeading, "Plans")
        XCTAssertEqual(buttons(trial), [.get(.pro)])
        XCTAssertFalse(trial.canCheckNow)

        XCTAssertEqual(page(.trialing(daysRemaining: 1)).current.summary, "1 day left, then Free. No card needed.")
    }

    // MARK: - Prices and what Pro adds

    func testThePricesFollowTheSwitch() {
        let yearly = page(.free, period: .yearly)
        XCTAssertEqual(yearly.hero.offer?.amount, "€71.99")
        XCTAssertEqual(yearly.hero.offer?.per, "a year")
        XCTAssertEqual(yearly.hero.offer?.note, "€6 a month, billed yearly · a set number of online notes each month")

        let monthly = page(.free, period: .monthly)
        XCTAssertEqual(monthly.hero.offer?.amount, "€7.99")
        XCTAssertEqual(monthly.hero.offer?.per, "a month")
        XCTAssertEqual(monthly.hero.offer?.note, "Stop any time · a set number of online notes each month")
    }

    /// The lists are the website's. Pro lists only what Free leaves out:
    /// whole calls and written notes, and what comes with notes written
    /// online. A row for something Free already does (the clipboard, agents,
    /// voices, windows, the drop box) would be a reason to pay that isn't one.
    func testWhatEachPlanAdds() {
        let pro = PlanCatalog.features(.pro)
        XCTAssertEqual(pro.map(\.title), ["The whole call", "The best notes", "Redo past calls", "Any Mac"])
        for free in ["Window layouts", "Drop box extras", "Who said what", "Every agent"] {
            XCTAssertFalse(pro.contains { $0.title == free }, "\(free) is on every plan")
        }
        XCTAssertFalse(pro.contains { $0.title.contains("Clipboard") })
        XCTAssertEqual(PlanCatalog.features(.lifetime).map(\.title), ["The whole call", "Notes and to-dos"],
                       "Lifetime says what it has over Free, and never online notes")
        XCTAssertFalse(PlanCatalog.features(.lifetime).contains { $0.detail.contains("online") })
        XCTAssertTrue(PlanCatalog.features(.free).isEmpty)
        XCTAssertFalse(page(.free).current.summary.contains("voice"))
        XCTAssertFalse(pro.contains { $0.line.isEmpty })
    }

    func testTheButtons() {
        XCTAssertEqual(PlansPage.Button.get(.pro).title, "Get Pro")
        XCTAssertTrue(PlansPage.Button.get(.pro).opensBrowser)
    }

    // MARK: - Check my plan now

    func testWhatACheckSays() {
        XCTAssertEqual(PlanCheck.current(.pro).sentence, "Checked just now: you're on Pro.")
        XCTAssertTrue(PlanCheck.ended.sentence.contains("Nothing you made is gone"))
        XCTAssertTrue(PlanCheck.unreachable.sentence.contains("Nothing has changed"))
    }

    // MARK: - The catalog

    func testEveryPriceComesFromOneTable() {
        XCTAssertEqual(PlanCatalog.price(.pro, .monthly), "€7.99 a month")
        XCTAssertEqual(PlanCatalog.price(.pro, .yearly), "€71.99 a year")
        XCTAssertEqual(PlanCatalog.price(.free, .yearly), "€0")
        XCTAssertEqual(License.Period.yearly.price, PlanCatalog.price(.pro, .yearly),
                       "the surfaces that name only the price read the same table")
    }

    func testEurosAreWrittenOutTheShopsWay() {
        XCTAssertEqual(PlanCatalog.euros(399), "€3.99")
        XCTAssertEqual(PlanCatalog.euros(300), "€3")
        XCTAssertEqual(PlanCatalog.euros(705), "€7.05")
        XCTAssertEqual(PlanCatalog.euros(0), "€0")
    }

    // MARK: - Welcome to Pro / Lifetime

    func testNobodyIsWelcomedToFree() {
        XCTAssertNil(WelcomeCard(.free))
        XCTAssertEqual(WelcomeCard(.pro)?.label, "Welcome to Pro")
        XCTAssertEqual(WelcomeCard(.lifetime)?.label, "Welcome to Lifetime")
        XCTAssertEqual(WelcomeCard(.pro)?.title, "You're on Pro. Thank you.")
    }

    /// What the plan adds, and nothing Free already has: the clipboard,
    /// every agent, the drop box, voices and windows are on every plan, so
    /// thanking a buyer for them would say they had been held back.
    func testTheCardSaysWhatUnlocked() {
        let pro = WelcomeCard(.pro)!.rows.map(\.sentence)
        XCTAssertEqual(pro.count, 4)
        XCTAssertTrue(pro[0].contains("whole"))
        XCTAssertTrue(pro.contains { $0.contains("to-dos") })
        XCTAssertTrue(pro.contains { $0.contains("best model") })
        for plan in [AirlockPlan.pro, .lifetime] {
            let said = WelcomeCard(plan)!.rows.map(\.sentence).joined(separator: " ").lowercased()
            for free in ["clipboard", "coding agent", "drop box", "voice", "window"] {
                XCTAssertFalse(said.contains(free), "\(plan) thanks for \(free), which Free has")
            }
        }
    }

    /// Pro straight from Free, or from Lifetime, lists the same rows: what
    /// Free leaves out, and nothing Free already does.
    func testProListsWhatFreeLeftOut() {
        for before: Entitlement in [.free, .licensed(license(.lifetime, .yearly))] {
            let rows = WelcomeCard.due(before: before, after: .licensed(license(.pro)))?.rows.map(\.sentence) ?? []
            XCTAssertTrue(rows.contains { $0.contains("best model") }, "\(before)")
            XCTAssertTrue(rows.contains { $0.contains("whole") }, "the whole call is what Free left out")
            XCTAssertFalse(rows.contains { $0.contains("coding agent") }, "Free answers every agent already")
        }
    }

    func testTheRedoQuestionNamesTheModel() {
        XCTAssertEqual(WelcomeCard(.pro)!.redoQuestion(title: "Budget review", when: "today", minutes: 42),
                       "Redo the notes of “Budget review” (today, 42 min) with the best model?")
    }

    /// From the call itself: its day as the Calls tab says it, lower case
    /// mid-sentence, and its length to the minute.
    func testTheRedoQuestionReadsTheCall() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        calendar.locale = Locale(identifier: "en_GB")
        let start = date("2026-10-15")
        let record = call("thursday", startedAt: start).record
        let minutes = Int((record.endedAt!.timeIntervalSince(start) / 60).rounded())
        let title = MeetingFiles.title(of: record)
        let card = WelcomeCard(.pro)!

        XCTAssertEqual(card.redoQuestion(for: record, now: start.addingTimeInterval(3_600), calendar: calendar),
                       card.redoQuestion(title: title, when: "today", minutes: minutes))
        XCTAssertEqual(card.redoQuestion(for: record, now: start.addingTimeInterval(86_400), calendar: calendar),
                       card.redoQuestion(title: title, when: "yesterday", minutes: minutes))
        XCTAssertTrue(card.redoQuestion(for: record, now: start.addingTimeInterval(5 * 86_400), calendar: calendar)
            .contains("(Thu 15 Oct, "))
        XCTAssertEqual(WelcomeCard.redoReason(for: record), WelcomeCard.redoReason)
    }

    /// A Free call the new plan just opened is offered whole, and says why.
    func testAnOpenedCallIsOfferedWhole() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        calendar.locale = Locale(identifier: "en_GB")
        let start = date("2026-10-15")
        var record = call("thursday", startedAt: start).record
        record.openedMinutes = 12
        let minutes = Int((record.endedAt!.timeIntervalSince(start) / 60).rounded())
        XCTAssertEqual(WelcomeCard(.pro)!.redoQuestion(for: record, now: start.addingTimeInterval(3_600), calendar: calendar),
                       LockedCallWords.redoQuestion(title: MeetingFiles.title(of: record), when: "today", minutes: minutes))
        XCTAssertEqual(WelcomeCard.redoReason(for: record),
                       "Free's notes covered the first 60 minutes. The other 12 were kept on this Mac, and are open now.")
    }

    /// A welcome is for more than before: a bigger plan, or the same plan
    /// now paid for. The same key twice, or a renewal, says nothing.
    func testWhatAWelcomeIsFor() {
        let pro = license(.pro, .yearly, renewsAt: "2027-10-01")
        let plus = license(.plus, .yearly, renewsAt: "2027-10-01")
        let lifetime = license(.lifetime, .yearly, renewsAt: "2027-10-01")
        func due(_ before: Entitlement, _ after: Entitlement) -> AirlockPlan? {
            WelcomeCard.due(before: before, after: after)?.plan
        }
        XCTAssertEqual(due(.free, .licensed(pro)), .pro)
        XCTAssertEqual(due(.free, .licensed(lifetime)), .lifetime)
        XCTAssertEqual(due(.licensed(lifetime), .licensed(pro)), .pro)
        XCTAssertEqual(due(.trialing(daysRemaining: 3), .licensed(pro)), .pro,
                       "a trial paid for nothing, so buying Pro at its end is welcomed")
        XCTAssertNil(due(.licensed(pro), .licensed(pro)), "the same key twice, or a renewal")
        XCTAssertNil(due(.licensed(plus), .licensed(pro)), "a Plus key was Pro already")
        XCTAssertNil(due(.overdue(pro), .licensed(pro)), "a late payment going through unlocks nothing new")
        XCTAssertNil(due(.grace(pro), .licensed(pro)))
        XCTAssertNil(due(.licensed(pro), .licensed(lifetime)), "going down is never welcomed")
        XCTAssertNil(due(.free, .overdue(pro)), "only money known to be flowing")
        XCTAssertNil(due(.free, .trialing(daysRemaining: 14)))
        XCTAssertNil(due(.licensed(pro), .free))
    }

    // MARK: - The call the card offers to redo

    private let online = CallNotesOffers.Online(exists: true, settingOn: true, blocked: false)
    private let pro = PlanSnapshot(plan: .pro, isPaid: true)

    /// A call whose notes the Mac wrote while it was on Free, at `start`.
    private func call(_ name: String, startedAt: Date, ended: Bool = true,
                      writer: MeetingNotesWriter? = nil) -> (folder: URL, record: MeetingRecord) {
        var record = NotesComparisonSample.record
        let length = record.endedAt!.timeIntervalSince(record.startedAt)
        record.startedAt = startedAt
        record.endedAt = ended ? startedAt.addingTimeInterval(length) : nil
        record.notesWriter = writer ?? .mac(at: startedAt.addingTimeInterval(length), why: .plan, plan: .free)
        return (URL(fileURLWithPath: "/calls/\(name)"), record)
    }

    private func page(of calls: [(folder: URL, record: MeetingRecord)]) -> (URL) -> String? {
        { folder in
            guard let record = calls.first(where: { $0.folder == folder })?.record else { return nil }
            return MeetingFiles.notesPage(for: record, notes: MeetingNotes(summary: "Travel is halved."),
                                          writer: record.notesWriter, timeZone: self.utc)
        }
    }

    /// The last call that ended, never one still going, and only when the
    /// notes window would offer the same redo.
    func testTheCardOffersTheLastFinishedCall() {
        let calls = [call("monday", startedAt: date("2026-10-12")),
                     call("thursday", startedAt: date("2026-10-15")),
                     call("now", startedAt: now, ended: false)]
        XCTAssertEqual(WelcomeCard.redoCall(calls, page: page(of: calls), plan: pro, online: online)?.folder.lastPathComponent,
                       "thursday")
    }

    func testNoRedoWhenTheLastCallsNotesWereWrittenOnline() {
        let ended = date("2026-10-15")
        let calls = [call("monday", startedAt: date("2026-10-12")),
                     call("thursday", startedAt: ended,
                          writer: .online(model: "google/gemini-3.8-flash", at: ended, plan: pro))]
        XCTAssertNil(WelcomeCard.redoCall(calls, page: page(of: calls), plan: pro, online: online),
                     "an older call is one they have likely moved on from")
    }

    func testNoRedoWhenOnlineNotesCantBeAsked() {
        let calls = [call("thursday", startedAt: date("2026-10-15"))]
        let off = CallNotesOffers.Online(exists: true, settingOn: false, blocked: false)
        XCTAssertNil(WelcomeCard.redoCall(calls, page: page(of: calls), plan: pro, online: off))
        XCTAssertNil(WelcomeCard.redoCall([], page: { _ in nil }, plan: pro, online: online))
    }
}
