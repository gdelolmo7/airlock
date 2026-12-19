import XCTest
@testable import AirlockCore

private let epoch = Date(timeIntervalSince1970: 1_785_160_000)

private func text(_ value: String, at offset: TimeInterval = 0, pinned: Bool = false) -> ClipboardItem {
    ClipboardItem(payload: .text(value), fingerprint: "t:\(value)",
                  copiedAt: epoch.addingTimeInterval(offset), pinned: pinned)
}

/// No plan limits the clipboard (the owner's call, 2026-12-18): the only
/// limit is the person's own "Keep" setting. Free used to show the last 100
/// and put the rest out of sight for 30 days, so a history saved by that
/// version may still carry copies out of sight, and they come back.
final class ClipboardWithoutPlanLimitTests: XCTestCase {
    private let day: TimeInterval = 86_400

    private func copies(_ range: Range<Int>) -> [ClipboardItem] {
        range.map { text("copy \($0)", at: TimeInterval($0)) }
    }

    /// A history as the version with Free's limit saved it: written out by
    /// hand, key by key, so it stays what that version wrote whatever
    /// `ClipboardHistory` encodes today.
    private func saved(shown: [ClipboardItem], outOfSight: [ClipboardItem], until: Date?) throws -> ClipboardHistory {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        func json(_ items: [ClipboardItem]) throws -> String {
            String(decoding: try encoder.encode(items), as: UTF8.self)
        }
        let untilField = until.map { #","outOfSightUntil":\#($0.timeIntervalSince1970 * 1000)"# } ?? ""
        let old = #"{"items":\#(try json(shown)),"outOfSight":\#(try json(outOfSight)),"planShowed":100\#(untilField)}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(ClipboardHistory.self, from: Data(old.utf8))
    }

    func testOnlyThePersonsSettingLimitsTheHistory() {
        var history = ClipboardHistory()
        for item in copies(0..<300) { history.insert(item, capacity: 500) }
        history.fit(capacity: 500, now: epoch)
        XCTAssertEqual(history.items.count, 300, "past the 100 Free used to show")
        history.fit(capacity: 200, now: epoch)
        XCTAssertEqual(history.items.count, 200)
        XCTAssertEqual(history.items.first?.preview, "copy 299")
    }

    func testCopiesAnOlderVersionPutOutOfSightComeBack() throws {
        var history = try saved(shown: copies(50..<150), outOfSight: copies(0..<50),
                                until: epoch.addingTimeInterval(20 * day))
        XCTAssertEqual(history.items.count, 100)
        XCTAssertEqual(history.outOfSight.count, 50)

        history.fit(capacity: 200, now: epoch)
        XCTAssertEqual(history.items.count, 150)
        XCTAssertEqual(history.items.first?.preview, "copy 149", "newest first, as ever")
        XCTAssertEqual(history.items.last?.preview, "copy 0")
        XCTAssertTrue(history.outOfSight.isEmpty)
        XCTAssertNil(history.outOfSightUntil)
        XCTAssertFalse(history.matching("copy 5").isEmpty, "back in search too")
    }

    /// That version said out-of-sight copies are let go after 30 days.
    /// Bringing them back after that day would break what it promised.
    func testCopiesPastTheDayTheyWereToBeLetGoStayGone() throws {
        var history = try saved(shown: copies(50..<150), outOfSight: copies(0..<50),
                                until: epoch.addingTimeInterval(-day))
        history.fit(capacity: 200, now: epoch)
        XCTAssertEqual(history.items.count, 100)
        XCTAssertTrue(history.outOfSight.isEmpty)
        XCTAssertNil(history.outOfSightUntil)
    }

    func testComingBackNeverGoesPastThePersonsSetting() throws {
        var history = try saved(shown: copies(50..<150), outOfSight: copies(0..<50),
                                until: epoch.addingTimeInterval(20 * day))
        history.fit(capacity: 120, now: epoch)
        XCTAssertEqual(history.items.count, 120)
        XCTAssertEqual(history.items.last?.preview, "copy 30", "the oldest are the ones the setting lets go")
    }

    func testACopyBothShownAndOutOfSightComesBackOnce() throws {
        var history = try saved(shown: copies(0..<3), outOfSight: copies(2..<5),
                                until: epoch.addingTimeInterval(day))
        history.fit(capacity: 200, now: epoch)
        XCTAssertEqual(history.items.map(\.preview).sorted(), ["copy 0", "copy 1", "copy 2", "copy 3", "copy 4"])
    }

    func testPinnedCopiesNeverCountAgainstTheSetting() {
        var history = ClipboardHistory()
        for item in copies(0..<5) { history.insert(item, capacity: 50) }
        let pinned = text("address", at: -100, pinned: true)
        history.insert(pinned, capacity: 50)
        history.fit(capacity: 3, now: epoch)
        XCTAssertEqual(history.items.filter(\.pinned).count, 1)
        XCTAssertEqual(history.items.filter { !$0.pinned }.count, 3)
    }

    /// A history saved before plans has only its rows, and still opens.
    func testAHistorySavedBeforePlansStillOpens() throws {
        let history = try JSONDecoder().decode(ClipboardHistory.self, from: Data(#"{"items":[]}"#.utf8))
        XCTAssertTrue(history.items.isEmpty)
        XCTAssertTrue(history.outOfSight.isEmpty)
    }
}
