import AirlockTestSupport
import XCTest
import AirlockCore
@testable import AirlockApp

/// The app's half of Free's reminders: what it keeps in the preferences, and
/// when the panel opening puts a card up. The rules themselves are
/// `UpgradeReminderTests` (Core).
@MainActor
final class UpgradeReminderModelTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_792_000_000) // a weekday morning
    private var store: TestDefaults!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        store = TestDefaults("UpgradeReminderModelTests")
        defaults = store.defaults
    }

    override func tearDown() {
        store.remove()
        store = nil
        super.tearDown()
    }

    /// A call's notes stopped at Free's limit a month before `now`, so the
    /// month's recap is due at `now`: the one card an event still raises.
    private func stoppedLastMonth(_ reminders: UpgradeReminderModel, before now: Date) {
        reminders.notesStopped(now: Calendar.current.date(byAdding: .month, value: -1, to: now)!)
    }

    private var recap: UpgradeReminder {
        let start = Calendar.current.dateInterval(
            of: .month, for: Calendar.current.date(byAdding: .month, value: -1, to: t0)!)!.start
        return .monthlyRecap(FreeMonth(month: start, callsStopped: 1))
    }

    private func model(onFree: Bool = true) -> UpgradeReminderModel {
        let model = UpgradeReminderModel(defaults: defaults)
        model.onFree = { onFree }
        return model
    }

    func testACardWhenThePanelOpensGoneWhenItClosesAndOneADay() {
        let reminders = model()
        stoppedLastMonth(reminders, before: t0)
        XCTAssertNil(reminders.card, "nothing until the panel opens")

        reminders.islandOpened(now: t0.addingTimeInterval(60))
        XCTAssertEqual(reminders.card, recap)
        reminders.cardAppeared(now: t0.addingTimeInterval(60))
        reminders.islandClosed()
        XCTAssertNil(reminders.card)
        reminders.islandOpened(now: t0.addingTimeInterval(90))
        reminders.notNow(now: t0.addingTimeInterval(100))

        reminders.uses = { [.callNotes] }
        reminders.islandOpened(now: t0.addingTimeInterval(180))
        XCTAssertNil(reminders.card, "one a day, across every kind")
    }

    // MARK: - Until it is answered

    /// Closing the notch is not an answer: the card is back at every open,
    /// across a relaunch and on later days, until "Not now".
    func testTheCardStaysUntilNotNow() {
        let reminders = model()
        stoppedLastMonth(reminders, before: t0)
        reminders.islandOpened(now: t0.addingTimeInterval(60))
        reminders.cardAppeared(now: t0.addingTimeInterval(60))
        reminders.islandClosed()

        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertEqual(reminders.card, recap, "back at the next open")
        reminders.cardAppeared(now: t0.addingTimeInterval(120))
        reminders.islandClosed()

        let relaunched = model()
        relaunched.islandOpened(now: t0.addingTimeInterval(3 * 86_400))
        XCTAssertEqual(relaunched.card, recap, "and after a relaunch, days later")
        relaunched.cardAppeared(now: t0.addingTimeInterval(3 * 86_400))
        relaunched.notNow(now: t0.addingTimeInterval(3 * 86_400 + 10))
        relaunched.islandClosed()

        relaunched.islandOpened(now: t0.addingTimeInterval(3 * 86_400 + 60))
        XCTAssertNil(relaunched.card, "answered")
    }

    func testSeePlusAnswersIt() {
        let reminders = model()
        stoppedLastMonth(reminders, before: t0)
        reminders.islandOpened(now: t0.addingTimeInterval(60))
        reminders.cardAppeared(now: t0.addingTimeInterval(60))
        reminders.seePro()
        reminders.islandClosed()

        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertNil(reminders.card)
        let relaunched = model()
        relaunched.islandOpened(now: t0.addingTimeInterval(2 * 86_400))
        XCTAssertNil(relaunched.card)
    }

    /// It steps aside for a call or something filling the panel, and is
    /// back once that is over.
    func testABackCardStillStepsAside() {
        let reminders = model()
        var callOn = false, taken = false
        reminders.callOn = { callOn }
        reminders.panelTaken = { taken }
        stoppedLastMonth(reminders, before: t0)
        reminders.islandOpened(now: t0.addingTimeInterval(60))
        reminders.cardAppeared(now: t0.addingTimeInterval(60))
        reminders.islandClosed()

        callOn = true
        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertNil(reminders.card)
        reminders.islandClosed()
        callOn = false; taken = true
        reminders.islandOpened(now: t0.addingTimeInterval(180))
        XCTAssertNil(reminders.card)
        reminders.islandClosed()
        taken = false
        reminders.islandOpened(now: t0.addingTimeInterval(240))
        XCTAssertEqual(reminders.card, recap)
    }

    /// The usage counts hear of a card once, not at every open it is back at.
    func testABackCardIsCountedOnce() {
        let reminders = model()
        var shown: [UpgradeReminder.Kind] = []
        reminders.onShown = { shown.append($0) }
        stoppedLastMonth(reminders, before: t0)
        for minute in 1...3 {
            reminders.islandOpened(now: t0.addingTimeInterval(Double(minute) * 60))
            reminders.cardAppeared(now: t0.addingTimeInterval(Double(minute) * 60))
            reminders.islandClosed()
        }
        XCTAssertEqual(shown, [.recap])
    }

    /// Moving to Plus or Pro drops it, so it is not waiting on a later
    /// return to Free.
    func testAPaidPlanDropsIt() {
        var onFree = true
        let reminders = UpgradeReminderModel(defaults: defaults)
        reminders.onFree = { onFree }
        stoppedLastMonth(reminders, before: t0)
        reminders.islandOpened(now: t0.addingTimeInterval(60))
        reminders.cardAppeared(now: t0.addingTimeInterval(60))
        reminders.islandClosed()

        onFree = false
        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertNil(reminders.card)
        reminders.islandClosed()
        onFree = true
        reminders.islandOpened(now: t0.addingTimeInterval(5 * 86_400))
        XCTAssertNil(reminders.card)
    }

    func testWhatHappenedIsKeptForTheNextLaunch() {
        stoppedLastMonth(model(), before: t0)
        let relaunched = model()
        relaunched.islandOpened(now: t0.addingTimeInterval(60))
        XCTAssertEqual(relaunched.card, recap)
    }

    func testAnotherCardUpIsTheDaysOne() {
        let reminders = model()
        var otherUp = true
        reminders.otherCardUp = { otherUp }
        stoppedLastMonth(reminders, before: t0)

        reminders.islandOpened(now: t0.addingTimeInterval(60))
        XCTAssertNil(reminders.card)
        otherUp = false
        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertNil(reminders.card, "\"You're on Free now\" was today's")
    }

    func testNotNowQuietsThatKindAcrossLaunches() {
        let reminders = model()
        stoppedLastMonth(reminders, before: t0)
        reminders.islandOpened(now: t0.addingTimeInterval(60))
        XCTAssertEqual(reminders.card?.kind, .recap)
        reminders.notNow(now: t0.addingTimeInterval(90))
        XCTAssertNil(reminders.card)

        let week = t0.addingTimeInterval(8 * 86_400)
        let relaunched = model()
        relaunched.islandOpened(now: week.addingTimeInterval(60))
        XCTAssertNil(relaunched.card, "quiet for \(UpgradeReminders.notNowDays) days")
    }

    func testNeverDuringACallOrWhileAnAgentAsks() {
        let reminders = model()
        var callOn = true, asking = false
        reminders.callOn = { callOn }
        reminders.agentAsking = { asking }
        stoppedLastMonth(reminders, before: t0)

        reminders.islandOpened(now: t0.addingTimeInterval(60))
        XCTAssertNil(reminders.card)
        callOn = false; asking = true
        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertNil(reminders.card)
        asking = false
        reminders.islandOpened(now: t0.addingTimeInterval(180))
        XCTAssertEqual(reminders.card, recap, "a skipped open is not the day's one")
    }

    func testNothingOnAPaidPlan() {
        let reminders = model(onFree: false)
        stoppedLastMonth(reminders, before: t0)
        reminders.islandOpened(now: t0.addingTimeInterval(60))
        XCTAssertNil(reminders.card)
    }

    func testSeePlusOpensPlansAndTakesTheCardAway() {
        let reminders = model()
        var opened = 0
        reminders.onSeePro = { opened += 1 }
        stoppedLastMonth(reminders, before: t0)
        reminders.islandOpened(now: t0.addingTimeInterval(60))
        reminders.seePro()
        XCTAssertNil(reminders.card)
        XCTAssertEqual(opened, 1)
    }

    func testThePanelOpeningAndClosingDrivesIt() {
        let moments = Moments()
        let reminders = model()
        reminders.listenToTheIsland(moments)
        stoppedLastMonth(reminders, before: Date())

        moments.announce(.islandOpened, now: Date())
        XCTAssertEqual(reminders.card?.kind, .recap)
        moments.announce(.islandClosed, now: Date())
        XCTAssertNil(reminders.card)
    }

    func testThePreviewKeepsNothingAndIgnoresThePanel() {
        let reminders = UpgradeReminderModel(previewing: recap)
        reminders.islandClosed()
        XCTAssertEqual(reminders.card, recap)
    }

    // MARK: - Only what is seen counts

    /// "What's new", setup or a one-time question fills the panel: no card
    /// behind it, and the day's one is still there for the next open.
    func testNoCardWhileSomethingElseFillsThePanel() {
        let reminders = model()
        var taken = true
        reminders.panelTaken = { taken }
        stoppedLastMonth(reminders, before: t0)

        reminders.islandOpened(now: t0.addingTimeInterval(60))
        XCTAssertNil(reminders.card)
        reminders.islandClosed()
        taken = false
        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertEqual(reminders.card, recap, "the filled open was not the day's one")
    }

    /// Dictation or a spoken answer opens the panel with the widgets hidden:
    /// the card picked then was never drawn, so it is still due.
    func testACardNeverDrawnIsNotUsedUp() {
        let reminders = model()
        var shown: [UpgradeReminder.Kind] = []
        reminders.onShown = { shown.append($0) }
        stoppedLastMonth(reminders, before: t0)

        reminders.islandOpened(now: t0.addingTimeInterval(60))
        reminders.islandClosed()
        XCTAssertEqual(shown, [])
        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertEqual(reminders.card, recap)
    }

    /// The card's view can appear more than once in one open (a tab switch
    /// rebuilds it): it counts once.
    func testDrawnTwiceCountsOnce() {
        let reminders = model()
        var shown: [UpgradeReminder.Kind] = []
        reminders.onShown = { shown.append($0) }
        stoppedLastMonth(reminders, before: t0)

        reminders.islandOpened(now: t0.addingTimeInterval(60))
        reminders.cardAppeared(now: t0.addingTimeInterval(60))
        reminders.cardAppeared(now: t0.addingTimeInterval(70))
        XCTAssertEqual(shown, [.recap])
    }

    func testThePreviewsCardCountsNothing() {
        let reminders = UpgradeReminderModel(previewing: recap)
        var counted = 0
        reminders.onShown = { _ in counted += 1 }
        reminders.cardAppeared()
        XCTAssertEqual(counted, 0)
    }

    /// The first open on Free starts the week even when something else
    /// fills the panel that time.
    func testAFilledFirstOpenStillStartsTheWeek() {
        let reminders = model()
        reminders.uses = { [.callNotes] }
        reminders.panelTaken = { true }
        reminders.islandOpened(now: t0)
        reminders.islandClosed()

        let relaunched = model()
        relaunched.uses = { [.callNotes] }
        relaunched.islandOpened(now: t0.addingTimeInterval(7 * 86_400 + 3_600))
        XCTAssertEqual(relaunched.card, .firstWeek(uses: [.callNotes]))
    }

    // MARK: - A week in

    /// The first open on Free starts the week, and the card a week later
    /// says what Plus adds to what this Mac uses then.
    func testTheWeeksCardAWeekAfterTheFirstOpen() {
        let reminders = model()
        reminders.uses = { [.callNotes] }
        reminders.islandOpened(now: t0)
        XCTAssertNil(reminders.card)
        reminders.islandClosed()

        let relaunched = model()
        relaunched.uses = { [.callNotes] }
        relaunched.islandOpened(now: t0.addingTimeInterval(6 * 86_400))
        XCTAssertNil(relaunched.card, "not yet a week")
        relaunched.islandOpened(now: t0.addingTimeInterval(7 * 86_400 + 3_600))
        XCTAssertEqual(relaunched.card, .firstWeek(uses: [.callNotes]))
    }

    /// Opening on Plus or Pro starts no week: the card is for Free.
    func testOpeningOnAPaidPlanStartsNoWeek() {
        let paid = model(onFree: false)
        paid.uses = { [.callNotes] }
        paid.islandOpened(now: t0)

        let free = model()
        free.uses = { [.callNotes] }
        free.islandOpened(now: t0.addingTimeInterval(7 * 86_400))
        XCTAssertNil(free.card, "the week starts at this first open on Free")
    }

    /// Nothing went wrong in a week without a limit: no sweat on the cloud.
    func testOnlyALimitWorriesTheCloud() {
        XCTAssertEqual(UpgradeReminderCard.face(for: .firstWeek(uses: [.callNotes])), .neutral)
        XCTAssertEqual(UpgradeReminderCard.face(for: recap), .stressed)
    }

    // MARK: - Usage counts

    func testShownAndNotNowAreCountedWithTheirKind() {
        let reminders = model()
        var shown: [UpgradeReminder.Kind] = []
        var notNow: [UpgradeReminder.Kind] = []
        reminders.onShown = { shown.append($0) }
        reminders.onNotNow = { notNow.append($0) }
        stoppedLastMonth(reminders, before: t0)

        reminders.islandOpened(now: t0.addingTimeInterval(60))
        reminders.cardAppeared(now: t0.addingTimeInterval(60))
        reminders.notNow(now: t0.addingTimeInterval(90))
        XCTAssertEqual(shown, [.recap])
        XCTAssertEqual(notNow, [.recap])

        reminders.islandOpened(now: t0.addingTimeInterval(120))
        XCTAssertEqual(shown, [.recap], "nothing shown, nothing counted")
    }

    func testThePreviewCountsNothing() {
        let reminders = UpgradeReminderModel(previewing: recap)
        var counted = 0
        reminders.onNotNow = { _ in counted += 1 }
        reminders.notNow()
        XCTAssertEqual(counted, 0)
    }
}
