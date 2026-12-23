import SwiftUI
import AirlockCore

/// The plan rows (L): the Plans page, the notch's plan cards and the
/// updater, drawn from fixed entitlements.
///
/// Every model here is a preview: `LicenseModel(previewing:)` reads and writes
/// nothing, ignores the page's `refresh()` and never asks the server, and
/// `SettingsModel(previewing:)` stands in for the window. `LicenseModel(defaults:)`
/// is never used — its first `refresh()` would read the real trial markers.
@MainActor
enum GalleryLicence {
    static let area = "Plans"

    static var states: [GalleryState] {
        [
            // No trial since 2026-10-15: an old one is Free, told once (L4).
            .notYet("L1", area, "Plans page: a trial from before plans",
                    why: "Retired: there is no trial any more. An old one is on Free and sees L4 once."),
            .notYet("L2", area, "Trial ending (3 days or fewer)",
                    why: "Retired with the trial."),
            .notYet("L3", area, "Last-day card",
                    why: "Retired with the trial."),
            // "You're on Free now", once, above the widgets. It took the place
            // of the screen that locked the panel when a trial ran out.
            GalleryState("L4", area, "You're on Free now: after the trial") {
                freeCard(PlanBefore(plan: .trial, ending: .trial,
                                    endedOn: endedDay))
            },
            GalleryState("L4b", area, "You're on Free now: after Pro") {
                freeCard(PlanBefore(endedLicense: endedLicence(.pro)))
            },
            // A date still ahead: the key stopped checking out on this Mac
            // (moved to another, or refused) rather than running out.
            GalleryState("L4c", area, "You're on Free now: the key no longer works here") {
                freeCard(PlanBefore(plan: PlanSnapshot(plan: .pro, isPaid: true), ending: .subscription,
                                    endedOn: endedDay.addingTimeInterval(200 * 86_400)))
            },
            GalleryState("L4d", area, "You're on Free now: the payment didn't go through") {
                freeCard(PlanBefore(endedLicense: endedLicence(.pro, status: .unpaid)))
            },
            GalleryState("L4e", area, "You're on Free now: the payment was refunded") {
                freeCard(PlanBefore(endedLicense: endedLicence(.pro, status: .refunded)))
            },
            GalleryState("L4f", area, "You're on Free now: the licence moved to another Mac") {
                freeCard(PlanBefore(endedLicense: endedLicence(.pro, status: .moved)))
            },
            GalleryState("L5", area, "Payment overdue") {
                LicenseNoticeBanner(notice: .overdue)
                    .environment(LicenseModel(previewing: .overdue(licence)))
            },
            // Grace is the renewal day gone by and not yet confirmed, so its
            // date is in the past whenever the picture is taken.
            GalleryState("L6", area, "Plans page: grace period", ground: .window, width: paneWidth) {
                plans(.grace(graceLicence))
            },
            GalleryState("L7", area, "Plans page: a key that isn't one", ground: .window, width: paneWidth) {
                plans(.free, rejection: .signature, enteringKey: true)
            },
            .notYet("L8", area, "Update available",
                    why: "Sparkle draws this window itself; the gallery never starts Sparkle."),
            .notYet("L9", area, "\"licence\" vs \"license\"",
                    why: "A spelling rule across the whole UI, not one screen."),
            GalleryOnboarding.permissionsAgain(area),
            .notYet("L11", area, "Every \"See plans\" button in the island",
                    why: "The trial's line is gone; the island's one licence line left is L5's."),
            GalleryState("L12", area, "Plans page: payment overdue", ground: .window, width: paneWidth) {
                plans(.overdue(licence))
            },
            GalleryState("L12a", area, "Plans page: cancelled, ends on a date", ground: .window, width: paneWidth) {
                plans(.licensed(licence(.cancelled)))
            },
            GalleryState("L12b", area, "Plans page: the shop is retrying the card", ground: .window, width: paneWidth) {
                plans(.licensed(licence(.pastDue)), moreOptions: true)
            },
            GalleryState("L12c", area, "Plans page: couldn't check, more options", ground: .window, width: paneWidth) {
                plans(.overdue(licence), moreOptions: true)
            },
            // A subscription that ended keeps its key, and the key came from
            // the shop, so the page can offer to check it again.
            GalleryState("L13", area, "Plans page: on Free after Pro ended", ground: .window, width: paneWidth) {
                plans(.free, subscribedBefore: true, stored: endedLicence(.pro))
            },
            GalleryState("L14", area, "Plans page: on Pro, more options and the privacy promise",
                         ground: .window, width: paneWidth) {
                plans(.licensed(licence), moreOptions: true)
            },
            GalleryState("L15", area, "Plans page: key for another Mac", ground: .window, width: paneWidth) {
                plans(.free, rejection: .otherMachine, enteringKey: true)
            },
            GalleryState("L15a", area, "Plans page: key on another Mac, Move it to this Mac pressed",
                         ground: .window, width: paneWidth) {
                plans(.free, activationError: LicenseModel.anotherMacMessage, enteringKey: true,
                      canMoveHere: true, confirmingMove: true)
            },
            GalleryState("L16", area, "Plans page: build without keys", ground: .window, width: paneWidth) {
                plans(.free, activationError: LicenseModel.cannotCheckMessage, enteringKey: true)
            },
            GalleryState("L17", area, "Plans page: offline", ground: .window, width: paneWidth) {
                plans(.free, activationError: LicenseModel.unreachableMessage, enteringKey: true)
            },
            GalleryState("L18", area, "Plans page: Remove", ground: .window, width: paneWidth) {
                plans(.licensed(licence), confirmingRemove: true)
            },
            GalleryState("L18a", area, "Plans page: after Remove, subscribed already",
                         ground: .window, width: paneWidth) {
                plans(.free, subscribedBefore: true, releaseNote: .freed)
            },
            GalleryState("L19", area, "Plans page: on Free", ground: .window, width: paneWidth) {
                plans(.free)
            },
            GalleryState("L19a", area, "Plans page: on Free, monthly prices", ground: .window, width: paneWidth) {
                plans(.free, period: .monthly)
            },
            GalleryState("L19b", area, "Plans page: on Pro", ground: .window, width: paneWidth) {
                plans(.licensed(licence))
            },
            GalleryState("L19g", area, "Plans page: on Pro, 62% of the month's online notes used",
                         ground: .window, width: paneWidth) {
                plans(.licensed(licence), notesUse: (NotesMeter(fraction: 0.62, at: Date()), nil))
            },
            GalleryState("L19h", area, "Plans page: on Pro, the month's online notes used up",
                         ground: .window, width: paneWidth) {
                plans(.licensed(licence), notesUse: (NotesMeter(fraction: 1, at: Date()),
                                                     NotesMeter.backOn(now: Date())))
            },
            GalleryState("L19c", area, "Plans page: a hand-issued key", ground: .window, width: paneWidth) {
                plans(.licensed(handIssued))
            },
            GalleryState("L19f", area, "Plans page: a hand-issued key, Switch to Free pressed",
                         ground: .window, width: paneWidth) {
                plans(.licensed(handIssued), goingFree: true)
            },
            GalleryState("L20", area, "Plans page: entering a key", ground: .window, width: paneWidth) {
                plans(.free, enteringKey: true)
            },
            GalleryState("L21", area, "Plans page: finish in your browser", ground: .window, width: paneWidth) {
                plans(.free) { $0.begin(.pro, .yearly) }
            },
            GalleryState("L21a", area, "Plans page: the payment page didn't open", ground: .window, width: paneWidth) {
                plans(.free) { $0.failToOpen(.pro, .monthly) }
            },
            GalleryState("L22", area, "Plans page: still waiting (3 min)", ground: .window, width: paneWidth) {
                plans(.free) { $0.begin(.pro, .yearly); $0.setStalled() }
            },
            // Half an hour on: the checkout was left, and the box has settled.
            GalleryState("L22a", area, "Plans page: the checkout was left (30 min)", ground: .window, width: paneWidth) {
                plans(.free) { $0.begin(.pro, .yearly); $0.setLapsed() }
            },
            GalleryState("L22b", area, "Plans page: on Pro monthly, with yearly and the address",
                         ground: .window, width: paneWidth) {
                plans(.licensed(monthlyLicence))
            },
            GalleryState("L22c", area, "Plans page: an AppSumo code over Pro, asked first",
                         ground: .window, width: paneWidth) {
                askingAboutLifetimeCode()
            },
            // The key came back from the browser: the page is already on Pro.
            GalleryState("L23", area, "Plans page: you're on Pro", ground: .window, width: paneWidth) {
                plans(.licensed(licence)) { $0.begin(.pro, .yearly); $0.succeed() }
            },
            GalleryState("L23a", area, "Plans page: checked just now", ground: .window, width: paneWidth) {
                plans(.licensed(licence), lastCheck: .current(.pro))
            },
            GalleryState("L23b", area, "Plans page: the shop says it ended", ground: .window, width: paneWidth) {
                plans(.free, stored: endedLicence(.pro), lastCheck: .ended)
            },
            GalleryState("L23c", area, "Plans page: couldn't reach the server", ground: .window, width: paneWidth) {
                plans(.licensed(licence), lastCheck: .unreachable)
            },
            .notYet("L24", area, "Trial-ended dictation hold",
                    why: "Retired: nothing locks any more, so a hold is never turned away for the licence."),
            .notYet("L25", area, "Update dialogs",
                    why: "Sparkle draws these windows itself; the gallery never starts Sparkle."),
            // Settings › General › Updates, from the values the live updater
            // reports. Sparkle's own windows (L8, L25) stay Sparkle's.
            GalleryState("L26", area, "Updater didn't start", ground: .window, width: paneWidth) {
                updates(.didNotStart, canCheck: false)
            },
            GalleryState("L26a", area, "Update check didn't get through", ground: .window, width: paneWidth) {
                updates(.lastCheckFailed, canCheck: true)
            },
            GalleryState("L26b", area, "Update downloaded, installs on quit", ground: .window, width: paneWidth) {
                updates(.readyOnQuit(version: "1.5"), canCheck: true)
            },
            GalleryState("L26c", area, "Checking for updates", ground: .window, width: paneWidth) {
                updates(.quiet, canCheck: false)
            },
            // "Welcome to Pro", above the widgets, after a key for a bigger
            // plan goes in.
            GalleryState("L27", area, "Welcome to Pro") {
                welcome(.pro)
            },
            GalleryState("L27a", area, "Welcome to Lifetime") {
                welcome(.lifetime)
            },
            // A Free call since 2026-12-18 has a transcript and no notes.
            GalleryState("L27b", area, "Welcome to Pro: write notes for the last call") {
                welcome(.pro, redo: .offered)
            },
            GalleryState("L27f", area, "Welcome to Pro: 2 calls opened, notes for 3") {
                welcome(.pro, redo: .offered, calls: 3, opened: true)
            },
            GalleryState("L27g", area, "Welcome to Pro: redo notes the Mac wrote") {
                welcome(.pro, redo: .offered, macNotes: true)
            },
            GalleryState("L27c", area, "Welcome to Pro: writing the notes of 3 calls") {
                welcome(.pro, redo: .writing(2), calls: 3)
            },
            GalleryState("L27d", area, "Welcome to Pro: new notes written for 3 calls") {
                welcome(.pro, redo: .written, calls: 3)
            },
            GalleryState("L27e", area, "Welcome to Pro: offline, notes not redone") {
                welcome(.pro, redo: .said(CallNotesLibrary.said(.offline) ?? ""))
            },
            // Free's reminders: at most one a day, when the panel opens, in
            // the working blue with the stressed face. Never a sound.
            GalleryState("L28b", area, "Free reminder: the month on Free") {
                reminder(.monthlyRecap(FreeMonth(month: endedDay, callsStopped: 3)))
            },
            GalleryState("L28c", area, "Free reminder: a month with one call in it") {
                reminder(.monthlyRecap(FreeMonth(month: endedDay, callsStopped: 1)))
            },
            GalleryState("L28d", area, "Free reminder: a week in, using call notes") {
                reminder(.firstWeek(uses: [.callNotes]))
            },
        ]
    }

    // MARK: - Fixtures

    /// The settings window's detail column: 780 less the sidebar's 204.
    static let paneWidth: CGFloat = 576

    /// A yearly Pro bought in the shop (it has a shop key to check).
    private static let licence: License = {
        let renews = Date(timeIntervalSince1970: 1_822_000_000) // late Sep 2027
        return License(id: "lic_gallery", email: "someone@example.com", product: "airlock",
                       period: .yearly, issued: renews.addingTimeInterval(-365 * 86_400),
                       renewsAt: renews, checkBy: renews.addingTimeInterval(14 * 86_400), ref: "gallery")
    }()

    /// The same yearly Pro, in a state the shop reported (`License.status`).
    private static func licence(_ status: License.Status) -> License {
        License(id: licence.id, email: licence.email, product: licence.product, period: licence.period,
                issued: licence.issued, renewsAt: licence.renewsAt, checkBy: licence.checkBy, ref: licence.ref,
                plan: licence.plan, status: status)
    }

    /// The same, issued by hand: nothing at the shop to check or manage.
    private static let handIssued: License = {
        let renews = Date(timeIntervalSince1970: 1_822_000_000)
        return License(id: "lic_gallery", email: "someone@example.com", product: "airlock",
                       period: .yearly, issued: renews.addingTimeInterval(-365 * 86_400),
                       renewsAt: renews, checkBy: renews.addingTimeInterval(14 * 86_400))
    }()

    /// A monthly Pro bought in the shop: what it is offered yearly on.
    private static let monthlyLicence: License = {
        let renews = Date(timeIntervalSince1970: 1_800_000_000) // mid Jan 2027
        return License(id: "lic_gallery", email: "someone@example.com", product: "airlock",
                       period: .monthly, issued: renews.addingTimeInterval(-30 * 86_400),
                       renewsAt: renews, checkBy: renews.addingTimeInterval(14 * 86_400), ref: "gallery")
    }()

    /// The same Pro two days past its renewal, not confirmed yet: grace.
    /// Relative to now, because the page reads the clock.
    private static var graceLicence: License {
        let renews = Date().addingTimeInterval(-2 * 86_400)
        return License(id: "lic_gallery", email: "someone@example.com", product: "airlock",
                       period: .yearly, issued: renews.addingTimeInterval(-365 * 86_400),
                       renewsAt: renews, checkBy: renews.addingTimeInterval(14 * 86_400), ref: "gallery")
    }

    /// The day a plan in the Free card ended: 15 November 2026, a morning.
    private static let endedDay = Date(timeIntervalSince1970: 1_794_733_200)

    /// Bought in the shop (a `ref`), so the page offers to check it again.
    private static func endedLicence(_ plan: License.Plan, status: License.Status? = nil) -> License {
        License(id: "lic_gallery", email: "someone@example.com", product: "airlock", period: .monthly,
                issued: endedDay.addingTimeInterval(-30 * 86_400), renewsAt: endedDay,
                checkBy: endedDay.addingTimeInterval(14 * 86_400), ref: "gallery", plan: plan, status: status)
    }

    // MARK: - Drawing

    /// The Free card at the width of the panel's stack, a day after the plan
    /// ended.
    static func freeCard(_ before: PlanBefore) -> some View {
        let card = FreeCard.due(entitlement: .free, before: before, seen: false)!
        return MovedToFreeCard(card: card, onSeePro: {}, onGotIt: {},
                               now: endedDay.addingTimeInterval(86_400))
    }

    /// Settings › Plans as the window shows it. `flow` puts the browser
    /// hand-off where a click would have left it.
    private static func plans(_ entitlement: Entitlement, period: License.Period = .yearly,
                              rejection: LicenseVerdict.Reason? = nil, activationError: String? = nil,
                              subscribedBefore: Bool = false, stored: License? = nil,
                              hasServer: Bool = true, lastCheck: PlanCheck? = nil,
                              confirmingRemove: Bool = false, enteringKey: Bool = false,
                              moreOptions: Bool = false, goingFree: Bool = false,
                              notesUse: (reading: NotesMeter?, allowanceUntil: Date?) = (nil, nil),
                              canMoveHere: Bool = false, confirmingMove: Bool = false,
                              releaseNote: LicenseModel.ReleaseNote? = nil,
                              flow: (PurchaseFlow) -> Void = { _ in }) -> some View {
        let license = LicenseModel(previewing: entitlement, rejection: rejection,
                                   activationError: activationError,
                                   hasSubscribedBefore: subscribedBefore, stored: stored,
                                   hasServer: hasServer, lastCheck: lastCheck,
                                   canMoveHere: canMoveHere, releaseNote: releaseNote)
        license.plansPeriod = period
        flow(license.purchase)
        return PlansPane(confirmingRemove: confirmingRemove, enteringKey: enteringKey, moreOptions: moreOptions,
                         goingFree: goingFree, confirmingMove: confirmingMove, notesUse: { notesUse })
            .environment(license)
            .environment(SettingsModel(previewing: [], policy: winBackPolicy))
            // The page scrolls, so it has no height of its own to fit.
            .frame(height: moreOptions ? 1180 : 1000)
    }

    /// The Plans page on Pro after an AppSumo link arrived: the question
    /// before the code replaces the subscription's key.
    private static func askingAboutLifetimeCode() -> some View {
        let license = LicenseModel(previewing: .licensed(monthlyLicence), hasServer: true)
        license.askAboutLifetimeCode("AIRLOCK-7K3M-Q9TX-2HVB-WP4D")
        return PlansPane()
            .environment(license)
            .environment(SettingsModel(previewing: [], policy: winBackPolicy))
            .frame(height: 1000)
    }

    /// Seven rules, so the win-back's "Your rules" has a number to read.
    private static var winBackPolicy: SettingsModel.PolicyInfo {
        let allow = ["Read", "Grep", "Bash(git status)", "Bash(swift build)", "Bash(npm test)"]
            .compactMap { try? PolicyRule(parsing: $0) }
        let deny = ["Bash(git push --force)", "Bash(rm -rf /)"].compactMap { try? PolicyRule(parsing: $0) }
        return SettingsModel.PolicyInfo(path: "~/.airlock/policy.yaml", exists: true, allow: allow, deny: deny,
                                        askTimeout: Policy.defaultAskTimeout, problems: [])
    }

    /// Settings › General › Updates. Also drawn by `GallerySettings` (X4).
    static func updates(_ status: UpdateStatus, canCheck: Bool) -> some View {
        LookColumn {
            UpdatesSection(checksAutomatically: .constant(true),
                           lastCheck: Date(timeIntervalSince1970: 1_790_000_000),
                           canCheck: canCheck,
                           statusLine: UpdateStatus.line(status, canCheck: canCheck))
        }
    }

    /// Settings › General's launch-at-login switch after macOS refused the
    /// change (X6), with the shipping sentence.
    static var launchAtLoginRefused: some View {
        LookColumn {
            LookToggleRow("Launch at login", isOn: .constant(false))
            LaunchAtLoginProblem(note: "Login Items couldn't be changed. Try it in System Settings › General › Login Items.")
        }
    }

    /// One of Free's reminder cards at the width of the panel's stack.
    private static func reminder(_ card: UpgradeReminder) -> some View {
        UpgradeReminderCard(reminder: card, onSeePro: {}, onNotNow: {})
    }

    /// The welcome card at the width of the panel's stack. `redo` draws the
    /// row at that stage, for a call named the way the notch names one:
    /// with a transcript and no notes, as Free keeps them, or with the
    /// Mac's notes (`macNotes`); several `calls` in one question. `opened`
    /// adds the row that says what the plan opened.
    private static func welcome(_ plan: AirlockPlan, redo: WelcomeCardView.Redo.Stage? = nil,
                                calls: Int = 1, macNotes: Bool = false, opened: Bool = false) -> some View {
        let card = WelcomeCard(plan)!
        let row = redo.map { stage -> WelcomeCardView.Redo in
            if calls > 1 {
                return WelcomeCardView.Redo(question: String(localized: "Write notes for your \(calls) calls from the last week?"),
                                            reason: String(localized: "Each is written online and counts toward this month's notes."),
                                            button: String(localized: "Write notes"), count: calls, stage: stage)
            }
            if macNotes {
                return WelcomeCardView.Redo(question: card.redoQuestion(title: "Budget review", when: "today", minutes: 42),
                                            stage: stage)
            }
            return WelcomeCardView.Redo(question: card.writeQuestion(title: "Budget review", when: "today", minutes: 42),
                                        reason: WelcomeCard.noNotesYet, button: String(localized: "Write notes"),
                                        stage: stage)
        }
        let (count, minutes) = (2, 47)
        let line = opened ? String(localized: "\(count) calls opened: \(minutes) more minutes are in their transcripts.") : nil
        return WelcomeCardView(card: card, opened: line, redo: row, onGotIt: {})
    }
}
