import XCTest
@testable import AirlockApp

/// The week across the top of the Dashboard is part of the calendar drawn as a
/// block of its own, so it has to come and go with the calendar.
@MainActor
final class WeekStripWidgetTests: XCTestCase {
    func testItRunsAcrossTheDashboard() {
        let week = WeekStripWidget(calendar: CalendarWidgetModel(previewing: .fullAccess))
        XCTAssertEqual(week.tab, .dashboard)
        XCTAssertEqual(week.column, .full)
        XCTAssertFalse(week.isToggleable, "the calendar's switch is the only one")
    }

    /// Days nobody can pick anything from are not drawn over the card that
    /// asks for access.
    func testItWaitsForCalendarAccess() {
        XCTAssertNotNil(WeekStripWidget(calendar: CalendarWidgetModel(previewing: .fullAccess)).panelSection())
        XCTAssertNil(WeekStripWidget(calendar: CalendarWidgetModel(previewing: .notDetermined)).panelSection())
        XCTAssertNil(WeekStripWidget(calendar: CalendarWidgetModel(previewing: .denied)).panelSection())
    }

    func testItFollowsTheCalendarSwitch() {
        let calendar = CalendarWidgetModel(previewing: .fullAccess)
        let was = UserDefaults.standard.object(forKey: "widget.calendar.enabled")
        defer { UserDefaults.standard.set(was, forKey: "widget.calendar.enabled") }
        calendar.isEnabled = false
        let week = WeekStripWidget(calendar: calendar)
        XCTAssertFalse(week.isEnabled)
        XCTAssertNil(week.panelSection())
    }
}
