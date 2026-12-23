import XCTest
@testable import AirlockCore

/// Pausing clipboard history for a while, and forgetting old copies
/// (release F, row F3). Pure rules, and the pictures folder in a scratch
/// directory: nothing here reads or writes the real history.
final class ClipboardPauseTests: XCTestCase {
    private static let madrid: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()

    private func madrid(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private let english = Locale(identifier: "en_GB")

    // MARK: - When it ends

    func testFifteenMinutesAndAnHourEndThatLongAfterTheyStart() {
        let now = madrid("2026-12-21T14:15:00+01:00")
        XCTAssertEqual(ClipboardPause.start(.fifteenMinutes, now: now, calendar: Self.madrid).until,
                       madrid("2026-12-21T14:30:00+01:00"))
        XCTAssertEqual(ClipboardPause.start(.oneHour, now: now, calendar: Self.madrid).until,
                       madrid("2026-12-21T15:15:00+01:00"))
    }

    /// "Until tomorrow" is the rest of today: it ends when tomorrow starts.
    func testUntilTomorrowEndsWhenTomorrowStarts() {
        let afternoon = madrid("2026-12-21T14:15:00+01:00")
        XCTAssertEqual(ClipboardPause.start(.untilTomorrow, now: afternoon, calendar: Self.madrid).until,
                       madrid("2026-12-22T00:00:00+01:00"))
        // Just after midnight it is already tomorrow's today.
        let lateNight = madrid("2026-12-22T00:10:00+01:00")
        XCTAssertEqual(ClipboardPause.start(.untilTomorrow, now: lateNight, calendar: Self.madrid).until,
                       madrid("2026-12-23T00:00:00+01:00"))
    }

    /// The night the clocks go forward is 23 hours long; tomorrow still
    /// starts at midnight.
    func testUntilTomorrowAcrossTheSpringChange() {
        let evening = madrid("2027-03-27T22:00:00+01:00")
        XCTAssertEqual(ClipboardPause.start(.untilTomorrow, now: evening, calendar: Self.madrid).until,
                       madrid("2027-03-28T00:00:00+01:00"))
    }

    func testUntilResumedHasNoEnd() {
        let now = madrid("2026-12-21T14:15:00+01:00")
        let pause = ClipboardPause.start(.untilResumed, now: now, calendar: Self.madrid)
        XCTAssertNil(pause.until)
        XCTAssertFalse(pause.hasEnded(at: now.addingTimeInterval(400 * 86_400)))
    }

    func testAPauseEndsAtItsTimeAndNotBefore() {
        let now = madrid("2026-12-21T14:15:00+01:00")
        let pause = ClipboardPause.start(.fifteenMinutes, now: now, calendar: Self.madrid)
        XCTAssertFalse(pause.hasEnded(at: now))
        XCTAssertFalse(pause.hasEnded(at: now.addingTimeInterval(14 * 60 + 59)))
        XCTAssertTrue(pause.hasEnded(at: now.addingTimeInterval(15 * 60)))
    }

    /// A clock set back must not make fifteen minutes last for ever.
    func testAClockSetBackEndsATimedPause() {
        let now = madrid("2026-12-21T14:15:00+01:00")
        let pause = ClipboardPause.start(.oneHour, now: now, calendar: Self.madrid)
        XCTAssertTrue(pause.hasEnded(at: now.addingTimeInterval(-3_600)))
    }

    // MARK: - Across a restart

    func testAPauseSurvivesARestartUntilItsEnd() throws {
        let now = madrid("2026-12-21T14:15:00+01:00")
        let pause = ClipboardPause.start(.oneHour, now: now, calendar: Self.madrid)
        let saved = try JSONEncoder().encode(pause)
        let read = try JSONDecoder().decode(ClipboardPause.self, from: saved)

        XCTAssertEqual(ClipboardPause.resume(read, now: now.addingTimeInterval(20 * 60)), pause,
                       "relaunched within the hour: still paused")
        XCTAssertNil(ClipboardPause.resume(read, now: now.addingTimeInterval(61 * 60)),
                     "relaunched after it ended: history is on again")
    }

    func testUntilTomorrowAndUntilResumedSurviveARestart() throws {
        let now = madrid("2026-12-21T23:00:00+01:00")
        let tomorrow = try JSONDecoder().decode(
            ClipboardPause.self,
            from: JSONEncoder().encode(ClipboardPause.start(.untilTomorrow, now: now, calendar: Self.madrid)))
        XCTAssertNotNil(ClipboardPause.resume(tomorrow, now: madrid("2026-12-21T23:59:00+01:00")))
        XCTAssertNil(ClipboardPause.resume(tomorrow, now: madrid("2026-12-22T00:00:00+01:00")))

        let resumed = try JSONDecoder().decode(
            ClipboardPause.self,
            from: JSONEncoder().encode(ClipboardPause.start(.untilResumed, now: now, calendar: Self.madrid)))
        XCTAssertNotNil(ClipboardPause.resume(resumed, now: now.addingTimeInterval(30 * 86_400)))
    }

    func testNothingSavedMeansNotPaused() {
        XCTAssertNil(ClipboardPause.resume(nil, now: Date()))
    }

    // MARK: - What it says

    func testTheSentenceNamesTheEnd() {
        let now = madrid("2026-12-21T14:15:00+01:00")
        let quarter = ClipboardPause.start(.fifteenMinutes, now: now, calendar: Self.madrid)
        XCTAssertEqual(quarter.sentence(now: now, calendar: Self.madrid, locale: english), "Paused until 14:30")
        let tomorrow = ClipboardPause.start(.untilTomorrow, now: now, calendar: Self.madrid)
        XCTAssertEqual(tomorrow.sentence(now: now, calendar: Self.madrid, locale: english), "Paused until tomorrow")
        let open = ClipboardPause.start(.untilResumed, now: now, calendar: Self.madrid)
        XCTAssertEqual(open.sentence(now: now, calendar: Self.madrid, locale: english), "Paused")
    }

    /// An hour from 23:30 ends at 00:30: a time, not "tomorrow".
    func testAnHourPastMidnightIsATime() {
        let now = madrid("2026-12-21T23:30:00+01:00")
        let pause = ClipboardPause.start(.oneHour, now: now, calendar: Self.madrid)
        let sentence = pause.sentence(now: now, calendar: Self.madrid, locale: english)
        XCTAssertTrue(sentence.hasPrefix("Paused until ") && sentence.hasSuffix("0:30"), sentence)
    }

    func testEveryLengthHasAName() {
        XCTAssertEqual(ClipboardPause.Length.allCases,
                       [.fifteenMinutes, .oneHour, .untilTomorrow, .untilResumed])
        for length in ClipboardPause.Length.allCases {
            XCTAssertFalse(length.title.isEmpty, "\(length)")
        }
    }

    // MARK: - Settings files

    /// A pause is about this Mac at this moment: it never travels to another
    /// Mac in a settings file. How long copies are kept is a setting, and does.
    func testThePauseStaysOnThisMacAndForgettingTravels() {
        XCTAssertEqual(AirlockPreferences.role(of: ClipboardPause.key), .thisMac)
        XCTAssertFalse(AirlockPreferences.isCarried(ClipboardPause.key))
        XCTAssertEqual(AirlockPreferences.role(of: ClipboardForgetting.key), .setting)
    }
}

final class ClipboardForgettingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private var directory: URL!
    private var store: ClipboardStore!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("clipboard-forget-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = ClipboardStore(fileURL: directory.appendingPathComponent("clipboard.json"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func text(_ value: String, daysAgo: Double, pinned: Bool = false,
                      formats: String? = nil) -> ClipboardItem {
        ClipboardItem(payload: .text(value), fingerprint: "t:\(value)",
                      copiedAt: now.addingTimeInterval(-daysAgo * 86_400), pinned: pinned,
                      formatsFile: formats)
    }

    private func picture(_ file: String, daysAgo: Double, pinned: Bool = false) -> ClipboardItem {
        ClipboardItem(payload: .image(file: file, width: 4, height: 4), fingerprint: "i:\(file)",
                      copiedAt: now.addingTimeInterval(-daysAgo * 86_400), pinned: pinned)
    }

    // MARK: - The choice

    /// Nobody loses history by updating: the setting starts at Never.
    func testNeverIsTheDefaultAndForgetsNothing() {
        XCTAssertEqual(ClipboardForgetting.default, .never)
        XCTAssertEqual(ClipboardForgetting(storedDays: nil), .never)
        XCTAssertNil(ClipboardForgetting.never.cutoff(now: now))
    }

    func testTheChoicesAreNeverOneSevenAndThirtyDays() {
        XCTAssertEqual(ClipboardForgetting.allCases, [.never, .afterOneDay, .afterSevenDays, .afterThirtyDays])
        XCTAssertEqual(ClipboardForgetting(storedDays: 7), .afterSevenDays)
        XCTAssertEqual(ClipboardForgetting.afterOneDay.cutoff(now: now), now.addingTimeInterval(-86_400))
        XCTAssertEqual(ClipboardForgetting.afterThirtyDays.cutoff(now: now), now.addingTimeInterval(-30 * 86_400))
        for choice in ClipboardForgetting.allCases {
            XCTAssertFalse(choice.title.isEmpty, "\(choice)")
        }
    }

    /// A number no version offered (a hand-edited preference) forgets
    /// nothing rather than guessing.
    func testAnUnknownStoredNumberForgetsNothing() {
        XCTAssertEqual(ClipboardForgetting(storedDays: 3), .never)
        XCTAssertEqual(ClipboardForgetting(storedDays: -1), .never)
    }

    func testItIsCheckedAboutHourly() {
        XCTAssertEqual(ClipboardForgetting.checkEvery, 3_600)
    }

    // MARK: - The rule

    func testOlderCopiesGoAndNewerOnesStay() {
        var history = ClipboardHistory(items: [
            text("today", daysAgo: 0.1),
            text("last week", daysAgo: 8),
            text("yesterday-ish", daysAgo: 0.9),
        ])
        let forgotten = history.forget(copiedBefore: ClipboardForgetting.afterOneDay.cutoff(now: now)!)
        XCTAssertEqual(history.items.compactMap(\.text), ["today", "yesterday-ish"])
        XCTAssertEqual(forgotten.count, 1)
    }

    func testPinnedCopiesAreNeverForgotten() {
        var history = ClipboardHistory(items: [
            text("old pin", daysAgo: 400, pinned: true),
            text("old", daysAgo: 400),
        ])
        history.forget(copiedBefore: ClipboardForgetting.afterThirtyDays.cutoff(now: now)!)
        XCTAssertEqual(history.items.compactMap(\.text), ["old pin"])
    }

    /// Copied again, it is new again: the age is from the last copy.
    func testACopyCopiedAgainIsYoungAgain() {
        var history = ClipboardHistory(items: [text("address", daysAgo: 10)])
        history.promote(id: history.items[0].id, at: now)
        history.forget(copiedBefore: ClipboardForgetting.afterSevenDays.cutoff(now: now)!)
        XCTAssertEqual(history.items.compactMap(\.text), ["address"])
    }

    func testNothingOldEnoughChangesNothing() {
        var history = ClipboardHistory(items: [text("fresh", daysAgo: 0.5)])
        let before = history
        let forgotten = history.forget(copiedBefore: ClipboardForgetting.afterOneDay.cutoff(now: now)!)
        XCTAssertEqual(history, before)
        XCTAssertEqual(forgotten.count, 0)
        XCTAssertTrue(forgotten.files.isEmpty)
    }

    // MARK: - Pictures and formatting go with them

    func testAForgottenCopysPictureAndFormattingAreDeleted() throws {
        let oldPicture = try store.writeImage(Data([0x1]))
        let pinnedPicture = try store.writeImage(Data([0x2]))
        let newPicture = try store.writeImage(Data([0x3]))
        let oldFormats = try store.writeFormats(["public.html": Data("<b>old</b>".utf8)])
        var history = ClipboardHistory(items: [
            picture(oldPicture, daysAgo: 9),
            picture(pinnedPicture, daysAgo: 90, pinned: true),
            picture(newPicture, daysAgo: 1),
            text("old bold", daysAgo: 12, formats: oldFormats),
        ])

        let forgotten = history.forget(copiedBefore: ClipboardForgetting.afterSevenDays.cutoff(now: now)!)
        XCTAssertEqual(forgotten.files, [oldPicture, oldFormats])
        XCTAssertEqual(forgotten.count, 2)
        store.deleteFiles(forgotten.files)

        let exists = { FileManager.default.fileExists(atPath: self.store.imageURL(for: $0).path) }
        XCTAssertFalse(exists(oldPicture))
        XCTAssertFalse(exists(oldFormats))
        XCTAssertTrue(exists(pinnedPicture), "a pinned copy keeps its picture")
        XCTAssertTrue(exists(newPicture))
        XCTAssertEqual(Set(history.items.compactMap(\.imageFile)), [pinnedPicture, newPicture])
    }

    /// Saved and loaded again, what was forgotten stays gone.
    func testAForgottenHistoryLoadsWithoutTheOldCopies() throws {
        var history = ClipboardHistory(items: [text("keep", daysAgo: 0), text("go", daysAgo: 40)])
        history.forget(copiedBefore: ClipboardForgetting.afterThirtyDays.cutoff(now: now)!)
        try store.save(history)
        XCTAssertEqual(store.load().items.compactMap(\.text), ["keep"])
    }

    /// Deleting a file that is already gone is not an error.
    func testDeletingMissingFilesIsQuiet() {
        store.deleteFiles(["never-written.png"])
    }
}
