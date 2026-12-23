import AppKit
import AVFoundation
import AirlockCore
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var media: MediaWidgetModel?
    private var calendarWidget: CalendarWidgetModel?
    private var batteryWidget: BatteryWidgetModel?
    private var trayWidget: TrayModel?
    private var clipboardWidget: ClipboardWidgetModel?
    private var appearance: NotchAppearanceModel?
    private var usageConnection: UsageConnectionModel?
    private var systemWidget: SystemStatsWidgetModel?
    private var notch: NotchController?
    private var statusItem: NSStatusItem?
    private var settingsModel: SettingsModel?
    private var appWindow: AirlockWindowController?
    /// Retained here because `UNUserNotificationCenter.delegate` is weak — left
    /// to a local it deallocates immediately and every notification silently
    /// stops being clickable, with nothing to see in either direction.
    private let notificationRouter = NotificationRouter()
    private var onboarding: OnboardingWindowController?
    /// Shared by both surfaces. First run and the menu bar's "Setup Guide…"
    /// present it in the panel, the window only when there is no panel; one
    /// object, so hooks installed in one are installed in the other and the
    /// completion flag is settled in one place.
    private var onboardingModel: OnboardingModel?
    /// The once-only "permissions again after the rename" window, kept while
    /// it is up.
    private var permissionsAgain: PermissionsAgainWindowController?
    private var dictation: DictationModel?
    private var agentsWidget: AgentsWidgetModel?
    private var audioOutput: AudioOutputModel?
    private var appVolume: AppVolumeModel?
    private var sound: SoundWidgetModel?
    private var repositoryWidget: RepositoryWidgetModel?
    private var updater: UpdaterModel?
    private var license: LicenseModel?
    /// The key from an `airlock://activate` link that arrived before `license`
    /// existed. See `application(_:open:)`.
    private var activationKeyWaiting: String?
    /// The limits last passed on by `watchPlanLimits`.
    private var planLimits: PlanLimits?
    private var systemControls: SystemControlsModel?
    /// Drag a window up to the notch to pick where it goes.
    private var windowDrag: WindowDragToNotch?
    private var windowButtonHover: WindowButtonHover?
    /// The "Window Layouts" submenu's filler, kept here because a menu holds
    /// its delegate weakly.
    private lazy var windowLayoutsMenu = WindowLayoutsMenu(
        model: .shared,
        openSettings: { [weak self] in self?.appWindow?.show(anchor: .windowLayouts) })
    /// The desktop widget's to-dos. Nil on a build without the widget.
    private var deskTodos: DeskTodosPublisher?
    private var deskNextCall: DeskNextCallPublisher?
    private var deskShelf: DeskShelfPublisher?
    private var deskClips: DeskClipsPublisher?
    private var deskAgents: DeskAgentsPublisher?

    /// `airlock://activate?key=…` coming back from a finished checkout.
    ///
    /// `application(_:open:)` rather than the Apple-event handler: the modern
    /// callback arrives for a scheme declared in `CFBundleURLTypes` and needs no
    /// manual registration, and this app already has an Apple-event story it
    /// does not need to complicate.
    ///
    /// Everything here is untrusted — a URL can be typed by anyone — so the key
    /// only ever reaches `LicenseModel.apply`, which verifies before it stores.
    /// A URL we do not recognise is ignored in silence rather than reported: it
    /// was not addressed to us in any meaningful sense.
    ///
    /// `airlock://this-mac-is-mine?mark=…` comes from the owner's numbers page
    /// and is asked about before anything is kept (`OwnerMarkQuestion`), on
    /// the next turn so a link that launched the app finishes the launch first.
    func application(_ application: NSApplication, open urls: [URL]) {
        // A click on the desktop widget, anywhere but a to-do's circle.
        if urls.contains(where: DeskShelf.isOpenURL) {
            Task { @MainActor [weak self] in self?.model?.meetings.showPastCalls() }
            return
        }
        // Join on the Next call widget: only an event the calendar already
        // has coming up, so a link from anywhere else joins nothing.
        if let id = urls.lazy.compactMap(DeskNextCall.eventID(from:)).first {
            Task { @MainActor [weak self] in
                guard let calendar = self?.calendarWidget,
                      let event = calendar.upcoming.first(where: { $0.id == id }) else { return }
                calendar.join(event)
            }
            return
        }
        // "Notes ready" on the Next call widget: that call's notes.
        if let folder = urls.lazy.compactMap(DeskNextCall.callFolder(from:)).first {
            Task { @MainActor [weak self] in self?.model?.meetings.showCall(folder: folder) }
            return
        }
        // A file on the Shelf widget: opened only if it is on the Shelf now.
        if let name = urls.lazy.compactMap(DeskShelfFiles.fileName(from:)).first {
            Task { @MainActor [weak self] in
                guard let tray = self?.trayWidget, tray.isEnabled,
                      let item = tray.items.first(where: { $0.name == name }) else { return }
                tray.open(item)
            }
            return
        }
        // Anywhere else on the Shelf widget: the notch, on the Shelf.
        if urls.contains(where: DeskShelfFiles.isOpenURL) {
            Task { @MainActor [weak self] in self?.notch?.showShelf() }
            return
        }
        // A copy on the Last copied widget: copied again only if it is still
        // in the history, so a link from anywhere else
        // can only put back something you copied yourself. Copying it again
        // makes it the newest, as picking it in the notch does: `copy(_:)`
        // alone claims the change, so the poller never moves it up.
        if let id = urls.lazy.compactMap(DeskClips.clipID(from:)).first {
            Task { @MainActor [weak self] in
                guard let clipboard = self?.clipboardWidget, clipboard.isEnabled,
                      clipboard.history.items.contains(where: { $0.id == id }) else { return }
                clipboard.recopy(id: id)
            }
            return
        }
        // Anywhere else on the Last copied widget: the notch, on the Clipboard.
        if urls.contains(where: DeskClips.isOpenURL) {
            Task { @MainActor [weak self] in self?.notch?.showClipboard() }
            return
        }
        // An agent on the AI agents widget. One waiting on the notch opens the
        // notch on its card, where it is answered: nothing is ever answered
        // from the desk. Any other goes to its terminal. The id is looked up
        // in Airlock's own sessions, so a link from anywhere else can do no
        // more than that.
        if let id = urls.lazy.compactMap(DeskAgents.sessionID(from:)).first {
            Task { @MainActor [weak self] in
                guard let self, let session = self.model?.state.sessions[id] else { return }
                if session.pendingPermission != nil {
                    self.notch?.showAgents()
                } else {
                    self.model?.jump(to: session)
                }
            }
            return
        }
        // Anywhere else on the AI agents widget: the notch, on Agents.
        if urls.contains(where: DeskAgents.isOpenURL) {
            Task { @MainActor [weak self] in self?.notch?.showAgents() }
            return
        }
        if let mark = urls.lazy.compactMap({ OwnerMark.mark(from: $0) }).first {
            Task { @MainActor in OwnerMarkQuestion.ask(keeping: mark, in: UsageCounts.shared) }
            return
        }
        guard let key = urls.lazy.compactMap({ ActivationURL.key(from: $0) }).first else { return }
        guard let license else {
            // A link that LAUNCHED the app arrives before
            // `applicationDidFinishLaunching` has made the licence. It used to
            // be dropped here, so paying and clicking "Open Airlock" with the
            // app closed left it on Free without a word. Kept, and applied the
            // moment there is a licence to apply it to.
            activationKeyWaiting = key
            return
        }
        applyLinkedKey(key, to: license)
    }

    /// A key from a link (the checkout's "Open Airlock", useairlock.app/appsumo)
    /// always ends on Settings › Plans. One that went in shows the new plan,
    /// where "Finish paying in your browser" has turned into "You're on Pro".
    /// One that didn't shows why, in the amber line under the key field:
    /// offline, refused, another Mac's, a code already used. It used to open
    /// nothing on a failure, which left an AppSumo buyer who had never seen
    /// the Plans page with no word at all (review PLAN-03).
    private func applyLinkedKey(_ key: String, to license: LicenseModel) {
        Task { @MainActor [weak self] in
            await license.apply(key)
            self?.appWindow?.show(pane: .license)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before EVERYTHING, including the identity migration: the gallery is
        // the whole app in this run, and it must not leave a trace in anyone's
        // settings. See `StateGallery`.
        if let gallery = StateGallery.requested() {
            StateGallery.run(gallery)
            return
        }

        // FIRST, before anything reads state. AppModel restores sessions in its
        // own `start()`, the widget models seed themselves from UserDefaults at
        // construction, and the policy store is read on the first gate — every
        // one of those would see an empty new-identity world if the copy had
        // not already happened.
        migrateFromLegacyIdentity()
        // Straight after, for the same reason: the models read their switch
        // once, when they are built, and the old identity's switches have to
        // be in place to count as "somebody already uses this Mac". Once per
        // install; an update never changes a card. A demo run leaves
        // it alone, like the crash marker below, since it may share the
        // installed copy's preferences.
        if !Self.isDemoMode {
            let decision = AddOnSwitches.seedAtLaunch()
            if decision != .alreadyRan {
                Log.app.notice("add-ons seed: \(String(describing: decision), privacy: .public)")
            }
        }
        // Nothing unless started with `--outage` or `--no-apple-intelligence`.
        PretendOutage.announce()
        // Right after the preferences are where they belong, since the answer
        // is one of them, and as early as that allows: a crash later in this
        // launch is one worth a report. Does nothing in a build without a DSN
        // or for anyone who has not said yes. A demo run leaves it alone, so
        // it never touches the marker the installed copy keeps.
        if !Self.isDemoMode { CrashReporter.shared.launch() }
        // The hand over buttons, with another app in front — see the type.
        let cursorOK = BackgroundCursor.enable()
        HoverTrace.note("background cursor \(cursorOK ? "enabled" : "unavailable")")
        restoreMissingHook()
        refreshStagedHook()
        upgradeInstalledHooks()

        // Nothing here asks the licence whether to work: no plan stops the
        // app. What a plan leaves out is `PlanLimits`, asked at the moment of
        // use by whatever it limits. Made before the bridge and the widgets,
        // so the first gate and the first copy already know the plan; it
        // starts checking with the server further down, as it always has.
        let license = LicenseModel()
        self.license = license
        if let key = activationKeyWaiting {
            activationKeyWaiting = nil
            applyLinkedKey(key, to: license)
        }
        // Usage counts, for people who said yes (`UsageCounts`). After the
        // licence, whose plan every batch carries, and before anything that
        // counts. A demo run never starts them, so it never sends or touches
        // the waiting file the installed copy keeps.
        UsageCounts.shared.context = { [weak license] in
            UsageCounts.context(plan: license?.entitlement.plan ?? .free)
        }
        if !Self.isDemoMode { UsageCounts.shared.launch() }

        // A demo listens on a socket of its own; `SocketPath.listening(demo:)`
        // says why.
        // The agents' own settings are read so the notch asks no more than they
        // would; a demo reads none, as it touches nothing of the real Mac's.
        let model = AppModel(bridge: BridgeServer(path: SocketPath.listening(demo: Self.isDemoMode),
                                                  agentSettings: Self.isDemoMode ? nil : .onThisMac()))
        self.model = model
        model.start()

        if Self.isDemoMode { model.seedDemo() }

        // Not in the demo: its calls are made up, and the widget would show them.
        if !Self.isDemoMode, let desk = DeskTodosPublisher() {
            deskTodos = desk
            desk.start()
        }

        let media = MediaWidgetModel()
        self.media = media
        media.start()

        let audioOutput = AudioOutputModel()
        self.audioOutput = audioOutput
        audioOutput.start()

        // Off by default, so `start()` is a no-op until somebody switches it on.
        // It is the only surface here that takes over the audio path.
        let appVolume = AppVolumeModel()
        self.appVolume = appVolume
        appVolume.start()

        // The mixer pins whatever app the media card is naming, so the panel
        // cannot show you a track and then leave it out of the list of things
        // you can turn down — see `NowPlayingPin` and `AppVolumeModel.rows`.
        //
        // Here rather than in `NotchController` with the other media callbacks
        // because this one is between the two MODELS, both of which are owned
        // right here and neither of which needs a panel to exist. Weak, so the
        // direction of ownership stays this file's alone; the seed covers the
        // gap before the first `refresh()` lands.
        appVolume.playingBundleID = media.nowPlayingBundleID
        media.onNowPlayingChanged = { [weak appVolume] bundleID in
            appVolume?.playingBundleID = bundleID
        }

        let sound = SoundWidgetModel()
        self.sound = sound

        let calendarWidget = CalendarWidgetModel()
        self.calendarWidget = calendarWidget
        calendarWidget.start()

        let batteryWidget = BatteryWidgetModel()
        self.batteryWidget = batteryWidget
        batteryWidget.start()

        let systemWidget = SystemStatsWidgetModel()
        self.systemWidget = systemWidget
        systemWidget.start()

        let appearance = NotchAppearanceModel()
        self.appearance = appearance
        // The Mac's display settings and Text size (review D5).
        appearance.followTheMac()
        // The desktop widget is drawn on the notch's ground, so it follows it.
        if let deskTodos {
            deskTodos.surface = { [weak appearance] in appearance?.shownSurface.desk ?? .black }
            deskTodos.refresh()
        }
        // The Next call widget: the calendar's next events, and today's
        // notes. Not in the demo either, for the same reason.
        if !Self.isDemoMode, let next = DeskNextCallPublisher() {
            deskNextCall = next
            next.events = { [weak calendarWidget] in calendarWidget?.upcoming ?? [] }
            next.surface = { [weak appearance] in appearance?.shownSurface.desk ?? .black }
            calendarWidget.onUpcomingChanged = { [weak next] in next?.refresh() }
            deskTodos?.onChange = { [weak next] in next?.refresh() }
            next.start()
        }

        // Claude's usage figures reach the Agents tab through its status line,
        // and one status line is all Claude has — so another tool writing that
        // setting silently ends them. This puts ours back when the figures are
        // switched on, and takes it out when they are switched off. It never
        // installs hooks, and it cannot stop the launch. See `UsageConnection`.
        let usageConnection = UsageConnectionModel()
        self.usageConnection = usageConnection
        switch usageConnection.sync(wantsUsage: appearance.showsClaudeUsage) {
        case .connected:
            Log.app.notice("put Airlock's usage bridge back into Claude's status line")
        case .disconnected:
            Log.app.notice("took Airlock's usage bridge out of Claude's status line — the figures are off, or Claude is disconnected")
        case .failed(let why):
            Log.app.error("could not update Claude's status line — \(why, privacy: .private)")
        case .none:
            break
        }

        let trayWidget = TrayModel()
        self.trayWidget = trayWidget
        trayWidget.start()
        // The Shelf widget. Not in the demo, like the others.
        if !Self.isDemoMode, let shelf = DeskShelfPublisher(tray: trayWidget) {
            deskShelf = shelf
            shelf.surface = { [weak appearance] in appearance?.shownSurface.desk ?? .black }
            shelf.start()
        }

        let clipboardWidget = ClipboardWidgetModel()
        self.clipboardWidget = clipboardWidget
        clipboardWidget.start()
        AirlockCopy.history = clipboardWidget
        // The Last copied widget. Not in the demo, like the others.
        if !Self.isDemoMode, let clips = DeskClipsPublisher(clipboard: clipboardWidget) {
            deskClips = clips
            clips.surface = { [weak appearance] in appearance?.shownSurface.desk ?? .black }
            clips.start()
        }

        let dictation = DictationModel()
        dictation.media = media
        dictation.isCallRecording = { [weak model] in model?.meetings.takingNotes != nil }
        self.dictation = dictation
        trayWidget.sendToCalls = { [weak model] url in model?.meetings.recordings.add(url) }

        // A dictation with nowhere to land: on the clipboard, and kept in its
        // history like every copy Airlock makes for the person.
        dictation.onCopyTranscript = { text in AirlockCopy.put(text) }
        dictation.onChooseInput = { [weak self] in self?.appWindow?.show(anchor: .microphoneInput) }
        dictation.onChooseLanguage = { [weak self] in self?.appWindow?.show(anchor: .language) }
        dictation.onShowTidySettings = { [weak self] in self?.appWindow?.show(anchor: .cleanup) }
        // Follows the sessions' working directories, so the git rows describe
        // exactly the checkouts agents are in.
        let repositoryWidget = RepositoryWidgetModel()
        self.repositoryWidget = repositoryWidget

        license.start()
        watchPlanLimits()
        watchPlan()
        // Meeting notes online ask the licence server with the licence's
        // token, on a plan that writes them (`PlanLimits.writesNotesOnline`).
        let cloudNotes = CloudNotesService.shared
        cloudNotes.plan = { [weak license] in license?.entitlement.snapshot ?? .free }
        cloudNotes.paymentLate = { [weak license] in license?.entitlement.isOverdue ?? false }
        cloudNotes.access = { [weak license] in license?.notesAccess }
        cloudNotes.freeTryAccess = { [weak license] in license?.freeTryAccess }
        cloudNotes.hasServer = { [weak license] in license?.hasServer ?? false }
        cloudNotes.start()
        // A Free call locked past its limit opens on Pro, and
        // goes at the end of its week (`CallUnlockService`).
        let unlock = CallUnlockService.shared
        unlock.plan = { [weak license] in license?.entitlement.snapshot ?? .free }
        unlock.access = { [weak license] in license?.unlockAccess }
        unlock.isHolding = { [weak model] in model?.meetings.isHolding($0) ?? true }
        unlock.onChanged = { [weak model] in model?.meetings.callsChangedOnDisk() }
        if !Self.isDemoMode { unlock.start() }
        // The voice model downloads by itself, on every plan
        // (`CallVoiceDownload`, started from `watchPlanLimits`), never while a
        // call is being written down.
        CallVoiceDownload.shared.isBusy = { [weak model] in model?.meetings.takingNotes != nil }
        CallVoiceDownload.prints.isBusy = { [weak model] in model?.meetings.takingNotes != nil }

        // Reads every integration's hook status once, here, rather than from a
        // SwiftUI body — see `AgentsWidgetModel.hookStatuses`.
        let agentsWidget = AgentsWidgetModel()
        self.agentsWidget = agentsWidget
        // For the Agents tab's "Claude usage stopped" card.
        agentsWidget.usage = usageConnection
        agentsWidget.wantsUsage = { [weak appearance, weak agentsWidget] in
            (appearance?.showsClaudeUsage ?? false) && (agentsWidget?.isEnabled ?? false)
        }
        agentsWidget.readsClaudeSignIn = { [weak appearance] in appearance?.readsClaudeSignIn ?? false }
        // Registers the gate hotkey. The controller wires `onGateHotkey` when it
        // is built below; a press before then finds a nil handler and does
        // nothing, which is the right nothing.
        agentsWidget.start()
        // The AI agents widget. Not in the demo, like the others.
        if !Self.isDemoMode, let desk = DeskAgentsPublisher(model: model, agents: agentsWidget) {
            deskAgents = desk
            desk.surface = { [weak appearance] in appearance?.shownSurface.desk ?? .black }
            desk.start()
        }

        // Array order is panel order WITHIN a placement; which strip a widget
        // lands in is the widget's own `placement`, and which tab its `tab`.
        let systemControls = SystemControlsModel()
        self.systemControls = systemControls
        systemControls.start()

        // Window layouts: the shortcuts (off unless chosen), the strip that
        // drops out of the notch for a window dragged up to it, the grid on a
        // window's green button, and a row in the menu bar's menu
        // (`makeStatusMenu`).
        WindowLayoutModel.shared.start()
        let windowDrag = WindowDragToNotch(model: .shared)
        self.windowDrag = windowDrag
        windowDrag.start()
        let windowButtonHover = WindowButtonHover(model: .shared)
        self.windowButtonHover = windowButtonHover
        windowButtonHover.start()

        WidgetArrangement.applyDashboardLayoutOnce()
        WidgetArrangement.applyHomeRowsLayoutOnce()
        var widgets: [any NotchWidget] = [
            AgentsWidget(model: model, agents: agentsWidget),
            RepositoryWidget(repository: repositoryWidget, agents: agentsWidget),
            WeekStripWidget(calendar: calendarWidget),
            CalendarWidget(calendar: calendarWidget,
                           onChooseCalendars: { [weak self] in self?.appWindow?.show(anchor: .calendars) }),
            CallsWidget(meetings: model.meetings),
        ]
        widgets += [
            // Order inside a placement is panel order, and the banner is the
            // headline: it sits above the rail, not under it.
            // Above the banner: a new person's first days, then gone.
            FirstStepsWidget(steps: .shared, dictation: dictation, calendar: calendarWidget,
                             clipboard: clipboardWidget, tray: trayWidget),
            MediaWidget(media: media),
            SystemControlsWidget(controls: systemControls),
            KeyMapWidget(dictation: dictation, clipboard: clipboardWidget, agents: agentsWidget,
                         tray: trayWidget),
            SoundWidget(sound: sound, output: audioOutput, appVolume: appVolume),
            BatteryWidget(battery: batteryWidget),
            SystemStatsWidget(system: systemWidget),
            TrayWidget(tray: trayWidget),
            ClipboardWidget(clipboard: clipboardWidget),
        ]
        let registry = WidgetRegistry(widgets: widgets)
        let notch = NotchController(model: model, media: media, calendar: calendarWidget,
                                    battery: batteryWidget, system: systemWidget, tray: trayWidget,
                                    clipboard: clipboardWidget, dictation: dictation,
                                    appearance: appearance,
                                    agents: agentsWidget, audioOutput: audioOutput,
                                    sound: sound, appVolume: appVolume,
                                    systemControls: systemControls,
                                    repository: repositoryWidget, license: license,
                                    registry: registry)
        self.notch = notch
        // What is set up, for the once-a-day count. Read when it is sent,
        // never stored.
        UsageCounts.shared.daySnapshot = { [weak license, weak agentsWidget, weak dictation, weak model] in
            .dayActive(plan: license?.entitlement.plan ?? .free,
                       widgetsOn: registry.widgets.filter { $0.isToggleable && $0.isEnabled }.count,
                       agentsConnected: agentsWidget?.connection.connected.count ?? 0,
                       dictationOn: dictation?.isEnabled ?? false,
                       callNotesOn: model?.meetings.isEnabled ?? false,
                       crashReportsOn: CrashReporter.shared.isEnabled)
        }
        // Card C4's scripted check, on the packaged app:
        //   open /Applications/Airlock.app --args --frame-loop 200
        // Started after a few seconds so the island has settled from launch.
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "--frame-loop") {
            let cycles = arguments.dropFirst(flag + 1).first.flatMap(Int.init) ?? 200
            Task { @MainActor [weak notch] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await notch?.runFrameLoop(cycles: cycles)
            }
        }

        // Constructed here, STARTED after the windows exist — see below. Nothing
        // reaches the network until `start()`, so building it early only means
        // the About pane has something to bind its switch to.
        let updater = UpdaterModel()
        self.updater = updater

        // One SettingsModel, two windows. Onboarding installs hooks through it,
        // so sharing is what keeps the settings window from disagreeing with
        // what the user just did in the first-run window.
        let settingsModel = SettingsModel(projectRoots: { [weak model] in
            model?.sessions.compactMap(\.cwd) ?? []
        })
        self.settingsModel = settingsModel
        // Installing hooks is what turns the agent surfaces on for someone who
        // came for the clipboard and stayed for the agents — so the derived
        // default has to be re-read the moment an install lands, not next launch.
        settingsModel.onHookStatusChange = { [weak agentsWidget, weak usageConnection, weak appearance] in
            agentsWidget?.refreshFromHooks()
            // Hooks arriving are also what makes the usage bridge possible.
            // Without this it would wait for the next launch, and the pane that
            // just said "not connected" would go on saying it.
            usageConnection?.sync(wantsUsage: appearance?.showsClaudeUsage ?? false)
        }
        settingsModel.onOpenPastCalls = { [weak model] in model?.meetings.showPastCalls() }
        // Reset, loading a settings file and Remove all end in a quit: the
        // same question a quit during call notes gets, asked before anything
        // is changed rather than after.
        settingsModel.mayQuit = { [weak model] in
            QuitQuestion.reply(takingNotes: model?.meetings.takingNotes) == .terminateNow
        }
        settingsModel.pastCallsFolder = {
            let store = MeetingStore()
            return await Task.detached(priority: .utility) {
                PastCallsFolder(holding: store.holding(), place: store.place())
            }.value
        }
        settingsModel.onShowCallsFolder = {
            let root = MeetingStore().root
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(root)
        }
        // The link to the agents failing is known to the app model; Settings
        // has its own, and says it over its "Connected" rows.
        settingsModel.agentLinkDown = model.agentLinkDown
        settingsModel.onRetryAgentLink = { [weak model] in model?.retryAgentLink() }
        model.onAgentLinkChange = { [weak settingsModel] down in settingsModel?.agentLinkDown = down }
        // The day-one card installs hooks without going through Settings.
        agentsWidget.onHooksInstalled = { [weak usageConnection, weak appearance] in
            usageConnection?.sync(wantsUsage: appearance?.showsClaudeUsage ?? false)
        }
        appWindow = AirlockWindowController(model: settingsModel, media: media,
                                             sound: sound, appVolume: appVolume,
                                             calendar: calendarWidget,
                                             battery: batteryWidget, system: systemWidget,
                                             tray: trayWidget, clipboard: clipboardWidget,
                                             dictation: dictation, appearance: appearance,
                                             agents: agentsWidget, repository: repositoryWidget,
                                             license: license, updater: updater,
                                             usage: usageConnection,
                                             controls: systemControls,
                                             usageAlerts: model.usageAlerts)
        // The calls are a page of the same window: the island's "Show",
        // "Call Notes…" and a call's notification all land there.
        appWindow?.calls = model.meetings.callsPage
        notch.onOpenSettings = { [weak self] in self?.appWindow?.show() }
        notch.onOpenAddOns = { [weak self] in self?.appWindow?.show(pane: .addOns) }
        appWindow?.islandPreview = { [weak notch] in notch?.preview() ?? AnyView(EmptyView()) }

        // Clicking a notification lands on the pane that fixes what it reported.
        //
        // The delegate is set here, alongside the window controller it needs,
        // rather than at the top of launch: Apple asks for it before the app
        // finishes launching, and this runs inside
        // `applicationDidFinishLaunching` well before any notification of ours
        // can be posted — every one of them is raised by a user action later.
        // A run with no app bundle has no center, and skips this.
        Notifications.center()?.delegate = notificationRouter
        Notifications.openSettings = { [weak self] pane, anchor in
            if let anchor { self?.appWindow?.show(anchor: anchor) } else { self?.appWindow?.show(pane: pane) }
        }
        // "Call notes ready" lands on that call's notes.
        Notifications.openCall = { [weak model] folder in model?.meetings.showCall(folder: folder) }
        // A waiting request's notification: Approve and Deny answer it like
        // the card; a click or Open shows the card.
        Notifications.registerRequestActions()
        Notifications.answerRequest = { [weak model] session, request, decision in
            model?.answerFromNotification(sessionID: session, requestID: request, decision: decision)
        }
        Notifications.openRequest = { [weak self] _ in self?.notch?.showAgents() }

        // Settings › Plans, never "whatever Settings page was open last": from
        // the notch's cards, the call notes' plan buttons and the overdue line.
        license.onShowPlans = { [weak self] keyField in
            if keyField { self?.appWindow?.show(anchor: .licenceKey) } else { self?.appWindow?.show(pane: .license) }
        }
        model.meetings.onShowPlans = { [weak license] in license?.showPlans(from: "call_notes") }
        license.purchase.onBegin = { plan, period in
            UsageCounts.shared.record(.checkoutOpened(plan, period))
        }

        // Free's reminders hear what the plan let go as it happens, and wait
        // for the panel to open: never during a call, never over a question.
        let reminders = license.reminders
        // Usage counts hear them too, by the name of the row in `PlanLimits`.
        model.meetings.onNotesStopped = { [weak reminders] keptUntil in
            reminders?.notesStopped(keptUntil: keptUntil)
            UsageCounts.shared.record(.freeLimitHit("notes_listen_for"))
        }
        reminders.callOn = { [weak model] in
            guard let model else { return false }
            return model.calls.call != nil || (model.meetings.isEnabled && model.meetings.inPersonCall != nil)
        }
        reminders.agentAsking = { [weak model] in
            model?.sessions.contains { session in
                let status = SessionCardText.pillStatus(of: session)
                return status == .needsAttention || status == .waitingQuestion
            } ?? false
        }
        reminders.uses = { [weak model] in
            model?.meetings.isEnabled == true ? [.callNotes] : []
        }
        reminders.panelTaken = { [weak notch] in notch?.panelIsTaken ?? false }
        reminders.onShown = { UsageCounts.shared.record(.reminderShown($0)) }
        reminders.onNotNow = { UsageCounts.shared.record(.reminderNotNow($0)) }
        reminders.listenToTheIsland()

        let onboardingModel = OnboardingModel(settings: settingsModel, calendar: calendarWidget,
                                              dictation: dictation, clipboard: clipboardWidget,
                                              agentsWidget: agentsWidget)
        onboardingModel.onReveal = { [weak notch] in notch?.reveal() }
        onboarding = OnboardingWindowController(model: onboardingModel)
        self.onboardingModel = onboardingModel

        // After the windows exist: a first-run update prompt must not race the
        // onboarding wizard for the screen.
        updater.start()

        dictation.start() // after the controller, so the listening hook is wired
        installStatusItem()
        // Before any window can open, since a window is where its shortcuts are
        // wanted.
        installMainMenu()

        // Argument as well as environment, for the same reason `--onboarding`
        // has both: `open` passes `--args` but drops the shell environment, so
        // the env form never reaches a bundled launch.
        if ProcessInfo.processInfo.environment["AIRLOCK_OPEN_SETTINGS"] != nil
            || ProcessInfo.processInfo.arguments.contains("--settings") {
            appWindow?.show()
        }
        // After the windows exist, so "Open Settings" has something to open —
        // and before onboarding, which a migrated install will not see anyway.
        presentPermissionNoticeIfNeeded()
        // Before setup can finish, so only a copy set up on an older build
        // starts with Home's tips closed.
        KeyMapTips.shared.settle(setUpAlready: OnboardingModel.hasCompletedSetup)
        let firstRun = presentOnboardingIfNeeded(settingsModel)
        let whatsNew = presentWhatsNewIfNeeded(isFirstRun: firstRun)
        let usageQuestion = presentUsageQuestionIfNeeded(panelTaken: firstRun || whatsNew)
        presentCrashQuestionIfNeeded(panelTaken: firstRun || whatsNew || usageQuestion)
    }

    /// The question about usage counts, once, for a copy that finished setup
    /// before counts existed (`UsageCounts.hasQuestionWaiting`); a new copy is
    /// asked on setup's first screen. Never over setup or a new version's
    /// card: "Got it" on that card brings it up instead
    /// (`NotchController.whatsNewGotIt`). Forced with `--args
    /// --usage-question`, which never marks it asked.
    /// - Returns: whether the question is now on screen.
    private func presentUsageQuestionIfNeeded(panelTaken: Bool) -> Bool {
        guard !Self.isDemoMode, NotchScreen.target != nil else { return false }
        if ProcessInfo.processInfo.arguments.contains("--usage-question") {
            notch?.showUsageQuestion(remember: false)
            return true
        }
        guard !panelTaken, UsageCounts.shared.hasQuestionWaiting else { return false }
        notch?.showUsageQuestion(remember: true)
        return true
    }

    /// The question about crash reports, after a run that ended unexpectedly
    /// (`CrashReporter.hasQuestionWaiting`). Last, and never over setup or a
    /// new version's card: it stays waiting for a launch that has the panel
    /// to itself. Forced with `--args --crash-question`, which never marks
    /// it asked, so it can be looked at in any build.
    private func presentCrashQuestionIfNeeded(panelTaken: Bool) {
        guard !Self.isDemoMode, NotchScreen.target != nil else { return }
        if ProcessInfo.processInfo.arguments.contains("--crash-question") {
            notch?.showCrashQuestion(remember: false)
            return
        }
        guard !panelTaken, CrashReporter.shared.hasQuestionWaiting else { return }
        notch?.showCrashQuestion(remember: true)
    }

    /// A new version's card, once (`WhatsNew`). After setup, which it never
    /// shows on top of: a new user is told the version is seen instead.
    /// Forced with `--args --whats-new` or `--whats-new-sample`, which never
    /// mark it seen.
    /// - Returns: whether the card is now on screen.
    @discardableResult
    private func presentWhatsNewIfNeeded(isFirstRun: Bool) -> Bool {
        guard !Self.isDemoMode else { return false }
        let forced = WhatsNewLaunch.forcedCard
        guard let card = forced ?? WhatsNewLaunch.cardForLaunch(isFirstRun: isFirstRun) else { return false }
        // No panel to open (a shut lid with the monitor fallback off): left
        // unseen, so the next launch with a panel shows it.
        guard NotchScreen.target != nil, let notch else { return false }
        notch.showWhatsNew(card, remember: forced == nil)
        return true
    }

    /// Sample sessions instead of live ones, and no first-run wizard in the way.
    ///
    /// Argument as well as environment, for the reason recorded on
    /// `--onboarding`: `open` passes `--args` but drops the shell environment,
    /// so the env form alone is unreachable in a packaged build — which is
    /// where the panel is worth looking at.
    static var isDemoMode: Bool {
        let process = ProcessInfo.processInfo
        return process.environment["AIRLOCK_DEMO"] != nil
            || process.arguments.contains("--demo")
    }


    /// The app is `LSUIElement`, so a launch that opens nothing looks to a new
    /// user exactly like a launch that failed. This is the one moment where
    /// interrupting unasked is the kind thing to do.
    ///
    /// It interrupts *in the panel*. Step one's whole job is "the app is up
    /// there", and a window explaining the notch is still explaining it
    /// somewhere else — where the panel wizard is the thing it is describing,
    /// with the tab strip live above it. The menu bar's "Setup Guide…" opens
    /// it there too; the window is only the fallback below.
    ///
    /// Skipped under demo mode, which exists for screenshots and dev runs where
    /// a wizard is purely in the way.
    /// - Returns: whether setup opened.
    @discardableResult
    private func presentOnboardingIfNeeded(_ settingsModel: SettingsModel) -> Bool {
        let process = ProcessInfo.processInfo
        guard !Self.isDemoMode else { return false }
        // The Home "Try these" card starts with a first run; this starts it
        // again on a Mac that has long had Airlock:
        //   open output/package/Airlock.app --args --try-these
        if process.arguments.contains("--try-these") { FirstStepsModel.shared.begin() }
        settingsModel.refresh()
        // Forced two ways because the honest path to seeing this window is to be
        // a new user, and the developer never is. The argument form is the one
        // that works on a bundle — `open` goes through LaunchServices, which
        // passes `--args` but drops the shell environment:
        //   open output/package/Airlock.app --args --onboarding
        let forced = process.environment["AIRLOCK_ONBOARDING"] != nil
            || process.arguments.contains("--onboarding")
        guard forced || OnboardingModel.shouldPresentAtLaunch(settings: settingsModel)
        else { return false }
        // Falls back to the window if there is no panel to run in — a shut lid
        // with the external-display fallback off leaves nowhere to draw, and a
        // first run that silently does nothing is the exact failure this
        // function exists to prevent.
        onboardingModel?.beganFirstRun()
        FirstStepsModel.shared.begin()
        if let onboardingModel, NotchScreen.target != nil {
            notch?.beginOnboarding(onboardingModel)
        } else {
            onboarding?.show()
        }
        return true
    }


    /// Brings an agentic-notch install across to Airlock.
    ///
    /// Copies rather than moves, and never overwrites — see `IdentityMigration`.
    /// The legacy directories stay exactly where they are, so a user who hits a
    /// problem still has every byte of their old state.
    ///
    /// Hooks are handled by `refreshStagedHook` immediately afterwards rather
    /// than here: the installers recognise commands under BOTH identities, so an
    /// existing install still reads as installed, and restaging rewrites it to
    /// `~/.airlock/bin/airlock-hook`. Copying `~/.agentic-notch/bin` across is
    /// not enough — the binary inside it has been renamed, and the command in
    /// settings.json still names the old one.
    private func migrateFromLegacyIdentity() {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Application Support")

        let candidates = IdentityMigration.standardCandidates(
            home: home, applicationSupport: support)
        let plan = IdentityMigration.plan(candidates: candidates) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        let copied = IdentityMigration.perform(plan)
        if !copied.isEmpty {
            Log.migration.notice(
                "migrated \(copied.count, privacy: .public) director\(copied.count == 1 ? "y" : "ies", privacy: .public) from agentic-notch")
        }

        // Preferences follow the bundle identifier, so the new identity starts
        // with none of them — every toggle back to default, and the wizard again
        // for someone who finished it months ago.
        let moved = IdentityMigration.migrateDefaults(
            fromDomain: IdentityMigration.Legacy.bundleIdentifier, into: .standard)
        if moved > 0 { Log.migration.notice("carried over \(moved, privacy: .public) preference(s)") }

        // Only when something actually came across. A genuinely new install has
        // nothing to re-grant and must never be shown the notice.
        if !copied.isEmpty || moved > 0 {
            IdentityMigration.flagPermissionReview(in: .standard)
        }

        repointLegacyHooks()
    }

    /// Says out loud that the rename reset macOS permissions.
    ///
    /// Justified in an `LSUIElement` app for the same reason the first-run window
    /// is: the alternative is four unrelated features going quiet at once with
    /// nothing on screen connecting them. The calendar simply shows no events —
    /// which is how this was actually reported, as "not syncing properly" rather
    /// than as a permission problem, because that is genuinely what it looks
    /// like.
    ///
    /// Shown once and then cleared whatever the answer is, including "Later".
    /// A window of Airlock's own rather than a system alert: it names every
    /// permission Settings lists (`PermissionsAgainView`).
    private func presentPermissionNoticeIfNeeded() {
        guard IdentityMigration.needsPermissionReview(in: .standard) else { return }
        IdentityMigration.clearPermissionReview(in: .standard)

        let notice = PermissionsAgainWindowController()
        permissionsAgain = notice
        notice.show { [weak self] in
            self?.appWindow?.show(pane: .permissions)
        }
    }

    /// Rewrites hook commands that still name the old binary.
    ///
    /// Copying state is not enough, and this is the failure it would otherwise
    /// leave behind: the installed command still says
    /// `~/.agentic-notch/bin/agentic-notch-hook`, and that file still exists and
    /// still runs. It is the OLD binary, so it connects to the OLD socket path —
    /// which nothing is listening on any more. Every hook would fire, succeed,
    /// and reach nobody. Silent, and indistinguishable from the app being shut.
    ///
    /// Goes through the ordinary installer, so managed entries are replaced
    /// rather than duplicated, and the status-line chain is preserved exactly as
    /// a normal reinstall preserves it.
    private func repointLegacyHooks() {
        guard let source = HookBinaryStager.locateSourceHook(near: Bundle.main.executableURL),
              let staged = try? HookBinaryStager.stage(from: source) else { return }

        // The Claude status line first, because nothing else reaches it. It is
        // installed by the setup CLI rather than by an `AgentIntegration`, so
        // the registry loop below walks straight past it — which left it the one
        // entry in settings.json still naming the old binary after everything
        // else had been re-pointed. It feeds the rate-limit figures, so a stale
        // one keeps writing usage into the old Application Support directory and
        // the KPI in the notch quietly ages out.
        //
        // `install` re-reads and preserves whatever status line was chained, so
        // this is the same operation a normal reinstall performs.
        let statusLine = ClaudeStatusLineInstaller()
        if statusLine.isInstalled(),
           let text = try? String(contentsOf: statusLine.configURL, encoding: .utf8),
           text.contains(IdentityMigration.Legacy.hookBinary) {
            do {
                try statusLine.install(bridgeBinaryPath: staged.path)
                Log.app.notice("re-pointed the Claude status line at the renamed binary")
            } catch {
                Log.app.error(
                    "could not re-point the status line — \(error.localizedDescription, privacy: .private)")
            }
        }

        for integration in AgentRegistry.shared.all {
            let installer = integration.installer
            guard installer.status().hasOurEntries,
                  let text = try? String(contentsOfFile: installer.configPath, encoding: .utf8),
                  text.contains(IdentityMigration.Legacy.hookBinary) else { continue }
            do {
                try installer.install(hookBinaryPath: staged.path)
                Log.app.notice(
                    "re-pointed \(integration.kind.displayName, privacy: .public) hooks at the renamed binary")
            } catch {
                // Fail open, like the hooks themselves: a stale hook reaches
                // nothing, which is exactly what an un-migrated install already
                // was. Refusing to launch over it would be worse.
                Log.app.error(
                    "could not re-point \(integration.kind.displayName, privacy: .public) hooks — \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Puts the hook program back when an agent's settings still run it and
    /// the file has gone (a cleaner app, a tidied home folder). Without it
    /// every hook fails open and no session shows. Only ever restores what was
    /// connected; when this build has no copy to restore from, the rows read
    /// "Not connected" and Connect is the way back (`connectionStatus`).
    private func restoreMissingHook() {
        let pointed = AgentRegistry.shared.all.flatMap { $0.installer.hookProgramPaths() }
        do {
            if try HookBinaryStager.restoreIfMissing(near: Bundle.main.executableURL, pointedAtBy: pointed) {
                Log.app.notice("restored the staged hook binary, which had gone missing")
            }
        } catch {
            Log.app.error("could not restore the staged hook — \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Keeps an installed hook in step with this build, silently.
    ///
    /// No prompt and no button, because which binary the hook command points at
    /// is an implementation detail — there is no version of this a user should
    /// have to think about, and "your hooks are stale" is not a sentence anyone
    /// can act on. It only ever touches a file that already exists.
    ///
    /// Failure is non-fatal by the same logic that makes hooks fail open: a
    /// stale hook still works, and an app that refuses to launch over a file
    /// copy would be worse than the drift it is fixing.
    private func refreshStagedHook() {
        do {
            if try HookBinaryStager.refreshIfInstalled(near: Bundle.main.executableURL) {
                Log.app.notice("refreshed the staged hook binary to match this build")
            }
        } catch {
            Log.app.error("could not refresh the staged hook — \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Subscribes an installed hook to the events added since it was written —
    /// PermissionRequest was the first — silently, for the reason
    /// `refreshStagedHook` is silent: which events Airlock hears is not
    /// something anyone should have to know, let alone fix by reinstalling.
    /// Without it, an install from before an event never hears it.
    ///
    /// After `repointLegacyHooks`, which rewrites a pre-rename install whole.
    /// Only ever adds Airlock's own entries to a file that already has some,
    /// and failure leaves the install working exactly as it did.
    private func upgradeInstalledHooks() {
        let installers = AgentRegistry.shared.all.map { (agent: $0.kind, installer: $0.installer) }
        for outcome in HookUpgrade.run(installers) {
            if let failure = outcome.failure {
                Log.app.error(
                    "could not add new hook events for \(outcome.agent.displayName, privacy: .public) — \(failure, privacy: .private)")
            } else if !outcome.added.isEmpty {
                Log.app.notice(
                    "subscribed \(outcome.agent.displayName, privacy: .public) hooks to \(outcome.added.joined(separator: ", "), privacy: .public)")
            }
        }
    }

    /// The menu bar mark: the app icon reduced to what survives at 18 points.
    ///
    /// It replaces a literal `◐` character left over from the scaffold, which
    /// read as a half-filled circle because that is exactly what it was — a
    /// placeholder nobody had gone back for.
    ///
    /// **A template image, not a coloured one.** `isTemplate` hands macOS the
    /// alpha and lets it do the tinting, which is the only way the mark stays
    /// right in a light menu bar, a dark one, and inverted while the menu is
    /// open. A drawn-in-cyan icon would be correct in exactly one of those.
    ///
    /// The menu bar mark: the bloub, eyes knocked OUT rather than filled over.
    ///
    /// **This is the one place the source artwork's mask actually matters.** In
    /// the panel the eyes are two plain fills, because a template image is the
    /// only surface where that will not do — it carries one colour plus alpha, so
    /// light can exist only as absence. Fill the eyes here and they vanish into
    /// the body the moment macOS tints the image.
    ///
    /// Drawn into a FLIPPED context on purpose. The eye poses are in the source
    /// artwork's space, which is y-down like SwiftUI and unlike AppKit; taking
    /// the default y-up context puts every eye below the centre line instead of
    /// above it, which reads as a different character rather than as a bug.
    ///
    /// `.attentive` because the mark is the app's identity and has to hold one
    /// face: it has the widest eyes of the plausible ones (~1.8pt at this size,
    /// where the chamber's lamp needed 2.1pt to survive antialiasing), and it is
    /// the same face the island wears while a session works, so the menu bar and
    /// the notch agree.
    private static func statusMark() -> NSImage {
        let size = NSSize(width: 17, height: 17)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // Barely inset. The body is landscape (193×167 in source units) so it
            // fills the width and centres in the height on its own.
            let box = rect.insetBy(dx: 0.5, dy: 0.5)
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(BloubBody().path(in: box).cgPath)
            context.fillPath()

            context.setBlendMode(.destinationOut)
            context.addPath(BloubEyes(expression: .attentive).path(in: box).cgPath)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Test-only door onto `statusMark()`; the menu bar's own compositing is
    /// the only way to see whether the knockout survived.
    static func statusMarkForPreview() -> NSImage { statusMark() }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.statusMark()
        item.button?.toolTip = "Airlock"
        item.menu = makeStatusMenu()
        statusItem = item
    }

    /// The status item's menu. Built apart from the item so a test can open
    /// it without putting anything in the menu bar.
    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        // No key equivalent. A status-menu one only fires while that menu is
        // already open, so ⌘T here advertised a shortcut the app did not have —
        // and promoting it to a real global hotkey would be worse, since ⌘T is
        // New Tab in every app on this Mac. ⌘, and ⌘Q below are the exception
        // because `installMainMenu` claims them properly.
        menu.addItem(makeItem(String(localized: "Show / Hide Panel"), #selector(togglePanel), ""))
        // Every layout and its shortcut, for the window in front. Above
        // Settings so the call rows keep their place right after it; shown
        // only while window layouts are on (`menuNeedsUpdate`).
        let layouts = NSMenuItem(title: String(localized: "Window Layouts"), action: nil, keyEquivalent: "")
        layouts.submenu = windowLayoutsMenu.makeMenu()
        layouts.tag = Self.windowLayoutsMenuTag
        menu.addItem(layouts)
        menu.addItem(makeItem(String(localized: "Settings…"), #selector(openSettings), ","))
        // Every call's notes, whenever, not only the one the island offers
        // as it ends. Shown only while call notes are on (`menuNeedsUpdate`).
        let callNotes = makeItem(String(localized: "Call Notes…"), #selector(openCallNotes), "")
        callNotes.tag = Self.callNotesMenuTag
        menu.addItem(callNotes)
        // Notes of a meeting in the room, with no call, or "Stop Notes"
        // while notes are taken. Same rule as the row above.
        let handNotes = makeItem(String(localized: "Take Notes"), #selector(pressNotesButton), "")
        handNotes.tag = Self.handNotesMenuTag
        menu.addItem(handNotes)
        // Notes from a recording somebody already has. Same rule again.
        let addRecording = makeItem(String(localized: "Add Recording…"), #selector(addRecording), "")
        addRecording.tag = Self.addRecordingMenuTag
        menu.addItem(addRecording)
        // On Free, the one way to Pro that is always there: the reminders
        // and the notes window's buttons show only after a limit is met.
        // Under the call rows, so "Call Notes…" keeps its place after
        // Settings; with call notes off it is the row after Settings.
        // Shown only on Free (`menuNeedsUpdate`).
        let upgrade = makeItem(String(localized: "Upgrade to Pro…"), #selector(openPlans), "")
        upgrade.tag = Self.upgradeMenuTag
        menu.addItem(upgrade)
        // Findable again on purpose: "walk me through it" is the first thing
        // anyone asks for support, and re-running setup should not require
        // deleting a preference key.
        menu.addItem(makeItem(String(localized: "Setup Guide…"), #selector(openOnboarding), ""))
        // The menu bar's Help menu is drawn only while a window is open, and
        // this menu is the one that is always there.
        let help = NSMenuItem(title: String(localized: "Help"), action: nil, keyEquivalent: "")
        help.submenu = makeHelpMenu()
        menu.addItem(help)
        // Only in a real bundle: `swift run` has nothing to update, and a menu
        // item that cannot work is worse than one that is not there.
        if updater?.isAvailable == true {
            menu.addItem(makeItem(String(localized: "Check for Updates…"), #selector(checkForUpdates), ""))
        }
        // Demo runs only. Sample sessions are a screenshot and dev-run tool, and
        // seeding four invented agents into somebody's real notch is not a
        // feature — it shipped in the menu of every packaged build regardless.
        if Self.isDemoMode {
            menu.addItem(makeItem(String(localized: "Seed Demo Session"), #selector(seedDemo), "d"))
        }
        menu.addItem(.separator())
        menu.addItem(makeItem(String(localized: "Quit Airlock"), #selector(quit), "q"))
        // Rows that depend on a setting are settled each time the menu opens
        // (`menuNeedsUpdate`).
        menu.delegate = self
        return menu
    }

    /// Marks "Call Notes…", so `menuNeedsUpdate` can find it wherever other
    /// rows have pushed it. Any tag but 0, which every other row has.
    static let callNotesMenuTag = 1

    /// Shows "Call Notes…" only while call notes are on, as the Voice page
    /// shows its call rows only then.
    static func showCallNotes(in menu: NSMenu, when on: Bool) {
        menu.items.first { $0.tag == callNotesMenuTag }?.isHidden = !on
    }

    /// Marks "Take Notes" / "Stop Notes", for `menuNeedsUpdate`.
    static let handNotesMenuTag = 2

    /// Names the notes row after what it does now (`MeetingNotesFlow.handButton`),
    /// and hides it while call notes are off (nil) or the last notes are
    /// still being written.
    static func showHandNotes(in menu: NSMenu, as button: MeetingNotesFlow.HandButton?) {
        guard let item = menu.items.first(where: { $0.tag == handNotesMenuTag }) else { return }
        let title = button.flatMap(handNotesTitle)
        item.isHidden = title == nil
        if let title { item.title = title }
    }

    static func handNotesTitle(_ button: MeetingNotesFlow.HandButton) -> String? {
        switch button {
        case .takeNotes, .takeNotesOfCall: String(localized: "Take Notes")
        case .stop: String(localized: "Stop Notes")
        case .busy: nil
        }
    }

    /// Marks "Add Recording…", for `menuNeedsUpdate`.
    static let addRecordingMenuTag = 4

    /// Shows "Add Recording…" only while call notes are on. While one is
    /// being read it says so, and opens the window on it.
    static func showAddRecording(in menu: NSMenu, when on: Bool, reading: Bool) {
        guard let item = menu.items.first(where: { $0.tag == addRecordingMenuTag }) else { return }
        item.isHidden = !on
        item.title = reading ? String(localized: "Reading a Recording…") : String(localized: "Add Recording…")
    }

    /// Marks "Window Layouts", for `menuNeedsUpdate`.
    static let windowLayoutsMenuTag = 6

    /// Marks "Upgrade to Pro…", for `menuNeedsUpdate`.
    static let upgradeMenuTag = 5

    /// Shows "Upgrade to Pro…" only on Free. Pro change plan in
    /// Settings › Plans, like everybody, without a row asking them to.
    static func showUpgrade(in menu: NSMenu, onFree: Bool) {
        menu.items.first { $0.tag == upgradeMenuTag }?.isHidden = !onFree
    }

    /// A plan change reaches what it limits at once, not at the next launch:
    /// a call held past Free's limit is looked at again. The voice model is
    /// fetched on every plan, if it isn't here. None of it takes away
    /// anything open.
    ///
    /// Re-arms itself: `withObservationTracking` fires once per change.
    private func watchPlanLimits() {
        guard let license else { return }
        let limits = withObservationTracking {
            license.entitlement.limits
        } onChange: { [weak self] in
            Task { @MainActor in self?.watchPlanLimits() }
        }
        guard limits != planLimits else { return }
        let first = planLimits == nil
        planLimits = limits
        if !first {
            Task { await CallUnlockService.shared.look() }
            // Calls that waited for a late payment are written once it
            // clears, and stop waiting if the plan went to Free.
            CloudNotesService.shared.redoWaiting()
        }
        if !Self.isDemoMode {
            CallVoiceDownload.shared.startSoon()
            CallVoiceDownload.prints.startSoon()
        }
    }

    /// The plan at the last look, so usage counts hear a change and not the
    /// first read at launch.
    private var countedPlan: AirlockPlan?

    private func watchPlan() {
        guard let license else { return }
        let plan = withObservationTracking {
            license.entitlement.plan
        } onChange: { [weak self] in
            Task { @MainActor in self?.watchPlan() }
        }
        defer { countedPlan = plan }
        guard let before = countedPlan, before != plan else { return }
        UsageCounts.shared.record(.planChanged(from: before, to: plan))
    }


    /// Help: what's new, the website, the list of what Airlock does, and the
    /// address that reaches a person. Built twice, for the status item's menu and
    /// the menu bar, because a menu can belong to only one parent.
    ///
    /// Each row opens the browser or the mail app when chosen, and nothing
    /// is fetched before that.
    func makeHelpMenu() -> NSMenu {
        let help = NSMenu(title: String(localized: "Help"))
        // The new version's card shows once, and closing the panel on it for
        // any reason (the gear, a shortcut) counts as read. This brings it back.
        help.addItem(makeItem(String(localized: "What's New in Airlock"), #selector(showWhatsNewAgain), ""))
        help.addItem(.separator())
        help.addItem(makeItem(String(localized: "Airlock Website"), #selector(openWebsite), ""))
        // The home page's tiles, one per feature with a page of its own.
        help.addItem(makeItem(String(localized: "What Airlock Can Do"), #selector(openAllFeatures), ""))
        help.addItem(.separator())
        help.addItem(makeItem(String(localized: "Email \(HelpLinks.email)"), #selector(emailUs), ""))
        // For mail written in a browser: without a mail app set up, the row
        // above opens Mail's account setup instead.
        help.addItem(makeItem(String(localized: "Copy Email Address"), #selector(copyEmailAddress), ""))
        return help
    }

    @objc private func openWebsite() { NSWorkspace.shared.open(HelpLinks.website) }

    /// This version's card in the notch again, never written down as seen.
    /// With no panel to open it in (a shut lid, the monitor fallback off), or
    /// setup or another card holding the panel, the website's list of changes
    /// opens instead, at this version.
    @objc private func showWhatsNewAgain() {
        let version = WhatsNewLaunch.runningVersion
        if let card = WhatsNew.cardToReopen(version: version),
           NotchScreen.target != nil, let notch, !notch.panelIsTaken {
            notch.showWhatsNew(card, remember: false)
            return
        }
        NSWorkspace.shared.open(WhatsNew.changelogURL(for: version))
    }
    @objc private func openAllFeatures() { NSWorkspace.shared.open(HelpLinks.allFeatures) }
    @objc private func emailUs() { NSWorkspace.shared.open(HelpLinks.emailURL) }

    @objc private func copyEmailAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(HelpLinks.email, forType: .string)
    }

    private func makeItem(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// The main menu — drawn in the menu bar only while a full window of ours
    /// is open, and needed at every other moment too.
    ///
    /// `NSApplication` dispatches command-key equivalents through `mainMenu`,
    /// and only through it. With none installed, ⌘V did nothing in ANY text
    /// field the app has: the licence key box whose own copy says "paste it
    /// instead", the policy rule field, both dictation prompt editors. Nothing
    /// was broken about those fields — the command had nowhere to be handled.
    ///
    /// ⌘, and ⌘W come along for free, and the second one was a stated promise:
    /// `OnboardingWindowController` counts ⌘W as one of the ways its window
    /// closes.
    ///
    /// It changes nothing about activation. At rest the policy is
    /// `.accessory` and no menu bar is drawn; while a full window is open or
    /// minimised Airlock is an ordinary app and these menus are in the menu
    /// bar (`DockPresenceController`). The notch panel remains a
    /// non-activating panel either way, so its shortcuts reach this menu only
    /// while it holds the keyboard for typing.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Airlock")
        appMenu.addItem(makeItem(String(localized: "Settings…"), #selector(openSettings), ","))
        appMenu.addItem(makeItem(String(localized: "Setup Guide…"), #selector(openOnboarding), ""))
        appMenu.addItem(.separator())
        // No Hide item, and therefore no ⌘H. Hiding is safe now: every panel
        // that must stay (the notch, the drop catcher, the window beside a
        // live call, the guide's overlays) has `canHide = false`, because
        // `NSApplication.hide(_:)` orders out every window that allows it and
        // the kit's state machine never orders its panel back in. And the
        // Dock icon offers Hide whenever there is a window to hide. A ⌘H here
        // would add only a way to hide the windows from inside the notch,
        // whose search field takes the keyboard while you are in another app.
        appMenu.addItem(makeItem(String(localized: "Quit Airlock"), #selector(quit), "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: String(localized: "Edit"))
        // Untargeted on purpose: these travel the responder chain to whatever
        // field editor is first responder, which is the only thing that knows
        // what "copy" means right now.
        edit.addItem(NSMenuItem(title: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: String(localized: "Delete"), action: #selector(NSText.delete(_:)), keyEquivalent: ""))
        edit.addItem(NSMenuItem(title: String(localized: "Select All"),
                                action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: String(localized: "Window"))
        window.addItem(NSMenuItem(title: String(localized: "Close"),
                                  action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        window.addItem(NSMenuItem(title: String(localized: "Minimise"),
                                  action: #selector(NSWindow.performMiniaturize(_:)),
                                  keyEquivalent: "m"))
        windowItem.submenu = window
        // Not handed to AppKit as `windowsMenu`: that would have it keep a list
        // of our windows in there, and the notch panel is not a window anyone
        // should be offered by name. The two shortcuts are the whole point.
        main.addItem(windowItem)

        // Handed to AppKit as `helpMenu`, unlike Window: it sits last and gets
        // the search field every Mac app's Help menu has.
        let helpItem = NSMenuItem()
        let help = makeHelpMenu()
        helpItem.submenu = help
        main.addItem(helpItem)
        NSApp.helpMenu = help

        NSApp.mainMenu = main
    }

    /// Every quit comes through here, whichever menu, key or Dock item
    /// started it. While call notes are being taken it asks first
    /// (`QuitQuestion`); at any other time it says yes at once, as it always
    /// has.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        QuitQuestion.reply(takingNotes: model?.meetings.takingNotes)
    }

    /// A click on the Dock icon, or Airlock opened again from Finder or
    /// Spotlight while it runs. `hasVisibleWindows` is no help: the notch
    /// panel is always a visible window. So the full windows are asked
    /// instead, and a minimised one comes back; with none, the Airlock
    /// window opens where it was left, calls or a Settings page.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !DockPresenceController.shared.reopen() { appWindow?.showWhereLeft() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // This run ended the way a run should, so the next launch does not
        // ask about crash reports. See `CleanExitMarker`.
        CrashReporter.shared.noteCleanExit()
        // Counts still waiting go to a file and are sent after the next launch.
        UsageCounts.shared.willQuit()
        model?.persistNow()
        // Saves are debounced by a second, so a quit inside that second would
        // otherwise lose whatever you last copied — or the last gate answered.
        clipboardWidget?.persistNow()
        model?.persistGateLogNow()
    }

    @objc private func togglePanel() { notch?.toggle() }
    @objc private func openSettings() { appWindow?.show() }
    @objc private func openPlans() { license?.showPlans(from: "menu_bar") }
    @objc private func openCallNotes() { model?.meetings.showPastCalls() }
    @objc private func pressNotesButton() { model?.meetings.pressHandButton() }
    @objc private func addRecording() { model?.meetings.addRecording() }
    /// "Setup Guide…" — the same setup a first run gets, in the notch, from
    /// the first step. The owner preferred it there to a window (2026-10-08).
    ///
    /// Only one surface at a time: both drive the same model, so a window left
    /// up beside the notch copy would be two live views on one wizard, each
    /// stepping the other. The window is still the fallback when there is no
    /// panel to run in, for the reason `presentOnboardingIfNeeded` gives.
    @objc private func openOnboarding() {
        guard let onboardingModel, NotchScreen.target != nil else {
            notch?.endOnboarding()
            onboarding?.showFromStart()
            return
        }
        onboarding?.close()
        onboardingModel.restart()
        notch?.beginOnboarding(onboardingModel)
    }
    @objc private func checkForUpdates() { updater?.checkForUpdates() }
    @objc private func seedDemo() { model?.seedDemo() }
    @objc private func quit() { NSApp.terminate(nil) }
}

extension AppDelegate: NSMenuDelegate {
    /// Settles the status menu just before it shows. Call notes being on is
    /// read here rather than watched: the menu is the only place the row
    /// shows, and nobody sees the menu closed.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let notesOn = model?.meetings.isEnabled ?? false
        Self.showCallNotes(in: menu, when: notesOn)
        Self.showHandNotes(in: menu, as: notesOn ? model?.meetings.handButton : nil)
        Self.showAddRecording(in: menu, when: notesOn, reading: model?.meetings.recordings.isBusy ?? false)
        Self.showUpgrade(in: menu, onFree: license?.entitlement.plan == .free)
        menu.items.first { $0.tag == Self.windowLayoutsMenuTag }?.isHidden = !WindowLayoutModel.shared.isEnabled
    }
}
