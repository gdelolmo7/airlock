import SwiftUI
import AirlockCore

/// The Dictation page, and the Meeting notes page: two add-ons that share a
/// microphone, the language they listen for and the words they know, so one
/// type draws both (`Part`).
///
/// Dictation: the key, the language, tidying, music, and whether macOS has
/// allowed it all. Meeting notes: the language on calls, past calls, where
/// notes are written and telling voices apart. Everything else, and every
/// explanation longer than a line, is behind "More options". The page used to
/// open on a paragraph under every switch, which is how a settings window
/// tells a stranger it was not written for them.
///
/// The language picker is not a nicety. `Locale.current` on the machine this was
/// built on reads `en_US@rg=eszzzz` — US language, Spain region — which resolves
/// to an English model and then transcribes spoken Spanish into English-sounding
/// nonsense. Nothing in a region subtag can say which language you intend to
/// *speak*, so it has to be asked.
struct DictationPane: View {
    enum Part { case dictation, meetingNotes }

    let part: Part
    @AppStorage(AdvancedSwitch.key) private var advanced = false
    /// Call notes: on unless switched off here. Their other rows show only
    /// while they are on.
    @AppStorage(MeetingNotesModel.enabledKey) private var callNotesOn = MeetingNotesModel.onByDefault
    /// "Always": notes start by themselves on every call. Turned on by
    /// "Always" on a call; this is where it is turned off (review CALL-20).
    @AppStorage(MeetingNotesModel.autoStartKey) private var everyCall = false
    @AppStorage(CallLanguage.primaryKey) private var callLocale = ""
    @AppStorage(CallLanguage.secondaryKey) private var callSecondaryLocale = ""
    /// On unless turned off. The voice model downloads by itself while
    /// it is on (`CallVoiceDownload`).
    @AppStorage(CallVoiceModel.enabledKey) private var callVoicesOn = true
    /// "Remember voices": off until turned on. Off forgets everyone.
    @AppStorage(VoicePrintModel.rememberKey) private var remembersVoices = false
    /// Notes online: on unless the hidden switch says false. Their row shows
    /// only then, and only for a subscriber.
    @AppStorage(CloudNotesService.enabledKey) private var cloudNotesOn = CloudNotesService.onByDefault
    /// "Write notes online", three ways: nil until touched, which counts
    /// as on (`CloudNotesSetting.isOn`).
    @AppStorage(CloudNotesService.settingKey) private var notesOnline: Bool?
    /// The sound when notes start listening: on until turned off.
    @AppStorage(CallNotesCues.soundKey) private var notesStartSound = true
    @Bindable private var cues = CallNotesCues.shared
    @Environment(DictationModel.self) private var dictation
    /// Optional so the state gallery can draw the page without the window.
    @Environment(SettingsModel.self) private var settings: SettingsModel?
    /// Optional for the same reason.
    @Environment(LicenseModel.self) private var license: LicenseModel?

    @State private var editingCleanup = false
    /// A Claude key is saved (`OwnKeyStore`): read when the page opens and
    /// when one is saved or removed, never in the state gallery.
    @State private var ownKeySaved = false
    /// What the meetings folder holds, once read; nil until then.
    @State private var pastCallsFolder: PastCallsFolder?
    @State private var moreOptions: Bool
    /// Whether Allow has been pressed here for Input Monitoring, and for
    /// Accessibility. Allow opens the list in System Settings
    /// (`PermissionSwitch`), so after it the row says what to do there.
    @State private var triedRequesting = false
    @State private var triedAccessibility = false
    /// Every language a call can be heard in, dictation's own among them
    /// (`CallListeners`): asked when the page opens, unless given.
    @State private var callListeners: CallListeners
    private let asksCallListeners: Bool

    /// Rows that live behind "More options": a link to one opens them first,
    /// or it would scroll to a row that is not there.
    static let anchorsInMoreOptions: Set<SettingsAnchor> = [.microphoneInput]

    /// `callListeners`, when set, stands in for asking the Mac: the state
    /// gallery's pictures do not wait on it.
    /// Stands in for the words typed under "Words to know", which the page
    /// counts, for the state gallery's pictures.
    private let knownWords: [String]?
    /// Stands in for the voice model's download, for the state gallery's
    /// pictures, which never start one.
    private let voiceDownload: CallVoiceDownload.State?
    /// With it: the network a stand-in download is waiting on.
    private let voiceHold: VoiceDownloadHold?
    /// Stands in for the people this Mac remembers by voice, for the same
    /// pictures, so none shows this Mac's own.
    private let rememberedPeople: [VoiceBook.Who]?

    init(part: Part = .dictation, moreOptions: Bool = false, callListeners: CallListeners? = nil,
         knownWords: [String]? = nil, voiceDownload: CallVoiceDownload.State? = nil,
         voiceHold: VoiceDownloadHold? = nil,
         rememberedPeople: [VoiceBook.Who]? = nil) {
        self.part = part
        _moreOptions = State(initialValue: moreOptions)
        _callListeners = State(initialValue: callListeners ?? .none)
        asksCallListeners = callListeners == nil
        self.knownWords = knownWords
        self.voiceDownload = voiceDownload
        self.voiceHold = voiceHold
        self.rememberedPeople = rememberedPeople
    }

    var body: some View {
        Group {
            switch part {
            case .dictation: dictationPage
            case .meetingNotes: meetingNotesPage
            }
        }
        .sheet(isPresented: $editingCleanup) {
            CleanupInstructionsSheet(dictation: dictation) { editingCleanup = false }
        }
    }

    // The add-on page re-measures the hold key on the way back from System
    // Settings, and while it sits beside this page: Input Monitoring is
    // granted outside this process, with nothing to observe, and rebuilding
    // the taps is what makes a granted permission take effect.
    private var dictationPage: some View {
        AddOnPage(.dictation, subtitle: String(localized: "Hold a key, talk, and your words are typed."),
                  learnMore: SettingsPane.voice.learnMore, moreOptions: $moreOptions,
                  anchorsInMoreOptions: Self.anchorsInMoreOptions, showsMissing: false) {
            keyRows
            languageRow
            speechModelLine
            LookGroupLabel("While you talk")
            tidyRow
            LookToggleRow("Pause music while I talk", isOn: Bindable(dictation).pausesMusic)
                .settingsAnchor(.pauseMusic)
            LookToggleRow("Tap the key to start and stop", isOn: Bindable(dictation).tapToLock)
                .settingsAnchor(.tapToLock)
            LookToggleRow("Play a sound at the start and the end", isOn: Bindable(dictation).playsSounds)
            LookGroupLabel("Words")
            WordsReference(preview: knownWords)
            DictationHistoryRow()
            LookGroupLabel("Spoken commands")
            SpokenCommandsRows()
            LookGroupLabel("Permissions")
            permissionRows
        } more: {
            microphoneOptions
            languageOptions
            tidyOptions
            DictationHistoryOptions()
            advancedOptions
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            dictation.recheckHoldKey()
        }
        .watchingPermissions { _ in dictation.recheckHoldKey() }
    }

    /// The big switch is the one switch for everything calls do: the offer
    /// to take notes as a call starts, the Calls tab, past calls in the menu
    /// bar, and every row here. Off, a call is only a call again.
    private var meetingNotesPage: some View {
        AddOnPage(.meetingNotes,
                  subtitle: String(localized: "Offers to take notes when a call starts. ") + notesPlace.settingsLine,
                  learnMore: SettingsPane.callNotes.learnMore, moreOptions: $moreOptions) {
            callLanguageRow
                .task {
                    guard knownWords == nil else { return }
                    ownKeySaved = OwnKeyStore.hasKey
                }
                .onReceive(NotificationCenter.default.publisher(for: OwnKeyStore.changed)) { _ in
                    guard knownWords == nil else { return }
                    ownKeySaved = OwnKeyStore.hasKey
                }
            pastCallsRow
            LookToggleRow(CallNotesPanel.everyCallTitle, subtitle: CallNotesPanel.everyCallDetail,
                          isOn: $everyCall)
            startAndStopRows
            LookGroupLabel("Notes")
            if offersNotesOnline { notesOnlineRow } else if showsNotesOnlineTag { notesOnlineTagRow }
            WordsReference(preview: knownWords)
            OwnKeyRow(preview: knownWords != nil)
                .settingsAnchor(.ownClaudeKey)
            LookNote("With a key saved, a finished call's transcript goes from this Mac straight to Anthropic, and never through Airlock's server. The key stays in this Mac's keychain. If the key doesn't work, the notes are written the usual way and say why.")
            callVoicesRows
            if callVoicesOn { rememberVoicesRows }
        } more: {
            LookGroupLabel("Language")
            callLanguageOptions
        }
    }

    // MARK: - The six rows

    @ViewBuilder private var keyRows: some View {
        LookRow("Hold to dictate") {
            LookMenu(dictation.holdKey.displayName) {
                Picker("Hold to dictate", selection: Bindable(dictation).holdKey) {
                    ForEach(HoldKeyMonitor.Key.allCases) { key in
                        Text(key.displayName).tag(key)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
        .settingsAnchor(.holdToDictate)
    }

    private var languageRow: some View {
        LookRow("Language") {
            LookMenu(dictation.localeIdentifier.isEmpty
                     ? displayName(Locale.current.identifier)
                     : displayName(dictation.localeIdentifier)) {
                Picker("Language", selection: Bindable(dictation).localeIdentifier) {
                    Text("Follow the system").tag("")
                    Divider()
                    ForEach(localeIDs, id: \.self) { id in
                        Text(displayName(id)).tag(id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
        .settingsAnchor(.language)
        .disabled(!dictation.isEnabled)
    }

    /// Under the language while its model isn't here yet: how far the
    /// download is, or that it didn't finish, with Try again (review WID-12).
    @ViewBuilder private var speechModelLine: some View {
        switch dictation.readiness.blocker {
        case .speechModelDownloading(let locale, let percent)?:
            let notice = DictationHoldNotice.speechModelDownloading(locale: locale, percent: percent)
            ProblemCard(icon: notice.icon, sentence: notice.sentence, tone: .note)
        case .speechModelDidNotDownload(let locale)?:
            let notice = DictationHoldNotice.speechModelDidNotDownload(locale: locale)
            ProblemCard(icon: notice.icon, sentence: notice.sentence,
                        button: notice.fix?.button, action: { dictation.retrySpeechModel() })
        default:
            EmptyView()
        }
    }

    /// Beside dictation's language because it is the same question asked of
    /// calls, and calls are often in another language. Asked rather than
    /// guessed: the recogniser transcribes in whatever language it is given.
    /// Not disabled with dictation: call notes listen without the hold key.
    private var callLanguageRow: some View {
        LookRow("Language on calls", subtitle: String(localized: "What call notes listen for")) {
            LookMenu(callLocale.isEmpty ? String(localized: "Same as dictation") : displayName(callLocale)) {
                Picker("Language on calls", selection: $callLocale) {
                    Text("Same as dictation").tag("")
                    Divider()
                    ForEach(callLocaleIDs, id: \.self) { id in
                        Text(callLanguageName(id)).tag(id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
        .settingsAnchor(.callLanguages)
        // Fetched now, so the first call in it is not spent downloading.
        .onChange(of: callLocale) { prepareCallModel(callLocale) }
        .task {
            guard asksCallListeners, callNotesOn else { return }
            callListeners = await CallListeners.current()
        }
    }

    /// A subscriber's: "Write notes online" shows.
    private var offersNotesOnline: Bool { cloudNotesOn && license?.entitlement.limits.writesNotesOnline == true }

    /// Where the notes are written, for the line under "Call notes": as
    /// the plan and this Mac would write them, not this month's allowance.
    private var notesPlace: NotesPlace {
        NotesPlace.of(online: .init(exists: cloudNotesOn, settingOn: CloudNotesSetting.isOn(notesOnline), blocked: false),
                      plan: license?.entitlement.limits ?? PlanSnapshot.free.limits,
                      availability: dictation.cleanupAvailability, ownKey: ownKeySaved)
    }

    /// The way back to calls already over. Here because this is where call
    /// notes are set up, and the island only offers a call as it ends.
    /// It says how many calls are kept, how much room they take, that they
    /// stay until deleted and in which folder, with a way to it (review
    /// CALL-15): nothing removes old calls by itself.
    private var pastCallsRow: some View {
        let folder = pastCallsFolder ?? settings?.pastCallsFolderShown
        return LookRow("Past calls", subtitle: folder?.line
                    ?? String(localized: "Every call's transcript, and its notes when it has them, on this Mac")) {
            HStack(spacing: 8) {
                if folder != nil, let show = settings?.onShowCallsFolder {
                    LookButton("Show in Finder") { show() }
                }
                LookButton("Open past calls") { settings?.onOpenPastCalls?() }
            }
        }
        .settingsAnchor(.pastCalls)
        .task {
            guard let read = settings?.pastCallsFolder else { return }
            pastCallsFolder = await read()
        }
    }

    /// Heard as well as seen, and stopped from the keyboard (`CallNotesCues`):
    /// somebody on a call may not be looking at the notch when notes start.
    @ViewBuilder private var startAndStopRows: some View {
        LookToggleRow("Play a sound when notes start",
                      subtitle: String(localized: "A short, quiet sound when Airlock starts listening, at your Mac's alert volume"),
                      isOn: $notesStartSound)
            .settingsAnchor(.notesStartSound)
        LookToggleRow("Shortcut to stop notes",
                      subtitle: String(localized: "Skips the countdown, or stops notes being taken, from any app. Held only while notes start or listen"),
                      isOn: $cues.stopKeyEnabled)
            .settingsAnchor(.notesStopKey)
        if cues.stopKeyEnabled {
            HotkeyRecorder("Stops notes", binding: $cues.stopKey, conflict: { _ in nil })
            if let error = cues.stopKeyError {
                ProblemCard(sentence: error, tone: .stopped)
            }
        }
    }

    /// On a plan that writes notes on the Mac only: the row is there with
    /// a Pro tag instead of a switch, so what Pro adds is seen where it
    /// would be set, not only on the Plans page.
    private var showsNotesOnlineTag: Bool {
        guard cloudNotesOn, let license else { return false }
        return !license.entitlement.limits.writesNotesOnline
    }

    private var notesOnlineTagRow: some View {
        let minutes = PlanLimits.freeNotesListenMinutes
        return LookRow(CloudNotesSetting.title,
                       subtitle: String(localized: "The whole call, with notes and to-dos written online by the best model we've tested. On Free: the transcript and a title for the first \(minutes) minutes, on your Mac.")) {
            PlanTagButton(.pro) { settings?.reveal(.plans) }
        }
        .settingsAnchor(.notesOnline)
    }

    /// Where a meeting's notes are written (`CloudNotesService`). Says where
    /// the transcript goes, and what off means. On until switched off: off
    /// keeps every meeting's transcript on this Mac.
    private var notesOnlineRow: some View {
        LookToggleRow(CloudNotesSetting.title,
                      subtitle: CloudNotesSetting.subtitle,
                      isOn: Binding(get: { CloudNotesSetting.isOn(notesOnline) },
                                    set: { CloudNotesService.setSwitch($0) }))
            .settingsAnchor(.notesOnline)
    }

    /// "Tell voices apart": the switch, with the model's download in its
    /// place while it comes.
    @ViewBuilder private var callVoicesRows: some View {
        Group {
            switch voiceDownload ?? CallVoiceDownload.shared.state {
            case let .downloading(fraction) where callVoicesOn:
                callVoicesDownloadingRow(fraction)
            case .failed where callVoicesOn:
                callVoicesFailedRow
            default:
                callVoicesRow
            }
        }
        .settingsAnchor(.tellVoicesApart)
        .onChange(of: callVoicesOn) { _, on in
            if on { startVoiceDownload() }
        }
        .task { startVoiceDownload() }
    }

    /// Opening the page, or turning the switch on, starts a download that
    /// is due, rather than waiting for the next look.
    private func startVoiceDownload() {
        guard voiceDownload == nil else { return }
        CallVoiceDownload.shared.startIfWanted()
    }

    private var callVoicesLine: String {
        guard !(CallVoiceModel.isInstalled || voiceDownload == .ready) else {
            return String(localized: "Numbers the other side Person 1, Person 2\u{2026} by sound, on your Mac")
        }
        let megabytes = CallVoiceDownload.megabytes
        return String(localized: "Numbers the other side Person 1, Person 2\u{2026} by sound, on your Mac. Its model, about \(megabytes) MB, downloads by itself once")
    }

    /// "Remember voices" (`VoicePrintModel`, `VoiceMemory`): the switch, the
    /// small model's download while it comes, then everyone remembered,
    /// each with Forget. Turning it off forgets everyone.
    @ViewBuilder private var rememberVoicesRows: some View {
        let download = CallVoiceDownload.prints.state
        let people = rememberedPeople ?? VoiceMemory.shared.book.people
        LookToggleRow("Remember voices",
                      subtitle: rememberVoicesLine(knowsSomeone: !people.isEmpty),
                      isOn: Binding(get: { remembersVoices }, set: { on in
                          remembersVoices = on
                          if on {
                              if voiceDownload == nil { CallVoiceDownload.prints.startIfWanted() }
                          } else {
                              VoiceMemory.shared.forgetEveryone()
                          }
                      }))
            .settingsAnchor(.rememberVoices)
        if remembersVoices, case let .downloading(fraction) = download {
            LookRow("Getting the voice-print model ready",
                    subtitle: String(localized: "\(Int(fraction * 100))% of about 8 MB, downloaded once from useairlock.app")) {
                RecordingProgressBar(fraction: fraction)
                    .frame(width: 90)
            }
        } else if remembersVoices, download == .failed {
            // Kept off this network, it says what it waits for: trying
            // again by itself would end the same way (`VoiceDownloadHold`).
            let hold = CallVoiceDownload.prints.heldBy
            LookRow("Getting the voice-print model ready",
                    subtitle: hold?.sentence
                        ?? String(localized: "It didn't download. Airlock tries again by itself within the hour")) {
                LookButton(hold == nil ? String(localized: "Try again") : VoiceDownloadHold.button) {
                    guard voiceDownload == nil else { return }
                    CallVoiceDownload.prints.startIfWanted(asked: true)
                }
            }
        }
        if remembersVoices {
            ForEach(people, id: \.self) { who in
                LookRow(who.isYou ? String(localized: "You") : who.name,
                        subtitle: String(localized: "Remembered on this Mac")) {
                    LookButton("Forget") {
                        guard rememberedPeople == nil else { return }
                        VoiceMemory.shared.forget(who)
                    }
                }
            }
            if people.count > 1 {
                LookRow("\(people.count) people remembered") {
                    LookButton("Forget everyone") {
                        guard rememberedPeople == nil else { return }
                        VoiceMemory.shared.forgetEveryone()
                    }
                }
            }
        }
    }

    private func rememberVoicesLine(knowsSomeone: Bool) -> String {
        guard remembersVoices else {
            return String(localized: "Learns each voice you name in \u{201C}Who\u{2019}s who\u{201D}, and names it on your next calls. Kept on this Mac only")
        }
        if !knowsSomeone {
            return String(localized: "Name the people in a call\u{2019}s \u{201C}Who\u{2019}s who\u{201D}, and Airlock knows them on the next call. Kept on this Mac only")
        }
        return String(localized: "Names the people you named before, by voice, once the call ends. A name it isn\u{2019}t sure of is a question. Kept on this Mac only")
    }

    private var callVoicesRow: some View {
        LookToggleRow("Tell voices apart",
                      subtitle: callVoicesLine,
                      isOn: $callVoicesOn)
    }

    private func callVoicesDownloadingRow(_ fraction: Double) -> some View {
        LookRow("Tell voices apart",
                subtitle: String(localized: "Getting the voice model ready: \(Int(fraction * 100))% of about \(CallVoiceDownload.megabytes) MB, downloaded once from useairlock.app")) {
            RecordingProgressBar(fraction: fraction)
                .frame(width: 90)
        }
    }

    private var callVoicesFailedRow: some View {
        // Kept off this network, it says what it waits for: trying again by
        // itself would end the same way (`VoiceDownloadHold`).
        let hold = voiceDownload == nil ? CallVoiceDownload.shared.heldBy : voiceHold
        return LookRow("Tell voices apart",
                       subtitle: hold?.sentence
                           ?? String(localized: "The voice model didn't download. Airlock tries again by itself within the hour")) {
            LookButton(hold == nil ? String(localized: "Try again") : VoiceDownloadHold.button) {
                guard voiceDownload == nil else { return }
                CallVoiceDownload.shared.startIfWanted(asked: true)
            }
        }
    }

    @ViewBuilder private var tidyRow: some View {
        LookToggleRow("Tidy up what I said",
                      subtitle: String(localized: "Removes \u{201C}um\u{201D}s and fixes punctuation, on your Mac"),
                      isOn: Bindable(dictation).cleansTranscript)
            .settingsAnchor(.cleanup)
        if let line = TranscriptCleanup.noModelLine(dictation.cleanupAvailability) {
            // Said whether the switch is on or not, and not as a problem:
            // dictation works, only the tidy-up is out of reach. Switched
            // off, the way back is one button away.
            LookRow("Needs Apple Intelligence", subtitle: line) {
                if dictation.cleanupAvailability == .needsAppleIntelligence,
                   let url = AppleIntelligenceSetup.Button.openSystemSettings.url {
                    LookButton(AppleIntelligenceSetup.Button.openSystemSettings.title) {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        } else if dictation.cleansTranscript,
                  let message = dictation.cleanupAvailability.message(feature: "cleanup") {
            ProblemCard(sentence: message)
        }
    }

    /// One line when macOS has allowed everything dictation needs; otherwise
    /// one row per permission still missing, each with the button that fixes
    /// it. A dead hold key has no symptom, so this is the row that has to say
    /// it. Typing is an extra, offered below them, never counted as missing.
    @ViewBuilder private var permissionRows: some View {
        let missing = missingPermissions
        LookRow("Status") {
            LookStatus(ok: missing == 0,
                       text: missing == 0 ? String(localized: "All set") : (missing == 1 ? String(localized: "1 needs you") : String(localized: "\(missing) need you")))
        }

        if !microphoneReady {
            LookRow("Microphone", subtitle: String(localized: "So it can hear you")) {
                if dictation.readiness.blocker == .microphoneDenied {
                    // A "no" is never asked again, so once it is turned off
                    // the way back is the switch in System Settings.
                    LookButton(PermissionPage.button) { PermissionPage.permission(.microphone).open() }
                } else {
                    LookButton("Allow", prominent: true) { Task { await dictation.requestMicrophoneAccess() } }
                }
            }
        }

        switch dictation.holdKeyFault {
        case .none:
            if !dictation.readiness.canWatchHoldKey { inputMonitoringRow }
        case .notGranted:
            inputMonitoringRow
        case .grantIsNotWorking:
            // The same Fix the Permissions page offers, here, rather than a
            // sentence pointing at it (X16).
            PermissionFixRow(kind: .inputMonitoring, knownOldApproval: true)
                .lookRowBox()
        }

        // Not a missing permission: without it the words go to the clipboard,
        // which works. Offered, with macOS's warning said before it appears.
        if !dictation.readiness.canType {
            LookRow("Type for me", subtitle: String(localized: "Off: your words go to the clipboard and ⌘V pastes them. On needs Accessibility, which macOS warns sternly about; Airlock only types what you dictate")) {
                LookButton("Turn on") {
                    triedAccessibility = true
                    PermissionSwitch.allowAccessibility()
                }
            }
            if triedAccessibility { LookNote(PermissionsPage.switchItOn) }
        }

        // Not while the hold key has a fault: the rows above already say it,
        // with the button, and this would repeat it pointing somewhere else.
        if let message = dictation.statusMessage, dictation.holdKeyFault == nil {
            ProblemCard(sentence: message)
        }
    }

    @ViewBuilder private var inputMonitoringRow: some View {
        LookRow("Input Monitoring", subtitle: String(localized: "So it notices the key. Without it, holding it does nothing")) {
            LookButton("Allow", prominent: true) { requestInputMonitoring() }
        }
        if triedRequesting { LookNote(PermissionsPage.switchItOn) }
    }

    /// The page's one list of permissions: the line above says how many
    /// still need you, and each missing one gets its own row with the button.
    /// More options used to list all three again with their status.
    ///
    /// Input Monitoring counts what was MEASURED, not what macOS has on file:
    /// a record pinned to a certificate the app no longer carries reads as
    /// granted while every tap comes back disabled.
    private var missingPermissions: Int {
        [microphoneReady, dictation.readiness.canWatchHoldKey && dictation.holdKeyFault == nil]
            .filter { !$0 }.count
    }

    // MARK: - More options

    @ViewBuilder private var microphoneOptions: some View {
        LookGroupLabel("Microphone")
        LookRow("Microphone") {
            LookMenu(microphoneName) {
                Picker("Microphone", selection: Bindable(dictation).inputDeviceUID) {
                    Text("System default").tag("")
                    ForEach(dictation.availableInputs) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Button("Look for microphones again") { dictation.refreshDevices() }
            }
        }
        .settingsAnchor(.microphoneInput)
        .disabled(!dictation.isEnabled)
        if case .unavailable = dictation.inputResolution {
            // The one failure worth interrupting for: a chosen device that has
            // gone. Dictation still works on the default, but silently.
            ProblemCard(sentence: String(localized: "The microphone you picked isn't connected — using the system default."))
        }
        LookNote("Worth setting if you have more than one. Your Mac may pick one you didn't mean, like an iPhone in another room over Continuity.")
    }

    @ViewBuilder private var languageOptions: some View {
        LookGroupLabel("Language")
        LookRow("Also listen for") {
            LookMenu(dictation.secondaryLocaleIdentifier.isEmpty
                     ? String(localized: "Nothing else") : displayName(dictation.secondaryLocaleIdentifier)) {
                Picker("Also listen for", selection: Bindable(dictation).secondaryLocaleIdentifier) {
                    Text("Nothing else").tag("")
                    Divider()
                    ForEach(localeIDs, id: \.self) { id in
                        Text(displayName(id)).tag(id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
        .disabled(!dictation.isEnabled)
        LookNote(localeNote)
        LookNote("For when you switch between two languages as you speak. Airlock listens for both and types whichever it understood better. Dictation takes a moment longer, and your Mac downloads the language the first time you pick it.")
    }

    /// The call's second language, only once calls have a language of their
    /// own: "Same as dictation" brings dictation's second along.
    @ViewBuilder private var callLanguageOptions: some View {
        if !callLocale.isEmpty {
            LookRow("Also listen for on calls") {
                LookMenu(callSecondaryLocale.isEmpty ? String(localized: "Nothing else") : displayName(callSecondaryLocale)) {
                    Picker("Also listen for on calls", selection: $callSecondaryLocale) {
                        Text("Nothing else").tag("")
                        Divider()
                        ForEach(callLocaleIDs, id: \.self) { id in
                            Text(callLanguageName(id)).tag(id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .onChange(of: callSecondaryLocale) { prepareCallModel(callSecondaryLocale) }
        }
        LookNote(callLanguageNote)
    }

    @ViewBuilder private var tidyOptions: some View {
        LookGroupLabel("Tidying")
        if dictation.cleansTranscript, dictation.cleanupAvailability.isReady {
            // A sheet, not an inline editor: this is read once and edited
            // rarely, and ten lines of prompt would dwarf every other row.
            LookRow("How to tidy",
                    subtitle: dictation.cleanupInstructions == TranscriptCleanup.defaultInstructions
                        ? String(localized: "Standard") : String(localized: "Changed by you")) {
                LookButton("Edit…") { editingCleanup = true }
            }
        }
        LookNote("Removes filler words, collapses self-corrections and fixes punctuation with Apple's model on this Mac, so nothing is sent anywhere. It adds a beat before the text appears, and types what you said as-is whenever the model is unavailable or returns something it shouldn't.")
    }

    @ViewBuilder private var advancedOptions: some View {
        // The "Last dictation" box that lived here is the History list now.
        AdvancedSwitch()
    }

    // MARK: - Words

    private var microphoneReady: Bool {
        dictation.readiness.blocker != .microphoneDenied
            && dictation.readiness.blocker != .microphoneUndetermined
    }

    private var microphoneName: String {
        guard !dictation.inputDeviceUID.isEmpty else { return String(localized: "System default") }
        return dictation.availableInputs.first { $0.uid == dictation.inputDeviceUID }?.name ?? String(localized: "System default")
    }

    private var localeIDs: [String] {
        dictation.availableLocales.map(\.identifier).sorted()
    }

    /// Dictation's languages, and those only the older dictation
    /// recogniser knows (Catalan among them): a call can be heard in either.
    private var callLocaleIDs: [String] {
        Array(Set(localeIDs + callListeners.speech + callListeners.dictation)).sorted()
    }

    /// "Catalan (Spain) · one-time download" for a language only dictation
    /// knows whose model is not on this Mac yet: picking it fetches it.
    private func callLanguageName(_ identifier: String) -> String {
        let downloads = callListeners.dictationOnly.contains(identifier)
            && !callListeners.installedDictation.contains(identifier)
        let name = displayName(identifier)
        return downloads ? String(localized: "\(name) · one-time download") : name
    }

    private func prepareCallModel(_ identifier: String) {
        guard !identifier.isEmpty else { return }
        Task {
            guard let listener = await CallListening.resolved(Locale(identifier: identifier)) else { return }
            await CallListening.prepare(listener)
            // A language just fetched loses its "one-time download".
            if asksCallListeners { callListeners = await CallListeners.current() }
        }
    }

    private func requestInputMonitoring() {
        triedRequesting = true
        PermissionSwitch.allowInputMonitoring(dictation)
    }

    private var localeNote: String {
        guard dictation.localeIdentifier.isEmpty else {
            return String(localized: "Dictation listens for \(displayName(dictation.localeIdentifier)).")
        }
        // The language's name, never the raw code ("en_ES" meant nothing to
        // anyone who did not already know what it was).
        return String(localized: "Your Mac is set to \(displayName(Locale.current.identifier)), so that is what dictation listens for. If you speak another language, pick it above: the region your Mac is set to says nothing about which language you talk in.")
    }

    private var callLanguageNote: String {
        guard !callLocale.isEmpty else {
            return String(localized: "Call notes listen for the same languages as dictation. If your calls are in another language, pick it under Language on calls.")
        }
        let picked = [callLocale, callSecondaryLocale].filter { !$0.isEmpty }
        let names = picked.map(displayName)
        var note = names.count == 2
            ? String(localized: "Call notes listen for \(names[0]) and \(names[1]), and the notes are written in the language the call was in. If the call moves into another language your Mac knows, the notes follow it.")
            : String(localized: "Call notes listen for \(names[0]), and the notes are written in the language the call was in. If the call moves into another language your Mac knows, the notes follow it.")
        // Without a language it reads beside one it can't, the notes writer
        // has nothing to write from (`MeetingNotesSource`).
        if let unread = picked.first(where: { !CallNotesWriter.canRead($0) }),
           picked.allSatisfy({ !CallNotesWriter.canRead($0) }) {
            note += " " + String(localized: "Apple's notes writer can't read \(languageName(unread)) yet: add a second language it reads, and the notes are written from that listening.")
        }
        return note
    }

    /// "Catalan", without the region.
    private func languageName(_ identifier: String) -> String {
        let code = Locale(identifier: identifier).language.languageCode?.identifier ?? identifier
        return Locale.current.localizedString(forLanguageCode: code) ?? displayName(identifier)
    }

    /// Every picker on this page names languages through here. The Mac's
    /// own identifier can carry a region keyword (`en_US@rg=eszzzz`), which
    /// `localizedString(forIdentifier:)` cannot name: it read as that code.
    private func displayName(_ identifier: String) -> String {
        SpokenLanguages.name(identifier) ?? SpokenLanguages.plain(identifier)
    }
}

/// A longer explanation, set as small text inside "More options".
struct LookNote: View {
    let text: Text

    init(_ text: LocalizedStringKey) { self.text = Text(text) }

    @_disfavoredOverload
    init<S: StringProtocol>(_ text: S) { self.text = Text(text) }

    @Environment(\.lookInCard) private var inCard

    var body: some View {
        text
            .font(Theme.chrome(11))
            .foregroundStyle(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            // Lined up with the rows' text: a card's rows sit 14 in.
            .padding(.horizontal, inCard ? 14 : 12)
            .padding(.top, 2)
            .padding(.bottom, inCard ? 10 : 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerValue(\.lookAttached, true)
    }
}

/// What the model is told before it sees your transcript.
///
/// **Editing this changes what cleaning means. It does not change the check that
/// stops the model answering you** — `TranscriptCleanup.vetted` inspects what
/// comes back, and text that grew, or that is built from words you did not say,
/// is discarded in favour of the raw transcript. That guarantee is not editable,
/// and saying so is what makes it safe to let anybody rewrite the rest.
private struct CleanupInstructionsSheet: View {
    let dictation: DictationModel
    var onDone: () -> Void

    var body: some View {
        @Bindable var dictation = dictation
        return VStack(alignment: .leading, spacing: 12) {
            Text("How to tidy up what you said")
                .font(.headline)
            Text("Run on this Mac, on the transcript, before it reaches your document.")
                .font(.callout)
                .foregroundStyle(.secondary)

            TextEditor(text: $dictation.cleanupInstructions)
                .font(.callout.monospaced())
                .frame(width: 380, height: 220)
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(.quaternary, lineWidth: 1)
                }

            Text("Editing this changes what cleaning means. It does not change the check that stops the model answering you — text that grew, or that is built from words you didn't say, is thrown away in favour of the raw transcript either way.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 380, alignment: .leading)

            HStack {
                Button("Back to default") {
                    dictation.cleanupInstructions = TranscriptCleanup.defaultInstructions
                }
                .disabled(dictation.cleanupInstructions == TranscriptCleanup.defaultInstructions)
                Spacer()
                Button("Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
            .frame(width: 380)
        }
        .padding(20)
    }
}

/// The Meeting notes page: the call half of `DictationPane`.
struct MeetingNotesPane: View {
    var moreOptions = false
    var callListeners: CallListeners?
    var voiceDownload: CallVoiceDownload.State?
    var voiceHold: VoiceDownloadHold?

    var body: some View {
        DictationPane(part: .meetingNotes, moreOptions: moreOptions, callListeners: callListeners,
                      voiceDownload: voiceDownload, voiceHold: voiceHold)
    }
}
