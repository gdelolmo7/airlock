import SwiftUI
import AirlockCore

/// Claude's limits at the top of the Agents tab: one row per account, each
/// limit a bar with a mark where even spending would be.
///
/// The one-line readout this replaces (`UsageLineView`, still drawn when only
/// the status line has figures) had room for two numbers and none for what
/// they meant. The mark is the meaning: past it, the limit is being spent
/// faster than it refills, and the row says about when it runs out.
///
/// Internal rather than private only so the state gallery can draw it.
struct UsageBarsView: View {
    let accounts: [AccountUsage]
    /// Every account on one line, names, bars and figures only: what is left
    /// of the bars while an agent waits for an answer under them.
    var isThin = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if isThin {
                HStack(spacing: 22) { rows(now: context.date) }
                    .padding(.horizontal, 12)
            } else {
                VStack(alignment: .leading, spacing: 9) { rows(now: context.date) }
                    .padding(12)
                    .inboxCard()
            }
        }
    }

    private func rows(now: Date) -> some View {
        ForEach(accounts) { account in
            switch UsageReadout.freshness(capturedAt: account.snapshot.capturedAt, now: now) {
            case .none: EmptyView()
            case .current: row(account, now: now, age: nil)
            case .old(let age): row(account, now: now, age: age)
            }
        }
    }

    private func row(_ account: AccountUsage, now: Date, age: String?) -> some View {
        Group {
            if isThin {
                thinRow(account, now: now, stale: age != nil)
            } else {
                fullRow(account, now: now, age: age)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([account.name, account.email].compactMap { $0 }.joined(separator: ", ")
                            + ". " + UsageLineView.spoken(account.snapshot, now: now, age: age))
    }

    private func thinRow(_ account: AccountUsage, now: Date, stale: Bool) -> some View {
        HStack(spacing: 10) {
            Text(account.name)
                .font(Theme.chrome(10.5, .semibold))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            if let window = account.snapshot.fiveHour {
                thinLimit("5h", window, length: UsagePace.fiveHours, now: now, stale: stale)
            }
            if let window = account.snapshot.sevenDay {
                thinLimit("7d", window, length: UsagePace.week, now: now, stale: stale)
            }
        }
    }

    private func thinLimit(_ label: String, _ window: RateLimitWindow, length: TimeInterval,
                           now: Date, stale: Bool) -> some View {
        let figure = Figure(window, length: length, now: now, stale: stale)
        return HStack(spacing: 5) {
            Text(label)
                .font(Theme.chrome(10))
                .foregroundStyle(Theme.textTertiary)
            PaceBar(used: figure.used, expected: figure.pace?.expected, tint: figure.tint)
            Text(figure.text)
                .font(Theme.chrome(10.5, .bold))
                .foregroundStyle(figure.tint)
                .monospacedDigit()
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }

    private func fullRow(_ account: AccountUsage, now: Date, age: String?) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(account.name)
                    .font(Theme.chrome(11.5, .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                // Old figures say so where the address was: the age matters
                // more. The address, not the plan: two people on one team
                // share the team's name, and the plan is in it already.
                if let line = age ?? account.email ?? account.plan {
                    Text(line)
                        .font(Theme.chrome(9.5))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(width: 104, alignment: .leading)
            .notchHint(account.email.map { Text(verbatim: $0) })

            if let window = account.snapshot.fiveHour {
                limit(String(localized: "5 hours"), window, length: UsagePace.fiveHours, now: now, stale: age != nil)
            }
            if let window = account.snapshot.sevenDay {
                limit(String(localized: "Week"), window, length: UsagePace.week, now: now, stale: age != nil)
            }
        }
    }

    private func limit(_ label: String, _ window: RateLimitWindow, length: TimeInterval,
                       now: Date, stale: Bool) -> some View {
        let figure = Figure(window, length: length, now: now, stale: stale)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(label)
                    .font(Theme.chrome(10))
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: 4)
                Text(figure.text)
                    .font(Theme.chrome(11.5, .bold))
                    .foregroundStyle(figure.tint)
                    .monospacedDigit()
            }
            PaceBar(used: figure.used, expected: figure.pace?.expected, tint: figure.tint)
            Text(Self.note(window, pace: figure.pace, rolled: figure.rolled))
                .font(Theme.chrome(9.5))
                .foregroundStyle(figure.pace?.runsOutAt != nil && !stale ? Theme.needs : Theme.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One limit as both sizes draw it.
    private struct Figure {
        let rolled: Bool
        let pace: UsagePace.Reading?
        let used: Double
        let text: String
        let tint: Color

        init(_ window: RateLimitWindow, length: TimeInterval, now: Date, stale: Bool) {
            rolled = window.hasRolled(at: now)
            pace = UsagePace.reading(window, length: length, now: now)
            used = rolled ? 0 : window.usedPercentage
            // A rolled window shows a dash: its number describes a period
            // that has ended (see `RateLimitWindow.hasRolled`).
            text = rolled ? "—" : "\(Int(window.usedPercentage.rounded()))%"
            // `UsageLineView`'s colours, and amber as well once it will run out.
            let colour = UsageLineView.colour(window.usedPercentage)
            if stale || rolled {
                tint = Theme.textTertiary
            } else if pace?.runsOutAt != nil, colour == Theme.textPrimary {
                tint = Theme.needs
            } else {
                tint = colour
            }
        }
    }

    /// "runs out about 15:50" when that comes before the reset, else when the
    /// limit resets: the time when it is within a day, the day otherwise.
    private static func note(_ window: RateLimitWindow, pace: UsagePace.Reading?, rolled: Bool) -> String {
        if rolled { return String(localized: "has reset") }
        if let out = pace?.runsOutAt {
            return String(localized: "runs out about \(out.formatted(date: .omitted, time: .shortened))")
        }
        guard let resets = window.resetsAt else { return " " }
        if resets.timeIntervalSinceNow < 24 * 3600 {
            return String(localized: "resets \(resets.formatted(date: .omitted, time: .shortened))")
        }
        return String(localized: "resets on \(resets.formatted(.dateTime.weekday(.wide)))")
    }
}

/// A thin bar, filled to `used`, with a tick at `expected`.
private struct PaceBar: View {
    let used: Double
    let expected: Double?
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                    .frame(height: 4)
                Capsule().fill(tint)
                    .frame(width: used / 100 * width, height: 4)
                if let expected {
                    RoundedRectangle(cornerRadius: 0.75)
                        .fill(Theme.textSecondary)
                        .frame(width: 1.5, height: 10)
                        .offset(x: expected / 100 * width - 0.75)
                }
            }
        }
        // The tick's height, which is taller than the bar it stands on.
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}
