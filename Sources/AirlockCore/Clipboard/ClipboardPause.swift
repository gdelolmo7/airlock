import Foundation

/// Clipboard history paused for a while (release F, row F3).
///
/// While a pause runs nothing new is kept: copying still works in every app,
/// the history just doesn't look at it. The model asks this value whether
/// the pause is still on at each look at the pasteboard, and writes it down
/// (`key`) so a restart keeps it until its end. When it ends by itself,
/// history starts again quietly, from the next copy.
public struct ClipboardPause: Codable, Equatable, Sendable {
    /// Where the pause is written down. About this Mac at this moment, so it
    /// never travels in a settings file (`AirlockPreferences`).
    public static let key = "clipboard.pause"

    /// The four choices "Pause" offers.
    public enum Length: String, CaseIterable, Identifiable, Sendable {
        case fifteenMinutes, oneHour, untilTomorrow, untilResumed

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .fifteenMinutes: String(localized: "For 15 minutes")
            case .oneHour: String(localized: "For 1 hour")
            case .untilTomorrow: String(localized: "Until tomorrow")
            case .untilResumed: String(localized: "Until I resume")
            }
        }
    }

    /// When the pause ends by itself; nil until the person resumes.
    public let until: Date?
    /// When it started, so a clock set backwards cannot stretch a timed
    /// pause out for ever.
    public let since: Date

    public init(until: Date?, since: Date) {
        self.until = until
        self.since = since
    }

    /// A pause of `length`, starting `now`. "Until tomorrow" is the rest of
    /// today: it ends when tomorrow starts, at midnight on the Mac's clock.
    public static func start(_ length: Length, now: Date, calendar: Calendar = .current) -> ClipboardPause {
        switch length {
        case .fifteenMinutes:
            return ClipboardPause(until: now.addingTimeInterval(15 * 60), since: now)
        case .oneHour:
            return ClipboardPause(until: now.addingTimeInterval(60 * 60), since: now)
        case .untilTomorrow:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
            return ClipboardPause(until: calendar.startOfDay(for: tomorrow), since: now)
        case .untilResumed:
            return ClipboardPause(until: nil, since: now)
        }
    }

    /// Whether a timed pause is over: its end has come, or the clock now
    /// reads earlier than when it started.
    public func hasEnded(at now: Date) -> Bool {
        guard let until else { return false }
        return now >= until || now < since
    }

    /// The pause the last run wrote down, if it is still on.
    public static func resume(_ saved: ClipboardPause?, now: Date) -> ClipboardPause? {
        guard let saved, !saved.hasEnded(at: now) else { return nil }
        return saved
    }

    /// What the clipboard tab and Settings say: "Paused until 14:30",
    /// "Paused until tomorrow" for a pause that ends as tomorrow starts, or
    /// "Paused". The time is written the way the Mac writes times.
    public func sentence(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let until else { return String(localized: "Paused") }
        if !calendar.isDate(until, inSameDayAs: now), calendar.startOfDay(for: until) == until {
            return String(localized: "Paused until tomorrow")
        }
        let clock = until.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale,
                                                     calendar: calendar, timeZone: calendar.timeZone))
        return String(localized: "Paused until \(clock)")
    }
}
