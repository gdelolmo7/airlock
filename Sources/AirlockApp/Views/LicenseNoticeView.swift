import AirlockCore
import SwiftUI

/// The licence, as seen from the island. `LicenseNotice` decides whether this
/// appears; this only draws it.
///
/// Deliberately plain. The island is somewhere you glance at a build or a
/// meeting, and a billing message that competes with that is worse for the
/// product than a missed renewal.

// MARK: - A line above the widgets

struct LicenseNoticeBanner: View {
    let notice: LicenseNotice
    /// Where the pill goes: Settings › Plans, both ways. It used to be a bare
    /// "open Settings", which landed on whichever page was open last while
    /// VoiceOver promised the licence. An overdue subscription is offered no
    /// second checkout there (`PlansPage`): that is how people get billed
    /// twice.
    @Environment(LicenseModel.self) private var license

    var body: some View {
        if notice == .overdue {
            VStack(alignment: .leading, spacing: 6) {
                line
                // The second line is REASSURANCE, not a second ask. A payment
                // we could not confirm is between somebody and their card;
                // holding their agents over it would be using the one thing
                // they depend on as leverage, which is how an app loses a
                // renewal it was going to get anyway.
                Text(reassurance)
                    .font(Theme.chrome(10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        } else {
            line
        }
    }

    @ViewBuilder
    private var line: some View {
        if let text {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                Text(text)
                    .font(Theme.chrome(11, .medium))
                Spacer(minLength: 6)
                Text(button)
                    .font(Theme.chrome(11, .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            }
            .foregroundStyle(Theme.needs)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.needs.opacity(0.10)))
            .contentShape(Rectangle())
            .onTapGesture(perform: act)
            .clickable()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens Plans in Settings")
            .accessibilityAction { act() }
        }
    }

    private var button: String { String(localized: "See plan") }

    /// What stopped and what didn't. Call notes did: a late payment writes
    /// none online (`PlanSnapshot.paymentLate`), so "Nothing has stopped"
    /// was untrue for anyone who takes calls (review PLAN-05).
    private var reassurance: String {
        handIssued
            ? String(localized: "Call notes are paused until you have a new key. Everything else still works. Write to hello@useairlock.app for one.")
            : String(localized: "Call notes are paused until the payment goes through. Approvals, dictation and rules all still work — we just couldn't confirm the payment.")
    }

    /// A key issued by hand has no shop subscription behind it, so there is
    /// no payment to confirm and "renewing" names nothing to renew: a new key
    /// comes from the person who sent the first one.
    private var handIssued: Bool {
        if case .overdue(let key) = license.entitlement { return key.ref == nil }
        return false
    }

    private func act() { license.showPlans(from: "notice") }

    private var icon: String { "clock.badge.exclamationmark" }

    private var text: String? {
        switch notice {
        case .overdue:
            // Says what is true and what is not: only call notes have stopped,
            // and nobody is being accused of anything. "Couldn't check", never
            // "needs renewing": past its check date the Mac only knows it
            // couldn't reach the licence server.
            return handIssued ? String(localized: "Your key has run out") : String(localized: "Airlock couldn't check your subscription")
        case .none:
            return nil
        }
    }
}

// MARK: - Once, on moving to Free

/// "You're on Free now": shown once, above the widgets, when a Mac that was on
/// a paid plan, or an old trial, has moved to Free (`FreeCard.due`).
///
/// **It takes the place of the screen that used to lock the panel, and says
/// the opposite.** Airlock keeps working, nothing anybody made is gone, and the
/// rows say exactly what changes. Those rows come from `PlanLimits`, never from
/// a list written here, so the card cannot promise a change nothing enforces.
///
/// Above the widgets rather than instead of them: the widgets still work, and a
/// card standing in their place would read as the old lock.
struct MovedToFreeCard: View {
    let card: FreeCard
    /// Opens Settings › Plans. It never charges anyone by itself.
    var onSeePro: () -> Void
    /// Marks the card seen, so it never comes back for this move.
    var onGotIt: () -> Void
    var now: Date = Date()

    /// Calm, in the blue it wears while working for you. Not `.stressed`: that
    /// face is for a limit being reached, and moving to Free is not one.
    static let face: BloubExpression = .neutral
    static let tint: BloubTint = .working
    static let cloudWidth: CGFloat = 52

    private var accent: Color { Self.tint.color }

    var body: some View {
        VStack(spacing: 0) {
            BloubView(expression: Self.face, motion: .breathing, tint: accent)
                .frame(width: Self.cloudWidth)
                .padding(.bottom, 10)
                .accessibilityHidden(true)
            Text(FreeCard.title)
                .font(Theme.chrome(15, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 5)
                .accessibilityAddTraits(.isHeader)
            Text(card.message(now: now))
                .font(Theme.chrome(11.5))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
                .padding(.bottom, card.changes.isEmpty ? 14 : 10)
            if !card.changes.isEmpty {
                VStack(spacing: 6) {
                    ForEach(card.changes, id: \.self) { change in
                        row(change)
                    }
                }
                .padding(.bottom, 14)
            }
            // Side by side wherever they fit; stacked only at the largest
            // text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { seeProButton; gotItButton }
                VStack(spacing: 6) { seeProButton; gotItButton }
            }
            .padding(.bottom, 8)
            Text(FreeCard.prices)
                .font(Theme.chrome(10.5))
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .contain)
    }

    private func row(_ change: PlanLimits.Difference) -> some View {
        HStack(spacing: 10) {
            Image(systemName: change.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(accent.opacity(0.14)))
                .accessibilityHidden(true)
            Text(change.sentence)
                .font(Theme.chrome(12))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        )
    }

    /// Quieter than "Got it": the card is news, not a sales page.
    private var seeProButton: some View {
        Button(action: onSeePro) {
            Text("See Pro")
                .font(Theme.chrome(12, .semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(accent.opacity(0.35), lineWidth: 1))
                )
                // Inside the label: `.plain` hit-tests the label's content,
                // and a background does not extend it.
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .clickable()
        .fixedSize()
        .notchHint(FreeCard.prices)
        .accessibilityHint("Opens Plans in Settings")
    }

    private var gotItButton: some View {
        Button(action: onGotIt) {
            Text("Got it")
                .font(Theme.chrome(12, .semibold))
                .foregroundStyle(Color.black)
                .padding(.horizontal, 16)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.92)))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .clickable()
        .fixedSize()
        .accessibilityHint("Closes this card. It won't come back.")
    }
}
