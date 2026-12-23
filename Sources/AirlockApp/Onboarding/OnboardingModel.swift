import AppKit
import EventKit
import Observation
import AirlockCore

/// Drives the first-run window.
///
/// Deliberately thin: it owns navigation and the completion flag, and delegates
/// every action to the model that already does it. Hook installation in
/// particular routes straight through `SettingsModel` — staging the binary,
/// idempotent installs, per-agent error text and the refresh afterwards are all
/// solved there, and a second copy of that logic would be a second copy of its
/// bugs.
@MainActor
@Observable
final class OnboardingModel {
    private(set) var plan: OnboardingPlan

    /// Opened on a step saved by a setup that never finished (Airlock quit,
    /// the Mac restarted). The step then says so, once, until the first move.
    private(set) var isResuming: Bool

    /// Set once the user reaches the end, so a skipped step is still a finished
    /// setup — nobody gets the wizard twice for declining calendar access.
    private(set) var didFinish = false

    /// How setup ended this time: Done, Skip setup, or nil while it runs or
    /// when it was closed from outside (a collapse, the window's close
    /// button). The panel reads it to stay open after Done
    /// (`OnboardingPlan.leavesPanelOpen`).
    private(set) var ended: UsageEvent.SetupEnd?

    let settings: SettingsModel
    let calendar: CalendarWidgetModel
    let dictation: DictationModel
    let clipboard: ClipboardWidgetModel
    let agentsWidget: AgentsWidgetModel

    /// Expands the notch so the last step can point at the thing itself rather
    /// than describe it.
    var onReveal: (() -> Void)?
    var onClose: (() -> Void)?

    private enum Keys {
        static let completed = "onboarding.completed"
        /// The step a setup was left on, as `OnboardingPlan.Step`'s raw
        /// value. Written on each move, removed the moment setup counts as
        /// finished, so it only ever exists for a setup left halfway.
        static let resumeStep = "onboarding.resumeStep"
    }

    /// Read (never written) by the add-ons launch seed: either one being
    /// there means somebody already set this Mac up with today's features.
    static let completedKey = Keys.completed
    static let resumeStepKey = Keys.resumeStep

    init(settings: SettingsModel, calendar: CalendarWidgetModel,
         dictation: DictationModel, clipboard: ClipboardWidgetModel,
         agentsWidget: AgentsWidgetModel) {
        self.settings = settings
        self.calendar = calendar
        self.dictation = dictation
        self.clipboard = clipboard
        self.agentsWidget = agentsWidget
        let stored = Self.hasCompletedSetup ? nil : UserDefaults.standard.string(forKey: Keys.resumeStep)
        let plan = OnboardingPlan(resumingAt: stored)
        self.plan = plan
        isResuming = plan.step != .welcome
        recheckAppleIntelligence()
    }

    // MARK: - Presentation decision

    static var hasCompletedSetup: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.completed) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.completed)
            // Finished by any route — Done, Skip setup, the red button, an
            // explicit collapse — leaves nothing to pick up again.
            if newValue {
                UserDefaults.standard.removeObject(forKey: Keys.resumeStep)
            }
        }
    }

    /// A first run was started and never finished: a step was saved. See
    /// `OnboardingPlan.shouldPresent`.
    static var leftHalfway: Bool {
        !hasCompletedSetup && UserDefaults.standard.string(forKey: Keys.resumeStep) != nil
    }

    /// Saves where setup is, so a quit can be resumed. Never once setup is
    /// finished: running the guide again from the menu bar is a look back,
    /// not a first run to return to.
    static func remember(_ step: OnboardingPlan.Step) {
        guard !hasCompletedSetup else { return }
        UserDefaults.standard.set(step.rawValue, forKey: Keys.resumeStep)
    }

    /// Call once at launch, with a refreshed `SettingsModel`.
    ///
    /// When an existing install suppresses the wizard this also *records* the
    /// suppression, so uninstalling hooks later doesn't resurrect a first-run
    /// experience months into using the app.
    static func shouldPresentAtLaunch(settings: SettingsModel) -> Bool {
        let show = OnboardingPlan.shouldPresent(hasCompletedSetup: hasCompletedSetup,
                                                hookStatuses: settings.agents.map(\.status),
                                                leftHalfway: leftHalfway)
        if !show { hasCompletedSetup = true }
        return show
    }

    // MARK: - Navigation

    func advance() {
        guard !plan.isLast else { return end(.done) }
        let from = plan.step
        plan.advance()
        moved(from: from)
    }

    func retreat() {
        let from = plan.step
        plan.retreat()
        moved(from: from)
    }

    /// Writes nothing: the state gallery draws every step through here, and
    /// a picture must never leave a step saved in somebody's preferences.
    /// `resumed` draws the "picking up" line, for a snapshot.
    func restart(at step: OnboardingPlan.Step = .welcome, resumed: Bool = false) {
        plan = OnboardingPlan()
        plan.jump(to: step)
        didFinish = false
        ended = nil
        isResuming = resumed
        firstRun = nil
        settings.refresh()
    }

    private func moved(from previous: OnboardingPlan.Step) {
        isResuming = false
        Self.remember(plan.step)
        left(previous)
        guard let run = firstRun else { return }
        let now = Date()
        UsageCounts.shared.record(.setupStep(plan.step, position: plan.position,
                                             secondsBefore: Int(now.timeIntervalSince(run.stepShown))))
        firstRun = (run.began, now)
    }

    /// "Skip setup".
    func finish() { end(.skipped) }

    private func end(_ how: UsageEvent.SetupEnd) {
        counted(end: how)
        Self.hasCompletedSetup = true
        didFinish = true
        ended = how
        onClose?()
    }

    /// Setup closed from outside itself: the panel collapsed, the window's
    /// close button. Counted as skipped, once; after `finish` it is a no-op.
    func closed() { counted(end: .skipped) }

    // MARK: - Usage counts

    /// The first screen asks whether usage counts may be shared, in a build
    /// that could send them (`UsageCounts.isAvailable`). Settable so the
    /// state gallery can show the row from a build without one.
    var offersUsageCounts = UsageCounts.shared.isAvailable

    /// The answer, straight to the counter: off until switched on.
    var sharesUsageCounts: Bool {
        get { UsageCounts.shared.isEnabled }
        set { UsageCounts.shared.choose(newValue, from: .setup) }
    }

    /// The setup a new copy opened with at launch, while it lasts: when it
    /// began and when the step on screen came up. nil for a run from the
    /// menu bar and for the state gallery, which are not first runs.
    @ObservationIgnored private var firstRun: (began: Date, stepShown: Date)?

    /// Setup opened at launch on a copy that has not finished it. Its steps
    /// are counted from here, which for somebody who says yes on the first
    /// screen means every step after it, and nothing for anybody else.
    func beganFirstRun() {
        let now = Date()
        firstRun = (now, now)
        UsageCounts.shared.record(.setupStep(plan.step, position: plan.position, secondsBefore: nil))
    }

    private func counted(end how: UsageEvent.SetupEnd) {
        left(plan.step)
        guard let run = firstRun else { return }
        firstRun = nil
        UsageCounts.shared.record(.setupEnded(how, at: plan.step,
                                              seconds: Int(Date().timeIntervalSince(run.began))))
    }

    /// Leaving the first screen, by any route, puts the question about
    /// usage counts, answered or not: the notch does not ask it again.
    private func left(_ step: OnboardingPlan.Step) {
        guard step == .welcome, offersUsageCounts else { return }
        UsageCounts.shared.questionAsked()
    }

    // MARK: - Steps

    var step: OnboardingPlan.Step { plan.step }
    var isFirst: Bool { plan.isFirst }
    var isLast: Bool { plan.isLast }
    var stepCount: Int { plan.stepCount }
    var stepIndex: Int { plan.index }

    // MARK: - Agents

    var agents: [SettingsModel.AgentRow] { settings.agents }

    /// True once anything is wired up — the difference between a working install
    /// and a decorative one, so the primary button reflects it.
    var anyHookInstalled: Bool { settings.agents.contains { $0.status.hasOurEntries } }

    func install(_ row: SettingsModel.AgentRow) {
        switch row.status {
        case .notInstalled, .partlyInstalled: break
        case .installed, .conflict: return
        }
        settings.toggle(row, inSetup: true)
    }

    /// The whole point of the step, in one button. Skips agents that are already
    /// installed or in conflict, so it stays safe to press twice.
    func installAll() {
        for row in settings.agents where row.status == .notInstalled || row.status.isPartly {
            settings.toggle(row, inSetup: true)
        }
    }

    var installableCount: Int {
        settings.agents.filter { $0.status == .notInstalled }.count
    }

    /// "I don't use coding agents" — the answer this step had no way to give.
    ///
    /// Skipping it merely postponed the question: the Agents tab was still
    /// there afterwards, permanently empty, and so was a usage KPI for a product
    /// the user does not run. Saying so once turns the whole surface off, and
    /// because it is a stated choice rather than a derived default, installing
    /// hooks later never quietly overrides it.
    func declineAgents() {
        agentsWidget.choose(false)
        UsageCounts.shared.record(.agentsDeclined)
        advance()
    }

    /// For the person who declines and then reads the next screen. Symmetrical
    /// with `declineAgents` on purpose — an irreversible click in a wizard is
    /// how people end up reinstalling an app to undo one.
    func reconsiderAgents() {
        agentsWidget.choose(true)
    }

    var hasDeclinedAgents: Bool { agentsWidget.basis == .chosen(false) }

    // MARK: - Features

    /// Read through to the real models rather than mirrored, so the wizard shows
    /// the binding actually in force — both of these are user-configurable, and
    /// a guide that prints the default while the app listens for something else
    /// is worse than one that stays quiet.
    var holdKeyName: String { dictation.holdKey.displayName }
    var clipboardHotkeyName: String { clipboard.hotkey.displayName }
    var clipboardHotkeyEnabled: Bool { clipboard.hotkeyEnabled }

    /// On to begin with, and said so in the keys step with its switch (the
    /// owner's call, 2026-12-21, review WID-07): the key is taken from every
    /// app, so the person hears it here rather than from a Figma or a Chrome
    /// whose own ⇧⌘C stopped working.
    func setClipboardHotkeyEnabled(_ enabled: Bool) { clipboard.hotkeyEnabled = enabled }

    // MARK: - Window keys

    /// Stand-ins for the gallery, so a picture shows the same rows on every
    /// Mac it is taken on, whatever that Mac's own switches are.
    var previewWindowKeys: Bool?
    var previewCanMoveWindows: Bool?

    private var windowLayouts: WindowLayoutModel { .shared }

    /// The window layout keys, off on a new Mac until they are turned on
    /// here or in Settings (the owner's call, 2026-12-21, review WID-06).
    /// Read through like the other keys, so a setup run again from the menu
    /// bar shows the switch as it is.
    var windowKeysEnabled: Bool {
        previewWindowKeys ?? (windowLayouts.isEnabled && windowLayouts.shortcutsEnabled)
    }

    /// A yes switches window layouts on as well: the keys are part of it,
    /// and a key switched on inside an add-on that is off would do nothing.
    func setWindowKeysEnabled(_ enabled: Bool) {
        if enabled { windowLayouts.isEnabled = true }
        windowLayouts.shortcutsEnabled = enabled
    }

    /// One of the keys, as a sample for the keycap: the left half's.
    var windowKeyName: String {
        let action = WindowLayoutAction.layout(.leftHalf)
        let binding = previewWindowKeys == nil ? windowLayouts.shortcuts[action] : nil
        return (binding ?? action.defaultShortcut).displayName
    }

    /// The keys move windows only with Accessibility, which setup otherwise
    /// never asks for (its macOS warning reads like a security alarm). Asked
    /// in the permissions step only for somebody who turned the keys on.
    var asksForWindowAccess: Bool { windowKeysEnabled }

    func readCanMoveWindows() -> Bool { previewCanMoveWindows ?? WindowMover.canMove }

    func allowWindowAccess() { PermissionSwitch.allowAccessibility() }

    var dictationEnabled: Bool { dictation.isEnabled }
    /// Turning it on here also starts the speech model downloading, which is the
    /// real reason to offer the switch during setup rather than only in Settings:
    /// the first hold is otherwise the one that waits.
    func setDictationEnabled(_ enabled: Bool) { dictation.isEnabled = enabled }

    // MARK: - Dictation languages

    /// One row of the second-language picker: the identifier the model wants,
    /// and the name a person recognises.
    struct SpokenLanguage: Identifiable, Hashable {
        let id: String
        let name: String
    }

    /// What dictation listens for when nobody has said otherwise.
    ///
    /// The LANGUAGE, not the locale. A Mac set to English in Spain is `en_ES`,
    /// and "English (Spain)" inside a sentence about which language you speak
    /// reads as a mistake the app has made about you.
    var dictationPrimaryName: String {
        let identifier = dictation.localeIdentifier.isEmpty
            ? Locale.current.identifier : dictation.localeIdentifier
        if let code = Locale(identifier: identifier).language.languageCode?.identifier,
           let name = Locale.current.localizedString(forLanguageCode: code) {
            return name
        }
        return SpokenLanguages.name(identifier) ?? identifier
    }

    /// Sorted by the name on screen rather than the identifier behind it:
    /// "Spanish (Spain)" belongs under S, not between `es_419` and `et_EE`.
    var dictationLanguages: [SpokenLanguage] {
        dictation.availableLocales
            .map { SpokenLanguage(id: $0.identifier,
                                  name: SpokenLanguages.name($0.identifier)
                                      ?? $0.identifier) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Empty for "nothing else", which is the default and stays the default —
    /// see `SpokenLanguages` for why this is asked rather than assumed.
    var secondDictationLanguage: String {
        get { dictation.secondaryLocaleIdentifier }
        set { dictation.secondaryLocaleIdentifier = newValue }
    }

    /// nil when the Mac gives no reason to offer one, and then the picker says
    /// nothing about a language nobody has hinted at.
    var suggestedSecondLanguage: SpokenLanguage? {
        guard let identifier = SpokenLanguages.suggestedSecond(
            preferred: Locale.preferredLanguages,
            primary: dictation.localeIdentifier,
            available: dictation.availableLocales.map(\.identifier)) else { return nil }
        return dictationLanguages.first { $0.id == identifier }
    }

    // MARK: - Permissions

    var calendarGranted: Bool { calendar.authStatus == .fullAccess }

    /// What the Calendar row says and offers, from the same card Settings
    /// and the calendar widget use — so a refusal reads as a refusal here too.
    /// nil once access is granted.
    var calendarCard: CalendarAccessCard? { calendar.accessCard }

    /// The Calendar row's button. After a refusal macOS will not ask again,
    /// so that button opens System Settings at Calendars instead of doing
    /// nothing. Opened directly, not through `CalendarWidgetModel`'s remedy:
    /// that one also collapses the notch, which here would end setup.
    func performCalendarRemedy() {
        switch calendarCard?.remedy ?? .nothing {
        case .ask, .tryAgain: Task { await calendar.requestAccess() }
        case .openSystemSettings: PermissionPage.permission(.calendar).open()
        case .nothing: break
        }
    }

    /// Stands in for this Mac's switches in the state gallery, so a picture
    /// of the walk shows the same step on every Mac it is taken on.
    var previewSwitches: DictationSwitches?

    /// Setup walks hold to talk's switches only once it is on: off, neither
    /// is needed.
    var walksDictationSwitches: Bool { dictationEnabled || previewSwitches != nil }

    /// Where the hold to talk walk is, read the way the Permissions page
    /// reads it. A preflight: nothing here asks.
    func readDictationSwitches() -> DictationSwitches {
        let facts = PermissionFacts.read(dictation: dictation, calendar: calendar)
        return DictationSwitches(microphone: facts.microphone,
                                 inputMonitoring: facts.inputMonitoring,
                                 accessibility: facts.accessibility)
    }

    /// The walk's one button, for the step on show. The microphone is asked;
    /// a refused microphone and the key's switch end at their list. A
    /// blocked microphone has no button, so nothing reaches here for it.
    func performDictationStep(_ switches: DictationSwitches) {
        switch switches.current {
        case .microphone where switches.microphone == .blocked: break
        case .microphone:
            if switches.microphone == .refused {
                PermissionPage.permission(.microphone).open()
            } else {
                Task { await dictation.requestMicrophoneAccess() }
            }
        case .inputMonitoring where switches.keyApprovalIsOld:
            // Already on, so the ask would answer "granted" and the list
            // would never open. The fix is by hand, in the list.
            PermissionPage.permission(.inputMonitoring).open()
        case .inputMonitoring: PermissionSwitch.allowInputMonitoring(dictation)
        case nil: break
        }
    }

    /// The Apple Intelligence row. It writes call notes on this Mac, and on
    /// Free that is the only way they get written, so setup is where to find
    /// out it is off. Stored rather than computed: macOS posts nothing when it
    /// is switched on or finishes downloading, so the step re-reads it
    /// (`recheckAppleIntelligence`) while it is on screen.
    private(set) var appleIntelligence: AppleIntelligenceSetup = .row(.unknown(""))

    func recheckAppleIntelligence() {
        let row = AppleIntelligenceSetup.row(dictation.cleanupAvailability)
        if row != appleIntelligence { appleIntelligence = row }
    }

    func performAppleIntelligenceButton() {
        guard let url = appleIntelligence.button?.url else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Finish

    var isBundled: Bool { settings.isBundled }
    var launchAtLogin: Bool { settings.launchAtLogin }

    func setLaunchAtLogin(_ enabled: Bool) { settings.setLaunchAtLogin(enabled) }

    /// The last step asks whether crash reports may be sent, in a build that
    /// could send them (`CrashReporter.isAvailable`). Settable so the state
    /// gallery can show the row from a build without a DSN.
    var offersCrashReports = CrashReporter.shared.isAvailable

    /// The answer, straight to the crash reporter: off until switched on.
    var sendsCrashReports: Bool {
        get { CrashReporter.shared.isEnabled }
        set { CrashReporter.shared.isEnabled = newValue }
    }

    func revealNotch() { onReveal?() }

    /// How to open the notch again, for the last step: resting the pointer
    /// only while "Open on hover" is on, a click always (review SET-07).
    var reopenSentence: String {
        OnboardingAgentText.reopen(opensOnHover: Defaults.bool(PeekDwell.settingKey, default: PeekDwell.onByDefault))
    }

    /// The voice model's one download, said while it is still to come
    /// (review LEAD-01). It starts by itself 30 seconds after the first
    /// launch, usually while setup is still up. Settable so the state
    /// gallery draws it whatever this Mac has.
    var previewVoiceDownload: Bool?

    var voiceDownloadNote: String? {
        if let previewVoiceDownload {
            return OnboardingAgentText.voiceDownload(installed: false, wanted: previewVoiceDownload)
        }
        return OnboardingAgentText.voiceDownload(installed: CallVoiceModel.isInstalled,
                                                 wanted: CallVoiceDownload.wantedNow())
    }

    // MARK: - Nowhere to show the notch

    /// Whether the notch has a screen to be drawn on. The window version of
    /// setup is only shown when it has none (the lid shut, "Show on the main
    /// display" off and the external display switch off), so the window says
    /// so and offers the switch rather than pointing at a notch that is not
    /// there (review SET-15). Read through `settings` so the window redraws
    /// when the switch is turned on. Settable for the state gallery.
    var previewHasNotchScreen: Bool?

    var hasNotchScreen: Bool {
        if let previewHasNotchScreen { return previewHasNotchScreen }
        _ = settings.followsMainDisplay
        _ = settings.showsOnExternalWhenClosed
        return NotchScreen.target != nil
    }

    /// "Show it on the main display": the switch on General that puts the
    /// notch on the main display whatever the lid, then the notch itself.
    func showOnMainDisplay() {
        settings.followsMainDisplay = true
        revealNotch()
    }
}
