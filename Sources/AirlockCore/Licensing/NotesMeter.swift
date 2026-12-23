import Foundation

/// How much of this month's online notes a subscriber has used, as the
/// licence server last said it.
///
/// Pro's online notes are a flat allowance a calendar month in UTC (the
/// server's `PRO_MONTHLY_MICRO_USD`, sold as "about 40 hours of calls a
/// month"), and every notes answer carries `usedFraction`, how much of the
/// month's room is used. The Mac keeps the last one with the month it was
/// for (`CloudNotesService`), and Settings › Plans shows it
/// (`PlansPage.allowance`). A reading from another month says nothing about
/// this one: the allowance started again, and nothing is known of it yet.
public struct NotesMeter: Equatable, Sendable {
    /// 0 to 1.
    public let fraction: Double
    /// The server's month, UTC: "2026-12".
    public let month: String

    public init(fraction: Double, month: String) {
        self.fraction = fraction.isFinite ? min(1, max(0, fraction)) : 0
        self.month = month
    }

    /// A reading taken at `date`.
    public init(fraction: Double, at date: Date) {
        self.init(fraction: fraction, month: Self.month(of: date))
    }

    /// The calendar month `date` falls in, UTC, as the server writes it.
    public static func month(of date: Date) -> String {
        let parts = Self.utc.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// The fraction used, when the reading is for `now`'s month.
    public func used(now: Date) -> Double? {
        month == Self.month(of: now) ? fraction : nil
    }

    /// When a new month's allowance starts: the first instant of the next
    /// calendar month, UTC.
    public static func backOn(now: Date) -> Date {
        utc.dateInterval(of: .month, for: now)?.end ?? now.addingTimeInterval(30 * 86_400)
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
}
