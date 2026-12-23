import Foundation
import XCTest
@testable import AirlockCore

/// Settings › Plans on every plan a Mac can be on (Free, Pro, Lifetime, a key
/// issued by hand, a payment that didn't go through), the prices it quotes, and the card that says thank you.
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
                       + "of a call: the transcript and a title. The rest of a longer call is kept on this Mac "
                       + "for 7 days, and Pro opens it.")
        XCTAssertEqual(free.current.sentence, "You're on **Free**: every part of Airlock, with call notes for "
                       + "the first 60 minutes of a call: the transcript and a title. The rest of a longer call "
                       + "is kept on this Mac for 7 days, and Pro opens it.")
        XCTAssertNil(free.current.price)
        XCTAssertFalse(free.current.manages)
        XCTAssertFalse(free.current.needsAttention)

        XCTAssertTrue(free.current.summary.contains("for \(CallLock.keptDays) days"),
                      "the days Free's page names are the days CallLock keeps (review PLAN-14)")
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

    /// A subscription Airlock couldn't check is said, never as a lock, and
    /// the way out is checking again or the subscription page, not a second
    /// checkout. It doesn't say the payment failed: nobody said so
    /// (`SubscriptionStateTests`).
    func testASubscriptionThatCouldntBeChecked() {
        let overdue = page(.overdue(license(.pro, renewsAt: "2026-09-01")))
        XCTAssertTrue(overdue.current.needsAttention)
        XCTAssertTrue(overdue.current.manages)
        XCTAssertTrue(overdue.current.checksFirst)
        XCTAssertTrue(overdue.current.summary.contains("couldn't check"))
        XCTAssertFalse(overdue.current.summary.contains("didn't go through"))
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

    /// Nothing to step down from on Free, and beside a
    /// payment that didn't go through that is fixed first.
    func testNoStepsDownWhenNotPaying() {
        for page in [page(.free),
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

    // MARK: - Prices and what Pro adds

    func testThePricesFollowTheSwitch() {
        let yearly = page(.free, period: .yearly)
        XCTAssertEqual(yearly.hero.offer?.amount, "€71.99")
        XCTAssertEqual(yearly.hero.offer?.per, "a year")
        XCTAssertEqual(yearly.hero.offer?.note, "€6 a month, billed yearly · about 40 hours of calls a month")

        let monthly = page(.free, period: .monthly)
        XCTAssertEqual(monthly.hero.offer?.amount, "€7.99")
        XCTAssertEqual(monthly.hero.offer?.per, "a month")
        XCTAssertEqual(monthly.hero.offer?.note, "Stop any time · about 40 hours of calls a month")
    }

    /// The lists are the website's. Pro lists only what Free leaves out:
    /// whole calls and written notes, and what comes with notes written
    /// online. A row for something Free already does (the clipboard, agents,
    /// voices, windows, the drop box) would be a reason to pay that isn't one.
    func testWhatEachPlanAdds() {
        let pro = PlanCatalog.features(.pro)
        XCTAssertEqual(pro.map(\.title), ["The whole call", "The best notes", "Redo past calls", "One Mac"])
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

    /// A key is for one Mac (`License.machine`). Somebody with two Macs
    /// reads that on the card and beside the price, before paying, not
    /// only when the second Mac refuses the key. "Any Mac" read as "all
    /// your Macs" and is gone; what it meant is said instead.
    func testOneMacIsSaidBeforePaying() {
        for entitlement in [Entitlement.free] {
            let offered = page(entitlement)
            XCTAssertTrue(offered.hero.features.contains {
                $0.detail == "One subscription covers one Mac, with or without Apple Intelligence"
            }, "the Pro card says it")
            XCTAssertEqual(offered.checkoutAside, "Paying opens in your browser.\nOne subscription covers one Mac.")
        }
        for plan in [AirlockPlan.free, .lifetime, .pro] {
            for feature in PlanCatalog.features(plan) {
                XCTAssertFalse("\(feature.title) \(feature.detail) \(feature.line)".contains("Any Mac"))
            }
        }
        XCTAssertNil(page(.licensed(license(.pro))).checkoutAside, "somebody paying is sold nothing")
        XCTAssertFalse(WelcomeCard(.pro)!.rows.contains { $0.sentence.contains("every Mac") })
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
        // Spanish writes money its own way (review SET-14).
        XCTAssertEqual(PlanCatalog.euros(799, spanish: true), "7,99\u{00A0}€")
        XCTAssertEqual(PlanCatalog.euros(7199, spanish: true), "71,99\u{00A0}€")
        XCTAssertEqual(PlanCatalog.euros(705, spanish: true), "7,05\u{00A0}€")
        XCTAssertEqual(PlanCatalog.euros(600, spanish: true), "6\u{00A0}€")
        XCTAssertEqual(PlanCatalog.euros(799, spanish: false), "€7.99")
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
        XCTAssertNil(due(.licensed(pro), .licensed(pro)), "the same key twice, or a renewal")
        XCTAssertNil(due(.licensed(plus), .licensed(pro)), "a Plus key was Pro already")
        XCTAssertNil(due(.overdue(pro), .licensed(pro)), "a late payment going through unlocks nothing new")
        XCTAssertNil(due(.grace(pro), .licensed(pro)))
        XCTAssertNil(due(.licensed(pro), .licensed(lifetime)), "going down is never welcomed")
        XCTAssertNil(due(.free, .overdue(pro)), "only money known to be flowing")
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

    /// A call with a transcript and a title only, as Free keeps them
    /// since 2026-12-18.
    private func titleOnly(_ name: String, startedAt: Date) -> (folder: URL, record: MeetingRecord) {
        var made = call(name, startedAt: startedAt)
        made.record.notesWriter = .mac(at: made.record.endedAt!, why: .plan, plan: .free)
        return made
    }

    private func titleOnlyPage(of calls: [(folder: URL, record: MeetingRecord)]) -> (URL) -> String? {
        { folder in
            guard let record = calls.first(where: { $0.folder == folder })?.record else { return nil }
            return MeetingFiles.notesPage(for: record, notes: nil, writer: record.notesWriter, timeZone: self.utc)
        }
    }

    private var gbCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        calendar.locale = gb
        return calendar
    }

    /// Every finished call of the last week the notes window would offer
    /// to write online, newest first; never one still going.
    func testTheCardOffersEveryRecentFinishedCall() {
        let calls = [call("monday", startedAt: date("2026-10-12")),
                     call("thursday", startedAt: date("2026-10-15")),
                     call("now", startedAt: now, ended: false)]
        XCTAssertEqual(WelcomeCard.redoCalls(calls, page: page(of: calls), plan: pro, online: online, now: now)
            .map(\.folder.lastPathComponent), ["thursday", "monday"])
    }

    /// A call older than the week its sealed part is kept, and a day, is
    /// one they have moved on from.
    func testTheCardLooksBackAWeek() {
        let calls = [call("long ago", startedAt: date("2026-10-06")),
                     call("thursday", startedAt: date("2026-10-15"))]
        XCTAssertEqual(WelcomeCard.redoCalls(calls, page: page(of: calls), plan: pro, online: online, now: now)
            .map(\.folder.lastPathComponent), ["thursday"])
    }

    func testNoRedoForACallWhoseNotesWereWrittenOnline() {
        let ended = date("2026-10-15")
        let calls = [call("monday", startedAt: date("2026-10-12")),
                     call("thursday", startedAt: ended,
                          writer: .online(model: "google/gemini-3.8-flash", at: ended, plan: pro))]
        XCTAssertEqual(WelcomeCard.redoCalls(calls, page: page(of: calls), plan: pro, online: online, now: now)
            .map(\.folder.lastPathComponent), ["monday"])
    }

    func testNoRedoWhenOnlineNotesCantBeAsked() {
        let calls = [call("thursday", startedAt: date("2026-10-15"))]
        let off = CallNotesOffers.Online(exists: true, settingOn: false, blocked: false)
        XCTAssertEqual(WelcomeCard.redoCalls(calls, page: page(of: calls), plan: pro, online: off, now: now), [])
        XCTAssertEqual(WelcomeCard.redoCalls([], page: { _ in nil }, plan: pro, online: online, now: now), [])
        XCTAssertNil(WelcomeCard(.pro)!.offer([], now: now))
    }

    /// One call with notes from the Mac keeps the redo question.
    func testOneCallWithMacNotesIsOfferedARedo() throws {
        let calls = [call("thursday", startedAt: date("2026-10-15"))]
        let found = WelcomeCard.redoCalls(calls, page: page(of: calls), plan: pro, online: online, now: now)
        XCTAssertEqual(found.map(\.hasNotes), [true])
        let offer = try XCTUnwrap(WelcomeCard(.pro)!.offer(found, now: now, calendar: gbCalendar))
        XCTAssertTrue(offer.question.hasPrefix("Redo the notes of "), offer.question)
        XCTAssertEqual(offer.reason, "Its notes were written on your Mac.")
        XCTAssertEqual(offer.button, "Redo")
    }

    /// A Free call since 2026-12-18 has a transcript and no notes: these
    /// would be its first, and nothing "was written on your Mac".
    func testOneCallWithoutNotesIsOfferedItsFirstNotes() throws {
        let start = date("2026-10-16").addingTimeInterval(-3_600)
        let calls = [titleOnly("today", startedAt: start)]
        let found = WelcomeCard.redoCalls(calls, page: titleOnlyPage(of: calls), plan: pro, online: online, now: now)
        XCTAssertEqual(found.map(\.hasNotes), [false])
        let record = calls[0].record
        let minutes = Int((record.endedAt!.timeIntervalSince(start) / 60).rounded())
        let offer = try XCTUnwrap(WelcomeCard(.pro)!.offer(found, now: now, calendar: gbCalendar))
        XCTAssertEqual(offer.question, "Write notes for “\(MeetingFiles.title(of: record))” (today, \(minutes) min)?")
        XCTAssertEqual(offer.reason, "It has a transcript and no notes yet.")
        XCTAssertEqual(offer.button, "Write notes")
        XCTAssertFalse(offer.reason.contains("your Mac"))
    }

    /// An opened call without notes says its rest is open, not that Free's
    /// notes covered anything.
    func testAnOpenedCallWithoutNotesSaysItsRestIsOpen() throws {
        var made = titleOnly("thursday", startedAt: date("2026-10-15"))
        made.record.openedMinutes = 12
        let offer = try XCTUnwrap(WelcomeCard(.pro)!.offer(
            [WelcomeCard.RedoCall(folder: made.folder, record: made.record, hasNotes: false)],
            now: now, calendar: gbCalendar))
        XCTAssertTrue(offer.question.hasPrefix("Write notes for "))
        XCTAssertEqual(offer.reason,
                       "It has a transcript and no notes yet. Its last 12 minutes were kept on this Mac, and are open now.")
    }

    /// Several calls: one question, one press, every one of them.
    func testSeveralCallsAreOfferedTogether() throws {
        let calls = [titleOnly("monday", startedAt: date("2026-10-12")),
                     titleOnly("tuesday", startedAt: date("2026-10-13")),
                     call("thursday", startedAt: date("2026-10-15"))]
        let both: (URL) -> String? = { folder in
            folder.lastPathComponent == "thursday" ? self.page(of: calls)(folder) : self.titleOnlyPage(of: calls)(folder)
        }
        let found = WelcomeCard.redoCalls(calls, page: both, plan: pro, online: online, now: now)
        let offer = try XCTUnwrap(WelcomeCard(.pro)!.offer(found, now: now))
        XCTAssertEqual(offer.question, "Write notes for your 3 calls from the last week?")
        XCTAssertEqual(offer.reason, "Each is written online and counts toward this month's notes.")
        XCTAssertEqual(offer.button, "Write notes")
        XCTAssertEqual(offer.folders.map(\.lastPathComponent), ["thursday", "tuesday", "monday"])
    }

    func testOnePressWritesAtMostTenCalls() {
        let calls = (0..<14).map { titleOnly("call \($0)", startedAt: now.addingTimeInterval(-Double($0 + 1) * 3 * 3_600)) }
        XCTAssertEqual(WelcomeCard.redoCalls(calls, page: titleOnlyPage(of: calls), plan: pro, online: online, now: now).count,
                       WelcomeCard.mostCalls)
    }

    /// The one moment that says what upgrading opened.
    func testTheCardSaysHowManyCallsOpened() {
        var first = titleOnly("monday", startedAt: date("2026-10-12"))
        var second = titleOnly("thursday", startedAt: date("2026-10-15"))
        var old = titleOnly("long ago", startedAt: date("2026-10-01"))
        let plain = titleOnly("tuesday", startedAt: date("2026-10-13"))
        XCTAssertNil(WelcomeCard.openedLine([first, second, plain], now: now))
        first.record.openedMinutes = 35
        XCTAssertEqual(WelcomeCard.openedLine([first, plain], now: now),
                       "1 call opened: 35 more minutes are in its transcript.")
        second.record.openedMinutes = 12
        old.record.openedMinutes = 90
        XCTAssertEqual(WelcomeCard.openedLine([first, second, plain, old], now: now),
                       "2 calls opened: 47 more minutes are in their transcripts.")
        first.record.openedMinutes = 1
        XCTAssertEqual(WelcomeCard.openedLine([first], now: now),
                       "1 call opened: 1 more minute is in its transcript.")
    }

    func testTheWritingAndWrittenLinesCount() {
        XCTAssertEqual(WelcomeCard.writing(1, of: 1), "Writing them online…")
        XCTAssertEqual(WelcomeCard.writing(2, of: 3), "Writing notes for call 2 of 3…")
        XCTAssertEqual(WelcomeCard.written(1), "New notes are on the call's page.")
        XCTAssertEqual(WelcomeCard.written(3), "New notes are on the pages of 3 calls.")
    }

    // MARK: - A call opened whole

    func testAWholeCallsPageDropsItsCoverLine() {
        var record = NotesComparisonSample.record
        record.stoppedAtLimit = 60 * 60
        let page = MeetingFiles.notesPage(for: record, notes: MeetingNotes(summary: "Travel is halved."),
                                          writer: nil, timeZone: utc)
        XCTAssertTrue(page.contains(MeetingFiles.coverLead))
        record.stoppedAtLimit = nil
        let whole = MeetingFiles.notesPage(for: record, notes: MeetingNotes(summary: "Travel is halved."),
                                           writer: nil, timeZone: utc)
        XCTAssertEqual(MeetingFiles.withoutCoverLine(page), whole)
        XCTAssertEqual(MeetingFiles.withoutCoverLine(whole), whole, "nothing else is touched")
    }

    /// A Free call's page has no notes, so its line says the transcript
    /// covers the first minutes; opening the call drops that one too.
    func testAWholeCallsTranscriptPageDropsItsCoverLine() {
        var record = NotesComparisonSample.record
        record.stoppedAtLimit = 60 * 60
        let page = MeetingFiles.notesPage(for: record, notes: nil, writer: nil, timeZone: utc)
        XCTAssertTrue(page.contains(MeetingFiles.transcriptCoverLead), page)
        record.stoppedAtLimit = nil
        let whole = MeetingFiles.notesPage(for: record, notes: nil, writer: nil, timeZone: utc)
        XCTAssertEqual(MeetingFiles.withoutCoverLine(page), whole)
    }
}
